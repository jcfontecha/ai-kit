import XCTest
import AIKit
import AIKitProviders
@testable import AIKitElements

final class ToolWorkPresentationTests: XCTestCase {
  func testClassifyCodingTools() {
    XCTAssertEqual(ToolWorkPresentation.classify(toolName: "read_file"), .read)
    XCTAssertEqual(ToolWorkPresentation.classify(toolName: "view_file"), .read)
    XCTAssertEqual(ToolWorkPresentation.classify(toolName: "grep_search"), .search)
    XCTAssertEqual(ToolWorkPresentation.classify(toolName: "glob"), .search)
    XCTAssertEqual(ToolWorkPresentation.classify(toolName: "edit_file"), .edit)
    XCTAssertEqual(ToolWorkPresentation.classify(toolName: "apply_patch"), .edit)
    XCTAssertEqual(ToolWorkPresentation.classify(toolName: "bash"), .command)
    XCTAssertEqual(ToolWorkPresentation.classify(toolName: "run_command"), .command)
    XCTAssertEqual(ToolWorkPresentation.classify(toolName: "web_search"), .web)
    XCTAssertEqual(ToolWorkPresentation.classify(toolName: "fetch_weather"), .generic)
  }

  func testCompactPathShortensDeepPaths() {
    XCTAssertEqual(
      ToolWorkPresentation.compactPath("/Users/juan/repo/Sources/AIKitElements/Chat/AssistantMarkdown.swift"),
      "Chat/AssistantMarkdown.swift"
    )
    XCTAssertEqual(
      ToolWorkPresentation.compactPath("Package.swift"),
      "Package.swift"
    )
  }

  func testSummarizeSingleCodingToolExtractsDetail() {
    let readTool = ChatToolPart(
      toolCallID: "1",
      toolName: "read_file",
      input: .object(["file_path": .string("/repo/Sources/AIKitElements/Chat/Conversation.swift")]),
      state: .outputAvailable(preliminary: false)
    )
    let summary = ToolWorkPresentation.summarize(tool: readTool)
    XCTAssertEqual(summary.category, .read)
    XCTAssertEqual(summary.action, "Read")
    XCTAssertEqual(summary.detail, "Chat/Conversation.swift")
    XCTAssertTrue(summary.usesMonospaceDetail)
    XCTAssertTrue(summary.prefersMiddleTruncation)

    let approvedTool = ChatToolPart(
      toolCallID: "2",
      toolName: "bash",
      input: .object(["command": .string("git rebase origin/main")]),
      state: .approvalResponded(approvalID: "ap-1", approved: true, reason: nil)
    )
    XCTAssertEqual(ToolWorkPresentation.summarize(tool: approvedTool).action, "Approved")
    XCTAssertEqual(
      ToolWorkPresentation.summarize(
        tool: approvedTool,
        statusStrings: .init(loading: "Running…", success: "Ran", error: "Failed")
      ).action,
      "Approved"
    )

    let rejectedTool = ChatToolPart(
      toolCallID: "3",
      toolName: "bash",
      input: .object(["command": .string("rm -rf /tmp/x")]),
      state: .approvalResponded(approvalID: "ap-2", approved: false, reason: "No")
    )
    XCTAssertEqual(ToolWorkPresentation.summarize(tool: rejectedTool).action, "Rejected")
  }

  func testSummarizeHeterogeneousGroupCapsToTwoClausesPlusRemainder() {
    let items: [WorkLogItem] = [
      .reasoning(id: "r-1", text: "Checking files", isStreaming: false),
      .tool(.init(toolCallID: "1", toolName: "read_file", state: .outputAvailable(preliminary: false))),
      .tool(.init(toolCallID: "2", toolName: "read_file", state: .outputAvailable(preliminary: false))),
      .tool(.init(toolCallID: "3", toolName: "grep_search", state: .outputAvailable(preliminary: false))),
      .tool(.init(toolCallID: "4", toolName: "edit_file", state: .outputAvailable(preliminary: false))),
      .tool(.init(toolCallID: "5", toolName: "bash", state: .outputAvailable(preliminary: false))),
    ]

    let summary = ToolWorkPresentation.summarizeGroup(items: items)
    XCTAssertEqual(summary.label, "Edited 1 file, ran 1 command, +3 more")
    XCTAssertEqual(summary.toolCount, 5)
    XCTAssertEqual(summary.reasoningCount, 1)
    XCTAssertFalse(summary.isLoading)
    XCTAssertFalse(summary.hasFailure)
  }

