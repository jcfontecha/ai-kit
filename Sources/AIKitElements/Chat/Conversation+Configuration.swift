import SwiftUI

private struct ConversationBottomOverlayHeightKey: EnvironmentKey {
  static let defaultValue: CGFloat = 0
}

private struct ConversationShowsScrollButtonKey: EnvironmentKey {
  static let defaultValue: Bool = false
}

private struct ConversationAnchorsNewUserMessagesToTopKey: EnvironmentKey {
  static let defaultValue: Bool = false
}

private struct ConversationShowsRepliesFromTheirStartKey: EnvironmentKey {
  static let defaultValue = false
}

private struct ConversationScrollsToSentMessagesKey: EnvironmentKey {
  static let defaultValue: Bool = false
}

private struct ConversationDebugOverlayEnabledKey: EnvironmentKey {
  static let defaultValue: Bool = false
}

private struct ConversationTopOverlayHeightKey: EnvironmentKey {
  static let defaultValue: CGFloat = 0
}

private struct ConversationSoftensTopEdgeKey: EnvironmentKey {
  static let defaultValue: Bool = false
}

private struct ConversationPreviousItemPeekKey: EnvironmentKey {
  static let defaultValue: CGFloat = ConversationScrollerConstants.previousItemPeek
}

extension EnvironmentValues {
  var conversationPreviousItemPeek: CGFloat {
    get { self[ConversationPreviousItemPeekKey.self] }
    set { self[ConversationPreviousItemPeekKey.self] = newValue }
  }

  var conversationScrollsToSentMessages: Bool {
    get { self[ConversationScrollsToSentMessagesKey.self] }
    set { self[ConversationScrollsToSentMessagesKey.self] = newValue }
  }

  var conversationSoftensTopEdge: Bool {
    get { self[ConversationSoftensTopEdgeKey.self] }
    set { self[ConversationSoftensTopEdgeKey.self] = newValue }
  }
}

public extension EnvironmentValues {
  var conversationBottomOverlayHeight: CGFloat {
    get { self[ConversationBottomOverlayHeightKey.self] }
    set { self[ConversationBottomOverlayHeightKey.self] = newValue }
  }

  var conversationShowsScrollButton: Bool {
    get { self[ConversationShowsScrollButtonKey.self] }
    set { self[ConversationShowsScrollButtonKey.self] = newValue }
  }

  /// When enabled, sending a new `.user` message scrolls that message to the top of the viewport, leaving space
  /// for the assistant response to stream in below. Once the streamed response overflows, the conversation
  /// switches back to stick-to-bottom behavior.
  var conversationAnchorsNewUserMessagesToTop: Bool {
    get { self[ConversationAnchorsNewUserMessagesToTopKey.self] }
    set { self[ConversationAnchorsNewUserMessagesToTopKey.self] = newValue }
  }

  /// Whether a reply that is taller than the conversation is read from its first line.
  var conversationShowsRepliesFromTheirStart: Bool {
    get { self[ConversationShowsRepliesFromTheirStartKey.self] }
    set { self[ConversationShowsRepliesFromTheirStartKey.self] = newValue }
  }

  /// Debug-only overlay for inspecting/copying scroll state.
  var conversationDebugOverlayEnabled: Bool {
    get { self[ConversationDebugOverlayEnabledKey.self] }
    set { self[ConversationDebugOverlayEnabledKey.self] = newValue }
  }

  /// Height of any top overlay that visually covers the Conversation scroll viewport (e.g. a custom nav header).
  /// Used to align the newest user message right below that overlay when `conversationAnchorsNewUserMessagesToTop`
  /// is enabled.
  var conversationTopOverlayHeight: CGFloat {
    get { self[ConversationTopOverlayHeightKey.self] }
    set { self[ConversationTopOverlayHeightKey.self] = newValue }
  }
}

public extension View {
  func conversationBottomOverlayHeight(_ height: CGFloat) -> some View {
    environment(\.conversationBottomOverlayHeight, height)
  }

  func conversationShowsScrollToLatestButton(_ shows: Bool) -> some View {
    environment(\.conversationShowsScrollButton, shows)
  }

  /// Scrolls a message to the top as it is sent, with room below it for the reply.
  /// - Parameter peek: How much of the conversation before it stays in view above it. A short sheet has none to spare.
  func conversationAnchorsNewUserMessagesToTop(_ enabled: Bool, peek: CGFloat = 64) -> some View {
    environment(\.conversationAnchorsNewUserMessagesToTop, enabled)
      .environment(\.conversationPreviousItemPeek, peek)
  }

  /// Takes a reader who is further up to the end when they send a message. Without it they stay where they are. A message
  /// that is scrolled to the top (`conversationAnchorsNewUserMessagesToTop(_:peek:)`) still is.
  func conversationScrollsToSentMessages(_ scrolls: Bool = true) -> some View {
    environment(\.conversationScrollsToSentMessages, scrolls)
  }

  /// Keeps the first line of the last reply in view on iPhone and iPad, for a conversation too short to show all of it.
  /// The conversation follows the turn as it works, and the words as they come, until their first line is at the top.
  /// When the turn goes back to work below its words, the conversation follows that again. Without it a conversation
  /// that follows its end shows the end of a long reply.
  func conversationShowsRepliesFromTheirStart(_ shows: Bool = true) -> some View {
    environment(\.conversationShowsRepliesFromTheirStart, shows)
  }

  func conversationDebugOverlayEnabled(_ enabled: Bool) -> some View {
    environment(\.conversationDebugOverlayEnabled, enabled)
  }

  func conversationTopOverlayHeight(_ height: CGFloat) -> some View {
    environment(\.conversationTopOverlayHeight, height)
  }

  /// Gives an iPhone or iPad conversation the system's soft scroll edge under the bar above it, as it has over the
  /// composer. Without it the system chooses, which under a short bar of its own is a line. SwiftUI's
  /// `scrollEdgeEffectStyle(_:for:)` doesn't reach the UIKit scroll view the conversation is in.
  func conversationSoftensTopEdge(_ softens: Bool = true) -> some View {
    environment(\.conversationSoftensTopEdge, softens)
  }
}
