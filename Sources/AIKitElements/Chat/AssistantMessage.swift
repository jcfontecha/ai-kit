import SwiftUI
import AIKit

#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

public struct ToolRenderContext {
  public var tool: ChatToolPart
  public var isLoading: Bool
  public var sendApproval: (_ approved: Bool, _ reason: String?) -> Void

  public init(
    tool: ChatToolPart,
    isLoading: Bool,
    sendApproval: @escaping (_ approved: Bool, _ reason: String?) -> Void
  ) {
    self.tool = tool
    self.isLoading = isLoading
    self.sendApproval = sendApproval
  }
}

public typealias ToolRenderer = (_ context: ToolRenderContext) -> AnyView
public typealias ReasoningTextRenderer = (_ text: String) -> AnyView
public typealias AssistantTextRenderer = (_ text: String) -> AnyView
public typealias ToolDefaultRenderer = (_ context: ToolDefaultRenderContext) -> AnyView

/// One `data-*` part of an assistant message, as the switch has it by the time it renders.
///
/// It carries `id` and `value` and **not** a `ChatDataPart`: the part has already been flattened
/// into the grouped kind by then, and the type is the dictionary key — so a `ChatDataPart`
/// parameter would mean either re-materialising one or changing the grouped representation.
public struct DataRenderContext {
  public let id: String?
  public let value: JSONValue

  public init(id: String?, value: JSONValue) {
    self.id = id
    self.value = value
  }
}

public typealias DataRenderer = (_ context: DataRenderContext) -> AnyView
/// Replaces the reasoning disclosure's collapsed header label (icon + "Thought
/// for…" text). Lets a host app match reasoning to its tool-call rows instead of
/// the default brain glyph + secondary text.
public typealias ReasoningHeaderRenderer = (_ isStreaming: Bool, _ duration: Int?) -> AnyView
/// Replaces the collapsed header of a grouped tool run (e.g. "Found exercises"
/// ×12) so a host app can match it to its own tool-call rows instead of the
/// default wrench glyph + glass surface. Receives the grouped calls and the
/// resolved status strings.
public typealias ToolGroupHeaderRenderer = (_ tools: [ChatToolPart], _ statusStrings: ToolStatusStrings) -> AnyView

public struct ToolStatusStrings: Hashable, Sendable {
  public var loading: String
  public var success: String
  public var error: String

  public static let standard = ToolStatusStrings(
    loading: "Running",
    success: "Completed",
    error: "Error"
  )

  public init(loading: String, success: String, error: String) {
    self.loading = loading
    self.success = success
    self.error = error
  }
}

/// Controls whether consecutive tool-call parts (and optionally interleaved reasoning)
/// collapse into a single expandable work-log row instead of stacking vertically.
///
/// Apply via `assistantMessageToolGrouping(_:)` or configure `ChatTheme.Tool.defaultGrouping`.
public struct ToolGrouping: Sendable {
  /// Minimum tool-call run length before a group collapses. Clamped to at least 2.
  public var minimumCount: Int

  /// When `true`, reasoning parts interleaved between tool calls fold into the same
  /// work-log group (matching T3 Code) rather than splitting it.
  public var includesReasoning: Bool

  /// When `true`, once a turn completes (no streaming parts or pending approvals),
  /// folds all intermediate work—tool calls, reasoning, and mid-turn commentary—behind
  /// a single T3 Code–style `Worked for …` header above a divider, leaving only the
  /// final response visible.
  public var foldsCompletedTurn: Bool

  /// `data-*` part types that never fold into a completed turn's `Worked for …` disclosure. They show
  /// above its header, in the order they came, drawn by their `assistantMessageDataRenderer`. For
  /// parts a person must always see, such as a message they sent while the turn was working.
  public var alwaysVisibleDataTypes: Set<String>

  /// Tools whose call shows the person part of the answer (videos, pictures, a button to connect an
  /// account). Their calls never fold into a completed turn's `Worked for …` disclosure: they stay with
  /// the final response, under the fold's header, in the order they came.
  public var answerToolNames: Set<String>

  /// Returns `true` when an adjacent pair of tool calls belongs in the same group.
  /// Only consecutive tool calls (optionally separated by reasoning when `includesReasoning`
  /// is `true`) are compared.
  public var canGroup: @Sendable (_ previous: ChatToolPart, _ next: ChatToolPart) -> Bool

  public init(
    minimumCount: Int = 2,
    includesReasoning: Bool = false,
    foldsCompletedTurn: Bool = false,
    alwaysVisibleDataTypes: Set<String> = [],
    answerToolNames: Set<String> = [],
    canGroup: @escaping @Sendable (_ previous: ChatToolPart, _ next: ChatToolPart) -> Bool
  ) {
    self.minimumCount = max(2, minimumCount)
    self.includesReasoning = includesReasoning
    self.foldsCompletedTurn = foldsCompletedTurn
    self.alwaysVisibleDataTypes = alwaysVisibleDataTypes
    self.answerToolNames = answerToolNames
    self.canGroup = canGroup
  }

  /// This grouping, with parts of these `data-*` types kept out of a completed turn's fold
  /// (`alwaysVisibleDataTypes`).
  ///
  /// ```swift
  /// ChatTheme(tool: .init(defaultGrouping: .turnFold.keepingVisible(dataTypes: ["data-steer"])))
  /// ```
  public func keepingVisible(dataTypes: Set<String>) -> ToolGrouping {
    var grouping = self
    grouping.alwaysVisibleDataTypes.formUnion(dataTypes)
    return grouping
  }

  /// This grouping, with calls to these tools kept with a completed turn's final response instead of
  /// folding (`answerToolNames`).
  ///
  /// ```swift
  /// ChatTheme(tool: .init(defaultGrouping: .turnFold.keepingWithAnswer(toolNames: ["showImages"])))
  /// ```
  public func keepingWithAnswer(toolNames: Set<String>) -> ToolGrouping {
    var grouping = self
    grouping.answerToolNames.formUnion(toolNames)
    return grouping
  }

  /// Collapses runs of consecutive calls to the same tool name.
  public static let sameTool = ToolGrouping(minimumCount: 2, includesReasoning: false) {
    $0.toolName == $1.toolName
  }

  /// T3 Code–style work-log grouping: collapses consecutive mixed tool calls and any
  /// interleaved reasoning traces into a single expandable summary row, while always
  /// preserving mid-turn Markdown prose and pending approval requests outside the fold.
  public static let workLog = ToolGrouping(minimumCount: 2, includesReasoning: true) { _, _ in
    true
  }

