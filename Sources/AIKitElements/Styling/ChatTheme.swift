import SwiftUI

public struct ChatTheme: Sendable {
  public enum ControlVisibility: Sendable {
    case disabled
    case hidden
  }

  public struct Spacing: Sendable {
    public var messageRow: CGFloat
    public var messageStack: CGFloat
    public var contentPadding: EdgeInsets

    public init(
      messageRow: CGFloat = 16,
      messageStack: CGFloat = 32,
      contentPadding: EdgeInsets = .init(top: 16, leading: 16, bottom: 16, trailing: 16)
    ) {
      self.messageRow = messageRow
      self.messageStack = messageStack
      self.contentPadding = contentPadding
    }
  }

  public struct Tool: Sendable {
    /// How failed, denied and rejected tool work is drawn.
    public enum FailureStyle: Sendable {
      /// In red: the row's icon and words, a failed payload's code block, a rejected approval.
      case destructive
      /// In the same secondary colors as work that succeeded. The failure still shows, without color: the
      /// `exclamationmark.circle` glyph, the words ("Edit failed", the error status string), the error code
      /// block's warning header.
      case neutral
    }

    public var defaultStatusStrings: ToolStatusStrings
    public var defaultGrouping: ToolGrouping?
    public var failureStyle: FailureStyle

    public init(
      defaultStatusStrings: ToolStatusStrings = .standard,
      defaultGrouping: ToolGrouping? = .workLog,
      failureStyle: FailureStyle = .destructive
    ) {
      self.defaultStatusStrings = defaultStatusStrings
      self.defaultGrouping = defaultGrouping
      self.failureStyle = failureStyle
    }
  }

  public struct Markdown: Sendable {
    public var style: AssistantMarkdownStyle

    public init(style: AssistantMarkdownStyle = .init()) {
      self.style = style
    }
  }

  public struct ControlTheme: Sendable {
    public var foreground: Color?
    public var background: Color?

    public init(
      foreground: Color? = nil,
      background: Color? = nil
    ) {
      self.foreground = foreground
      self.background = background
    }
  }

  public struct AddButtonTheme: Sendable {
    public var unavailableVisibility: ControlVisibility?

    public init(unavailableVisibility: ControlVisibility? = nil) {
      self.unavailableVisibility = unavailableVisibility
    }
  }

  public struct BubbleTheme: Sendable {
    public var background: Color?

    public init(background: Color? = nil) {
      self.background = background
    }
  }

  public struct ComposerTheme: Sendable {
    public var sendButton: ControlTheme?
    public var addButton: AddButtonTheme?
    /// Tints the composer's glass.
    public var surfaceTint: Color?
    /// Whether the composer's glass answers a touch, swelling and lighting up under the finger (`true`, the
    /// default). `false` keeps the glass still, for a composer on a large surface such as a sheet, where every
    /// touch and scroll that starts on it would make it bounce. The small glass controls around it keep their
    /// response. On macOS the composer's glass is always still.
    public var surfaceIsInteractive: Bool
    /// How send shows while there's nothing to send. `nil`, the default: grayed out, except beside a dictation
    /// microphone, where only the microphone shows until there's something to send. `.disabled`: grayed out beside
    /// the microphone too, at rest and open, so the composer reads as a place to type. `.hidden`: only once there's
    /// something to send. Answering a question or commenting on a quote, its button always shows.
    public var emptySendVisibility: ControlVisibility?

    public init(
      sendButton: ControlTheme? = nil,
      addButton: AddButtonTheme? = nil,
      surfaceTint: Color? = nil,
      surfaceIsInteractive: Bool = true,
      emptySendVisibility: ControlVisibility? = nil
    ) {
      self.sendButton = sendButton
      self.addButton = addButton
      self.surfaceTint = surfaceTint
      self.surfaceIsInteractive = surfaceIsInteractive
      self.emptySendVisibility = emptySendVisibility
    }
  }

  public struct MessageTheme: Sendable {
    public var userBubble: BubbleTheme?

    public init(userBubble: BubbleTheme? = nil) {
      self.userBubble = userBubble
    }
  }

  public var composer: ComposerTheme
  public var message: MessageTheme
  public var spacing: Spacing
  public var tool: Tool
  public var markdown: Markdown

  public init(
    composer: ComposerTheme = .init(),
    message: MessageTheme = .init(),
    spacing: Spacing = .init(),
    tool: Tool = .init(),
    markdown: Markdown = .init()
  ) {
    self.composer = composer
    self.message = message
    self.spacing = spacing
    self.tool = tool
    self.markdown = markdown
  }

  public static let standard = ChatTheme()

  /// Preset tuned for coding-assistant workflows: T3 Code–style turn folding, compact work-log rows,
  /// compact headings, framed code blocks, and diagnostics-style tables.
  public static let codingAssistant = ChatTheme(
    spacing: .init(
      messageRow: 18,
      messageStack: 28,
      contentPadding: .init(top: 14, leading: 16, bottom: 14, trailing: 16)
    ),
    tool: .init(
      defaultStatusStrings: .standard,
      defaultGrouping: .turnFold
    ),
    markdown: .init(style: .init())
  )
}

private struct ChatThemeKey: EnvironmentKey {
  static let defaultValue: ChatTheme = .standard
}

public extension EnvironmentValues {
  var chatTheme: ChatTheme {
    get { self[ChatThemeKey.self] }
    set { self[ChatThemeKey.self] = newValue }
  }
}

public extension View {
  func chatTheme(_ theme: ChatTheme) -> some View {
    environment(\.chatTheme, theme)
  }
}
