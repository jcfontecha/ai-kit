import Foundation
import AIKit
import AIKitProviders

/// Semantic category used for compact tool icons and T3 Code–style group summaries.
public enum ToolWorkCategory: String, Hashable, Sendable {
  case read
  case search
  case edit
  case command
  case web
  case generic

  var summaryPriority: Int {
    switch self {
    case .edit: 0
    case .command: 1
    case .read: 2
    case .search: 3
    case .web: 4
    case .generic: 5
    }
  }

  public var defaultIconName: String {
    switch self {
    case .read: "doc.text"
    case .search: "magnifyingglass"
    case .edit: "pencil.line"
    case .command: "terminal"
    case .web: "globe"
    case .generic: "wrench.and.screwdriver"
    }
  }
}

/// Concise single-line presentation for a tool call inside a compact work-log row.
public struct ToolWorkSummary: Hashable, Sendable {
  public var category: ToolWorkCategory
  public var iconName: String
  public var action: String
  public var detail: String?
  public var usesMonospaceDetail: Bool
  public var prefersMiddleTruncation: Bool

  public init(
    category: ToolWorkCategory = .generic,
    iconName: String? = nil,
    action: String,
    detail: String? = nil,
    usesMonospaceDetail: Bool = false,
    prefersMiddleTruncation: Bool = false
  ) {
    self.category = category
    self.iconName = iconName ?? category.defaultIconName
    self.action = action
    self.detail = detail
    self.usesMonospaceDetail = usesMonospaceDetail
    self.prefersMiddleTruncation = prefersMiddleTruncation
  }
}

/// Optional host hook to customize how a tool call is summarized in compact rows and work groups.
/// Returning `nil` falls back to the built-in heuristic presentation.
public typealias ToolSummaryProvider = @Sendable (_ tool: ChatToolPart, _ statusStrings: ToolStatusStrings?) -> ToolWorkSummary?

/// Optional host hook to customize how a collapsed work-log group is summarized (label and icon)
/// for non-coding domains. Returning `nil` falls back to ``ToolWorkPresentation/summarizeGroup``.
public typealias WorkGroupSummaryProvider = @Sendable (_ items: [WorkLogItem]) -> WorkGroupSummary?

/// Single item inside a collapsible work-log group (either a tool call or a folded reasoning trace).
public enum WorkLogItem: Identifiable, Sendable, Equatable {
  case tool(ChatToolPart)
  case reasoning(id: String, text: String, isStreaming: Bool)

  public var id: String {
    switch self {
    case .tool(let tool):
      return "tool-\(tool.toolCallID)"
    case .reasoning(let id, _, _):
      return "reasoning-\(id)"
    }
  }

  public var isLoading: Bool {
    switch self {
    case .tool(let tool):
      return ToolWorkPresentation.isLoading(tool.state)
    case .reasoning(_, _, let isStreaming):
      return isStreaming
    }
  }

  public var isError: Bool {
    switch self {
    case .tool(let tool):
      return ToolWorkPresentation.isError(tool.state)
    case .reasoning:
      return false
    }
  }
}

/// Collapsed summary metadata for a heterogeneous or homogeneous work-log group.
public struct WorkGroupSummary: Hashable, Sendable {
  public var label: String
  public var iconName: String
  public var isLoading: Bool
  public var hasFailure: Bool
  public var toolCount: Int
  public var reasoningCount: Int

  public init(
    label: String,
    iconName: String,
    isLoading: Bool,
    hasFailure: Bool,
    toolCount: Int,
    reasoningCount: Int
  ) {
    self.label = label
    self.iconName = iconName
    self.isLoading = isLoading
    self.hasFailure = hasFailure
    self.toolCount = toolCount
    self.reasoningCount = reasoningCount
  }
}

/// Infers human-readable, T3 Code–style labels, icons, and group summaries for coding-assistant tools.
public enum ToolWorkPresentation {
  public static func isLoading(_ state: ChatToolPart.State) -> Bool {
    switch state {
    case .inputStreaming, .inputAvailable:
      return true
    default:
      return false
    }
  }