  /// T3 Code–style turn folding: streams live work compactly, then once the turn finishes
  /// collapses all intermediate work, reasoning, and commentary into a single `Worked for …`
  /// disclosure above a hairline divider, leaving only the final response visible.
  public static let turnFold = ToolGrouping(
    minimumCount: 2,
    includesReasoning: true,
    foldsCompletedTurn: true
  ) { _, _ in
    true
  }
}

public struct ToolDefaultRenderContext {
  public var tool: ChatToolPart
  public var statusStrings: ToolStatusStrings
  public var sendApproval: (_ approved: Bool, _ reason: String?) -> Void

  public init(
    tool: ChatToolPart,
    statusStrings: ToolStatusStrings,
    sendApproval: @escaping (_ approved: Bool, _ reason: String?) -> Void
  ) {
    self.tool = tool
    self.statusStrings = statusStrings
    self.sendApproval = sendApproval
  }
}

private struct AssistantMessageShowsReasoningKey: EnvironmentKey {
  static let defaultValue: Bool = true
}

private struct ToolRendererStore: @unchecked Sendable {
  var value: [String: ToolRenderer]
}

private struct ToolDefaultRendererStore: @unchecked Sendable {
  var value: ToolDefaultRenderer?
}

private struct DataRendererStore: @unchecked Sendable {
  var value: [String: DataRenderer]
}

private struct ToolApprovalResponseStore: @unchecked Sendable {
  var value: (_ approvalID: String, _ approved: Bool, _ reason: String?) -> Void
}

private struct AssistantTextRendererStore: @unchecked Sendable {
  var value: AssistantTextRenderer?
}

private struct ReasoningTextRendererStore: @unchecked Sendable {
  var value: ReasoningTextRenderer?
}

private struct ReasoningHeaderRendererStore: @unchecked Sendable {
  var value: ReasoningHeaderRenderer?
}

private struct ToolGroupHeaderRendererStore: @unchecked Sendable {
  var value: ToolGroupHeaderRenderer?
}

private struct ToolSummaryProviderStore: @unchecked Sendable {
  var value: ToolSummaryProvider?
}

private struct WorkGroupSummaryProviderStore: @unchecked Sendable {
  var value: WorkGroupSummaryProvider?
}

/// Optional host hook mapping a work-log icon name to a custom `Image` (for example, an app's
/// own asset catalog glyphs). Returning `nil` falls back to `Image(systemName:)`.
public typealias ToolIconResolver = @Sendable (_ iconName: String) -> Image?

private struct ToolIconResolverStore: @unchecked Sendable {
  var value: ToolIconResolver?
}

/// Distinguishes "unset in environment" (inherit `chatTheme.tool.defaultGrouping`)
/// from an explicit `.assistantMessageToolGrouping(nil)` override.
enum ToolGroupingOverride: Sendable {
  case inheritTheme
  case explicit(ToolGrouping?)

  func resolve(in theme: ChatTheme) -> ToolGrouping? {
    switch self {
    case .inheritTheme: theme.tool.defaultGrouping
    case .explicit(let grouping): grouping
    }
  }
}

private struct AssistantMessageToolRenderersKey: EnvironmentKey {
  static let defaultValue = ToolRendererStore(value: [:])
}

private struct AssistantMessageDataRenderersKey: EnvironmentKey {
  static let defaultValue = DataRendererStore(value: [:])
}

private struct AssistantMessageToolStatusStringsKey: EnvironmentKey {
  static let defaultValue: [String: ToolStatusStrings] = [:]
}

private struct AssistantMessageDefaultToolStatusStringsKey: EnvironmentKey {
  static let defaultValue: ToolStatusStrings? = nil
}

private struct AssistantMessageToolGroupingKey: EnvironmentKey {
  static let defaultValue: ToolGroupingOverride = .inheritTheme
}

private struct ToolTransitionStore: @unchecked Sendable {
  var value: AnyTransition
}

private struct AssistantMessageToolTransitionKey: EnvironmentKey {
  static let defaultValue = ToolTransitionStore(value: .identity)
}

private struct AssistantMessageDefaultToolRendererKey: EnvironmentKey {
  static let defaultValue = ToolDefaultRendererStore(value: nil)
}

private struct AssistantMessageOnToolApprovalResponseKey: EnvironmentKey {
  static let defaultValue = ToolApprovalResponseStore(value: { _, _, _ in })
}

private struct AssistantMessageTextRendererKey: EnvironmentKey {
  static let defaultValue = AssistantTextRendererStore(value: nil)
}

private struct AssistantMessageReasoningTextRendererKey: EnvironmentKey {
  static let defaultValue = ReasoningTextRendererStore(value: nil)
}

private struct AssistantMessageReasoningHeaderRendererKey: EnvironmentKey {
  static let defaultValue = ReasoningHeaderRendererStore(value: nil)
}

private struct AssistantMessageToolGroupHeaderRendererKey: EnvironmentKey {
  static let defaultValue = ToolGroupHeaderRendererStore(value: nil)
}

private struct AssistantMessageToolSummaryProviderKey: EnvironmentKey {
  static let defaultValue = ToolSummaryProviderStore(value: nil)
}

private struct AssistantMessageWorkGroupSummaryProviderKey: EnvironmentKey {
  static let defaultValue = WorkGroupSummaryProviderStore(value: nil)
}

private struct AssistantMessageToolIconResolverKey: EnvironmentKey {
  static let defaultValue = ToolIconResolverStore(value: nil)
}

extension EnvironmentValues {
  var assistantMessageShowsReasoning: Bool {
    get { self[AssistantMessageShowsReasoningKey.self] }
    set { self[AssistantMessageShowsReasoningKey.self] = newValue }
  }

  var assistantMessageToolRenderers: [String: ToolRenderer] {
    get { self[AssistantMessageToolRenderersKey.self].value }
    set { self[AssistantMessageToolRenderersKey.self] = .init(value: newValue) }
  }

  var assistantMessageDataRenderers: [String: DataRenderer] {
    get { self[AssistantMessageDataRenderersKey.self].value }
    set { self[AssistantMessageDataRenderersKey.self] = .init(value: newValue) }
  }

  var assistantMessageToolStatusStrings: [String: ToolStatusStrings] {
    get { self[AssistantMessageToolStatusStringsKey.self] }
    set { self[AssistantMessageToolStatusStringsKey.self] = newValue }
  }

  var assistantMessageDefaultToolStatusStrings: ToolStatusStrings? {
    get { self[AssistantMessageDefaultToolStatusStringsKey.self] }
    set { self[AssistantMessageDefaultToolStatusStringsKey.self] = newValue }
  }

  var assistantMessageToolGroupingOverride: ToolGroupingOverride {
    get { self[AssistantMessageToolGroupingKey.self] }
    set { self[AssistantMessageToolGroupingKey.self] = newValue }
  }

