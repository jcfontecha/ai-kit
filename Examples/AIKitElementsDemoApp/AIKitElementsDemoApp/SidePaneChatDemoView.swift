import SwiftUI
import AIKit
import AIKitElements

/// A coding agent's chat in a narrow side pane beside a dark editor's viewer: a long, tool-heavy
/// transcript (Bash, Read, Edit, Grep and Skill calls, one failure, a pending approval with no title), a turn that streams
/// many tool calls and stops for approval, and a question answered from the composer.
struct SidePaneChatDemoView: View {
  @State private var messages: [ChatMessage] = SidePaneFixture.transcript()
  @State private var status: ChatStatus = .ready
  @State private var composerText = ""
  /// Also settable at launch: `-SidePaneWidth 520`.
  @AppStorage("SidePaneWidth") private var paneWidth: Double = 360
  @State private var questionRequest: AskUserQuestionRequest?
  @State private var turnTask: Task<Void, Never>?
  /// The streaming turn waits here for the approval it asked for.
  @State private var pendingApproval: (id: String, continuation: CheckedContinuation<Bool, Never>)?

  var body: some View {
    HStack(spacing: 0) {
      viewer
      Divider()
      chat
        .frame(width: paneWidth)
    }
    .toolbar {
      ToolbarItemGroup(placement: .automatic) {
        Picker("Pane width", selection: $paneWidth) {
          Text("360").tag(360.0)
          Text("520").tag(520.0)
          Text("900").tag(900.0)
        }
        .pickerStyle(.segmented)

        Button {
          streamTurn()
        } label: {
          Label("Stream Turn", systemImage: "play.fill")
        }
        .disabled(status != .ready)

        Button {
          askQuestion()
        } label: {
          Label("Ask Question", systemImage: "questionmark.bubble")
        }
        .disabled(status != .ready || questionRequest != nil)
      }
    }
    .preferredColorScheme(.dark)
    .onDisappear { turnTask?.cancel() }
  }

  private var viewer: some View {
    ZStack {
      Color.black
      Image(systemName: "film")
        .font(.system(size: 40))
        .foregroundStyle(.tertiary)
    }
    .frame(minWidth: 200, maxWidth: .infinity, maxHeight: .infinity)
  }

  private var chat: some View {
    Conversation(messages: messages, status: status)
      .chatTheme(.codingAssistant)
      .assistantMessageOnToolApprovalResponse { approvalID, approved, reason in
        resolveApproval(approvalID: approvalID, approved: approved, reason: reason)
      }
      .chatComposer(
        text: $composerText,
        status: status,
        placeholder: "Ask Claude to edit…",
        showsScrollToLatestButton: true,
        onSend: { prompt in streamTurn(prompt: prompt) },
        onStop: {
          turnTask?.cancel()
          pendingApproval?.continuation.resume(returning: false)
          pendingApproval = nil
          status = .ready
        }
      )
      .promptInputQuestion(
        questionRequest,
        onSubmit: { answers in answerQuestion(answers) },
        onDismiss: { answerQuestion(nil) }
      )
  }

  // MARK: Approval

  private func resolveApproval(approvalID: String, approved: Bool, reason: String?) {
    updateTool(where: { $0.approval?.id == approvalID }) { tool in
      tool.approval = .init(id: approvalID, approved: approved, reason: reason)
      if approved {
        tool.state = .inputAvailable
      } else {
        tool.state = .outputDenied(approvalID: approvalID, reason: reason ?? "Denied")
      }
    }
    if let pendingApproval, pendingApproval.id == approvalID {
      pendingApproval.continuation.resume(returning: approved)
      self.pendingApproval = nil
    } else if approved {
      // The transcript's own pending approval: finish it at once.
      updateTool(where: { $0.approval?.id == approvalID }) { tool in
        tool.output = .object(["stdout": .string("To github.com:slate/slate-native.git\n + 4f2a9c1...8d0e7b3 t3/timeline-trim -> t3/timeline-trim (forced update)")])
        tool.state = .outputAvailable(preliminary: false)
      }
    }
  }

  private func updateTool(where matches: (ChatToolPart) -> Bool, _ mutate: (inout ChatToolPart) -> Void) {
    for messageIndex in messages.indices {
      for partIndex in messages[messageIndex].parts.indices {
        guard case .tool(var tool) = messages[messageIndex].parts[partIndex], matches(tool) else { continue }
        mutate(&tool)
        messages[messageIndex].parts[partIndex] = .tool(tool)
      }
    }
  }