  public static func isError(_ state: ChatToolPart.State) -> Bool {
    switch state {
    case .outputError, .outputDenied:
      return true
    case .approvalResponded(_, let approved, _):
      return approved == false
    default:
      return false
    }
  }

  public static func isAwaitingApproval(_ state: ChatToolPart.State) -> Bool {
    if case .approvalRequested = state { return true }
    return false
  }

  public static func approvalResponseLabel(_ state: ChatToolPart.State) -> String? {
    guard case .approvalResponded(_, let approved, _) = state else { return nil }
    return approved ? "Approved" : "Rejected"
  }

  /// Classifies a tool name into a semantic coding-assistant category.
  public static func classify(toolName: String) -> ToolWorkCategory {
    let lower = toolName.lowercased()
    let tokens = lower.split { $0 == "_" || $0 == "-" || $0 == "." || $0 == ":" || $0 == "/" }
    let tokenSet = Set(tokens.map(String.init))

    if tokenSet.contains("edit")
      || tokenSet.contains("write")
      || tokenSet.contains("patch")
      || tokenSet.contains("replace")
      || tokenSet.contains("modify")
      || tokenSet.contains("create") && (tokenSet.contains("file") || tokenSet.contains("dir"))
      || tokenSet.contains("delete") && tokenSet.contains("file")
      || lower.contains("apply_patch")
      || lower.contains("str_replace")
      || lower.contains("notebookedit")
      || lower == "multiedit" {
      return .edit
    }

    if tokenSet.contains("bash")
      || tokenSet.contains("shell")
      || tokenSet.contains("exec")
      || tokenSet.contains("command")
      || tokenSet.contains("terminal")
      || tokenSet.contains("run") && (tokenSet.contains("cmd") || tokenSet.contains("command") || tokenSet.contains("script") || tokenSet.contains("test") || tokenSet.contains("tests")) {
      return .command
    }

    if tokenSet.contains("grep")
      || tokenSet.contains("ripgrep")
      || tokenSet.contains("rg")
      || tokenSet.contains("glob")
      || tokenSet.contains("find")
      || lower == "websearch"
      || (tokenSet.contains("search") && tokenSet.contains("web") == false) {
      return .search
    }

    if tokenSet.contains("web")
      || lower == "webfetch"
      || tokenSet.contains("browser")
      || tokenSet.contains("http")
      || (tokenSet.contains("fetch") && (tokenSet.contains("url") || tokenSet.contains("web") || tokenSet.contains("page"))) {
      return .web
    }

    if tokenSet.contains("read")
      || tokenSet.contains("view")
      || tokenSet.contains("open")
      || tokenSet.contains("cat")
      || tokenSet.contains("ls")
      || tokenSet.contains("list") && (tokenSet.contains("dir") || tokenSet.contains("files") || tokenSet.contains("directory")) {
      return .read
    }

    return .generic
  }