  var assistantMessageToolTransition: AnyTransition {
    get { self[AssistantMessageToolTransitionKey.self].value }
    set { self[AssistantMessageToolTransitionKey.self] = .init(value: newValue) }
  }

  var assistantMessageDefaultToolRenderer: ToolDefaultRenderer? {
    get { self[AssistantMessageDefaultToolRendererKey.self].value }
    set { self[AssistantMessageDefaultToolRendererKey.self] = .init(value: newValue) }
  }

  var assistantMessageOnToolApprovalResponse: (_ approvalID: String, _ approved: Bool, _ reason: String?) -> Void {
    get { self[AssistantMessageOnToolApprovalResponseKey.self].value }
    set { self[AssistantMessageOnToolApprovalResponseKey.self] = .init(value: newValue) }
  }

  var assistantMessageTextRenderer: AssistantTextRenderer? {
    get { self[AssistantMessageTextRendererKey.self].value }
    set { self[AssistantMessageTextRendererKey.self] = .init(value: newValue) }
  }

  var assistantMessageReasoningTextRenderer: ReasoningTextRenderer? {
    get { self[AssistantMessageReasoningTextRendererKey.self].value }
    set { self[AssistantMessageReasoningTextRendererKey.self] = .init(value: newValue) }
  }

  var assistantMessageReasoningHeaderRenderer: ReasoningHeaderRenderer? {
    get { self[AssistantMessageReasoningHeaderRendererKey.self].value }
    set { self[AssistantMessageReasoningHeaderRendererKey.self] = .init(value: newValue) }
  }

  var assistantMessageToolGroupHeaderRenderer: ToolGroupHeaderRenderer? {
    get { self[AssistantMessageToolGroupHeaderRendererKey.self].value }
    set { self[AssistantMessageToolGroupHeaderRendererKey.self] = .init(value: newValue) }
  }

  var assistantMessageToolSummaryProvider: ToolSummaryProvider? {
    get { self[AssistantMessageToolSummaryProviderKey.self].value }
    set { self[AssistantMessageToolSummaryProviderKey.self] = .init(value: newValue) }
  }

  var assistantMessageWorkGroupSummaryProvider: WorkGroupSummaryProvider? {
    get { self[AssistantMessageWorkGroupSummaryProviderKey.self].value }
    set { self[AssistantMessageWorkGroupSummaryProviderKey.self] = .init(value: newValue) }
  }

  var assistantMessageToolIconResolver: ToolIconResolver? {
    get { self[AssistantMessageToolIconResolverKey.self].value }
    set { self[AssistantMessageToolIconResolverKey.self] = .init(value: newValue) }
  }
}

public extension View {
  func assistantMessageShowsReasoning(_ showsReasoning: Bool) -> some View {
    environment(\.assistantMessageShowsReasoning, showsReasoning)
  }

  func assistantMessageToolRenderers(_ toolRenderers: [String: ToolRenderer]) -> some View {
    environment(\.assistantMessageToolRenderers, toolRenderers)
  }

  func assistantMessageToolStatusStrings(_ toolStatusStrings: [String: ToolStatusStrings]) -> some View {
    environment(\.assistantMessageToolStatusStrings, toolStatusStrings)
  }

  func assistantMessageDefaultToolStatusStrings(_ statusStrings: ToolStatusStrings) -> some View {
    environment(\.assistantMessageDefaultToolStatusStrings, statusStrings)
  }

  /// Collapses consecutive tool-call rows into a single expandable work-log row.
  /// Pass `nil` to disable grouping and render every tool call on its own row.
  func assistantMessageToolGrouping(_ grouping: ToolGrouping?) -> some View {
    environment(\.assistantMessageToolGroupingOverride, .explicit(grouping))
  }

  /// Customizes how compact work-log tool rows and group summaries label and categorize tool calls.
  func assistantMessageToolSummaryProvider(_ provider: @escaping ToolSummaryProvider) -> some View {
    environment(\.assistantMessageToolSummaryProvider, provider)
  }

  /// Transition applied to tool-call rows (individual and grouped) as they are
  /// inserted or removed. Defaults to `.identity` (no transition).
  func assistantMessageToolTransition(_ transition: AnyTransition) -> some View {
    environment(\.assistantMessageToolTransition, transition)
  }

  /// Replaces the collapsed header of a grouped tool run so it can match the
  /// host app's tool-call rows.
  func assistantMessageToolGroupHeaderRenderer(_ renderer: @escaping ToolGroupHeaderRenderer) -> some View {
    environment(\.assistantMessageToolGroupHeaderRenderer, renderer)
  }

  func assistantMessageToolGroupHeaderRenderer<HeaderView: View>(
    @ViewBuilder _ renderer: @escaping (_ tools: [ChatToolPart], _ statusStrings: ToolStatusStrings) -> HeaderView
  ) -> some View {
    assistantMessageToolGroupHeaderRenderer { tools, statusStrings in
      AnyView(renderer(tools, statusStrings))
    }
  }

  func assistantMessageToolStatusStrings(
    _ toolName: String,
    loading: String,
    success: String,
    error: String
  ) -> some View {
    modifier(AssistantMessageToolStatusStringsModifier(
      toolName: toolName,
      statusStrings: .init(loading: loading, success: success, error: error)
    ))
  }

  func assistantMessageDefaultToolRenderer(_ renderer: @escaping ToolDefaultRenderer) -> some View {
    environment(\.assistantMessageDefaultToolRenderer, renderer)
  }

  func assistantMessageToolRenderer(_ toolName: String, renderer: @escaping ToolRenderer) -> some View {
    modifier(AssistantMessageToolRendererModifier(toolName: toolName, renderer: renderer))
  }

  /// Draws a server-emitted `data-*` part. A type with no registered renderer draws nothing.
  func assistantMessageDataRenderer(_ type: String, renderer: @escaping DataRenderer) -> some View {
    modifier(AssistantMessageDataRendererModifier(type: type, renderer: renderer))
  }

  func assistantMessageDataRenderer<DataView: View>(
    _ type: String,
    @ViewBuilder renderer: @escaping (_ context: DataRenderContext) -> DataView
  ) -> some View {
    assistantMessageDataRenderer(type) { context in
      AnyView(renderer(context))
    }
  }

  func assistantMessageToolRenderer<ToolView: View>(
    _ toolName: String,
    @ViewBuilder renderer: @escaping (_ context: ToolRenderContext) -> ToolView
  ) -> some View {
    assistantMessageToolRenderer(toolName) { context in
      AnyView(renderer(context))
    }
  }

