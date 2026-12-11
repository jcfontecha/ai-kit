import SwiftUI
import Shimmer

public extension View {
  /// A light band that sweeps across the view while `isActive`, the way the work log marks a step
  /// still running. Off under Reduce Motion.
  func workingShimmer(_ isActive: Bool = true) -> some View {
    modifier(WorkingShimmerModifier(isActive: isActive))
  }
}

private struct WorkingShimmerModifier: ViewModifier {
  let isActive: Bool

  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  func body(content: Content) -> some View {
    if isActive && reduceMotion == false {
      content.overlay {
        content
          .foregroundStyle(highlightColor)
          .shimmering()
          .accessibilityHidden(true)
      }
    } else {
      content
    }
  }

  private var highlightColor: Color {
    colorScheme == .dark ? .white.opacity(0.95) : .black.opacity(0.32)
  }
}