  /// Resolves a single-line summary for a tool call, honoring host overrides and custom status strings.
  public static func summarize(
    tool: ChatToolPart,
    statusStrings: ToolStatusStrings? = nil,
    provider: ToolSummaryProvider? = nil
  ) -> ToolWorkSummary {
    if let custom = provider?(tool, statusStrings) {
      return custom
    }

    let category = classify(toolName: tool.toolName)
    let loading = isLoading(tool.state)
    let failed = isError(tool.state)
    let claudeCode = claudeCodeWording(for: tool)
    let detail = claudeCode.map(\.detail) ?? extractDetail(from: tool, category: category)

    // If the host provided tool-specific status strings (e.g. "Searching for exercises…" / "Found exercises"),
    // prefer them over generic verbs while still keeping any concise detail.
    if let statusStrings, statusStrings != .standard {
      let label: String
      if let approvalLabel = approvalResponseLabel(tool.state) {
        label = approvalLabel
      } else if isAwaitingApproval(tool.state) {
        label = "Awaiting approval"
      } else if failed {
        label = statusStrings.error
      } else if loading {
        label = statusStrings.loading
      } else {
        label = statusStrings.success
      }
      return ToolWorkSummary(
        category: category,
        iconName: failed ? "exclamationmark.circle" : category.defaultIconName,
        action: label,
        detail: detail?.text,
        usesMonospaceDetail: detail?.monospace ?? false,
        prefersMiddleTruncation: detail?.middleTruncate ?? false
      )
    }

    let action: String = {
      if let approvalLabel = approvalResponseLabel(tool.state) {
        return approvalLabel
      }
      if isAwaitingApproval(tool.state) {
        if detail != nil { return "Approve" }
        if let claudeCode { return "Approve \(lowercasingFirst(claudeCode.loading))" }
        return "Approve \(humanizedToolName(tool.title ?? tool.toolName))"
      }
      if let claudeCode {
        if failed { return claudeCode.failed }
        return loading ? claudeCode.loading : claudeCode.done
      }
      switch category {
      case .read:
        if failed { return "Failed reading" }
        return loading ? "Reading" : "Read"
      case .search:
        if failed { return "Search failed" }
        return loading ? "Searching" : "Searched"
      case .edit:
        if failed { return "Edit failed" }
        return loading ? "Editing" : "Edited"
      case .command:
        if failed { return "Command failed" }
        return loading ? "Running" : "Ran"
      case .web:
        if failed { return "Fetch failed" }
        return loading ? "Fetching" : "Fetched"
      case .generic:
        let name = humanizedToolName(tool.title ?? tool.toolName)
        if failed { return "\(name) failed" }
        if loading { return "\(name)…" }
        return name
      }
    }()

    return ToolWorkSummary(
      category: category,
      iconName: failed ? "exclamationmark.circle" : (claudeCode?.iconName ?? category.defaultIconName),
      action: action,
      detail: detail?.text,
      usesMonospaceDetail: detail?.monospace ?? false,
      prefersMiddleTruncation: detail?.middleTruncate ?? false
    )
  }

  /// The question an approval card asks, in the words the tool's work-log row uses: what will run
  /// ("Approve running “git push origin main”?", "Approve editing “Chat/Conversation.swift”?",
  /// "Approve using the slate skill?"). A tool the presentation can't describe falls back to its title
  /// or name. A host that supplies its own summary or status strings owns the row's wording, so the
  /// card keeps the name there rather than guess a sentence around it.
  public static func approvalMessage(
    for tool: ChatToolPart,
    statusStrings: ToolStatusStrings? = nil,
    provider: ToolSummaryProvider? = nil
  ) -> String {
    let named = "Approve running “\(tool.title ?? tool.toolName)”?"
    if provider?(tool, statusStrings) != nil { return named }
    if let statusStrings, statusStrings != .standard { return named }

    func quoted(_ detail: String) -> String {
      detail.hasPrefix("“") ? detail : "“\(detail)”"
    }

    if let claudeCode = claudeCodeWording(for: tool) {
      let phrase = lowercasingFirst(claudeCode.loading)
      guard let detail = claudeCode.detail?.text else { return "Approve \(phrase)?" }
      return "Approve \(phrase) \(quoted(detail))?"
    }

    let category = classify(toolName: tool.toolName)
    guard category != .generic, var detail = extractDetail(from: tool, category: category) else { return named }
    // The row folds a command onto one line; the card keeps its line breaks, because a flattened
    // `echo a # note⏎echo b` would show the second command as part of the comment.
    if category == .command, let command = rawCommand(of: tool) { detail = ExtractedDetail(text: command, monospace: true, middleTruncate: false) }
    let verb: String
    switch category {
    case .read: verb = "reading"
    case .search: verb = "searching"
    case .edit: verb = "editing"
    case .command: verb = "running"
    case .web: verb = "fetching"
    case .generic: return named
    }
    return "Approve \(verb) \(quoted(detail.text))?"
  }