  func assistantMessageOnToolApprovalResponse(
    _ onToolApprovalResponse: @escaping (_ approvalID: String, _ approved: Bool, _ reason: String?) -> Void
  ) -> some View {
    environment(\.assistantMessageOnToolApprovalResponse, onToolApprovalResponse)
  }

  func assistantMessageTextRenderer(_ renderer: @escaping AssistantTextRenderer) -> some View {
    environment(\.assistantMessageTextRenderer, renderer)
  }

  func assistantMessageTextRenderer<TextView: View>(
    @ViewBuilder _ renderer: @escaping (_ text: String) -> TextView
  ) -> some View {
    assistantMessageTextRenderer { text in
      AnyView(renderer(text))
    }
  }

  func assistantMessageReasoningTextRenderer(_ renderer: @escaping ReasoningTextRenderer) -> some View {
    environment(\.assistantMessageReasoningTextRenderer, renderer)
  }

  func assistantMessageReasoningTextRenderer<ReasoningView: View>(
    @ViewBuilder _ renderer: @escaping (_ text: String) -> ReasoningView
  ) -> some View {
    assistantMessageReasoningTextRenderer { text in
      AnyView(renderer(text))
    }
  }

  /// Replaces the reasoning disclosure's collapsed header (icon + label).
  func assistantMessageReasoningHeaderRenderer(_ renderer: @escaping ReasoningHeaderRenderer) -> some View {
    environment(\.assistantMessageReasoningHeaderRenderer, renderer)
  }

  func assistantMessageReasoningHeaderRenderer<HeaderView: View>(
    @ViewBuilder _ renderer: @escaping (_ isStreaming: Bool, _ duration: Int?) -> HeaderView
  ) -> some View {
    assistantMessageReasoningHeaderRenderer { isStreaming, duration in
      AnyView(renderer(isStreaming, duration))
    }
  }

  /// Resolves a work-log icon name to a custom `Image` (for example, bundled vector glyphs).
  /// Returning `nil` falls back to `Image(systemName:)`.
  func assistantMessageToolIconResolver(_ resolver: @escaping ToolIconResolver) -> some View {
    environment(\.assistantMessageToolIconResolver, resolver)
  }

  /// Overrides how collapsed work-log groups are summarized (for example, domain-specific nouns
  /// like "Read 2 routines, searched 3 times"). Returning `nil` falls back to AIKit's default.
  func assistantMessageWorkGroupSummaryProvider(
    _ provider: @escaping WorkGroupSummaryProvider
  ) -> some View {
    environment(\.assistantMessageWorkGroupSummaryProvider, provider)
  }
}

private struct AssistantMessageToolRendererModifier: ViewModifier {
  let toolName: String
  let renderer: ToolRenderer

  @Environment(\.assistantMessageToolRenderers) private var baseToolRenderers

  func body(content: Content) -> some View {
    content.environment(
      \.assistantMessageToolRenderers,
      baseToolRenderers.merging([toolName: renderer], uniquingKeysWith: { _, new in new })
    )
  }
}

private struct AssistantMessageDataRendererModifier: ViewModifier {
  let type: String
  let renderer: DataRenderer

  @Environment(\.assistantMessageDataRenderers) private var baseDataRenderers

  func body(content: Content) -> some View {
    content.environment(
      \.assistantMessageDataRenderers,
      baseDataRenderers.merging([type: renderer], uniquingKeysWith: { _, new in new })
    )
  }
}

private struct AssistantMessageToolStatusStringsModifier: ViewModifier {
  let toolName: String
  let statusStrings: ToolStatusStrings

  @Environment(\.assistantMessageToolStatusStrings) private var baseToolStatusStrings

  func body(content: Content) -> some View {
    content.environment(
      \.assistantMessageToolStatusStrings,
      baseToolStatusStrings.merging([toolName: statusStrings], uniquingKeysWith: { _, new in new })
    )
  }
}

/// Renders a single assistant `ChatMessage` body from `message.parts` (text, reasoning, tools, sources, files).
///
/// Handles interleaved part rendering with T3 Code–style compact work-log grouping and semantic spacing.
public struct AssistantMessage: View {
  public var messageID: String?
  public var parts: [ChatMessagePart]
  public var workDuration: TimeInterval?

  @Environment(\.assistantMessageShowsReasoning) private var environmentShowsReasoning
  @Environment(\.assistantMessageToolRenderers) private var environmentToolRenderers
  @Environment(\.assistantMessageDataRenderers) private var environmentDataRenderers
  @Environment(\.assistantMessageToolStatusStrings) private var environmentToolStatusStrings
  @Environment(\.assistantMessageDefaultToolStatusStrings) private var environmentDefaultToolStatusStrings
  @Environment(\.assistantMessageToolGroupingOverride) private var environmentToolGroupingOverride
  @Environment(\.assistantMessageDefaultToolRenderer) private var environmentDefaultToolRenderer
  @Environment(\.assistantMessageOnToolApprovalResponse) private var environmentOnToolApprovalResponse
  @Environment(\.assistantMessageTextRenderer) private var environmentTextRenderer
  @Environment(\.assistantMessageReasoningTextRenderer) private var environmentReasoningTextRenderer
  @Environment(\.assistantMessageReasoningHeaderRenderer) private var environmentReasoningHeaderRenderer
  @Environment(\.assistantMessageToolGroupHeaderRenderer) private var environmentToolGroupHeaderRenderer
  @Environment(\.assistantMessageToolTransition) private var environmentToolTransition
  @Environment(\.assistantMessageOnCopy) private var environmentOnCopy
  @Environment(\.assistantMessageOnRegenerate) private var environmentOnRegenerate
  @Environment(\.assistantMessageCiteHandlers) private var environmentCite
  @Environment(\.conversationTextSelection) private var environmentTextSelection
  @Environment(\.chatTheme) private var chatTheme
  @Environment(\.turnWork) private var turnWork

  @State private var workStartTime: Date?
  @State private var measuredWorkDuration: TimeInterval?

  public init(
    messageID: String? = nil,
    parts: [ChatMessagePart],
    workDuration: TimeInterval? = nil
  ) {
    self.messageID = messageID
    self.parts = parts
    self.workDuration = workDuration
  }

  private var resolvedToolGrouping: (grouping: ToolGrouping?, isAutomatic: Bool) {
    // The compact disclosure already folded the work. A second fold would swallow its header and answer parts.
    if turnWork?.style == .oneLine { return (nil, false) }
    let grouping = environmentToolGroupingOverride.resolve(in: chatTheme)
    if case .inheritTheme = environmentToolGroupingOverride { return (grouping, true) }
    return (grouping, false)
  }