  func testSummarizeGroupHonorsPerToolAndDefaultStatusStrings() {
    let items: [WorkLogItem] = [
      .tool(.init(toolCallID: "1", toolName: "search_exercises", state: .outputAvailable(preliminary: false))),
      .tool(.init(toolCallID: "2", toolName: "search_exercises", state: .outputAvailable(preliminary: false))),
      .tool(.init(toolCallID: "3", toolName: "search_exercises", state: .outputAvailable(preliminary: false))),
    ]
    let strings = [
      "search_exercises": ToolStatusStrings(loading: "Searching…", success: "Found exercises", error: "Search failed"),
    ]

    let perToolSummary = ToolWorkPresentation.summarizeGroup(items: items, toolStatusStrings: strings)
    XCTAssertEqual(perToolSummary.label, "Found exercises · 3")

    let customDefault = ToolStatusStrings(loading: "Working…", success: "Finished", error: "Failed")
    let defaultSummary = ToolWorkPresentation.summarizeGroup(items: items, defaultStatusStrings: customDefault)
    XCTAssertEqual(defaultSummary.label, "Finished · 3")
  }

  func testExpandedPayloadFormattingPreservesMultiFieldPayloadsAndOnlyUnwrapsSingleFields() {
    let singleCommand = ChatToolPart(
      toolCallID: "1",
      toolName: "bash",
      input: .object(["command": .string("  swift test\n")]),
      output: .object(["stdout": .string("  passed\n")]),
      state: .outputAvailable(preliminary: false)
    )
    let singleInput = ToolWorkPresentation.formattedInputPayload(singleCommand)
    XCTAssertEqual(singleInput?.language, "bash")
    XCTAssertEqual(singleInput?.text, "  swift test\n")
    let singleOutput = ToolWorkPresentation.formattedOutputPayload(singleCommand)
    XCTAssertEqual(singleOutput?.text, "  passed\n")

    let multiFieldCommand = ChatToolPart(
      toolCallID: "2",
      toolName: "bash",
      input: .object(["command": .string("swift test"), "cwd": .string("/repo")]),
      output: .object([
        "stdout": .string("ok"),
        "stderr": .string("warning: deprecated"),
        "exitCode": .number(0),
      ]),
      state: .outputAvailable(preliminary: false)
    )
    let multiInput = ToolWorkPresentation.formattedInputPayload(multiFieldCommand)
    XCTAssertEqual(multiInput?.language, "json")
    XCTAssertTrue(multiInput?.text.contains("\"cwd\"") == true)
    XCTAssertTrue(multiInput?.text.contains("\"command\"") == true)

    let multiOutput = ToolWorkPresentation.formattedOutputPayload(multiFieldCommand)
    XCTAssertEqual(multiOutput?.language, "json")
    XCTAssertTrue(multiOutput?.text.contains("\"stderr\"") == true)
    XCTAssertTrue(multiOutput?.text.contains("\"exitCode\"") == true)

    let multiFieldPatch = ChatToolPart(
      toolCallID: "3",
      toolName: "edit_file",
      input: .object(["file_path": .string("Sources/App.swift"), "patch": .string("+let x = 1")]),
      state: .outputAvailable(preliminary: false)
    )
    let patchInput = ToolWorkPresentation.formattedInputPayload(multiFieldPatch)
    XCTAssertEqual(patchInput?.language, "json")
    XCTAssertTrue(patchInput?.text.contains("Sources/App.swift") == true)
    XCTAssertTrue(patchInput?.text.contains("+let x = 1") == true)
  }