  // MARK: Question

  private func askQuestion() {
    let request = SidePaneFixture.exportQuestions()
    messages.append(ChatMessage(
      id: "assistant-\(request.id)",
      role: .assistant,
      parts: [
        .text(.init(id: "q-text-\(request.id)", text: "Before I render the export, two choices only you can make.", state: .done)),
        .tool(.init(
          toolCallID: request.id,
          toolName: "AskUserQuestion",
          input: .object(["questions": .array(request.questions.map { question in
            .object([
              "question": .string(question.question),
              "header": .string(question.header),
              "options": .array(question.options.map { .object(["label": .string($0.label)]) }),
              "multiSelect": .bool(question.multiSelect),
            ])
          })]),
          state: .inputAvailable
        )),
      ]
    ))
    questionRequest = request
  }

  private func answerQuestion(_ answers: [String: AskUserQuestion.Answer]?) {
    guard let request = questionRequest else { return }
    questionRequest = nil
    let summary: [String] = request.questions.compactMap { question in
      switch answers?[question.id] {
      case .options(let labels): "\(question.header): \(labels.isEmpty ? "none" : labels.joined(separator: ", "))"
      case .text(let text): "\(question.header): \(text)"
      case nil: nil
      }
    }
    updateTool(where: { $0.toolCallID == request.id }) { tool in
      tool.output = answers == nil ? .string("Dismissed") : .array(summary.map { .string($0) })
      tool.state = .outputAvailable(preliminary: false)
    }
    messages.append(ChatMessage(
      id: "assistant-answer-\(request.id)",
      role: .assistant,
      parts: [.text(.init(
        id: "answer-\(request.id)",
        text: answers == nil ? "I'll keep the defaults." : "Got it. \(summary.joined(separator: " · ")).",
        state: .done
      ))]
    ))
  }

  // MARK: Streaming turn

  /// About forty tool calls arriving a few a second, a stop for approval, then a reply streamed in.
  private func streamTurn(prompt: String = "Trim the silences in the A-roll, rebuild the timeline and push the branch") {
    turnTask?.cancel()
    let turn = UUID().uuidString.prefix(8)
    let assistantID = "assistant-live-\(turn)"
    messages.append(ChatMessage(id: "user-live-\(turn)", role: .user, parts: [.text(.init(id: "ut-\(turn)", text: prompt, state: .done))]))
    messages.append(ChatMessage(id: assistantID, role: .assistant, parts: []))
    status = .streaming

    turnTask = Task { @MainActor in
      func mutate(_ change: (inout [ChatMessagePart]) -> Void) {
        guard let index = messages.firstIndex(where: { $0.id == assistantID }) else { return }
        change(&messages[index].parts)
      }
      func pause(_ milliseconds: Int) async -> Bool {
        try? await Task.sleep(for: .milliseconds(milliseconds))
        return Task.isCancelled == false
      }

      mutate { $0.append(.reasoning(.init(id: "r-\(turn)", text: "", state: .streaming))) }
      let thought = "The user wants the silences trimmed. I'll find the A-roll clips, read the cut list, run the silence detector, then rebuild the timeline and run the tests before pushing."
      for end in stride(from: 8, through: thought.count, by: 8) {
        mutate { $0[0] = .reasoning(.init(id: "r-\(turn)", text: String(thought.prefix(end)), state: .streaming)) }
        guard await pause(40) else { return }
      }
      mutate { $0[0] = .reasoning(.init(id: "r-\(turn)", text: thought, state: .done)) }

      for (index, call) in SidePaneFixture.liveCalls.enumerated() {
        let id = "live-\(turn)-\(index)"
        mutate { parts in
          parts.append(.stepStart)
          parts.append(.tool(.init(toolCallID: id, toolName: call.name, input: call.input, state: .inputAvailable)))
        }
        guard await pause(260) else { return }
        mutate { parts in
          guard let i = parts.lastIndex(where: { if case .tool(let t) = $0 { t.toolCallID == id } else { false } }) else { return }
          parts[i] = .tool(.init(toolCallID: id, toolName: call.name, input: call.input, output: call.output, state: .outputAvailable(preliminary: false)))
        }
      }

      // Stop for approval before pushing.
      let approvalID = "approve-\(turn)"
      let pushID = "push-\(turn)"
      let pushInput: JSONValue = .object(["command": .string("git push --force-with-lease origin t3/silence-trim"), "description": .string("Push the trimmed timeline")])
      mutate { parts in
        parts.append(.stepStart)
        parts.append(.tool(.init(
          toolCallID: pushID,
          toolName: "Bash",
          input: pushInput,
          approval: .init(id: approvalID),
          state: .approvalRequested(approvalID: approvalID)
        )))
      }
      let approved = await withCheckedContinuation { continuation in
        pendingApproval = (approvalID, continuation)
      }
      guard Task.isCancelled == false else { return }
      if approved {
        guard await pause(500) else { return }
        mutate { parts in
          guard let i = parts.lastIndex(where: { if case .tool(let t) = $0 { t.toolCallID == pushID } else { false } }) else { return }
          parts[i] = .tool(.init(
            toolCallID: pushID, toolName: "Bash",
            input: pushInput, output: .object(["stdout": .string("To github.com:slate/slate-native.git\n * [new branch] t3/silence-trim -> t3/silence-trim")]),
            approval: .init(id: approvalID, approved: true), state: .outputAvailable(preliminary: false)
          ))
        }
      }

      let reply = approved ? SidePaneFixture.liveReply : "I left the branch unpushed. The trimmed timeline is committed locally on `t3/silence-trim`."
      mutate { $0.append(.text(.init(id: "reply-\(turn)", text: "", state: .streaming))) }
      for end in stride(from: 12, through: reply.count + 11, by: 12) {
        let text = String(reply.prefix(end))
        mutate { parts in parts[parts.count - 1] = .text(.init(id: "reply-\(turn)", text: text, state: .streaming)) }
        guard await pause(30) else { return }
      }
      mutate { parts in parts[parts.count - 1] = .text(.init(id: "reply-\(turn)", text: reply, state: .done)) }
      status = .ready
    }
  }
}

