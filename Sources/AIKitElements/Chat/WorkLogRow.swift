import SwiftUI
import Shimmer

/// Flat, vertically compact work-log row modeled after T3 Code's `WorkLogRow` / `WorkLogButton`.
///
/// Uses SwiftUI's native `DisclosureGroup` when expandable (matching `ChatSecondaryDisclosureGroup`
/// and `ToolPartReasoningView`) so expand/collapse transitions stay smooth inside self-sizing
/// collection view cells, with flat top-level alignment even when nested.
struct WorkLogRow<DetailContent: View>: View {
  let iconName: String
  var customIcon: Image? = nil
  let action: String
  var detail: String? = nil
  var usesMonospaceDetail: Bool = false
  var prefersMiddleTruncation: Bool = false
  var trailingBadge: String? = nil
  var isLoading: Bool = false
  var isError: Bool = false
  var isExpandable: Bool = false
  var isExpanded: Bool = false
  /// Stable identity of the active live step (e.g. a tool call ID) when streaming.
  /// Changing this value triggers an upward slide-and-fade transition between steps.
  var transitionID: String? = nil
  var accessibilitySummary: String? = nil
  var onToggle: (() -> Void)? = nil
  @ViewBuilder var detailContent: () -> DetailContent

  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.assistantMessageToolIconResolver) private var iconResolver
  @Environment(\.chatTheme) private var chatTheme
  @Environment(\.conversationWillResizeRow) private var willResizeRow

  @State private var displayedHeader: HeaderSnapshot

  private struct HeaderSnapshot: Equatable {
    var transitionID: String?
    var iconName: String
    var action: String
    var detail: String?
    var usesMonospaceDetail: Bool
    var prefersMiddleTruncation: Bool
    var trailingBadge: String?
    var isLoading: Bool
    var isError: Bool
  }

  init(
    iconName: String,
    customIcon: Image? = nil,
    action: String,
    detail: String? = nil,
    usesMonospaceDetail: Bool = false,
    prefersMiddleTruncation: Bool = false,
    trailingBadge: String? = nil,
    isLoading: Bool = false,
    isError: Bool = false,
    isExpandable: Bool = false,
    isExpanded: Bool = false,
    transitionID: String? = nil,
    accessibilitySummary: String? = nil,
    onToggle: (() -> Void)? = nil,
    @ViewBuilder detailContent: @escaping () -> DetailContent
  ) {
    self.iconName = iconName
    self.customIcon = customIcon
    self.action = action
    self.detail = detail
    self.usesMonospaceDetail = usesMonospaceDetail
    self.prefersMiddleTruncation = prefersMiddleTruncation
    self.trailingBadge = trailingBadge
    self.isLoading = isLoading
    self.isError = isError
    self.isExpandable = isExpandable
    self.isExpanded = isExpanded
    self.transitionID = transitionID
    self.accessibilitySummary = accessibilitySummary
    self.onToggle = onToggle
    self.detailContent = detailContent
    self._displayedHeader = State(initialValue: HeaderSnapshot(
      transitionID: transitionID,
      iconName: iconName,
      action: action,
      detail: detail,
      usesMonospaceDetail: usesMonospaceDetail,
      prefersMiddleTruncation: prefersMiddleTruncation,
      trailingBadge: trailingBadge,
      isLoading: isLoading,
      isError: isError
    ))
  }

  private var currentHeader: HeaderSnapshot {
    HeaderSnapshot(
      transitionID: transitionID,
      iconName: iconName,
      action: action,
      detail: detail,
      usesMonospaceDetail: usesMonospaceDetail,
      prefersMiddleTruncation: prefersMiddleTruncation,
      trailingBadge: trailingBadge,
      isLoading: isLoading,
      isError: isError
    )
  }

  private var isExpandedBinding: Binding<Bool> {
    Binding(
      get: { isExpanded },
      set: { newValue in
        guard newValue != isExpanded else { return }
        willResizeRow()
        onToggle?()
      }
    )
  }

  var body: some View {
    Group {
      if isExpandable, onToggle != nil {
        DisclosureGroup(isExpanded: isExpandedBinding) {
          detailContent()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 6)
        } label: {
          headerLine
        }
        .disclosureGroupStyle(FlatWorkDisclosureStyle(inlineChevron: false))
      } else {
        VStack(alignment: .leading, spacing: 0) {
          headerLine
            .accessibilityElement(children: .combine)
            .accessibilityLabel(resolvedAccessibilityLabel)

          if isExpanded {
            detailContent()
              .frame(maxWidth: .infinity, alignment: .leading)
              .padding(.top, 6)
          }
        }
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .onChange(of: currentHeader) { _, next in
      // Update immediately when staying on the same step or when not animating between live steps.
      if next.transitionID == nil || displayedHeader.transitionID == nil || next.transitionID == displayedHeader.transitionID {
        displayedHeader = next
      }
    }
    .task(id: currentHeader.transitionID) {
      let next = currentHeader
      guard next.transitionID != nil, next.transitionID != displayedHeader.transitionID else { return }
      if reduceMotion {
        displayedHeader = next
      } else {
        withAnimation(.easeOut(duration: 0.16)) {
          displayedHeader = next
        }
      }
    }
  }

  private var headerLine: some View {
    HStack(spacing: 6) {
      ZStack(alignment: .leading) {
        headerContent(for: displayedHeader)
          .id(displayedHeader.transitionID ?? "static")
          .transition(headerSwapTransition)
      }
      .frame(maxWidth: .infinity, alignment: .leading)

      if let badge = displayedHeader.trailingBadge, badge.isEmpty == false {
        Text(badge)
          .font(.caption.weight(.medium))
          .monospacedDigit()
          .foregroundStyle(.tertiary)
          .contentTransition(.numericText())
      }
    }
    .frame(minHeight: rowMinHeight)
  }

  private func headerContent(for snapshot: HeaderSnapshot) -> some View {
    HStack(spacing: 6) {
      (customIcon ?? iconResolver?(snapshot.iconName) ?? Image(systemName: snapshot.iconName))
        .font(.system(size: 15, weight: .medium))
        .foregroundStyle(tintsFailure(snapshot) ? Color.red : Color.secondary.opacity(0.85))
        .frame(width: 20, alignment: .center)

      labelContent(for: snapshot)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  @ViewBuilder
  private func labelContent(for snapshot: HeaderSnapshot) -> some View {
    let baseText = HStack(spacing: 5) {
      Text(snapshot.action)
        .font(.body.weight(tintsFailure(snapshot) ? .medium : .regular))
        .foregroundStyle(tintsFailure(snapshot) ? Color.red : Color.secondary)
        .lineLimit(1)
        .truncationMode(.tail)
        .layoutPriority(snapshot.detail == nil ? 0 : 1)

      if let detail = snapshot.detail, detail.isEmpty == false {
        Text(detail)
          .font(snapshot.usesMonospaceDetail ? .system(.body, design: .monospaced) : .body)
          .foregroundStyle(tintsFailure(snapshot) ? Color.red.opacity(0.8) : Color.secondary.opacity(0.75))
          .lineLimit(1)
          .truncationMode(snapshot.prefersMiddleTruncation ? .middle : .tail)
      }
    }

    if snapshot.isLoading && reduceMotion == false {
      ZStack(alignment: .leading) {
        baseText
        baseText
          .foregroundStyle(shimmerHighlightColor)
          .shimmering()
          .accessibilityHidden(true)
      }
    } else {
      baseText
    }
  }

  /// A failure is red unless the theme draws failures in the row's usual colors.
  private func tintsFailure(_ snapshot: HeaderSnapshot) -> Bool {
    snapshot.isError && chatTheme.tool.failureStyle == .destructive
  }

  /// The next tool's line fades in as the last one fades out, both drifting up a few points. Nothing clips
  /// them, so the outgoing line never disappears behind an edge.
  private var headerSwapTransition: AnyTransition {
    if reduceMotion {
      return .opacity
    }
    return .asymmetric(
      insertion: .offset(y: 4).combined(with: .opacity),
      removal: .offset(y: -4).combined(with: .opacity)
    )
  }

  private var rowMinHeight: CGFloat {
    #if os(iOS)
    28
    #else
    24
    #endif
  }

  private var resolvedAccessibilityLabel: String {
    if let accessibilitySummary { return accessibilitySummary }
    if let detail, detail.isEmpty == false {
      return "\(action) \(detail)"
    }
    return action
  }

  private var shimmerHighlightColor: Color {
    switch colorScheme {
    case .dark:
      return Color.white.opacity(0.95)
    case .light:
      return Color.black.opacity(0.32)
    @unknown default:
      return Color.white.opacity(0.95)
    }
  }
}

extension WorkLogRow where DetailContent == EmptyView {
  init(
    iconName: String,
    customIcon: Image? = nil,
    action: String,
    detail: String? = nil,
    usesMonospaceDetail: Bool = false,
    prefersMiddleTruncation: Bool = false,
    trailingBadge: String? = nil,
    isLoading: Bool = false,
    isError: Bool = false,
    isExpandable: Bool = false,
    isExpanded: Bool = false,
    transitionID: String? = nil,
    accessibilitySummary: String? = nil,
    onToggle: (() -> Void)? = nil
  ) {
    self.init(
      iconName: iconName,
      customIcon: customIcon,
      action: action,
      detail: detail,
      usesMonospaceDetail: usesMonospaceDetail,
      prefersMiddleTruncation: prefersMiddleTruncation,
      trailingBadge: trailingBadge,
      isLoading: isLoading,
      isError: isError,
      isExpandable: isExpandable,
      isExpanded: isExpanded,
      transitionID: transitionID,
      accessibilitySummary: accessibilitySummary,
      onToggle: onToggle
    ) {
      EmptyView()
    }
  }
}

/// T3 Code–style turn fold header (`Worked for 1m 15s >` above a hairline divider) that
/// collapses all intermediate work, reasoning, and commentary of a completed turn and
/// leaves only the final response visible until expanded.
struct TurnWorkFoldView<Label: View, Content: View>: View {
  /// As tall as a line of the reply, with nothing under it.
  var isPlain = false
  @ViewBuilder let label: () -> Label
  @ViewBuilder let content: () -> Content

  @Environment(\.conversationWillResizeRow) private var willResizeRow
  @State private var isExpanded = false

  var body: some View {
    DisclosureGroup(isExpanded: Binding(
      get: { isExpanded },
      set: { expanded in
        willResizeRow()
        isExpanded = expanded
      }
    )) {
      content()
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, isPlain ? 12 : 10)
    } label: {
      label()
    }
    .disclosureGroupStyle(FlatWorkDisclosureStyle(inlineChevron: true, showsHeaderDivider: isPlain == false, isPlain: isPlain))
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

extension TurnWorkFoldView {
  init(label: String, isPlain: Bool = false, @ViewBuilder content: @escaping () -> Content) where Label == AnyView {
    self.init(isPlain: isPlain, label: {
      AnyView(Text(label)
        .font(.body)
        .monospacedDigit()
        .foregroundStyle(.secondary)
        // The seconds run on; they don't fade over one another.
        .id(isPlain ? label : nil)
        .transition(.identity))
    }, content: content)
  }
}

private struct FlatWorkDisclosureStyle: DisclosureGroupStyle {
  let inlineChevron: Bool
  var showsHeaderDivider: Bool = false
  var isPlain = false

  func makeBody(configuration: Configuration) -> some View {
    FlatWorkDisclosure(
      configuration: configuration,
      inlineChevron: inlineChevron,
      showsHeaderDivider: showsHeaderDivider,
      isPlain: isPlain
    )
  }
}

private struct FlatWorkDisclosure: View {
  let configuration: DisclosureGroupStyleConfiguration
  let inlineChevron: Bool
  let showsHeaderDivider: Bool
  let isPlain: Bool

  @Environment(\.displayScale) private var displayScale
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  #if os(macOS)
  @State private var isHovered = false
  #endif

  var body: some View {
    let hairline = max(1 / max(displayScale, 1), 0.5)

    VStack(alignment: .leading, spacing: 0) {
      Button {
        setExpanded(configuration.isExpanded == false)
      } label: {
        HStack(spacing: inlineChevron && isPlain == false ? 5 : 6) {
          configuration.label
          if inlineChevron == false {
            Spacer(minLength: 0)
          }
          Image(systemName: "chevron.right")
            .font(.system(size: inlineChevron ? 12 : 11, weight: .semibold))
            .foregroundStyle(chevronStyle)
            .rotationEffect(.degrees(configuration.isExpanded ? 90 : 0))
            .animation(reduceMotion ? .none : .smooth(duration: 0.22), value: configuration.isExpanded)
            .accessibilityHidden(true)
          if inlineChevron {
            Spacer(minLength: 0)
          }
        }
        .frame(minHeight: isPlain ? 22 : 28)
        .contentShape(Rectangle().inset(by: isPlain ? -11 : 0))
      }
      .buttonStyle(.plain)
      .accessibilityValue(configuration.isExpanded ? "Expanded" : "Collapsed")
      #if os(macOS)
      // The pointer over a header brings its chevron forward; with the header focused, the arrow keys
      // open and close it as they do a row of an outline.
      .onHover { isHovered = $0 }
      .onKeyPress(.rightArrow) {
        guard configuration.isExpanded == false else { return .ignored }
        setExpanded(true)
        return .handled
      }
      .onKeyPress(.leftArrow) {
        guard configuration.isExpanded else { return .ignored }
        setExpanded(false)
        return .handled
      }
      #endif

      if showsHeaderDivider {
        Rectangle()
          .fill(Color.primary.opacity(0.10))
          .frame(height: hairline)
          .padding(.top, 8)
      }

      SmoothDisclosureReveal(isExpanded: configuration.isExpanded) {
        configuration.content
      }
    }
  }

  private var chevronStyle: HierarchicalShapeStyle {
    #if os(macOS)
    isHovered ? .secondary : .tertiary
    #else
    .tertiary
    #endif
  }

  private func setExpanded(_ expanded: Bool) {
    // Keep the disclosure toggle transaction un-animated at the outer VStack level so
    // UIHostingController cells never apply a center-origin ±ΔH/2 position tween to the
    // header; the reveal height, opacity, and chevron animate explicitly below.
    var transaction = Transaction()
    transaction.disablesAnimations = true
    withTransaction(transaction) {
      configuration.isExpanded = expanded
    }
  }
}

private struct SmoothDisclosureReveal<Content: View>: View {
  let isExpanded: Bool
  @ViewBuilder let content: () -> Content

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var isMounted: Bool
  @State private var progress: CGFloat

  init(isExpanded: Bool, @ViewBuilder content: @escaping () -> Content) {
    self.isExpanded = isExpanded
    self.content = content
    self._isMounted = State(initialValue: isExpanded)
    self._progress = State(initialValue: isExpanded ? 1 : 0)
  }

  var body: some View {
    Group {
      if isMounted {
        VerticalRevealLayout(progress: progress) {
          content()
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .clipped()
        .opacity(Double(progress))
        .animation(reduceMotion ? .none : .smooth(duration: 0.24), value: progress)
      }
    }
    .onChange(of: isExpanded) { _, expanded in
      if reduceMotion {
        isMounted = expanded
        progress = expanded ? 1 : 0
        return
      }
      if expanded {
        if isMounted == false {
          progress = 0
          isMounted = true
        } else {
          progress = 1
        }
      } else {
        progress = 0
      }
    }
    .task(id: isExpanded) {
      guard reduceMotion == false else { return }
      if isExpanded {
        guard progress < 1 else { return }
        // Yield one tick so the freshly mounted layout starts cleanly from progress = 0.
        await Task.yield()
        guard Task.isCancelled == false, isExpanded else { return }
        progress = 1
      } else {
        guard isMounted else { return }
        try? await Task.sleep(for: .milliseconds(250))
        guard Task.isCancelled == false, isExpanded == false else { return }
        isMounted = false
      }
    }
  }
}

struct VerticalRevealLayout: Layout {
  var progress: CGFloat

  var animatableData: CGFloat {
    get { progress }
    set { progress = newValue }
  }

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    guard let child = subviews.first else { return .zero }
    let ideal = child.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
    let width = proposal.width ?? ideal.width
    let clamped = min(max(progress, 0), 1)
    return CGSize(width: width, height: ideal.height * clamped)
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    guard let child = subviews.first else { return }
    child.place(
      at: bounds.origin,
      anchor: .topLeading,
      proposal: ProposedViewSize(width: bounds.width, height: nil)
    )
  }
}
