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
    public var cornerRadius: CGFloat
    public var padding: EdgeInsets

    public init(
      background: Color? = nil,
      cornerRadius: CGFloat = 14,
      padding: EdgeInsets = .init(top: 10, leading: 12, bottom: 10, trailing: 12)
    ) {
      self.background = background
      self.cornerRadius = cornerRadius
      self.padding = padding
    }
  }

  /// How a picture sent with a message shows, in the composer and above the message.
  public struct PictureTheme: Sendable {
    /// How the pictures of a sent message stand together.
    public enum Arrangement: Sendable {
      /// Side by side in one row, `height` tall, which scrolls from four on.
      case row
      /// One block against the message's edge, 224 points wide at most: a single picture near its own shape, two to six
      /// as squares, and the first six of more with how many are left. A tap opens them full screen.
      case group
    }

    public var height: CGFloat
    public var cornerRadius: CGFloat
    /// Whether a picture keeps its own shape at this height, between 9:16 and 16:9 (`true`), or fills a
    /// square (`false`, the default).
    public var keepsShape: Bool
    /// Whether a sent picture that is only a web address is fetched and drawn, rather than shown as an icon.
    public var loadsLinks: Bool
    /// How they stand above a sent message. The composer keeps its row.
    public var arrangement: Arrangement

    public init(
      height: CGFloat = 52, cornerRadius: CGFloat = 10, keepsShape: Bool = false, loadsLinks: Bool = false, arrangement: Arrangement = .row
    ) {
      self.height = height
      self.cornerRadius = cornerRadius
      self.keepsShape = keepsShape
      self.loadsLinks = loadsLinks
      self.arrangement = arrangement
    }
  }

  public struct ComposerTheme: Sendable {
    /// What the composer is drawn on.
    public enum Surface: Sendable {
      /// The system's glass, floating over the conversation. At rest it's a pill that stands in from the sides, its
      /// placeholder centered.
      case glass
      /// One flat color with no shadow, for a composer that sits in something made of glass already, such as a
      /// sheet. At rest it keeps its full width and its placeholder starts where the words will.
      case fill(Color)
    }

    /// How large the composer and its controls are.
    public enum Size: Sendable {
      case regular
      /// A taller field whose send and stop fill their place in the corner. On macOS, the same as `regular`.
      case large
    }

    /// How the composer asks a question (`promptInputQuestion`).
    public enum QuestionStyle: Sendable {
      /// Under a header that folds it away, each answer beside a mark that fills when it's picked.
      case detailed
      /// The question and its answers alone, for a question one tap answers. Submit shows once there are words to
      /// submit, and the microphone until then.
      case plain
    }

    public var surface: Surface
    public var size: Size
    public var questionStyle: QuestionStyle
    /// The heights at which picture answers can share one row before it scrolls.
    public var questionPictureHeights: ClosedRange<CGFloat>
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
    /// `false` takes send away, also from a full composer, for one that is part of a larger form whose own buttons say
    /// what happens with the message. What is dictated goes in the field then. `true` is the default. Answering a
    /// question or commenting on a quote, its button always shows.
    public var showsSend: Bool
    /// Keeps the Mac's composer in one row while a message is written: the text, then the microphone and send beside it. It
    /// grows with the lines typed, and opens for attachments, a header, an edit, a question or a quote. For a field that
    /// stands by itself, such as over a page of content. `false`, the default, keeps a row of controls under the text. On
    /// iOS the composer always rests in one row.
    public var staysInOneRow: Bool
    /// The color of the Mac's cursor in the text, the system's unless given. On iOS it takes the view's `tint`.
    public var cursorColor: Color?

    public init(
      surface: Surface = .glass,
      size: Size = .regular,
      questionStyle: QuestionStyle = .detailed,
      sendButton: ControlTheme? = nil,
      addButton: AddButtonTheme? = nil,
      surfaceTint: Color? = nil,
      surfaceIsInteractive: Bool = true,
      emptySendVisibility: ControlVisibility? = nil,
      showsSend: Bool = true,
      staysInOneRow: Bool = false,
      cursorColor: Color? = nil,
      questionPictureHeights: ClosedRange<CGFloat> = 130...200
    ) {
      self.surface = surface
      self.size = size
      self.questionStyle = questionStyle
      self.questionPictureHeights = questionPictureHeights
      self.sendButton = sendButton
      self.addButton = addButton
      self.surfaceTint = surfaceTint
      self.surfaceIsInteractive = surfaceIsInteractive
      self.emptySendVisibility = emptySendVisibility
      self.showsSend = showsSend
      self.staysInOneRow = staysInOneRow
      self.cursorColor = cursorColor
    }
  }

  public struct MessageTheme: Sendable {
    public var userBubble: BubbleTheme?
    public var pictures: PictureTheme

    public init(userBubble: BubbleTheme? = nil, pictures: PictureTheme = .init()) {
      self.userBubble = userBubble
      self.pictures = pictures
    }

    /// What a bubble is drawn in, and a picture's place until the picture is there.
    func bubbleColor(in scheme: ColorScheme) -> Color {
      userBubble?.background ?? Color.secondary.opacity(scheme == .dark ? 0.24 : 0.12)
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