// MARK: - Fixture

private enum SidePaneFixture {
  struct Call {
    let name: String
    let input: JSONValue
    let output: JSONValue
  }

  static func bash(_ command: String, _ stdout: String) -> Call {
    Call(name: "Bash", input: .object(["command": .string(command)]), output: .object(["stdout": .string(stdout)]))
  }

  static func read(_ path: String, _ contents: String) -> Call {
    Call(name: "Read", input: .object(["file_path": .string(path)]), output: .string(contents))
  }

  static func edit(_ path: String, _ old: String, _ new: String) -> Call {
    Call(
      name: "Edit",
      input: .object(["file_path": .string(path), "old_string": .string(old), "new_string": .string(new)]),
      output: .string("The file \(path) has been updated.")
    )
  }

  static func grep(_ pattern: String, _ path: String, _ matches: String) -> Call {
    Call(name: "Grep", input: .object(["pattern": .string(pattern), "path": .string(path)]), output: .string(matches))
  }

  static let liveCalls: [Call] = {
    var calls: [Call] = [
      bash("ls Media/A-roll", "take-01.mov\ntake-02.mov\ntake-03.mov"),
      read("/Users/editor/Movies/Slate Projects/Launch Video/Timeline/cut-list.vml", "clip take-01 0:00-4:12\nclip take-02 0:00-6:40\nclip take-03 0:00-3:05"),
      grep("silence_threshold", "Sources/SlateNative/Audio", "Sources/SlateNative/Audio/SilenceDetector.swift:18: let silence_threshold: Float = -42"),
    ]
    for take in 1...3 {
      calls.append(bash(
        "ffmpeg -hide_banner -i Media/A-roll/take-0\(take).mov -af silencedetect=noise=-42dB:d=0.35 -f null - 2>&1 | grep silence_",
        "[silencedetect @ 0x6000] silence_start: 12.48\n[silencedetect @ 0x6000] silence_end: 13.91 | silence_duration: 1.43"
      ))
      calls.append(read("Timeline/take-0\(take).segments.json", "{ \"segments\": 41, \"kept\": 37 }"))
    }
    for file in ["TimelineModel.swift", "ClipTrimmer.swift", "CutListWriter.swift", "TimelineView.swift"] {
      calls.append(read("Sources/SlateNative/Timeline/\(file)", "struct \(file.replacingOccurrences(of: ".swift", with: "")) { … }"))
      calls.append(edit("Sources/SlateNative/Timeline/\(file)", "let padding = 0.0", "let padding = 0.12"))
    }
    calls.append(bash("swift build --product SlateNative 2>&1 | tail -3", "Compiling SlateNative TimelineModel.swift\nBuild complete! (38.12s)"))
    calls.append(bash("swift test --filter TimelineTests", "Test Suite 'TimelineTests' passed.\nExecuted 64 tests, with 0 failures in 2.41 seconds."))
    calls.append(bash("git add -A && git commit -m \"Trim A-roll silences longer than 350 ms\"", "[t3/silence-trim 8d0e7b3] Trim A-roll silences longer than 350 ms\n 6 files changed, 48 insertions(+), 12 deletions(-)"))
    return calls
  }()

