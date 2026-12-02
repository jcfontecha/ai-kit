import SwiftUI
import Shimmer

/// Flat, vertically compact work-log row modeled after T3 Code's `WorkLogRow` / `WorkLogButton`.
///
/// Renders a fixed-width leading icon slot, single-line verb + muted detail, optional live shimmer,
/// and a subtle disclosure chevron when expandable.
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
  var accessibilitySummary: String? = nil
  var onToggle: (() -> Void)? = nil
  @ViewBuilder var detailContent: () -> DetailContent

  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if isExpandable, let onToggle {
        Button {
          if reduceMotion {
            onToggle()
          } else {
            withAnimation(.snappy(duration: 0.22)) {
              onToggle()
            }
          }
        } label: {
          headerLine
        }
        .buttonStyle(.plain)
        .accessibilityLabel(resolvedAccessibilityLabel)
        .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
      } else {
        headerLine
          .accessibilityElement(children: .combine)
          .accessibilityLabel(resolvedAccessibilityLabel)
      }

      if isExpanded {
        detailContent()
          .padding(.leading, 24)
          .padding(.top, 4)
          .padding(.bottom, 4)
          .overlay(alignment: .leading) {
            Rectangle()
              .fill(Color.primary.opacity(0.08))
              .frame(width: 1)
              .padding(.leading, 8.5)
              .padding(.vertical, 4)
          }
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private var headerLine: some View {
    HStack(spacing: 6) {
      (customIcon ?? Image(systemName: iconName))
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(iconForegroundStyle)
        .frame(width: 18, alignment: .center)

      labelContent
        .frame(maxWidth: .infinity, alignment: .leading)

      if let trailingBadge, trailingBadge.isEmpty == false {
        Text(trailingBadge)
          .font(.caption2.weight(.medium))
          .monospacedDigit()
          .foregroundStyle(.tertiary)
      }

      if isExpandable {
        Image(systemName: "chevron.right")
          .font(.system(size: 10.5, weight: .semibold))
          .foregroundStyle(.tertiary)
          .rotationEffect(.degrees(isExpanded ? 90 : 0))
      }
    }
    .frame(minHeight: rowMinHeight)
    .contentShape(Rectangle())
  }

  @ViewBuilder
  private var labelContent: some View {
    let baseText = HStack(spacing: 5) {
      Text(action)
        .font(.subheadline.weight(isError ? .medium : .regular))
        .foregroundStyle(isError ? Color.red : Color.secondary)
        .lineLimit(1)
        .truncationMode(.tail)
        .layoutPriority(detail == nil ? 0 : 1)

      if let detail, detail.isEmpty == false {
        Text(detail)
          .font(usesMonospaceDetail ? .system(.footnote, design: .monospaced) : .subheadline)
          .foregroundStyle(isError ? Color.red.opacity(0.8) : Color.secondary.opacity(0.75))
          .lineLimit(1)
          .truncationMode(prefersMiddleTruncation ? .middle : .tail)
      }
    }

    if isLoading && reduceMotion == false {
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

  private var iconForegroundStyle: Color {
    if isError { return .red }
    return .secondary.opacity(0.85)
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
    accessibilitySummary: String? = nil,
    onToggle: (() -> Void)? = nil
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
    self.accessibilitySummary = accessibilitySummary
    self.onToggle = onToggle
    self.detailContent = { EmptyView() }
  }
}