  /// Summarizes a collapsed run of tools (and optionally folded reasoning steps) into a concise
  /// T3 Code–style single-line header (e.g. "Read 3 files, ran 2 commands").
  public static func summarizeGroup(
    items: [WorkLogItem],
    toolStatusStrings: [String: ToolStatusStrings] = [:],
    defaultStatusStrings: ToolStatusStrings = .standard,
    provider: ToolSummaryProvider? = nil
  ) -> WorkGroupSummary {
    let tools = items.compactMap { item -> ChatToolPart? in
      guard case .tool(let tool) = item else { return nil }
      return tool
    }
    let reasoningCount = items.count - tools.count
    let anyLoading = items.contains(where: \.isLoading)
    let anyFailure = items.contains(where: \.isError)

    // Pure reasoning group
    if tools.isEmpty {
      let label: String
      if anyLoading {
        label = "Thinking…"
      } else if reasoningCount <= 1 {
        label = "Thought"
      } else {
        label = "Thought · \(reasoningCount)"
      }
      return WorkGroupSummary(
        label: label,
        iconName: "brain",
        isLoading: anyLoading,
        hasFailure: false,
        toolCount: 0,
        reasoningCount: reasoningCount
      )
    }

    // Homogeneous group with custom host status strings (per-tool or theme default)
    let uniqueNames = Set(tools.map(\.toolName))
    if uniqueNames.count == 1, let onlyName = uniqueNames.first {
      let resolvedStrings = toolStatusStrings[onlyName] ?? defaultStatusStrings
      if resolvedStrings != .standard {
        let base: String
        if anyLoading {
          base = resolvedStrings.loading
        } else if anyFailure {
          base = resolvedStrings.error
        } else {
          base = resolvedStrings.success
        }
        let summary = summarize(tool: tools[0], statusStrings: resolvedStrings, provider: provider)
        return WorkGroupSummary(
          label: "\(base) · \(tools.count)",
          iconName: anyFailure ? "exclamationmark.circle" : summary.iconName,
          isLoading: anyLoading,
          hasFailure: anyFailure,
          toolCount: tools.count,
          reasoningCount: reasoningCount
        )
      }
    }

    // Group tools by semantic category while preserving first-seen order
    var countsByCategory: [ToolWorkCategory: Int] = [:]
    var firstSeenIndex: [ToolWorkCategory: Int] = [:]
    for (idx, tool) in tools.enumerated() {
      let resolvedStrings = toolStatusStrings[tool.toolName] ?? defaultStatusStrings
      let summary = summarize(tool: tool, statusStrings: resolvedStrings, provider: provider)
      countsByCategory[summary.category, default: 0] += 1
      if firstSeenIndex[summary.category] == nil {
        firstSeenIndex[summary.category] = idx
      }
    }

    // Collapse pure read + search exploration into "Explored N files / searches" or crisp clauses
    let sortedEntries = countsByCategory.map { (category: $0.key, count: $0.value, index: firstSeenIndex[$0.key] ?? 0) }
      .sorted { lhs, rhs in
        if lhs.category.summaryPriority != rhs.category.summaryPriority {
          return lhs.category.summaryPriority < rhs.category.summaryPriority
        }
        return lhs.index < rhs.index
      }

    let topEntries = Array(sortedEntries.prefix(2))
      .sorted { $0.index < $1.index }

    var clauses = topEntries.map { entry in
      categoryClause(category: entry.category, count: entry.count)
    }

    let coveredCount = topEntries.reduce(0) { $0 + $1.count }
    let remainingCount = tools.count - coveredCount
    if remainingCount > 0 {
      clauses.append("+\(remainingCount) more")
    }

    let label = formatClauses(clauses)
    let primaryCategory = sortedEntries.first?.category ?? .generic
    let iconName = anyFailure ? "exclamationmark.circle" : primaryCategory.defaultIconName

    return WorkGroupSummary(
      label: label,
      iconName: iconName,
      isLoading: anyLoading,
      hasFailure: anyFailure,
      toolCount: tools.count,
      reasoningCount: reasoningCount
    )
  }

