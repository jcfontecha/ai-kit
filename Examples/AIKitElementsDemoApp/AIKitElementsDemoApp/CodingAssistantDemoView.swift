import SwiftUI
import AIKit
import AIKitApple
import AIKitElements

struct CodingAssistantDemoView: View {
  @State private var messages: [ChatMessage] = CodingAssistantDemoFixture.initialMessages()
  @State private var status: ChatStatus = .ready
  @State private var composerText: String = ""
  @State private var preferDarkMode: Bool = false
  @State private var simulationTask: Task<Void, Never>?
  @State private var questionRequest: AskUserQuestionRequest?
  @State private var subagents: [DemoSubagent] = []
  @State private var todos: [DemoTodo] = []
  @State private var subagentTask: Task<Void, Never>?

  var body: some View {
    Conversation(messages: messages, status: status)
      .chatTheme(.codingAssistant)
      .conversationAnchorsNewUserMessagesToTop(true)
      .assistantMessageOnToolApprovalResponse { approvalID, approved, reason in
        handleApproval(approvalID: approvalID, approved: approved, reason: reason)
      }
      .chatComposer(
        text: $composerText,
        status: status,
        showsScrollToLatestButton: true,
        onSend: { prompt in
          startSimulatedCodingTurn(prompt: prompt)
        },
        onStop: {
          simulationTask?.cancel()
          status = .ready
        }
      )
      .promptInputDictation(apple.transcription())
      .promptInputQuestion(
        questionRequest,
        onSubmit: { answers in answerQuestion(answers) },
        onDismiss: { answerQuestion(nil) }
      )
      .promptInputAccessory(isPresented: todos.isEmpty == false) {
        DemoTodosPill(todos: todos)
      } content: {
        DemoTodosList(todos: todos)
      }
      .promptInputAccessory(isPresented: subagents.isEmpty == false) {
        DemoSubagentsPill(subagents: subagents)
      } content: {
        DemoSubagentsList(subagents: subagents)
      }
      .toolbar {
        ToolbarItemGroup(placement: .automatic) {
          Button {
            askQuestion()
          } label: {
            Label("Ask Question", systemImage: "questionmark.bubble")
          }
          .disabled(status != .ready || questionRequest != nil)

          Button {
            runSubagents()
          } label: {
            Label("Run Subagents", systemImage: "person.2")
          }

          Button {
            startSimulatedCodingTurn(prompt: "Run the test suite and fix any actor isolation warnings in SessionStore.swift")
          } label: {
            Label("Simulate Turn", systemImage: "play.fill")
          }
          .disabled(status != .ready)

          Button {
            preferDarkMode.toggle()
          } label: {
            Label(preferDarkMode ? "Light Mode" : "Dark Mode", systemImage: preferDarkMode ? "sun.max" : "moon")
          }
        }
      }
      .preferredColorScheme(preferDarkMode ? .dark : .light)
      .onDisappear {
        simulationTask?.cancel()
        subagentTask?.cancel()
      }
  }

  /// A todo list worked top to bottom, and four subagents that finish one by one; one stops to
  /// ask for input on the way.
  private func runSubagents() {
    subagentTask?.cancel()
    todos = [
      .init(id: "read", title: "Read SessionStore.swift", status: .inProgress),
      .init(id: "actor", title: "Move the cache into an actor", status: .pending),
      .init(id: "callers", title: "Update call sites", status: .pending),
      .init(id: "tests", title: "Run the test suite", status: .pending),
      .init(id: "rebase", title: "Rebase onto main", status: .pending),
    ]
    subagents = [
      .init(id: "auth", title: "Audit auth flow", status: .working),
      .init(id: "schema", title: "Migrate schema", status: .working),
      .init(id: "tests", title: "Write SessionStore tests", status: .working),
      .init(id: "callers", title: "Find callers of observe()", status: .working),
    ]
    subagentTask = Task { @MainActor in
      let steps: [(String, DemoSubagent.Status)] = [
        ("callers", .done), ("schema", .needsInput), ("auth", .done),
        ("schema", .working), ("tests", .done), ("schema", .done),
      ]
      for (id, status) in steps {
        try? await Task.sleep(for: .seconds(4))
        guard Task.isCancelled == false else { return }
        withAnimation {
          if let index = subagents.firstIndex(where: { $0.id == id }) {
            subagents[index].status = status
          }
          // Each step also finishes the current todo and starts the next.
          if let current = todos.firstIndex(where: { $0.status == .inProgress }) {
            todos[current].status = .done
            if current + 1 < todos.count { todos[current + 1].status = .inProgress }
          }
        }
      }
      try? await Task.sleep(for: .seconds(4))
      guard Task.isCancelled == false else { return }
      withAnimation {
        subagents = []
        todos = []
      }
    }
  }