  public var body: some View {
    let resolvedShowsReasoning = environmentShowsReasoning
    let resolvedToolRenderers = environmentToolRenderers
    let resolvedDataRenderers = environmentDataRenderers
    let resolvedToolStatusStrings = environmentToolStatusStrings
    let resolvedToolDefaultStatusStrings = environmentDefaultToolStatusStrings ?? chatTheme.tool.defaultStatusStrings
    let resolvedToolDefaultRenderer = environmentDefaultToolRenderer
    let resolvedOnToolApprovalResponse = environmentOnToolApprovalResponse
    let resolvedOnCopy = environmentOnCopy
    let resolvedOnRegenerate = environmentOnRegenerate
    let resolvedOnCite = environmentCite.message
    let groupingConfig = resolvedToolGrouping
    let excludedTools: Set<String> = groupingConfig.isAutomatic ? Set(resolvedToolRenderers.keys) : []
    let isActivelyWorking = AssistantPartGrouper.hasActiveWork(parts)
    let resolvedWorkDuration = workDuration
      ?? measuredWorkDuration
      ?? AssistantMeasuredDurationCache.duration(for: messageID)
    let grouped = AssistantPartGrouper.group(
      parts,
      grouping: groupingConfig.grouping,
      showsReasoning: resolvedShowsReasoning,
      excludedToolNames: excludedTools
    )

    partsStack(
      grouped,
      showsReasoning: resolvedShowsReasoning,
      toolRenderers: resolvedToolRenderers,
      dataRenderers: resolvedDataRenderers,
      toolStatusStrings: resolvedToolStatusStrings,
      toolDefaultStatusStrings: resolvedToolDefaultStatusStrings,
      toolDefaultRenderer: resolvedToolDefaultRenderer,
      workDuration: resolvedWorkDuration,
      onToolApprovalResponse: resolvedOnToolApprovalResponse
    )
    .frame(maxWidth: .infinity, alignment: .leading)
    .contentShape(Rectangle())
    .background(Color.clear)
    .onAppear {
      if isActivelyWorking {
        ensureWorkStartTime()
      }
    }
    .onChange(of: isActivelyWorking) { _, nowWorking in
      if nowWorking {
        ensureWorkStartTime()
      } else if let start = workStartTime ?? AssistantMeasuredDurationCache.startTime(for: messageID) {
        let elapsed = Date().timeIntervalSince(start)
        measuredWorkDuration = elapsed
        AssistantMeasuredDurationCache.storeDuration(elapsed, for: messageID)
      }
    }
    .messageContextMenu(isEnabled: usesTextSelection == false) {
      let copyText = assistantCopyText(turnWork?.parts ?? parts)
      if copyText.isEmpty == false {
        Button("Copy") {
          if let resolvedOnCopy {
            resolvedOnCopy(copyText, messageID)
          } else {
            copyToPasteboard(copyText)
          }
        }
      }
      if let resolvedOnCite, copyText.isEmpty == false {
        Button("Cite") {
          resolvedOnCite(copyText, messageID)
        }
      }
      if let resolvedOnRegenerate {
        Button("Regenerate") {
          resolvedOnRegenerate(messageID)
        }
      }
    }
  }