  /// Formats an elapsed duration matching T3 Code's `Worked for …` formatting
  /// (`420ms`, `3.6s`, `42s`, `1m 15s`, `1h 2m 5s`).
  public static func formatDuration(_ duration: TimeInterval) -> String {
    guard duration.isFinite, duration >= 0 else { return "0ms" }
    let ms = duration * 1000
    if ms < 1000 {
      return "\(max(1, Int(ms.rounded())))ms"
    }
    if ms < 10_000 {
      let tenths = Int((ms / 100).rounded())
      if tenths % 10 == 0 {
        return "\(tenths / 10)s"
      }
      return "\(tenths / 10).\(tenths % 10)s"
    }
    let totalSeconds = Int((ms / 1000).rounded())
    if totalSeconds < 60 {
      return "\(totalSeconds)s"
    }
    let hours = totalSeconds / 3600
    let minutes = (totalSeconds % 3600) / 60
    let seconds = totalSeconds % 60
    if hours == 0 {
      return "\(minutes)m \(seconds)s"
    }
    if minutes > 0 {
      return "\(hours)h \(minutes)m \(seconds)s"
    }
    if seconds > 0 {
      return "\(hours)h \(seconds)s"
    }
    return "\(hours)h"
  }

  /// Header label for a completed turn fold (`Worked for 1m 15s` or `Worked`).
  public static func turnFoldLabel(duration: TimeInterval?) -> String {
    guard let duration, duration.isFinite, duration > 0 else { return "Worked" }
    return "Worked for \(formatDuration(duration))"
  }

  /// The header of work shown as lines: whole seconds, and "Stopped after …" for a turn someone stopped.
  static func turnWorkLabel(duration: TimeInterval?, isStopped: Bool) -> String {
    let word = isStopped ? "Stopped" : "Worked"
    guard let duration, duration.isFinite, duration >= 0 else { return word }
    let seconds = max(1, Int(duration.rounded()))
    let time = seconds < 60 ? "\(seconds)s" : "\(seconds / 60)m \(seconds % 60)s"
    return "\(word) \(isStopped ? "after" : "for") \(time)"
  }

  /// Extracts a turn work duration (in seconds) from `ChatMessage.metadata` if present.
  /// Supports numeric `workDuration` / `durationSeconds` (seconds) or `durationMs` (milliseconds).
  public static func extractWorkDuration(from metadata: JSONValue?) -> TimeInterval? {
    guard case let .object(dict) = metadata else { return nil }
    if case let .number(seconds) = dict["workDuration"], seconds.isFinite, seconds > 0 {
      return seconds
    }
    if case let .number(seconds) = dict["durationSeconds"], seconds.isFinite, seconds > 0 {
      return seconds
    }
    if case let .number(ms) = dict["durationMs"], ms.isFinite, ms > 0 {
      return ms / 1000
    }
    return nil
  }

  /// Picks the best single-line item to display while a work group is actively streaming.
  public static func activeLiveItem(in items: [WorkLogItem]) -> WorkLogItem? {
    if let runningTool = items.last(where: { item in
      if case .tool(let tool) = item { return isLoading(tool.state) }
      return false
    }) {
      return runningTool
    }
    if let streamingItem = items.last(where: \.isLoading) {
      return streamingItem
    }
    return items.last
  }

  /// Extracts a compact first-line preview of a reasoning trace for live or collapsed rows.
  public static func compactReasoningPreview(_ text: String) -> String {
    let firstLine = text
      .split(whereSeparator: \.isNewline)
      .map { $0.trimmingCharacters(in: .whitespaces) }
      .first { $0.isEmpty == false } ?? ""
    let stripped = firstLine
      .replacingOccurrences(of: "**", with: "")
      .replacingOccurrences(of: "__", with: "")
      .replacingOccurrences(of: "`", with: "")
      .trimmingCharacters(in: .whitespaces)
    if stripped.hasPrefix("#") {
      return stripped.drop(while: { $0 == "#" || $0 == " " }).description
    }
    return stripped
  }