  func testWorkLogGrouperFoldsAcrossStepStartAndInterleavedReasoningWhilePreservingTextApprovalsAndExcludedTools() {
    let parts: [ChatMessagePart] = [
      .reasoning(.init(id: "r1", text: "Plan", state: .done)),
      .tool(.init(toolCallID: "t1", toolName: "read_file", state: .outputAvailable(preliminary: false))),
      .stepStart,
      .tool(.init(toolCallID: "t2", toolName: "grep_search", state: .outputAvailable(preliminary: false))),
      .text(.init(id: "txt1", text: "Mid-turn explanation stays visible.", state: .done)),
      .tool(.init(toolCallID: "t3", toolName: "edit_file", state: .outputAvailable(preliminary: false))),
      .tool(.init(toolCallID: "t4", toolName: "bash", state: .outputAvailable(preliminary: false))),
      .tool(.init(toolCallID: "t5", toolName: "generate_image", state: .outputAvailable(preliminary: false))),
      .tool(.init(toolCallID: "t6", toolName: "bash", approval: .init(id: "ap1"), state: .approvalRequested(approvalID: "ap1"))),
    ]

    let grouped = AssistantPartGrouper.group(
      parts,
      grouping: .workLog,
      showsReasoning: true,
      excludedToolNames: ["generate_image"]
    )
    XCTAssertEqual(grouped.count, 5)

    guard case .workGroup(let firstItems) = grouped[0].kind else {
      return XCTFail("Expected first group to be .workGroup")
    }
    XCTAssertEqual(firstItems.count, 3)

    guard case .text(let midText) = grouped[1].kind else {
      return XCTFail("Expected mid-turn text to remain standalone")
    }
    XCTAssertEqual(midText, "Mid-turn explanation stays visible.")

    guard case .workGroup(let secondItems) = grouped[2].kind else {
      return XCTFail("Expected third item to be .workGroup")
    }
    XCTAssertEqual(secondItems.count, 2)

    guard case .tool(let customTool) = grouped[3].kind else {
      return XCTFail("Expected host-rendered tool to stay inline under automatic grouping")
    }
    XCTAssertEqual(customTool.toolCallID, "t5")

    guard case .tool(let approvalTool) = grouped[4].kind else {
      return XCTFail("Expected approval-requested tool to stay uncollapsed")
    }
    XCTAssertEqual(approvalTool.toolCallID, "t6")
  }

  func testExplicitNilGroupingLeavesEveryToolStandalone() {
    let parts: [ChatMessagePart] = [
      .tool(.init(toolCallID: "t1", toolName: "read_file", state: .outputAvailable(preliminary: false))),
      .tool(.init(toolCallID: "t2", toolName: "read_file", state: .outputAvailable(preliminary: false))),
    ]

    let grouped = AssistantPartGrouper.group(parts, grouping: nil, showsReasoning: true)
    XCTAssertEqual(grouped.count, 2)
    if case .tool = grouped[0].kind, case .tool = grouped[1].kind {
      // ok
    } else {
      XCTFail("Expected both tools to render individually when grouping is nil")
    }
  }

  func testFormatDurationAndTurnFoldLabelMatchT3Code() {
    XCTAssertEqual(ToolWorkPresentation.formatDuration(0.42), "420ms")
    XCTAssertEqual(ToolWorkPresentation.formatDuration(3.64), "3.6s")
    XCTAssertEqual(ToolWorkPresentation.formatDuration(4.0), "4s")
    XCTAssertEqual(ToolWorkPresentation.formatDuration(42), "42s")
    XCTAssertEqual(ToolWorkPresentation.formatDuration(75), "1m 15s")
    XCTAssertEqual(ToolWorkPresentation.formatDuration(3665), "1h 1m 5s")
    XCTAssertEqual(ToolWorkPresentation.turnFoldLabel(duration: 75), "Worked for 1m 15s")
    XCTAssertEqual(ToolWorkPresentation.turnFoldLabel(duration: nil), "Worked")
    XCTAssertEqual(
      ToolWorkPresentation.extractWorkDuration(from: .object(["workDuration": .number(75)])),
      75
    )
    XCTAssertEqual(
      ToolWorkPresentation.extractWorkDuration(from: .object(["durationMs": .number(1500)])),
      1.5
    )
  }