  private func partsStack(
    _ grouped: [AssistantGroupedPart],
    showsReasoning: Bool,
    toolRenderers: [String: ToolRenderer],
    dataRenderers: [String: DataRenderer],
    toolStatusStrings: [String: ToolStatusStrings],
    toolDefaultStatusStrings: ToolStatusStrings,
    toolDefaultRenderer: ToolDefaultRenderer?,
    workDuration: TimeInterval?,
    onToolApprovalResponse: @escaping (_ approvalID: String, _ approved: Bool, _ reason: String?) -> Void
  ) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      ForEach(Array(grouped.enumerated()), id: \.element.id) { index, part in
        let topSpacing = index == 0
          ? 0
          : turnWork.map { $0.topSpacing(at: index, in: grouped, between: spacingBetween) }
            ?? spacingBetween(previous: grouped[index - 1].kind, current: part.kind)

        partView(
          part,
          showsReasoning: showsReasoning,
          toolRenderers: toolRenderers,
          dataRenderers: dataRenderers,
          toolStatusStrings: toolStatusStrings,
          toolDefaultStatusStrings: toolDefaultStatusStrings,
          toolDefaultRenderer: toolDefaultRenderer,
          workDuration: workDuration,
          onToolApprovalResponse: onToolApprovalResponse
        )
        .modifier(ReplyStart(part: part.id))
        .modifier(PartSpacing(part, top: topSpacing, turn: turnWork))
      }
    }
  }

  private func partView(
    _ part: AssistantGroupedPart,
    showsReasoning: Bool,
    toolRenderers: [String: ToolRenderer],
    dataRenderers: [String: DataRenderer],
    toolStatusStrings: [String: ToolStatusStrings],
    toolDefaultStatusStrings: ToolStatusStrings,
    toolDefaultRenderer: ToolDefaultRenderer?,
    workDuration: TimeInterval?,
    onToolApprovalResponse: @escaping (_ approvalID: String, _ approved: Bool, _ reason: String?) -> Void
  ) -> AnyView {
    switch part.kind {
    case .text(let text):
      return AnyView(
        textView(text)
          .frame(maxWidth: .infinity, alignment: .leading)
      )

    case .reasoning(let text, let isStreaming):
      guard showsReasoning else { return AnyView(EmptyView()) }
      return AnyView(
        ReasoningDisclosure(
          isStreaming: isStreaming,
          defaultOpen: false,
          header: environmentReasoningHeaderRenderer
        ) {
          reasoningTextView(text)
        }
      )

    case .tool(let tool):
      return AnyView(
        toolView(
          tool,
          toolRenderers: toolRenderers,
          toolStatusStrings: toolStatusStrings,
          toolDefaultStatusStrings: toolDefaultStatusStrings,
          toolDefaultRenderer: toolDefaultRenderer,
          onToolApprovalResponse: onToolApprovalResponse
        )
        .transition(environmentToolTransition)
      )

    case .workGroup(let items):
      return AnyView(
        ToolGroupPartView(
          items: items,
          toolStatusStrings: toolStatusStrings,
          defaultStatusStrings: toolDefaultStatusStrings,
          header: environmentToolGroupHeaderRenderer,
          toolChildView: { tool in
            AnyView(
              toolView(
                tool,
                toolRenderers: toolRenderers,
                toolStatusStrings: toolStatusStrings,
                toolDefaultStatusStrings: toolDefaultStatusStrings,
                toolDefaultRenderer: toolDefaultRenderer,
                onToolApprovalResponse: onToolApprovalResponse
              )
            )
          },
          reasoningTextView: { text in
            reasoningTextView(text)
          }
        )
        .transition(environmentToolTransition)
      )

    case .turnFold(let foldedParts):
      return AnyView(
        TurnWorkFoldView(label: ToolWorkPresentation.turnFoldLabel(duration: workDuration)) {
          partsStack(
            foldedParts,
            showsReasoning: showsReasoning,
            toolRenderers: toolRenderers,
            dataRenderers: dataRenderers,
            toolStatusStrings: toolStatusStrings,
            toolDefaultStatusStrings: toolDefaultStatusStrings,
            toolDefaultRenderer: toolDefaultRenderer,
            workDuration: workDuration,
            onToolApprovalResponse: onToolApprovalResponse
          )
        }
      )

    case .fileGroup(let attachments):
      return AnyView(FileAttachmentsRow(attachments: attachments))

    case .sourceURL(let url, let title):
      return AnyView(SourceLinkRow(url: url, title: title))

    case .sourceDocument(let title, let filename, let mediaType):
      return AnyView(SourceDocumentRow(title: title, filename: filename, mediaType: mediaType))

    case .data(TurnWork.partType, let id, _) where turnWork != nil:
      guard let turnWork, let place = id.flatMap({ Int($0) }) else { return AnyView(EmptyView()) }
      return place == 0
        ? AnyView(TurnWorkView(turn: turnWork, words: { reasoningTextView($0) }))
        : AnyView(LaterTurnWorkView(turn: turnWork, place: place))

    case .data(let type, let id, let value):
      if let view = dataRenderers[type]?(DataRenderContext(id: id, value: value)) {
        return view
      }
      return AnyView(EmptyView())

    case .stepStart:
      return AnyView(EmptyView())
    }
  }

  private func ensureWorkStartTime() {
    if workStartTime == nil {
      let existing = AssistantMeasuredDurationCache.startTime(for: messageID) ?? Date()
      workStartTime = existing
      AssistantMeasuredDurationCache.storeStartTime(existing, for: messageID)
    }
  }

  private func spacingBetween(
    previous: AssistantGroupedPart.Kind,
    current: AssistantGroupedPart.Kind
  ) -> CGFloat {
    if case .stepStart = previous { return 0 }
    if case .stepStart = current { return 0 }

    if case .turnFold = previous { return 12 }

    if previous.isWorkLike && current.isWorkLike {
      return 4
    }
    if previous.isWorkLike || current.isWorkLike {
      return 10
    }
    return 12
  }

  /// With `conversationTextSelection` on iOS, the message's words are selectable and their edit menu
  /// takes the place of the whole-message menu. A host's own text renderer keeps the menu.
  private var usesTextSelection: Bool {
    #if os(iOS)
    environmentTextSelection && environmentTextRenderer == nil
    #else
    false
    #endif
  }

  private func textView(_ text: String) -> AnyView {
    if let environmentTextRenderer {
      return environmentTextRenderer(text)
    }
    #if os(iOS)
    if environmentTextSelection {
      let messageID = messageID
      let actions = MessageTextActions(
        copy: environmentOnCopy.map { onCopy in { onCopy($0, messageID) } },
        cite: environmentCite.selection.map { cite in { cite($0, messageID) } },
        regenerate: environmentOnRegenerate.map { regenerate in { regenerate(messageID) } }
      )
      return AnyView(SelectableMessageMarkdown(markdown: text, style: chatTheme.markdown.style, actions: actions))
    }
    #endif
    return AnyView(AssistantMarkdown(text: text, style: chatTheme.markdown.style))
  }

  private func reasoningTextView(_ text: String) -> AnyView {
    if let environmentReasoningTextRenderer {
      return environmentReasoningTextRenderer(text)
    }
    if let environmentTextRenderer {
      return environmentTextRenderer(text)
    }
    #if os(iOS)
    if environmentTextSelection {
      let messageID = messageID
      let actions = MessageTextActions(copy: environmentOnCopy.map { onCopy in { onCopy($0, messageID) } })
      return AnyView(SelectableMessageMarkdown(
        markdown: text,
        isSecondary: true,
        style: chatTheme.markdown.style,
        actions: actions
      ))
    }
    #endif
    return AnyView(AssistantMarkdown(text: text, isSecondary: true, style: chatTheme.markdown.style))
  }

  @ViewBuilder
  private func toolView(
    _ tool: ChatToolPart,
    toolRenderers: [String: ToolRenderer],
    toolStatusStrings: [String: ToolStatusStrings],
    toolDefaultStatusStrings: ToolStatusStrings,
    toolDefaultRenderer: ToolDefaultRenderer?,
    onToolApprovalResponse: @escaping (_ approvalID: String, _ approved: Bool, _ reason: String?) -> Void
  ) -> some View {
    let approvalID = toolApprovalID(tool)
    let sendApproval: (Bool, String?) -> Void = { approved, reason in
      guard let approvalID else { return }
      onToolApprovalResponse(approvalID, approved, reason)
    }

    if let renderer = toolRenderers[tool.toolName] {
      renderer(.init(tool: tool, isLoading: toolIsLoading(tool.state), sendApproval: sendApproval))
    } else if let toolDefaultRenderer {
      toolDefaultRenderer(.init(
        tool: tool,
        statusStrings: toolStatusStrings[tool.toolName] ?? toolDefaultStatusStrings,
        sendApproval: sendApproval
      ))
    } else {
      let statusStrings = toolStatusStrings[tool.toolName] ?? toolDefaultStatusStrings
      ToolPartView(tool: tool, sendApproval: sendApproval, statusStrings: statusStrings)
    }
  }
}

private struct AssistantMessageCopyActionStore: @unchecked Sendable {
  var value: ((_ text: String, _ messageID: String?) -> Void)?
}

private struct AssistantMessageRegenerateActionStore: @unchecked Sendable {
  var value: ((_ messageID: String?) -> Void)?
}

private struct AssistantMessageOnCopyKey: EnvironmentKey {
  static let defaultValue = AssistantMessageCopyActionStore(value: nil)
}

private struct AssistantMessageOnRegenerateKey: EnvironmentKey {
  static let defaultValue = AssistantMessageRegenerateActionStore(value: nil)
}

/// Cite's two paths: a whole message, as Markdown, from the message menu; and words someone selected,
/// already plain, from the text's edit menu.
struct AssistantMessageCiteHandlers: @unchecked Sendable {
  var message: ((_ text: String, _ messageID: String?) -> Void)?
  var selection: ((_ text: String, _ messageID: String?) -> Void)?
}

private struct AssistantMessageOnCiteKey: EnvironmentKey {
  static let defaultValue = AssistantMessageCiteHandlers()
}

