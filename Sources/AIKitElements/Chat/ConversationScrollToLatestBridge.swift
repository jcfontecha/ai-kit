import SwiftUI

// Internal bridge between `Conversation` (child) and `ChatComposerModifier` (parent):
// - Preference flows up: whether the conversation is "at latest" (to show/hide the arrow).
// - Environment flows down: a trigger the parent can bump to request a programmatic scroll-to-latest.

// Only the `Conversation` reports a position; every other subtree between it and
// the composer — a host's empty-state overlay, an error banner in a
// `safeAreaInset` — contributes the default. Last-writer-wins let any of those
// siblings overwrite the conversation's `false` with that default, and the arrow
// never appeared. `&&` makes the value order-independent: off the end wins, and a
// subtree with nothing to say leaves it alone.
struct ConversationIsAtLatestForScrollButtonPreferenceKey: PreferenceKey {
  static let defaultValue: Bool = true
  static func reduce(value: inout Bool, nextValue: () -> Bool) {
    value = value && nextValue()
  }
}

private struct ConversationScrollToLatestRequestKey: EnvironmentKey {
  static let defaultValue: Binding<Int> = .constant(0)
}

extension EnvironmentValues {
  var conversationScrollToLatestRequest: Binding<Int> {
    get { self[ConversationScrollToLatestRequestKey.self] }
    set { self[ConversationScrollToLatestRequestKey.self] = newValue }
  }
}

extension View {
  func conversationScrollToLatestRequest(_ request: Binding<Int>) -> some View {
    environment(\.conversationScrollToLatestRequest, request)
  }
}

// Called just before a person opens or closes a row by hand: a tool row, a work group, a turn's fold, a
// reasoning trace. On macOS the conversation stops following the bottom first, so the row grows or shrinks
// below the header that was clicked instead of pushing that header up under the pointer. Elsewhere it
// does that only for a turn whose work shows as lines.
struct ConversationWillResizeRowAction: Equatable, Sendable {
  var scroller: ConversationScroller?

  @MainActor func callAsFunction() { scroller?.rowResizeBegan() }

  static func == (lhs: Self, rhs: Self) -> Bool { lhs.scroller === rhs.scroller }
}

private struct ConversationWillResizeRowKey: EnvironmentKey {
  static let defaultValue = ConversationWillResizeRowAction()
}

extension EnvironmentValues {
  var conversationWillResizeRow: ConversationWillResizeRowAction {
    get { self[ConversationWillResizeRowKey.self] }
    set { self[ConversationWillResizeRowKey.self] = newValue }
  }
}