  func testTurnFoldCollapsesCompletedWorkAndMidTurnTextLeavingFinalResponse() {
    let parts: [ChatMessagePart] = [
      .reasoning(.init(id: "r1", text: "Checking CacheStore", state: .done)),
      .tool(.init(toolCallID: "t1", toolName: "read_file", state: .outputAvailable(preliminary: false))),
      .tool(.init(toolCallID: "t2", toolName: "grep_search", state: .outputAvailable(preliminary: false))),
      .text(.init(id: "mid", text: "Found the issue, patching now.", state: .done)),
      .tool(.init(toolCallID: "t3", toolName: "edit_file", state: .outputAvailable(preliminary: false))),
      .tool(.init(toolCallID: "t4", toolName: "bash", state: .outputAvailable(preliminary: false))),
      .text(.init(id: "final", text: "## Root Cause\n\nFixed.", state: .done)),
    ]

    let grouped = AssistantPartGrouper.group(parts, grouping: .turnFold, showsReasoning: true)
    XCTAssertEqual(grouped.count, 2)
    guard case .turnFold(let folded) = grouped[0].kind else {
      return XCTFail("Expected leading .turnFold")
    }
    XCTAssertEqual(folded.count, 3)
    if case .workGroup = folded[0].kind,
       case .text("Found the issue, patching now.") = folded[1].kind,
       case .workGroup = folded[2].kind {
      // ok
    } else {
      XCTFail("Expected folded parts to preserve inner work groups and mid-turn commentary")
    }
    guard case .text(let finalText) = grouped[1].kind else {
      return XCTFail("Expected trailing final response text")
    }
    XCTAssertEqual(finalText, "## Root Cause\n\nFixed.")
  }

  func testTurnFoldStaysLiveWhileStreamingOrAwaitingApproval() {
    let streamingParts: [ChatMessagePart] = [
      .reasoning(.init(id: "r1", text: "Inspecting", state: .done)),
      .tool(.init(toolCallID: "t1", toolName: "read_file", state: .inputAvailable)),
    ]
    let liveGrouped = AssistantPartGrouper.group(streamingParts, grouping: .turnFold, showsReasoning: true)
    XCTAssertEqual(liveGrouped.count, 1)
    XCTAssertEqual(liveGrouped[0].id, "tools-0")
    guard case .workGroup(let liveItems) = liveGrouped[0].kind else {
      return XCTFail("Expected active live turn to render in one stable .workGroup")
    }
    XCTAssertEqual(liveItems.count, 2)

    let approvalParts: [ChatMessagePart] = [
      .tool(.init(toolCallID: "t1", toolName: "bash", state: .outputAvailable(preliminary: false))),
      .tool(.init(toolCallID: "t2", toolName: "bash", approval: .init(id: "ap1"), state: .approvalRequested(approvalID: "ap1"))),
      .text(.init(id: "txt", text: "Ready once approved.", state: .done)),
    ]
    let approvalGrouped = AssistantPartGrouper.group(approvalParts, grouping: .turnFold, showsReasoning: true)
    XCTAssertFalse(approvalGrouped.contains { if case .turnFold = $0.kind { return true }; return false })
  }

  func testTurnFoldPreservesMultipleFinalResponseTextPartsAfterLastWorkItem() {
    let parts: [ChatMessagePart] = [
      .tool(.init(toolCallID: "t1", toolName: "read_file", state: .outputAvailable(preliminary: false))),
      .text(.init(id: "mid", text: "Checking one more file.", state: .done)),
      .tool(.init(toolCallID: "t2", toolName: "bash", state: .outputAvailable(preliminary: false))),
      .text(.init(id: "ans-1", text: "First answer paragraph.", state: .done)),
      .text(.init(id: "ans-2", text: "Second answer paragraph.", state: .done)),
    ]

    let grouped = AssistantPartGrouper.group(parts, grouping: .turnFold, showsReasoning: true)
    XCTAssertEqual(grouped.count, 3)
    guard case .turnFold(let folded) = grouped[0].kind else {
      return XCTFail("Expected leading .turnFold")
    }
    XCTAssertEqual(folded.count, 3)
    guard case .text("First answer paragraph.") = grouped[1].kind,
          case .text("Second answer paragraph.") = grouped[2].kind else {
      return XCTFail("Expected every text part after the last work item to remain visible outside the fold")
    }
  }

