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
  var icon: Image = Image(systemName: "wrench.and.screwdriver")
  /// Replaces the collapsed header label when provided by the host app.
  var header: ToolGroupHeaderRenderer?
  let toolChildView: (ChatToolPart) -> AnyView
  let reasoningTextView: (String) -> AnyView

  @Environment(\.chatTheme) private var chatTheme
  @Environment(\.assistantMessageToolSummaryProvider) private var summaryProvider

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
      DisclosureGroup(isExpanded: $isExpanded) {
        expandedChildren
          .padding(.top, 8)
      } label: {
        header(tools, resolvedStrings)
      }
    } else {
      switch chatTheme.tool.style {
      case .compact:
        compactBody
      case .card:
        cardBody
      }
    }
  }

  // MARK: - Compact Work-Log Style (Default)

  private var compactBody: some View {
    let groupSummary = ToolWorkPresentation.summarizeGroup(
      items: items,
      toolStatusStrings: toolStatusStrings,
      defaultStatusStrings: defaultStatusStrings,
      provider: summaryProvider
    )

    if groupSummary.isLoading, let liveItem = ToolWorkPresentation.activeLiveItem(in: items) {
      let liveHeader = resolveLiveHeader(for: liveItem, totalCount: items.count)
      return AnyView(
        WorkLogRow(
          iconName: liveHeader.iconName,
          action: liveHeader.action,
          detail: liveHeader.detail,
          usesMonospaceDetail: liveHeader.usesMonospaceDetail,
          prefersMiddleTruncation: liveHeader.prefersMiddleTruncation,
          trailingBadge: items.count > 1 ? "\(items.count)" : nil,
          isLoading: true,
          isError: groupSummary.hasFailure,
          isExpandable: true,
          isExpanded: isExpanded,
          onToggle: { isExpanded.toggle() }
        ) {
          expandedChildren
        }
      )
    }

    return AnyView(
      WorkLogRow(
        iconName: groupSummary.iconName,
        action: groupSummary.label,
        isLoading: false,
        isError: groupSummary.hasFailure,
        isExpandable: true,
        isExpanded: isExpanded,
        onToggle: { isExpanded.toggle() }
      ) {
        expandedChildren
      }
    )
  }

  // MARK: - Legacy Card Style

  private var cardBody: some View {
    let groupSummary = ToolWorkPresentation.summarizeGroup(
      items: items,
      toolStatusStrings: toolStatusStrings,
      defaultStatusStrings: defaultStatusStrings,
      provider: summaryProvider
    )

    return DisclosureGroup(isExpanded: $isExpanded) {
      expandedChildren
        .padding(.top, 10)
    } label: {
      HStack(spacing: 10) {
        icon
        Text(groupSummary.label)
          .font(.subheadline.weight(.medium))
        CountBadge(count: tools.count)
        Spacer()
      }
    }
    .padding(12)
    .glassSurface(cornerRadius: 16, interactive: false, tint: groupSummary.hasFailure ? Color.red.opacity(0.10) : nil)
  }

  // MARK: - Expanded Children

  @ViewBuilder
  private var expandedChildren: some View {
    let rowSpacing: CGFloat = chatTheme.tool.style == .compact ? 2 : 12
    let listContent = VStack(alignment: .leading, spacing: rowSpacing) {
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

    if chatTheme.tool.style == .compact && items.count > maxUnscrolledRows {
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

  private struct LiveHeader {
    let iconName: String
    let action: String
    let detail: String?
    let usesMonospaceDetail: Bool
    let prefersMiddleTruncation: Bool
  }

  private func resolveLiveHeader(for item: WorkLogItem, totalCount: Int) -> LiveHeader {
    switch item {
    case .tool(let tool):
      let summary = ToolWorkPresentation.summarize(
        tool: tool,
        statusStrings: toolStatusStrings[tool.toolName],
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

private struct CountBadge: View {
  let count: Int

  var body: some View {
    Text("\(count)")
      .font(.caption2.weight(.semibold))
      .monospacedDigit()
      .foregroundStyle(.secondary)
      .padding(.horizontal, 7)
      .padding(.vertical, 2)
      .background(.quaternary, in: Capsule())
  }
}