  /// Formats a path concisely for single-line tool rows (keeping the parent folder + filename).
  public static func compactPath(_ rawPath: String) -> String {
    let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
    guard trimmed.isEmpty == false else { return trimmed }
    let normalized = trimmed.replacingOccurrences(of: "\\", with: "/")
    let components = normalized.split(separator: "/").map(String.init)
    if components.count <= 2 {
      return components.joined(separator: "/")
    }
    return components.suffix(2).joined(separator: "/")
  }

  /// Returns whether a tool has meaningful input, output, error, or approval data to inspect.
  public static func hasInspectablePayload(_ tool: ChatToolPart) -> Bool {
    if tool.input != nil || tool.rawInput != nil { return true }
    switch tool.state {
    case .outputAvailable:
      return tool.output != nil
    case .outputError, .outputDenied, .approvalRequested:
      return true
    default:
      return false
    }
  }

  /// Formats an expanded tool's complete input payload.
  ///
  /// Only single-field payloads are unwrapped (without trimming their contents); multi-field
  /// objects serialize in full so sibling keys like `file_path` or `cwd` are never hidden.
  public static func formattedInputPayload(_ tool: ChatToolPart) -> (title: String, text: String, language: String)? {
    guard let value = tool.input ?? tool.rawInput else { return nil }
    if case let .object(dict) = value, dict.count == 1, let (key, fieldValue) = dict.first,
       case let .string(raw) = fieldValue, raw.isEmpty == false {
      switch key {
      case "command", "cmd", "CommandLine":
        return ("Command", raw, "bash")
      case "patch", "diff":
        return ("Patch", raw, "diff")
      default:
        break
      }
    }
    return ("Parameters", prettyJSON(value), "json")
  }

  /// Formats an expanded tool's complete output or error payload.
  ///
  /// Only raw string outputs or single-field string wrapper objects are unwrapped (without
  /// trimming their contents); multi-field objects serialize in full so `stderr`, `exitCode`,
  /// and sibling metadata remain inspectable.
  public static func formattedOutputPayload(_ tool: ChatToolPart) -> (title: String, text: String, language: String, isError: Bool)? {
    switch tool.state {
    case .outputAvailable:
      guard let output = tool.output else { return nil }
      if case let .string(str) = output {
        let lang = looksLikeDiff(str) ? "diff" : "text"
        return ("Output", str, lang, false)
      }
      if case let .object(dict) = output, dict.count == 1, let (key, fieldValue) = dict.first,
         case let .string(stdout) = fieldValue,
         ["stdout", "output", "result", "content"].contains(key) {
        let lang = looksLikeDiff(stdout) ? "diff" : "text"
        return ("Output", stdout, lang, false)
      }
      return ("Result", prettyJSON(output), "json", false)
    case .outputError(let errorText):
      return ("Error", errorText, "text", true)
    case .outputDenied(_, let reason):
      return ("Denied", reason ?? "Tool execution denied.", "text", true)
    default:
      return nil
    }
  }

  // MARK: - Private Helpers

  private struct ExtractedDetail {
    let text: String
    let monospace: Bool
    let middleTruncate: Bool
  }

  /// Wording for Claude Code's own tools, whose names ("Skill", "AskUserQuestion") the category
  /// heuristic can't read. File, shell and search tools are left to the heuristic, which already
  /// understands their inputs.
  private struct ClaudeCodeWording {
    let loading: String
    let done: String
    let failed: String
    let iconName: String
    let detail: ExtractedDetail?
  }