  // MARK: - Turn fold with always-visible data parts

  private static let steerType = "data-steer"

  private func turnWithSteer(finalState: ChatTextPart.State = .done) -> [ChatMessagePart] {
    [
      .tool(.init(toolCallID: "t1", toolName: "read_file", state: .outputAvailable(preliminary: false))),
      .data(.init(type: Self.steerType, id: "s1", data: .object(["text": .string("Use the second take")]))),
      .reasoning(.init(id: "r1", text: "Switching takes", state: .done)),
      .tool(.init(toolCallID: "t2", toolName: "edit_file", state: .outputAvailable(preliminary: false))),
      .data(.init(type: "data-progress", id: "p1", data: .object(["step": .number(2)]))),
      .data(.init(type: Self.steerType, id: "s2", data: .object(["text": .string("And trim the intro")]))),
      .tool(.init(toolCallID: "t3", toolName: "bash", state: .outputAvailable(preliminary: false))),
      .text(.init(id: "final", text: "Done: second take, intro trimmed.", state: finalState)),
    ]
  }

  func testTurnFoldKeepsAlwaysVisibleDataPartsAboveTheFoldInOrder() {
    let grouping = ToolGrouping.turnFold.keepingVisible(dataTypes: [Self.steerType])
    let grouped = AssistantPartGrouper.group(turnWithSteer(), grouping: grouping, showsReasoning: true)

    XCTAssertEqual(grouped.map(\.id), ["part-1", "part-5", "turn-fold", "part-7"])
    guard case .data(Self.steerType, "s1", _) = grouped[0].kind,
          case .data(Self.steerType, "s2", _) = grouped[1].kind else {
      return XCTFail("Expected both steered messages above the fold, in the order they came")
    }
    guard case .turnFold(let folded) = grouped[2].kind else {
      return XCTFail("Expected the work to fold below the kept parts")
    }
    let foldedDataTypes = folded.compactMap { part -> String? in
      if case .data(let type, _, _) = part.kind { return type }
      return nil
    }
    XCTAssertEqual(foldedDataTypes, ["data-progress"], "Only types not kept visible fold away")
    XCTAssertFalse(folded.contains { if case .data(Self.steerType, _, _) = $0.kind { return true }; return false })
    guard case .text("Done: second take, intro trimmed.") = grouped[3].kind else {
      return XCTFail("Expected the final response after the fold")
    }
  }

  func testTurnFoldFinalResponseKeepsItsLiveIdentity() {
    let grouping = ToolGrouping.turnFold.keepingVisible(dataTypes: [Self.steerType])
    let live = AssistantPartGrouper.group(turnWithSteer(finalState: .streaming), grouping: grouping, showsReasoning: true)
    let done = AssistantPartGrouper.group(turnWithSteer(), grouping: grouping, showsReasoning: true)
    let liveTextID = live.first { if case .text = $0.kind { return true }; return false }?.id
    let doneTextID = done.first { if case .text = $0.kind { return true }; return false }?.id
    XCTAssertEqual(liveTextID, "part-7")
    XCTAssertEqual(doneTextID, liveTextID)
    XCTAssertEqual(Set(done.map(\.id)).count, done.count, "Identities stay unique beside kept parts")
  }

  func testTurnFoldWithoutKeptTypesFoldsEveryDataPart() {
    let grouped = AssistantPartGrouper.group(turnWithSteer(), grouping: .turnFold, showsReasoning: true)
    XCTAssertEqual(grouped.map(\.id), ["turn-fold", "part-7"])
  }

  func testLiveTurnLeavesKeptDataPartsWhereTheyCame() {
    var parts = turnWithSteer()
    parts.removeLast()
    parts.append(.tool(.init(toolCallID: "t4", toolName: "bash", state: .inputAvailable)))
    let grouping = ToolGrouping.turnFold.keepingVisible(dataTypes: [Self.steerType])
    let grouped = AssistantPartGrouper.group(parts, grouping: grouping, showsReasoning: true)
    XCTAssertFalse(grouped.contains { if case .turnFold = $0.kind { return true }; return false })
    let order = grouped.map { part -> String in
      switch part.kind {
      case .data(let type, _, _): return type
      case .workGroup: return "work"
      case .tool: return "tool"
      case .reasoning: return "reasoning"
      default: return "other"
      }
    }
    // As before kept types existed: finished single steps on their own, the live step in a work group.
    XCTAssertEqual(order, ["tool", Self.steerType, "reasoning", "tool", "data-progress", Self.steerType, "work"])
  }