  static let liveReply = """
  Trimmed **118 silences** across three takes and pushed `t3/silence-trim`.

  | Take | Before | After | Cut |
  | --- | --- | --- | --- |
  | take-01.mov | 4:12 | 3:41 | 31s |
  | take-02.mov | 6:40 | 5:52 | 48s |
  | take-03.mov | 3:05 | 2:49 | 16s |

  The detector now keeps 120 ms of room tone on each side of a cut, so breaths don't clip:

  ```swift
  let padding = 0.12 // seconds of room tone kept on each side of a cut, so a breath never clips mid-sound
  ```

  ### What changed

  - `SilenceDetector` reads its threshold from the project's audio settings instead of a constant, so a noisy room can raise it.
  - `ClipTrimmer` merges cuts closer than 200 ms into one, which stops the stutter you heard in take 2 around 1:14.
  - `CutListWriter` writes the trimmed segments back to `cut-list.vml`, so the timeline and the cut list agree after an undo.
  - `TimelineView` redraws only the clips whose segments changed.

  ### Worth a listen

  Take 2 has two places where the speaker pauses mid-thought on purpose, at 2:31 and 4:02. The detector cut both. If you want them back, drag the clip edges out in the timeline; the cut list follows.

  The full test suite passed, and the branch is pushed for review.
  """

  static func exportQuestions() -> AskUserQuestionRequest {
    AskUserQuestionRequest(
      id: "ask-\(UUID().uuidString.prefix(8))",
      questions: [
        AskUserQuestion(
          id: "format",
          header: "Format",
          question: "Which format should the export use?",
          options: [
            .init("ProRes 422 HQ", description: "Largest files. Best for further grading."),
            .init("H.265 10-bit", description: "Small files, keeps HDR."),
            .init("H.264", description: "Plays everywhere. 8-bit only."),
          ]
        ),
        AskUserQuestion(
          id: "captions",
          header: "Captions",
          question: "Which caption files should ship with it?",
          options: [
            .init("Burned in"),
            .init("SRT sidecar"),
            .init("WebVTT sidecar", description: "For the web player."),
          ],
          multiSelect: true
        ),
      ]
    )
  }

  /// Five finished, tool-heavy turns, then one waiting on approval.
  static func transcript() -> [ChatMessage] {
    var messages: [ChatMessage] = []
    let prompts = [
      "Why does the viewer stutter when I scrub past the second marker?",
      "Fix it, and add a test for scrubbing across markers.",
      "Run the whole test suite and tell me what's flaky.",
      "Rename `ClipTrimmer` to `SegmentTrimmer` everywhere, including the docs.",
      "The export at /Users/editor/Movies/Slate Projects/Launch Video/Exports/launch-video-final-v3-color-graded.mov has no audio. Why?",
    ]
    for (turn, prompt) in prompts.enumerated() {
      messages.append(ChatMessage(id: "u-\(turn)", role: .user, parts: [.text(.init(id: "ut-\(turn)", text: prompt, state: .done))]))
      var parts: [ChatMessagePart] = [
        .reasoning(.init(id: "r-\(turn)", text: "Start with the code involved, then reproduce it before changing anything.", state: .done)),
      ]
      for (index, call) in calls(forTurn: turn).enumerated() {
        if index > 0 { parts.append(.stepStart) }
        parts.append(.tool(.init(
          toolCallID: "c-\(turn)-\(index)",
          toolName: call.name,
          input: call.input,
          output: call.output,
          state: .outputAvailable(preliminary: false)
        )))
      }
      if turn == 2 {
        parts.append(.stepStart)
        parts.append(.tool(.init(
          toolCallID: "c-\(turn)-fail",
          toolName: "Bash",
          input: .object(["command": .string("swift test --filter ExportTests/testHDRRoundTrip")]),
          state: .outputError(errorText: "ExportTests.swift:212: XCTAssertEqual failed: (\"bt2020\") is not equal to (\"bt709\")")
        )))
      }
      parts.append(.text(.init(id: "a-\(turn)", text: reply(forTurn: turn), state: .done)))
      messages.append(ChatMessage(
        id: "a-\(turn)",
        role: .assistant,
        parts: parts,
        metadata: .object(["workDuration": .number(Double(40 + turn * 37))])
      ))
    }

    messages.append(ChatMessage(id: "u-push", role: .user, parts: [.text(.init(id: "ut-push", text: "Ship it: push the branch.", state: .done))]))
    messages.append(ChatMessage(
      id: "a-push",
      role: .assistant,
      parts: [
        .tool(.init(
          toolCallID: "c-push-skill",
          toolName: "Skill",
          input: .object(["skill": .string("slate")]),
          output: .string("Launching skill: slate"),
          state: .outputAvailable(preliminary: false)
        )),
        .stepStart,
        .tool(.init(
          toolCallID: "c-push-status",
          toolName: "Bash",
          input: .object(["command": .string("git status --short && git log --oneline -3")]),
          output: .object(["stdout": .string(" M Sources/SlateNative/Export/AudioMuxer.swift\n4f2a9c1 Keep the audio track when exporting with a color grade")]),
          state: .outputAvailable(preliminary: false)
        )),
        .stepStart,
        .tool(.init(
          toolCallID: "c-push",
          toolName: "Bash",
          input: .object(["command": .string("git push --force-with-lease origin t3/timeline-trim"), "description": .string("Push the branch")]),
          approval: .init(id: "approval-push"),
          state: .approvalRequested(approvalID: "approval-push")
        )),
      ]
    ))
    return messages
  }