  private static func claudeCodeWording(for tool: ChatToolPart) -> ClaudeCodeWording? {
    let fields: [String: JSONValue]
    if case let .object(dict)? = tool.input ?? tool.rawInput { fields = dict } else { fields = [:] }

    func plain(_ text: String?) -> ExtractedDetail? {
      text.map { ExtractedDetail(text: singleLine($0), monospace: false, middleTruncate: false) }
    }

    switch tool.toolName {
    case "Skill":
      let name = firstString(in: fields, keys: ["skill", "name", "command"])
      return ClaudeCodeWording(
        loading: name.map { "Using the \($0) skill" } ?? "Using a skill",
        done: name.map { "Used the \($0) skill" } ?? "Used a skill",
        failed: "Skill failed",
        iconName: "book.closed",
        detail: nil
      )
    case "AskUserQuestion":
      var question: String?
      if case let .array(questions)? = fields["questions"], let first = questions.first {
        switch first {
        case .string(let text): question = text
        case .object(let dict): question = firstString(in: dict, keys: ["question", "header"])
        default: break
        }
      }
      return ClaudeCodeWording(
        loading: "Asking",
        done: "Asked",
        failed: "Question failed",
        iconName: "questionmark.bubble",
        detail: plain(question)
      )
    case "TodoWrite":
      var current: String?
      if case let .array(todos)? = fields["todos"] {
        for case let .object(todo) in todos where todo["status"] == .string("in_progress") {
          current = firstString(in: todo, keys: ["activeForm", "content"])
          break
        }
      }
      return ClaudeCodeWording(
        loading: "Updating todos",
        done: "Updated todos",
        failed: "Todo update failed",
        iconName: "checklist",
        detail: plain(current)
      )
    case "WebSearch":
      return ClaudeCodeWording(
        loading: "Searching the web",
        done: "Searched the web",
        failed: "Search failed",
        iconName: "globe",
        detail: firstString(in: fields, keys: ["query", "q"]).map {
          ExtractedDetail(text: "“\(singleLine($0))”", monospace: false, middleTruncate: false)
        }
      )
    case "Task", "Agent":
      return ClaudeCodeWording(
        loading: "Delegating",
        done: "Delegated",
        failed: "Delegation failed",
        iconName: "person.2",
        detail: plain(firstString(in: fields, keys: ["description", "subagent_type"]))
      )
    case "ExitPlanMode":
      return ClaudeCodeWording(
        loading: "Proposing a plan",
        done: "Proposed a plan",
        failed: "Plan failed",
        iconName: "list.bullet.clipboard",
        detail: nil
      )
    default:
      return nil
    }
  }

  private static func lowercasingFirst(_ text: String) -> String {
    text.prefix(1).lowercased() + text.dropFirst()
  }

  private static func extractDetail(from tool: ChatToolPart, category: ToolWorkCategory) -> ExtractedDetail? {
    guard let value = tool.input ?? tool.rawInput else { return nil }
    if case let .string(raw) = value {
      let compact = singleLine(raw)
      guard compact.isEmpty == false else { return nil }
      return ExtractedDetail(text: compact, monospace: category == .command, middleTruncate: false)
    }
    guard case let .object(dict) = value else { return nil }

    switch category {
    case .read, .edit:
      if let path = firstString(in: dict, keys: [
        "file_path", "filePath", "path", "Path", "target_file", "TargetFile", "filename", "file", "notebook_path",
      ]) {
        return ExtractedDetail(text: compactPath(path), monospace: true, middleTruncate: true)
      }
    case .command:
      if let cmd = firstString(in: dict, keys: ["command", "cmd", "CommandLine", "script"]) {
        return ExtractedDetail(text: singleLine(cmd), monospace: true, middleTruncate: false)
      }
    case .search:
      if let query = firstString(in: dict, keys: ["pattern", "query", "Query", "regex", "search", "symbol"]) {
        let cleaned = singleLine(query)
        return ExtractedDetail(text: "“\(cleaned)”", monospace: false, middleTruncate: false)
      }
      if let path = firstString(in: dict, keys: ["path", "SearchPath", "directory", "dir"]) {
        return ExtractedDetail(text: compactPath(path), monospace: true, middleTruncate: true)
      }
    case .web:
      if let urlStr = firstString(in: dict, keys: ["url", "URL", "uri", "href"]) {
        let host = URL(string: urlStr)?.host ?? urlStr
        return ExtractedDetail(text: host, monospace: false, middleTruncate: true)
      }
      if let query = firstString(in: dict, keys: ["query", "q"]) {
        return ExtractedDetail(text: "“\(singleLine(query))”", monospace: false, middleTruncate: false)
      }
    case .generic:
      if let path = firstString(in: dict, keys: ["file_path", "filePath", "path", "Path", "filename"]) {
        return ExtractedDetail(text: compactPath(path), monospace: true, middleTruncate: true)
      }
      if let cmd = firstString(in: dict, keys: ["command", "cmd", "CommandLine"]) {
        return ExtractedDetail(text: singleLine(cmd), monospace: true, middleTruncate: false)
      }
      if let query = firstString(in: dict, keys: ["query", "pattern", "name", "title", "location", "city"]) {
        return ExtractedDetail(text: singleLine(query), monospace: false, middleTruncate: false)
      }
    }

    return nil
  }