  // MARK: - Turn fold with answer tools

  private func turnWithAnswerTool() -> [ChatMessagePart] {
    [
      .tool(.init(toolCallID: "t1", toolName: "findVideos", state: .outputAvailable(preliminary: false))),
      .text(.init(id: "mid", text: "Three stand out.", state: .done)),
      .tool(.init(toolCallID: "t2", toolName: "showYouTubeVideo", state: .outputAvailable(preliminary: false))),
      .tool(.init(toolCallID: "t3", toolName: "bash", state: .outputAvailable(preliminary: false))),
      .tool(.init(toolCallID: "t4", toolName: "showImages", state: .outputAvailable(preliminary: false))),
      .text(.init(id: "final", text: "These are the ones to beat.", state: .done)),
    ]
  }

  func testTurnFoldKeepsAnswerToolsWithTheFinalResponseInOrder() {
    let grouping = ToolGrouping.turnFold.keepingWithAnswer(toolNames: ["showYouTubeVideo", "showImages"])
    let grouped = AssistantPartGrouper.group(turnWithAnswerTool(), grouping: grouping, showsReasoning: true)

    XCTAssertEqual(grouped.map(\.id), ["turn-fold", "part-2", "part-4", "part-5"])
    guard case .turnFold(let folded) = grouped[0].kind else {
      return XCTFail("Expected the work to fold first")
    }
    let foldedTools = folded.flatMap { part -> [String] in
      switch part.kind {
      case .tool(let tool): return [tool.toolName]
      case .workGroup(let items): return items.compactMap { if case .tool(let tool) = $0 { return tool.toolName }; return nil }
      default: return []
      }
    }
    XCTAssertEqual(Set(foldedTools), ["findVideos", "bash"], "Only work folds; answer tools stay out")
    guard case .tool(let videos) = grouped[1].kind, case .tool(let images) = grouped[2].kind,
          case .text("These are the ones to beat.") = grouped[3].kind else {
      return XCTFail("Expected the answer tools, in order, then the final response")
    }
    XCTAssertEqual(videos.toolName, "showYouTubeVideo")
    XCTAssertEqual(images.toolName, "showImages")
  }

  func testTurnFoldWithoutAnswerToolsFoldsEveryCall() {
    let grouped = AssistantPartGrouper.group(turnWithAnswerTool(), grouping: .turnFold, showsReasoning: true)
    XCTAssertEqual(grouped.map(\.id), ["turn-fold", "part-5"])
  }

  func testKeepingWithAnswerAddsToExistingNames() {
    let grouping = ToolGrouping.turnFold
      .keepingWithAnswer(toolNames: ["a"])
      .keepingWithAnswer(toolNames: ["b"])
    XCTAssertEqual(grouping.answerToolNames, ["a", "b"])
  }

  func testKeepingVisibleAddsToExistingTypes() {
    let grouping = ToolGrouping.turnFold
      .keepingVisible(dataTypes: ["data-a"])
      .keepingVisible(dataTypes: ["data-b"])
    XCTAssertEqual(grouping.alwaysVisibleDataTypes, ["data-a", "data-b"])
    XCTAssertTrue(grouping.foldsCompletedTurn)
  }

  // MARK: Claude Code's tools

  private func claudeTool(
    _ name: String,
    _ input: JSONValue?,
    state: ChatToolPart.State = .outputAvailable(preliminary: false),
    title: String? = nil
  ) -> ChatToolPart {
    ChatToolPart(toolCallID: "cc-\(name)", toolName: name, title: title, input: input, state: state)
  }