extension EnvironmentValues {
  var assistantMessageOnCopy: ((_ text: String, _ messageID: String?) -> Void)? {
    get { self[AssistantMessageOnCopyKey.self].value }
    set { self[AssistantMessageOnCopyKey.self] = .init(value: newValue) }
  }

  var assistantMessageOnRegenerate: ((_ messageID: String?) -> Void)? {
    get { self[AssistantMessageOnRegenerateKey.self].value }
    set { self[AssistantMessageOnRegenerateKey.self] = .init(value: newValue) }
  }

  var assistantMessageCiteHandlers: AssistantMessageCiteHandlers {
    get { self[AssistantMessageOnCiteKey.self] }
    set { self[AssistantMessageOnCiteKey.self] = newValue }
  }
}

public extension View {
  func assistantMessageOnCopy(_ handler: @escaping (_ text: String, _ messageID: String?) -> Void) -> some View {
    environment(\.assistantMessageOnCopy, handler)
  }

  func assistantMessageOnRegenerate(_ handler: @escaping (_ messageID: String?) -> Void) -> some View {
    environment(\.assistantMessageOnRegenerate, handler)
  }

  /// Adds Cite to an assistant message's menu. `handler` gets the message's text, to attach to the
  /// composer as a quote: `attachments.append(.quote(text))`. With `conversationTextSelection`, Cite
  /// is in the edit menu of selected words, and `handler` gets only those words.
  func assistantMessageOnCite(_ handler: @escaping (_ text: String, _ messageID: String?) -> Void) -> some View {
    environment(\.assistantMessageCiteHandlers, .init(message: handler, selection: handler))
  }
}

@MainActor
private enum AssistantMeasuredDurationCache {
  private static var startTimes: [String: Date] = [:]
  private static var durations: [String: TimeInterval] = [:]

  static func startTime(for messageID: String?) -> Date? {
    guard let messageID else { return nil }
    return startTimes[messageID]
  }

  static func storeStartTime(_ date: Date, for messageID: String?) {
    guard let messageID else { return }
    if startTimes[messageID] == nil {
      startTimes[messageID] = date
    }
  }

  static func duration(for messageID: String?) -> TimeInterval? {
    guard let messageID else { return nil }
    return durations[messageID]
  }

  static func storeDuration(_ duration: TimeInterval, for messageID: String?) {
    guard let messageID else { return }
    durations[messageID] = duration
  }
}

/// The message's words: each text part is its own block (a tool call or a step came between them), so they join as
/// paragraphs.
func assistantCopyText(_ parts: [ChatMessagePart]) -> String {
  parts.compactMap { part in
    guard case let .text(text) = part else { return nil }
    let trimmed = text.text.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? nil : trimmed
  }.joined(separator: "\n\n")
}

private func copyToPasteboard(_ text: String) {
  #if os(iOS)
  UIPasteboard.general.string = text
  #elseif os(macOS)
  let board = NSPasteboard.general
  board.clearContents()
  board.setString(text, forType: .string)
  #endif
}

// MARK: - Part Grouping (Testable)

struct AssistantGroupedPart: Identifiable, Equatable {
  indirect enum Kind: Equatable {
    case stepStart
    case text(String)
    case reasoning(String, isStreaming: Bool)
    case fileGroup([FileAttachment])
    case sourceURL(url: String, title: String?)
    case sourceDocument(title: String, filename: String?, mediaType: String)
    case tool(ChatToolPart)
    case workGroup([WorkLogItem])
    case turnFold([AssistantGroupedPart])
    case data(type: String, id: String?, value: JSONValue)

    var isWorkLike: Bool {
      switch self {
      case .tool, .workGroup, .reasoning, .sourceURL, .sourceDocument:
        return true
      default:
        return false
      }
    }
  }

  var id: String
  var kind: Kind
}

enum AssistantPartGrouper {
  static func hasActiveWork(_ parts: [ChatMessagePart]) -> Bool {
    parts.contains { part in
      switch part {
      case .tool(let tool):
        return ToolWorkPresentation.isLoading(tool.state)
          || ToolWorkPresentation.isAwaitingApproval(tool.state)
      case .reasoning(let reasoning):
        return reasoning.state == .streaming
      case .text(let text):
        return text.state == .streaming
      default:
        return false
      }
    }
  }

