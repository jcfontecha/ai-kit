import SwiftUI
import AIKit

/// Collapsed representation of a run of consecutive work-log items (tool calls and optionally
/// interleaved reasoning traces), modeled after T3 Code's `TimelineWorkGroupRows`.
///
/// - While actively streaming, displays the live step with shimmer and step counter.
/// - When completed and collapsed, summarizes the run into one scannable line
///   (e.g. "Read 3 files, ran 2 commands" or "Found exercises · 8").
/// - When expanded, reveals a tight vertical stack of compact rows (capped with an
///   internal scroll container + edge fades for long runs).
struct ToolGroupPartView: View {
  let items: [WorkLogItem]
  let toolStatusStrings: [String: ToolStatusStrings]
  let defaultStatusStrings: ToolStatusStrings
  /// Replaces the collapsed header label when provided by the host app.
  var header: ToolGroupHeaderRenderer?
  let toolChildView: (ChatToolPart) -> AnyView
  let reasoningTextView: (String) -> AnyView

  @Environment(\.assistantMessageToolSummaryProvider) private var summaryProvider
  @Environment(\.assistantMessageWorkGroupSummaryProvider) private var groupSummaryProvider
  @Environment(\.conversationWillResizeRow) private var willResizeRow

  @State private var isExpanded = false
  @State private var showTopFade = false
  @State private var showBottomFade = false

  private let maxUnscrolledRows = 8
  private let expandedScrollMaxHeight: CGFloat = 264

  private var tools: [ChatToolPart] {
    items.compactMap { item in
      guard case .tool(let tool) = item else { return nil }
      return tool
    }
  }

  var body: some View {
    if let header {
      let resolvedStrings = toolStatusStrings[tools.first?.toolName ?? ""] ?? defaultStatusStrings
      DisclosureGroup(isExpanded: Binding(
        get: { isExpanded },
        set: { expanded in
          willResizeRow()
          isExpanded = expanded
        }
      )) {
        expandedChildren
          .padding(.top, 8)
      } label: {
        header(tools, resolvedStrings)
      }
    } else {
      compactBody
    }
  }

  private var compactBody: some View {
    let groupSummary = groupSummaryProvider?(items) ?? ToolWorkPresentation.summarizeGroup(
      items: items,
      toolStatusStrings: toolStatusStrings,
      defaultStatusStrings: defaultStatusStrings,
      provider: summaryProvider
    )
    let liveItem = groupSummary.isLoading ? ToolWorkPresentation.activeLiveItem(in: items) : nil
    let liveHeader = liveItem.map { resolveLiveHeader(for: $0) }

    return WorkLogRow(
      iconName: liveHeader?.iconName ?? groupSummary.iconName,
      action: liveHeader?.action ?? groupSummary.label,
      detail: liveHeader?.detail,
      usesMonospaceDetail: liveHeader?.usesMonospaceDetail ?? false,
      prefersMiddleTruncation: liveHeader?.prefersMiddleTruncation ?? false,
      trailingBadge: liveItem != nil && items.count > 1 ? "\(items.count)" : nil,
      isLoading: liveItem != nil,
      isError: groupSummary.hasFailure,
      isExpandable: true,
      isExpanded: isExpanded,
      transitionID: liveItem?.id,
      onToggle: { isExpanded.toggle() }
    ) {
      expandedChildren
    }
  }

  @ViewBuilder
  private var expandedChildren: some View {
    let listContent = VStack(alignment: .leading, spacing: 2) {
      ForEach(items) { item in
        switch item {
        case .tool(let tool):
          toolChildView(tool)
        case .reasoning(_, let text, let isStreaming):
          FoldedReasoningRow(text: text, isStreaming: isStreaming) {
            reasoningTextView(text)
          }
        }
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)

    if scrollsExpandedRows {
      ScrollView(.vertical, showsIndicators: true) {
        listContent
          .padding(.vertical, 2)
      }
      .frame(maxHeight: expandedScrollMaxHeight)
      .onScrollGeometryChange(for: VerticalScrollEdgeState.self) { geometry in
        let maxOffset = max(0, geometry.contentSize.height - geometry.containerSize.height)
        return VerticalScrollEdgeState(
          top: geometry.contentOffset.y > 2,
          bottom: maxOffset - geometry.contentOffset.y > 2
        )
      } action: { _, edges in
        showTopFade = edges.top
        showBottomFade = edges.bottom
      }
      .mask {
        VStack(spacing: 0) {
          if showTopFade {
            LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
              .frame(height: 14)
          }
          Rectangle().fill(.black)
          if showBottomFade {
            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
              .frame(height: 14)
          }
        }
      }
    } else {
      listContent
    }
  }

  /// A long run scrolls inside a capped frame on iOS. On macOS it opens to its full height: the conversation
  /// already scrolls, and a scroll view inside it would take the wheel and trap the rows' details in 264 pt.
  private var scrollsExpandedRows: Bool {
    #if os(macOS)
    false
    #else
    items.count > maxUnscrolledRows
    #endif
  }

  private struct LiveHeader {
    let iconName: String
    let action: String
    let detail: String?
    let usesMonospaceDetail: Bool
    let prefersMiddleTruncation: Bool
  }

  private func resolveLiveHeader(for item: WorkLogItem) -> LiveHeader {
    switch item {
    case .tool(let tool):
      let resolvedStrings = toolStatusStrings[tool.toolName] ?? defaultStatusStrings
      let summary = ToolWorkPresentation.summarize(
        tool: tool,
        statusStrings: resolvedStrings,
        provider: summaryProvider
      )
      return LiveHeader(
        iconName: summary.iconName,
        action: summary.action,
        detail: summary.detail,
        usesMonospaceDetail: summary.usesMonospaceDetail,
        prefersMiddleTruncation: summary.prefersMiddleTruncation
      )
    case .reasoning(_, let text, let isStreaming):
      let preview = ToolWorkPresentation.compactReasoningPreview(text)
      return LiveHeader(
        iconName: "brain",
        action: isStreaming ? "Thinking" : "Thought",
        detail: preview.isEmpty ? nil : preview,
        usesMonospaceDetail: false,
        prefersMiddleTruncation: false
      )
    }
  }
}

private struct FoldedReasoningRow<Content: View>: View {
  let text: String
  let isStreaming: Bool
  @ViewBuilder let content: () -> Content

  @State private var isExpanded = false

  var body: some View {
    let preview = ToolWorkPresentation.compactReasoningPreview(text)
    let hasBody = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false

    WorkLogRow(
      iconName: "brain",
      action: isStreaming ? "Thinking" : "Thought",
      detail: preview.isEmpty ? nil : preview,
      isLoading: isStreaming,
      isExpandable: hasBody,
      isExpanded: isExpanded,
      onToggle: { isExpanded.toggle() }
    ) {
      content()
        .frame(maxWidth: .infinity, alignment: .leading)
        .opacity(0.92)
    }
  }
}

private struct VerticalScrollEdgeState: Equatable {
  let top: Bool
  let bottom: Bool
}