  func testSkillCallReadsInWordsLiveAndFinished() {
    let input: JSONValue = .object(["skill": .string("slate")])
    let live = ToolWorkPresentation.summarize(tool: claudeTool("Skill", input, state: .inputAvailable))
    XCTAssertEqual(live.action, "Using the slate skill")
    XCTAssertNil(live.detail)
    let done = ToolWorkPresentation.summarize(tool: claudeTool("Skill", input))
    XCTAssertEqual(done.action, "Used the slate skill")
    let failed = ToolWorkPresentation.summarize(tool: claudeTool("Skill", input, state: .outputError(errorText: "x")))
    XCTAssertEqual(failed.action, "Skill failed")
    XCTAssertEqual(ToolWorkPresentation.summarize(tool: claudeTool("Skill", nil)).action, "Used a skill")
  }

  func testAskUserQuestionShowsTheQuestionAsDetail() {
    let input: JSONValue = .object(["questions": .array([
      .object([
        "question": .string("Which format should the export use?"),
        "header": .string("Format"),
        "options": .array([.object(["label": .string("H.264")])]),
        "multiSelect": .bool(false),
      ]),
    ])])
    let live = ToolWorkPresentation.summarize(tool: claudeTool("AskUserQuestion", input, state: .inputAvailable))
    XCTAssertEqual(live.action, "Asking")
    XCTAssertEqual(live.detail, "Which format should the export use?")
    XCTAssertFalse(live.usesMonospaceDetail)
    XCTAssertEqual(ToolWorkPresentation.summarize(tool: claudeTool("AskUserQuestion", input)).action, "Asked")
  }

  func testOtherClaudeCodeToolsStopShowingRawNames() {
    let todo = claudeTool("TodoWrite", .object(["todos": .array([
      .object(["content": .string("Write tests"), "status": .string("completed")]),
      .object(["content": .string("Run the build"), "activeForm": .string("Running the build"), "status": .string("in_progress")]),
    ])]), state: .inputAvailable)
    let todoSummary = ToolWorkPresentation.summarize(tool: todo)
    XCTAssertEqual(todoSummary.action, "Updating todos")
    XCTAssertEqual(todoSummary.detail, "Running the build")

    let fetch = ToolWorkPresentation.summarize(tool: claudeTool("WebFetch", .object(["url": .string("https://docs.swift.org/swift-book/"), "prompt": .string("x")])))
    XCTAssertEqual(fetch.category, .web)
    XCTAssertEqual(fetch.action, "Fetched")
    XCTAssertEqual(fetch.detail, "docs.swift.org")

    let search = ToolWorkPresentation.summarize(tool: claudeTool("WebSearch", .object(["query": .string("swiftui toolbar")]), state: .inputAvailable))
    XCTAssertEqual(search.category, .search)
    XCTAssertEqual(search.action, "Searching the web")
    XCTAssertEqual(search.detail, "“swiftui toolbar”")

    let task = ToolWorkPresentation.summarize(tool: claudeTool("Task", .object(["description": .string("Find the callers"), "prompt": .string("…"), "subagent_type": .string("Explore")])))
    XCTAssertEqual(task.action, "Delegated")
    XCTAssertEqual(task.detail, "Find the callers")

    let notebook = ToolWorkPresentation.summarize(tool: claudeTool("NotebookEdit", .object(["notebook_path": .string("/repo/analysis/plots.ipynb"), "new_source": .string("x")]), state: .inputAvailable))
    XCTAssertEqual(notebook.action, "Editing")
    XCTAssertEqual(notebook.detail, "analysis/plots.ipynb")

    XCTAssertEqual(ToolWorkPresentation.classify(toolName: "MultiEdit"), .edit)
  }

  func testUnknownToolKeepsItsFallbackWording() {
    let tool = claudeTool("fetch_weather", .object(["city": .string("Lisbon")]), state: .inputAvailable)
    let summary = ToolWorkPresentation.summarize(tool: tool)
    XCTAssertEqual(summary.action, "Fetch weather…")
    XCTAssertEqual(summary.detail, "Lisbon")
  }