  /// `indexOffset` numbers the parts' identities from there: grouping a slice of a message, its parts
  /// keep the identities they have in the whole message.
  static func group(
    _ parts: [ChatMessagePart],
    grouping: ToolGrouping?,
    showsReasoning: Bool = true,
    excludedToolNames: Set<String> = [],
    indexOffset: Int = 0
  ) -> [AssistantGroupedPart] {
    if let grouping, grouping.foldsCompletedTurn, hasActiveWork(parts) == false {
      let lastWorkIndex = parts.lastIndex { part in
        switch part {
        case .tool:
          return true
        case .reasoning:
          return showsReasoning
        default:
          return false
        }
      }

      if let lastWorkIndex,
         let finalResponseStartIndex = parts[(lastWorkIndex + 1)...].firstIndex(where: { part in
           if case .text(let text) = part {
             return text.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
           }
           return false
         }) {
        let prefixParts = Array(parts[..<finalResponseStartIndex])
        let hasExcludedTool = prefixParts.contains { part in
          if case .tool(let tool) = part {
            return excludedToolNames.contains(tool.toolName)
          }
          return false
        }
        if hasExcludedTool == false {
          var innerGrouping = grouping
          innerGrouping.foldsCompletedTurn = false
          // Parts that must stay in sight leave the fold for the space above its header, in order; calls
          // that show part of the answer go with the final response, under the header.
          var keptParts: [AssistantGroupedPart] = []
          var answerParts: [AssistantGroupedPart] = []
          var foldablePrefix: [ChatMessagePart] = []
          for (idx, part) in prefixParts.enumerated() {
            if case .data(let data) = part, grouping.alwaysVisibleDataTypes.contains(data.type) {
              keptParts.append(.init(
                id: "part-\(idx + indexOffset)",
                kind: .data(type: data.type, id: data.id, value: data.data)
              ))
            } else if case .tool(let tool) = part, grouping.answerToolNames.contains(tool.toolName) {
              answerParts.append(.init(id: "part-\(idx + indexOffset)", kind: .tool(tool)))
            } else {
              foldablePrefix.append(part)
            }
          }
          let foldedParts = group(
            foldablePrefix,
            grouping: innerGrouping,
            showsReasoning: showsReasoning,
            excludedToolNames: excludedToolNames
          )
          if foldedParts.isEmpty == false {
            // Numbered from where the final response starts, so its parts keep the identities they had
            // while the turn was live, and never share one with a kept part.
            let suffixParts = group(
              Array(parts[finalResponseStartIndex...]),
              grouping: innerGrouping,
              showsReasoning: showsReasoning,
              excludedToolNames: excludedToolNames,
              indexOffset: finalResponseStartIndex
            )
            return keptParts + [.init(id: "turn-fold", kind: .turnFold(foldedParts))] + answerParts + suffixParts
          }
        }
      }
    }

    var result: [AssistantGroupedPart] = []
    var fileBuffer: [FileAttachment] = []
    var fileGroupIndex = 0

    enum BufferedEntry {
      case tool(idx: Int, tool: ChatToolPart)
      case reasoning(idx: Int, id: String, text: String, isStreaming: Bool)

      var partIndex: Int {
        switch self {
        case .tool(let idx, _), .reasoning(let idx, _, _, _): return idx
        }
      }

      var isLive: Bool {
        switch self {
        case .tool(_, let tool):
          return ToolWorkPresentation.isLoading(tool.state)
        case .reasoning(_, _, _, let isStreaming):
          return isStreaming
        }
      }
    }

    var workBuffer: [BufferedEntry] = []

    func flushFiles() {
      guard fileBuffer.isEmpty == false else { return }
      result.append(.init(id: "files-\(fileGroupIndex)", kind: .fileGroup(fileBuffer)))
      fileGroupIndex += 1
      fileBuffer.removeAll(keepingCapacity: true)
    }

    func emitIndividual(_ entries: [BufferedEntry]) {
      for entry in entries {
        switch entry {
        case .tool(let idx, let tool):
          result.append(.init(id: "part-\(idx + indexOffset)", kind: .tool(tool)))
        case .reasoning(let idx, _, let text, let isStreaming):
          result.append(.init(id: "part-\(idx + indexOffset)", kind: .reasoning(text, isStreaming: isStreaming)))
        }
      }
    }

    func flushWork() {
      guard let first = workBuffer.first else { return }
      let toolCount = workBuffer.reduce(0) { count, entry in
        if case .tool = entry { return count + 1 }
        return count
      }
      let isLiveTurnBuffer = grouping?.foldsCompletedTurn == true && workBuffer.contains(where: \.isLive)
      if let grouping, (toolCount >= grouping.minimumCount || isLiveTurnBuffer) {
        let items: [WorkLogItem] = workBuffer.compactMap { entry in
          switch entry {
          case .tool(_, let tool):
            return .tool(tool)
          case .reasoning(_, let id, let text, let isStreaming):
            return showsReasoning ? .reasoning(id: id, text: text, isStreaming: isStreaming) : nil
          }
        }
        if items.isEmpty == false {
          result.append(.init(id: "tools-\(first.partIndex + indexOffset)", kind: .workGroup(items)))
        }
      } else {
        emitIndividual(workBuffer)
      }
      workBuffer.removeAll(keepingCapacity: true)
    }

    func lastBufferedTool() -> ChatToolPart? {
      for entry in workBuffer.reversed() {
        if case .tool(_, let tool) = entry { return tool }
      }
      return nil
    }

    for (idx, part) in parts.enumerated() {
      switch part {
      case .stepStart:
        // Step boundaries are transparent to consecutive tool work-logs so multi-step
        // coding turns fold seamlessly across agent loop iterations.
        continue

      case .file(let file):
        flushWork()
        fileBuffer.append(.init(id: "file-\(idx)", filename: file.filename, mediaType: file.mediaType))

      case .tool(let tool):
        flushFiles()
        // Never hide pending/responded approvals or excluded host-rendered tools inside a collapsed group.
        if ToolWorkPresentation.isAwaitingApproval(tool.state)
          || ToolWorkPresentation.approvalResponseLabel(tool.state) != nil
          || excludedToolNames.contains(tool.toolName) {
          flushWork()
          result.append(.init(id: "part-\(idx + indexOffset)", kind: .tool(tool)))
          continue
        }
        if let grouping {
          if let previousTool = lastBufferedTool() {
            if grouping.canGroup(previousTool, tool) {
              workBuffer.append(.tool(idx: idx, tool: tool))
            } else {
              flushWork()
              workBuffer.append(.tool(idx: idx, tool: tool))
            }
          } else {
            // Either buffer is empty or only contains leading reasoning when includesReasoning is enabled.
            workBuffer.append(.tool(idx: idx, tool: tool))
          }
        } else {
          flushWork()
          result.append(.init(id: "part-\(idx + indexOffset)", kind: .tool(tool)))
        }

      case .reasoning(let reasoning):
        flushFiles()
        let hasLaterNonReasoning = parts[(idx + 1)...].contains { nextPart in
          switch nextPart {
          case .reasoning, .stepStart, .data, .file:
            return false
          default:
            return true
          }
        }
        let isStreaming = reasoning.state == .streaming && hasLaterNonReasoning == false
        if let grouping, grouping.includesReasoning {
          workBuffer.append(.reasoning(idx: idx, id: reasoning.id, text: reasoning.text, isStreaming: isStreaming))
        } else {
          flushWork()
          result.append(.init(id: "part-\(idx + indexOffset)", kind: .reasoning(reasoning.text, isStreaming: isStreaming)))
        }

      case .text(let text):
        // Mid-turn text is always preserved outside work groups.
        flushFiles()
        flushWork()
        guard text.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false else { continue }
        result.append(.init(id: "part-\(idx + indexOffset)", kind: .text(text.text)))

      case .sourceURL(let source):
        flushFiles()
        flushWork()
        result.append(.init(id: "part-\(idx + indexOffset)", kind: .sourceURL(url: source.url, title: source.title)))

      case .sourceDocument(let doc):
        flushFiles()
        flushWork()
        result.append(.init(id: "part-\(idx + indexOffset)", kind: .sourceDocument(title: doc.title, filename: doc.filename, mediaType: doc.mediaType)))

      case .data(let data):
        flushFiles()
        flushWork()
        result.append(.init(id: "part-\(idx + indexOffset)", kind: .data(type: data.type, id: data.id, value: data.data)))
      }
    }

    flushFiles()
    flushWork()
    return result
  }
}

private func toolApprovalID(_ tool: ChatToolPart) -> String? {
  if let approval = tool.approval {
    return approval.id
  }
  switch tool.state {
  case .approvalRequested(let approvalID):
    return approvalID
  case .approvalResponded(let approvalID, _, _):
    return approvalID
  case .outputDenied(let approvalID, _):
    return approvalID
  default:
    return nil
  }
}

private func toolIsLoading(_ state: ChatToolPart.State) -> Bool {
  switch state {
  case .inputStreaming, .inputAvailable:
    return true
  default:
    return false
  }
}