  private static func rawCommand(of tool: ChatToolPart) -> String? {
    switch tool.input ?? tool.rawInput {
    case .string(let raw)?:
      let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
      return trimmed.isEmpty ? nil : trimmed
    case .object(let dict)?:
      return firstString(in: dict, keys: ["command", "cmd", "CommandLine", "script"])
    default:
      return nil
    }
  }

  private static func firstString(in dict: [String: JSONValue], keys: [String]) -> String? {
    for key in keys {
      if case let .string(value) = dict[key] {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty == false {
          return trimmed
        }
      }
    }
    return nil
  }

  private static func singleLine(_ text: String) -> String {
    text
      .split(whereSeparator: \.isNewline)
      .map { $0.trimmingCharacters(in: .whitespaces) }
      .filter { $0.isEmpty == false }
      .joined(separator: " ")
  }

  private static func categoryClause(category: ToolWorkCategory, count: Int) -> String {
    switch category {
    case .read:
      return count == 1 ? "read 1 file" : "read \(count) files"
    case .search:
      return count == 1 ? "ran 1 search" : "ran \(count) searches"
    case .edit:
      return count == 1 ? "edited 1 file" : "edited \(count) files"
    case .command:
      return count == 1 ? "ran 1 command" : "ran \(count) commands"
    case .web:
      return count == 1 ? "fetched 1 page" : "fetched \(count) pages"
    case .generic:
      return count == 1 ? "ran 1 tool" : "ran \(count) tools"
    }
  }

  private static func formatClauses(_ clauses: [String]) -> String {
    guard let first = clauses.first else { return "Completed" }
    let capitalizedFirst = first.prefix(1).uppercased() + first.dropFirst()
    if clauses.count == 1 { return capitalizedFirst }
    return ([capitalizedFirst] + clauses.dropFirst()).joined(separator: ", ")
  }

  private static func humanizedToolName(_ raw: String) -> String {
    let cleaned = raw
      .replacingOccurrences(of: "_", with: " ")
      .replacingOccurrences(of: "-", with: " ")
      .trimmingCharacters(in: .whitespacesAndNewlines)
    guard cleaned.isEmpty == false else { return "Tool" }
    return cleaned.prefix(1).uppercased() + cleaned.dropFirst()
  }

  private static func looksLikeDiff(_ text: String) -> Bool {
    text.contains("\n@@ ") || text.hasPrefix("diff --git") || text.hasPrefix("--- ")
  }

  static func prettyJSON(_ value: JSONValue) -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    if let data = try? encoder.encode(value), let string = String(data: data, encoding: .utf8) {
      return string
    }
    let compact = JSONEncoder()
    if let data = try? compact.encode(value), let string = String(data: data, encoding: .utf8) {
      return string
    }
    return "<invalid json>"
  }
}