  /// The assistant calls a client-side `ask_user_question` tool and waits for its output.
  private func askQuestion() {
    let request = CodingAssistantDemoFixture.cacheQuestions()
    let turnID = UUID().uuidString
    messages.append(ChatMessage(
      id: "assistant-\(turnID)",
      role: .assistant,
      parts: [
        .text(.init(id: "at-\(turnID)", text: "Before I wire the cache in, a few choices only you can make.", state: .done)),
        .tool(.init(
          toolCallID: request.id,
          toolName: "ask_user_question",
          input: .object(["questions": .array(request.questions.map { .string($0.question) })]),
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
    for msgIndex in messages.indices {
      for partIndex in messages[msgIndex].parts.indices {
        guard case .tool(var tool) = messages[msgIndex].parts[partIndex], tool.toolCallID == request.id else { continue }
        tool.output = answers == nil ? .string("Dismissed without an answer") : .array(summary.map { .string($0) })
        tool.state = .outputAvailable(preliminary: false)
        messages[msgIndex].parts[partIndex] = .tool(tool)
      }
    }
    let reply = answers == nil
      ? "No problem — I'll go with the defaults."
      : "Got it. \(summary.joined(separator: " · "))."
    messages.append(ChatMessage(
      id: "assistant-reply-\(request.id)",
      role: .assistant,
      parts: [.text(.init(id: "art-\(request.id)", text: reply, state: .done))]
    ))
  }

  private func handleApproval(approvalID: String, approved: Bool, reason: String?) {
    for msgIndex in messages.indices {
      for partIndex in messages[msgIndex].parts.indices {
        guard case .tool(var tool) = messages[msgIndex].parts[partIndex] else { continue }
        let matchesID = tool.approval?.id == approvalID || {
          if case .approvalRequested(let id) = tool.state { return id == approvalID }
          return false
        }()
        guard matchesID else { continue }

        tool.approval = .init(id: approvalID, approved: approved, reason: reason)
        if approved {
          tool.output = .object([
            "stdout": .string("Rebased 2 commits onto origin/main.\nAll 42 tests passed in 1.18s."),
          ])
          tool.state = .outputAvailable(preliminary: false)
        } else {
          tool.state = .outputDenied(approvalID: approvalID, reason: reason ?? "Skipped by user")
        }
        messages[msgIndex].parts[partIndex] = .tool(tool)
      }
    }
  }

  private func startSimulatedCodingTurn(prompt: String) {
    simulationTask?.cancel()
    let turnID = UUID().uuidString
    let userMsg = ChatMessage(
      id: "user-\(turnID)",
      role: .user,
      parts: [.text(.init(id: "ut-\(turnID)", text: prompt, state: .done))]
    )
    let assistantID = "assistant-\(turnID)"
    let assistantMsg = ChatMessage(id: assistantID, role: .assistant, parts: [])

    messages.append(userMsg)
    messages.append(assistantMsg)
    status = .streaming

    simulationTask = Task { @MainActor in
      func updateParts(_ mutate: (inout [ChatMessagePart]) -> Void) {
        guard let idx = messages.firstIndex(where: { $0.id == assistantID }) else { return }
        mutate(&messages[idx].parts)
      }

      // Step 1: Streaming reasoning
      updateParts { parts in
        parts.append(.reasoning(.init(
          id: "r-\(turnID)-1",
          text: "Inspecting SessionStore.swift and checking Swift 6.2 strict concurrency diagnostics.",
          state: .streaming
        )))
      }
      try? await Task.sleep(for: .milliseconds(650))
      guard Task.isCancelled == false else { return }

      // Step 2: Finish reasoning + read file
      let readToolID = "t-\(turnID)-1"
      updateParts { parts in
        parts[0] = .reasoning(.init(
          id: "r-\(turnID)-1",
          text: "Inspecting SessionStore.swift and checking Swift 6.2 strict concurrency diagnostics.",
          state: .done
        ))
        parts.append(.tool(.init(
          toolCallID: readToolID,
          toolName: "read_file",
          input: .object(["file_path": .string("Sources/AIKit/ChatSession/SessionStore.swift")]),
          state: .inputAvailable
        )))
      }
      try? await Task.sleep(for: .milliseconds(700))
      guard Task.isCancelled == false else { return }

      // Step 3: Finish read + grep search
      let grepToolID = "t-\(turnID)-2"
      updateParts { parts in
        parts[1] = .tool(.init(
          toolCallID: readToolID,
          toolName: "read_file",
          input: .object(["file_path": .string("Sources/AIKit/ChatSession/SessionStore.swift")]),
          output: .string("actor SessionStore {\n  nonisolated let id: String\n  private var tasks: [String: Task<Void, Never>] = [:]\n}"),
          state: .outputAvailable(preliminary: false)
        ))
        parts.append(.stepStart)
        parts.append(.tool(.init(
          toolCallID: grepToolID,
          toolName: "grep_search",
          input: .object(["pattern": .string("nonisolated(unsafe)"), "path": .string("Sources/AIKit")]),
          state: .inputAvailable
        )))
      }
      try? await Task.sleep(for: .milliseconds(650))
      guard Task.isCancelled == false else { return }

      // Step 4: Finish grep + edit file
      let editToolID = "t-\(turnID)-3"
      updateParts { parts in
        if let i = parts.firstIndex(where: { if case .tool(let t) = $0 { return t.toolCallID == grepToolID }; return false }) {
          parts[i] = .tool(.init(
            toolCallID: grepToolID,
            toolName: "grep_search",
            input: .object(["pattern": .string("nonisolated(unsafe)"), "path": .string("Sources/AIKit")]),
            output: .string("Sources/AIKit/ChatSession/SessionStore.swift:42: nonisolated(unsafe) var observer"),
            state: .outputAvailable(preliminary: false)
          ))
        }
        parts.append(.stepStart)
        parts.append(.tool(.init(
          toolCallID: editToolID,
          toolName: "edit_file",
          input: .object([
            "file_path": .string("Sources/AIKit/ChatSession/SessionStore.swift"),
            "patch": .string("@@ -40,4 +40,4 @@\n-  nonisolated(unsafe) var observer: (@Sendable () -> Void)?\n+  private let observer = OSAllocatedUnfairLock<(@Sendable () -> Void)?>(initialState: nil)"),
          ]),
          state: .inputAvailable
        )))
      }
      try? await Task.sleep(for: .milliseconds(700))
      guard Task.isCancelled == false else { return }

      // Step 5: Finish edit + run swift test
      let testToolID = "t-\(turnID)-4"
      updateParts { parts in
        if let i = parts.firstIndex(where: { if case .tool(let t) = $0 { return t.toolCallID == editToolID }; return false }) {
          parts[i] = .tool(.init(
            toolCallID: editToolID,
            toolName: "edit_file",
            input: .object([
              "file_path": .string("Sources/AIKit/ChatSession/SessionStore.swift"),
              "patch": .string("@@ -40,4 +40,4 @@\n-  nonisolated(unsafe) var observer: (@Sendable () -> Void)?\n+  private let observer = OSAllocatedUnfairLock<(@Sendable () -> Void)?>(initialState: nil)"),
            ]),
            output: .string("Updated Sources/AIKit/ChatSession/SessionStore.swift"),
            state: .outputAvailable(preliminary: false)
          ))
        }
        parts.append(.stepStart)
        parts.append(.tool(.init(
          toolCallID: testToolID,
          toolName: "bash",
          input: .object(["command": .string("swift test --filter SessionStoreTests")]),
          state: .inputAvailable
        )))
      }
      try? await Task.sleep(for: .milliseconds(800))
      guard Task.isCancelled == false else { return }

      // Step 6: Finish test + append concise markdown response
      updateParts { parts in
        if let i = parts.firstIndex(where: { if case .tool(let t) = $0 { return t.toolCallID == testToolID }; return false }) {
          parts[i] = .tool(.init(
            toolCallID: testToolID,
            toolName: "bash",
            input: .object(["command": .string("swift test --filter SessionStoreTests")]),
            output: .object(["stdout": .string("Test Suite 'SessionStoreTests' passed (14 tests in 0.42s).")]),
            state: .outputAvailable(preliminary: false)
          ))
        }
        parts.append(.text(.init(
          id: "at-\(turnID)",
          text: """
          ## Concurrency Fix Summary

          Replaced `nonisolated(unsafe)` in `SessionStore.swift` with `OSAllocatedUnfairLock` so the observer callback is safely synchronized across actors.

          ```diff title=SessionStore.swift
          @@ -40,4 +40,4 @@
          -  nonisolated(unsafe) var observer: (@Sendable () -> Void)?
          +  private let observer = OSAllocatedUnfairLock<(@Sendable () -> Void)?>(initialState: nil)
          ```

          - [x] Eliminated all Swift 6.2 strict concurrency warnings
          - [x] Verified `SessionStoreTests` (14/14 passing)
          """,
          state: .done
        )))
      }
      status = .ready
    }
  }
}

private enum CodingAssistantDemoFixture {
  static func cacheQuestions() -> AskUserQuestionRequest {
    AskUserQuestionRequest(
      id: "ask-\(UUID().uuidString)",
      questions: [
        AskUserQuestion(
          id: "store",
          header: "Storage",
          question: "Where should `CacheStore` keep entries?",
          options: [
            .init("In memory", description: "Fastest. Cleared when the app quits."),
            .init("SQLite", description: "Survives relaunch. Adds a migration."),
            .init("File per key", description: "Simple, but slow past a few thousand entries."),
          ]
        ),
        AskUserQuestion(
          id: "platforms",
          header: "Platforms",
          question: "Which targets need the new cache?",
          options: [
            .init("iOS"),
            .init("macOS"),
            .init("visionOS", description: "Needs the shared app group."),
          ],
          multiSelect: true
        ),
        AskUserQuestion(
          id: "eviction",
          header: "Eviction",
          question: "How should old entries be evicted?",
          options: [
            .init("LRU", description: "Keep the 500 most recent.", preview: "case lru(500)"),
            .init("TTL", description: "Drop entries after 10 minutes.", preview: "case ttl(.seconds(600))"),
          ]
        ),
      ]
    )
  }

  static func initialMessages() -> [ChatMessage] {
    [
      ChatMessage(
        id: "code-u-1",
        role: .user,
        parts: [
          .text(.init(
            id: "code-ut-1",
            text: "Audit CacheStore.swift for actor reentrancy bugs, compare eviction options in a table, and apply the cleanest fix.",
            state: .done
          )),
        ]
      ),
      ChatMessage(
        id: "code-a-1",
        role: .assistant,
        parts: [
          .reasoning(.init(
            id: "code-r-1",
            text: "Let me locate `CacheStore.swift`, check all call sites across `AIKit`, and inspect the existing eviction tests before proposing a fix.",
            state: .done
          )),
          .tool(.init(
            toolCallID: "c-1",
            toolName: "grep_search",
            input: .object(["pattern": .string("actor CacheStore"), "path": .string("Sources/AIKit")]),
            output: .string("Sources/AIKit/Storage/CacheStore.swift:12: public actor CacheStore<Key: Hashable, Value>"),
            state: .outputAvailable(preliminary: false)
          )),
          .stepStart,
          .tool(.init(
            toolCallID: "c-2",
            toolName: "read_file",
            input: .object(["file_path": .string("Sources/AIKit/Storage/CacheStore.swift")]),
            output: .string("public actor CacheStore<Key: Hashable & Sendable, Value: Sendable> {\n  private var storage: [Key: Entry] = [:]\n  public func value(for key: Key, loader: @Sendable () async throws -> Value) async throws -> Value { ... }\n}"),
            state: .outputAvailable(preliminary: false)
          )),
          .stepStart,
          .tool(.init(
            toolCallID: "c-3",
            toolName: "read_file",
            input: .object(["file_path": .string("Tests/AIKitTests/CacheStoreTests.swift")]),
            output: .string("final class CacheStoreTests: XCTestCase { /* 12 tests */ }"),
            state: .outputAvailable(preliminary: false)
          )),
          .stepStart,
          .tool(.init(
            toolCallID: "c-4",
            toolName: "read_file",
            input: .object(["file_path": .string("Sources/AIKit/Storage/EvictionPolicy.swift")]),
            output: .string("public enum EvictionPolicy: Sendable { case lru(Int), ttl(Duration) }"),
            state: .outputAvailable(preliminary: false)
          )),
          .reasoning(.init(
            id: "code-r-2",
            text: "Found the issue: `value(for:loader:)` awaits `loader()` without coalescing in-flight tasks, allowing duplicate fetches for the same key.",
            state: .done
          )),
          .text(.init(
            id: "code-mid-1",
            text: "I found the actor reentrancy bug in `CacheStore.value(for:loader:)` — applying in-flight task coalescing and running the test suite.",
            state: .done
          )),
          .stepStart,
          .tool(.init(
            toolCallID: "c-5",
            toolName: "edit_file",
            input: .object([
              "file_path": .string("Sources/AIKit/Storage/CacheStore.swift"),
              "patch": .string("@@ -18,9 +18,16 @@\n   private var storage: [Key: Entry] = [:]\n+  private var inFlight: [Key: Task<Value, Error>] = [:]\n\n   public func value(for key: Key, loader: @Sendable @escaping () async throws -> Value) async throws -> Value {\n     if let cached = storage[key] { return cached.value }\n-    let loaded = try await loader()\n-    storage[key] = Entry(value: loaded)\n-    return loaded\n+    if let existing = inFlight[key] {\n+      return try await existing.value\n+    }\n+    let task = Task { try await loader() }\n+    inFlight[key] = task\n+    defer { inFlight[key] = nil }\n+    let loaded = try await task.value\n+    storage[key] = Entry(value: loaded)\n+    return loaded\n   }"),
            ]),
            output: .string("Applied patch to Sources/AIKit/Storage/CacheStore.swift (+10 / -3)"),
            state: .outputAvailable(preliminary: false)
          )),
          .stepStart,
          .tool(.init(
            toolCallID: "c-6",
            toolName: "bash",
            input: .object(["command": .string("swift test --filter CacheStoreTests")]),
            output: .object(["stdout": .string("Test Suite 'CacheStoreTests' passed at 14:22:08.\nExecuted 16 tests, with 0 failures in 0.31 seconds.")]),
            state: .outputAvailable(preliminary: false)
          )),
          .text(.init(
            id: "code-at-1",
            text: """
            ## Root Cause

            `CacheStore.value(for:loader:)` suspended across `try await loader()` before recording the key. Concurrent callers for the same `Key` bypassed the cache and triggered duplicate network requests.

            ### Eviction Strategy Comparison

            | Strategy | Lookup Cost | Memory Bound | Best Fit for Coding Agents | Tradeoff |
            | --- | --- | --- | --- | --- |
            | **In-flight + LRU** | `O(1)` amortized | Strict entry cap | Highlighting & file reads | Needs doubly-linked list or ring index |
            | **TTL-only** | `O(1)` | Unbounded under bursts | Ephemeral API tokens | Can spike RAM during tool storms |
            | **FIFO Ring** | `O(1)` | Strict entry cap | Streaming telemetry | Evicts hot files prematurely |

            ### Applied Fix

            Coalesced concurrent lookups in `inFlight: [Key: Task<Value, Error>]` so duplicate callers await the same task:

            ```swift title=CacheStore.swift
            public actor CacheStore<Key: Hashable & Sendable, Value: Sendable> {
              private var storage: [Key: Value] = [:]
              private var inFlight: [Key: Task<Value, Error>] = [:]

              public func value(
                for key: Key,
                loader: @Sendable @escaping () async throws -> Value
              ) async throws -> Value {
                if let cached = storage[key] { return cached }
                if let task = inFlight[key] { return try await task.value }

                let task = Task { try await loader() }
                inFlight[key] = task
                defer { inFlight[key] = nil }

                let value = try await task.value
                storage[key] = value
                return value
              }
            }
            ```

            ```diff title=CacheStore.swift
            @@ -18,6 +18,12 @@
            -  let loaded = try await loader()
            -  storage[key] = Entry(value: loaded)
            +  if let existing = inFlight[key] {
            +    return try await existing.value
            +  }
            +  let task = Task { try await loader() }
            +  inFlight[key] = task
            +  defer { inFlight[key] = nil }
            +  let loaded = try await task.value
            +  storage[key] = Entry(value: loaded)
            ```

            > Note: `defer { inFlight[key] = nil }` guarantees failed or cancelled tasks never poison future lookups.
            """,
            state: .done
          )),
        ],
        metadata: .object(["workDuration": .number(75)])
      ),
      ChatMessage(
        id: "code-u-2",
        role: .user,
        parts: [
          .text(.init(
            id: "code-ut-2",
            text: "Looks great — run the full build check and rebase onto origin/main.",
            state: .done
          )),
        ]
      ),
      ChatMessage(
        id: "code-a-2",
        role: .assistant,
        parts: [
          .tool(.init(
            toolCallID: "c-7",
            toolName: "bash",
            input: .object(["command": .string("swift build --build-tests")]),
            output: .object(["stdout": .string("Build complete! (2.14s)")]),
            state: .outputAvailable(preliminary: false)
          )),
          .stepStart,
          .tool(.init(
            toolCallID: "c-8",
            toolName: "bash",
            input: .object(["command": .string("git status --short")]),
            output: .object(["stdout": .string(" M Sources/AIKit/Storage/CacheStore.swift\n M Tests/AIKitTests/CacheStoreTests.swift")]),
            state: .outputAvailable(preliminary: false)
          )),
          .stepStart,
          .tool(.init(
            toolCallID: "c-9",
            toolName: "bash",
            title: "git rebase origin/main",
            input: .object(["command": .string("git rebase origin/main")]),
            approval: .init(id: "rebase-approval-1"),
            state: .approvalRequested(approvalID: "rebase-approval-1")
          )),
          .text(.init(
            id: "code-at-2",
            text: "Build passed with zero warnings. Ready to rebase onto `origin/main` once you approve above.",
            state: .done
          )),
        ]
      ),
    ]
  }
}

#Preview {
  NavigationStack {
    CodingAssistantDemoView()
      .navigationTitle("Coding Assistant")
  }
}

struct DemoSubagent: Identifiable {
  enum Status { case working, needsInput, done }

  let id: String
  let title: String
  var status: Status
}

/// The accessory's pill: how many of the turn's subagents are still at work.
private struct DemoSubagentsPill: View {
  let subagents: [DemoSubagent]

  private var working: Int { subagents.count { $0.status != .done } }

  var body: some View {
    HStack(spacing: 6) {
      Image(systemName: "person.2.fill")
        .font(.footnote)
        .foregroundStyle(.secondary)
      if working == 0 {
        Text("\(subagents.count) done")
      } else {
        Text("\(working) of \(subagents.count)")
          .contentTransition(.numericText())
        Text("working")
          .foregroundStyle(.secondary)
          .workingShimmer()
      }
    }
  }
}

/// The unfolded panel: one row per subagent.
private struct DemoSubagentsList: View {
  let subagents: [DemoSubagent]

  var body: some View {
    VStack(spacing: 0) {
      ForEach(subagents) { subagent in
        if subagent.id != subagents.first?.id {
          Divider().padding(.leading, 34)
        }
        HStack(spacing: 10) {
          statusGlyph(subagent.status)
            .frame(width: 14)
          Text(subagent.title)
            .foregroundStyle(subagent.status == .done ? .secondary : .primary)
            .lineLimit(1)
          Spacer(minLength: 8)
          Text(detail(subagent.status))
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
        .font(.subheadline)
        .padding(.horizontal, 10)
        .frame(height: 44)
      }
    }
  }

  @ViewBuilder
  private func statusGlyph(_ status: DemoSubagent.Status) -> some View {
    switch status {
    case .working:
      ProgressView().controlSize(.mini)
    case .needsInput:
      Circle().fill(.orange).frame(width: 7, height: 7)
    case .done:
      Image(systemName: "checkmark")
        .font(.caption.weight(.semibold))
        .foregroundStyle(.secondary)
    }
  }

  private func detail(_ status: DemoSubagent.Status) -> String {
    switch status {
    case .working: "Working"
    case .needsInput: "Needs you"
    case .done: "Done"
    }
  }
}

struct DemoTodo: Identifiable {
  enum Status { case pending, inProgress, done }

  let id: String
  let title: String
  var status: Status
}

/// The todos' pill: how far through the list the agent is.
private struct DemoTodosPill: View {
  let todos: [DemoTodo]

  var body: some View {
    HStack(spacing: 6) {
      Image(systemName: "list.bullet.clipboard.fill")
        .font(.footnote)
        .foregroundStyle(.secondary)
      Text("\(todos.count { $0.status == .done }) of \(todos.count)")
        .contentTransition(.numericText())
      Text("done")
        .foregroundStyle(.secondary)
    }
  }
}

/// The unfolded todo list.
private struct DemoTodosList: View {
  let todos: [DemoTodo]

  var body: some View {
    VStack(spacing: 0) {
      ForEach(todos) { todo in
        if todo.id != todos.first?.id {
          Divider().padding(.leading, 34)
        }
        HStack(spacing: 10) {
          statusGlyph(todo.status)
            .frame(width: 14)
          Text(todo.title)
            .strikethrough(todo.status == .done)
            .foregroundStyle(todo.status == .done ? .secondary : .primary)
            .lineLimit(1)
          Spacer(minLength: 0)
        }
        .font(.subheadline)
        .padding(.horizontal, 10)
        .frame(height: 44)
      }
    }
  }

  @ViewBuilder
  private func statusGlyph(_ status: DemoTodo.Status) -> some View {
    switch status {
    case .pending:
      Circle()
        .strokeBorder(.tertiary, lineWidth: 1.2)
        .frame(width: 12, height: 12)
    case .inProgress:
      ProgressView().controlSize(.mini)
    case .done:
      Image(systemName: "checkmark")
        .font(.caption.weight(.semibold))
        .foregroundStyle(.secondary)
    }
  }
}