  private static func calls(forTurn turn: Int) -> [Call] {
    let files = ["ViewerRenderer.swift", "PlayheadController.swift", "MarkerTrack.swift", "FrameCache.swift", "TimelineModel.swift"]
    var calls: [Call] = [
      grep("func scrub", "Sources/SlateNative", "Sources/SlateNative/Viewer/PlayheadController.swift:88: func scrub(to time: CMTime)"),
    ]
    for (index, file) in files.enumerated() where index <= turn + 1 {
      calls.append(read("Sources/SlateNative/Viewer/\(file)", "final class \(file.replacingOccurrences(of: ".swift", with: "")) { … }"))
    }
    calls.append(bash(
      "xcodebuild test -scheme SlateNative -destination 'platform=macOS,arch=arm64' -only-testing:SlateNativeTests/ViewerTests 2>&1 | xcbeautify",
      "✔ testScrubAcrossMarkers (0.112 seconds)\n✔ testFrameCacheEviction (0.031 seconds)\nTest Succeeded"
    ))
    if turn % 2 == 1 {
      calls.append(edit("Sources/SlateNative/Viewer/FrameCache.swift", "cache.removeAll()", "cache.evict(before: marker.time)"))
      calls.append(edit("Tests/SlateNativeTests/ViewerTests.swift", "// TODO", "func testScrubAcrossMarkers() async throws { … }"))
    }
    calls.append(bash("git diff --stat", " Sources/SlateNative/Viewer/FrameCache.swift | 6 +++---\n 1 file changed, 3 insertions(+), 3 deletions(-)"))
    return calls
  }

  private static func reply(forTurn turn: Int) -> String {
    switch turn {
    case 0:
      return """
      Scrubbing past a marker clears the whole frame cache: `MarkerTrack` posts `markerCrossed`, and `FrameCache` answers with `removeAll()`, so the next 40 frames decode from scratch.

      ```swift
      NotificationCenter.default.addObserver(forName: .markerCrossed, object: nil, queue: .main) { [weak self] _ in self?.cache.removeAll() }
      ```
      """
    case 1:
      return "Fixed: the cache now evicts only frames before the marker. `testScrubAcrossMarkers` scrubs across three markers and checks no frame decodes twice."
    case 2:
      return """
      One test is flaky, and one fails for real:

      | Test | Runs | Fails | Cause |
      | --- | --- | --- | --- |
      | `ViewerTests/testScrubAcrossMarkers` | 20 | 0 | — |
      | `AudioTests/testWaveformDraw` | 20 | 3 | races the waveform's background render |
      | `ExportTests/testHDRRoundTrip` | 20 | 20 | the export writes bt709 where bt2020 is expected |
      """
    case 3:
      return "Renamed `ClipTrimmer` to `SegmentTrimmer` in 14 files and the two docs that mention it. The build and tests pass."
    default:
      return "The color-graded export goes through `GradedExportSession`, which builds its composition from the video track alone. `AudioMuxer` never sees the audio, so the file has none. I've added the audio track to the composition; it's ready to push."
    }
  }
}