  func testApprovalCardNamesTheActionTheRowShows() {
    let command = "cd \"/private/tmp/render\" && swift build"
    let bash = claudeTool(
      "Bash",
      .object(["command": .string(command), "description": .string("Build")]),
      state: .approvalRequested(approvalID: "a1")
    )
    let row = ToolWorkPresentation.summarize(tool: bash)
    XCTAssertEqual(row.action, "Approve")
    XCTAssertEqual(row.detail, command)
    XCTAssertEqual(ToolWorkPresentation.approvalMessage(for: bash), "Approve running “\(command)”?")

    let edit = claudeTool(
      "Edit",
      .object(["file_path": .string("/repo/Sources/App/Timeline.swift"), "old_string": .string("a"), "new_string": .string("b")]),
      state: .approvalRequested(approvalID: "a2")
    )
    XCTAssertEqual(ToolWorkPresentation.summarize(tool: edit).detail, "App/Timeline.swift")
    XCTAssertEqual(ToolWorkPresentation.approvalMessage(for: edit), "Approve editing “App/Timeline.swift”?")

    let skill = claudeTool("Skill", .object(["skill": .string("slate")]), state: .approvalRequested(approvalID: "a3"))
    XCTAssertEqual(ToolWorkPresentation.summarize(tool: skill).action, "Approve using the slate skill")
    XCTAssertEqual(ToolWorkPresentation.approvalMessage(for: skill), "Approve using the slate skill?")

    let question = claudeTool(
      "AskUserQuestion",
      .object(["questions": .array([.object(["question": .string("Ship it?")])])]),
      state: .approvalRequested(approvalID: "a4")
    )
    XCTAssertEqual(ToolWorkPresentation.approvalMessage(for: question), "Approve asking “Ship it?”?")

    let search = claudeTool("Grep", .object(["pattern": .string("TODO")]), state: .approvalRequested(approvalID: "a5"))
    XCTAssertEqual(ToolWorkPresentation.approvalMessage(for: search), "Approve searching “TODO”?")
  }

  func testApprovalCardIgnoresTitleWhenTheInputSaysWhatWillRun() {
    let bash = claudeTool(
      "Bash",
      .object(["command": .string("git push origin main")]),
      state: .approvalRequested(approvalID: "a1"),
      title: "Bash"
    )
    XCTAssertEqual(ToolWorkPresentation.approvalMessage(for: bash), "Approve running “git push origin main”?")
  }

  func testApprovalCardForAnUnknownToolKeepsTitleThenName() {
    let titled = claudeTool("mystery_tool", nil, state: .approvalRequested(approvalID: "a1"), title: "Mystery step")
    XCTAssertEqual(ToolWorkPresentation.approvalMessage(for: titled), "Approve running “Mystery step”?")
    let bare = claudeTool("mystery_tool", .object(["x": .number(1)]), state: .approvalRequested(approvalID: "a2"))
    XCTAssertEqual(ToolWorkPresentation.approvalMessage(for: bare), "Approve running “mystery_tool”?")
    let noInput = claudeTool("Bash", nil, state: .approvalRequested(approvalID: "a3"))
    XCTAssertEqual(ToolWorkPresentation.approvalMessage(for: noInput), "Approve running “Bash”?")
  }

  func testHostSummaryOrStatusStringsKeepTheCardOnTheToolName() {
    let bash = claudeTool("Bash", .object(["command": .string("ls")]), state: .approvalRequested(approvalID: "a1"))
    let custom = ToolStatusStrings(loading: "Working…", success: "Done", error: "Failed")
    XCTAssertEqual(ToolWorkPresentation.approvalMessage(for: bash, statusStrings: custom), "Approve running “Bash”?")
    XCTAssertEqual(
      ToolWorkPresentation.approvalMessage(for: bash, provider: { _, _ in ToolWorkSummary(action: "Hosted") }),
      "Approve running “Bash”?"
    )
  }

  func testApprovalCardKeepsTheLineBreaksOfAMultilineCommand() {
    let command = "echo first # note\necho second"
    let bash = claudeTool("Bash", .object(["command": .string(command)]), state: .approvalRequested(approvalID: "a1"))
    XCTAssertEqual(ToolWorkPresentation.summarize(tool: bash).detail, "echo first # note echo second")
    XCTAssertEqual(ToolWorkPresentation.approvalMessage(for: bash), "Approve running “\(command)”?")
  }
}
