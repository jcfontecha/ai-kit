import SwiftUI
import MarkdownUI

public struct AssistantMarkdownStyle: Sendable {
  /// Relative heading size multipliers (in `em`) modeled on compact chat proportions
  /// so headings establish clear hierarchy without dominating coding responses.
  public struct HeadingScale: Sendable, Equatable {
    public var h1: Double
    public var h2: Double
    public var h3: Double
    public var h4: Double
    public var h5: Double
    public var h6: Double

    public init(
      h1: Double = 1.24,
      h2: Double = 1.12,
      h3: Double = 1.03,
      h4: Double = 0.96,
      h5: Double = 0.92,
      h6: Double = 0.88
    ) {
      self.h1 = h1
      self.h2 = h2
      self.h3 = h3
      self.h4 = h4
      self.h5 = h5
      self.h6 = h6
    }

    public static let compact = HeadingScale()
  }

  public var lineSpacingEm: Double
  public var paragraphSpacingEm: Double
  public var listItemSpacingEm: Double
  public var contentPadding: CGFloat
  public var headingScale: HeadingScale
  public var showsTableCopyButton: Bool
  public var showsCodeBlockWrapToggle: Bool
  public var codeBlockDefaultWrapped: Bool

  public init(
    lineSpacingEm: Double = 0.28,
    paragraphSpacingEm: Double = 0.65,
    listItemSpacingEm: Double = 0.25,
    contentPadding: CGFloat = 0,
    headingScale: HeadingScale = .compact,
    showsTableCopyButton: Bool = true,
    showsCodeBlockWrapToggle: Bool = true,
    codeBlockDefaultWrapped: Bool = false
  ) {
    self.lineSpacingEm = lineSpacingEm
    self.paragraphSpacingEm = paragraphSpacingEm
    self.listItemSpacingEm = listItemSpacingEm
    self.contentPadding = contentPadding
    self.headingScale = headingScale
    self.showsTableCopyButton = showsTableCopyButton
    self.showsCodeBlockWrapToggle = showsCodeBlockWrapToggle
    self.codeBlockDefaultWrapped = codeBlockDefaultWrapped
  }
}

public struct AssistantMarkdown: View {
  public let text: String
  public var isSecondary: Bool
  public var style: AssistantMarkdownStyle

  @Environment(\.displayScale) private var displayScale
  @Environment(\.horizontalSizeClass) private var horizontalSizeClass

  public init(
    text: String,
    isSecondary: Bool = false,
    style: AssistantMarkdownStyle = .init()
  ) {
    self.text = text
    self.isSecondary = isSecondary
    self.style = style
  }

  public var body: some View {
    let view = Markdown(text)
      .markdownTheme(markdownTheme)
      .padding(style.contentPadding)

    if isSecondary {
      view.markdownTextStyle { ForegroundColor(.secondary) }
    } else {
      view
    }
  }

  private var markdownTheme: Theme {
    let scale = style.headingScale
    let hairline = max(1 / max(displayScale, 1), 0.5)
    let maxCellWidth: CGFloat = horizontalSizeClass == .regular ? 320 : 250

    return Theme()
      .text {
        ForegroundColor(isSecondary ? .secondary : .primary)
      }
      .code {
        FontFamilyVariant(.monospaced)
        FontSize(.em(0.86))
        BackgroundColor(.aikitInlineCodeBackground)
      }
      .strong {
        FontWeight(.semibold)
      }
      .link {
        ForegroundColor(.accentColor)
      }
      .heading1 { configuration in
        configuration.label
          .fixedSize(horizontal: false, vertical: true)
          .relativeLineSpacing(.em(0.15))
          .markdownMargin(top: .em(1.05), bottom: .em(0.4))
          .markdownTextStyle {
            FontWeight(.semibold)
            FontSize(.em(scale.h1))
          }
      }
      .heading2 { configuration in
        configuration.label
          .fixedSize(horizontal: false, vertical: true)
          .relativeLineSpacing(.em(0.15))
          .markdownMargin(top: .em(0.95), bottom: .em(0.35))
          .markdownTextStyle {
            FontWeight(.semibold)
            FontSize(.em(scale.h2))
          }
      }
      .heading3 { configuration in
        configuration.label
          .fixedSize(horizontal: false, vertical: true)
          .relativeLineSpacing(.em(0.15))
          .markdownMargin(top: .em(0.85), bottom: .em(0.3))
          .markdownTextStyle {
            FontWeight(.semibold)
            FontSize(.em(scale.h3))
          }
      }
      .heading4 { configuration in
        configuration.label
          .fixedSize(horizontal: false, vertical: true)
          .relativeLineSpacing(.em(0.15))
          .markdownMargin(top: .em(0.75), bottom: .em(0.25))
          .markdownTextStyle {
            FontWeight(.semibold)
            FontSize(.em(scale.h4))
          }
      }
      .heading5 { configuration in
        configuration.label
          .fixedSize(horizontal: false, vertical: true)
          .relativeLineSpacing(.em(0.15))
          .markdownMargin(top: .em(0.7), bottom: .em(0.25))
          .markdownTextStyle {
            FontWeight(.semibold)
            FontSize(.em(scale.h5))
          }
      }
      .heading6 { configuration in
        configuration.label
          .fixedSize(horizontal: false, vertical: true)
          .relativeLineSpacing(.em(0.15))
          .markdownMargin(top: .em(0.7), bottom: .em(0.25))
          .markdownTextStyle {
            FontWeight(.semibold)
            FontSize(.em(scale.h6))
            ForegroundColor(.secondary)
          }
      }
      .paragraph { configuration in
        configuration.label
          .fixedSize(horizontal: false, vertical: true)
          .relativeLineSpacing(.em(style.lineSpacingEm))
          .markdownMargin(top: .zero, bottom: .em(style.paragraphSpacingEm))
      }
      .listItem { configuration in
        configuration.label
          .fixedSize(horizontal: false, vertical: true)
          .relativeLineSpacing(.em(style.lineSpacingEm))
          .markdownMargin(top: .zero, bottom: .em(style.listItemSpacingEm))
      }
      .taskListMarker { configuration in
        Image(systemName: configuration.isCompleted ? "checkmark.square.fill" : "square")
          .symbolRenderingMode(.hierarchical)
          .foregroundStyle(configuration.isCompleted ? Color.accentColor : Color.secondary)
          .imageScale(.small)
          .relativeFrame(minWidth: .em(1.4), alignment: .trailing)
      }
      .blockquote { configuration in
        HStack(alignment: .top, spacing: 10) {
          RoundedRectangle(cornerRadius: 2, style: .continuous)
            .fill(Color.aikitBlockquoteBar)
            .frame(width: 2.5)
          configuration.label
            .markdownTextStyle { ForegroundColor(.secondary) }
            .padding(.vertical, 1)
        }
        .fixedSize(horizontal: false, vertical: true)
        .markdownMargin(top: .em(0.2), bottom: .em(style.paragraphSpacingEm))
      }
      .thematicBreak {
        Rectangle()
          .fill(Color.aikitTableBorder)
          .frame(height: hairline)
          .markdownMargin(top: .em(0.85), bottom: .em(0.85))
      }
      .codeBlock { configuration in
        let parsed = DefaultCodeSyntaxHighlighter.parseFenceInfo(configuration.language)
        CodeBlock(
          configuration.content,
          language: parsed.language,
          title: parsed.title,
          showsHeader: true,
          showsWrapToggle: style.showsCodeBlockWrapToggle,
          defaultWrapped: style.codeBlockDefaultWrapped
        )
        .markdownMargin(top: .em(0.2), bottom: .em(style.paragraphSpacingEm))
      }
      .table { configuration in
        MarkdownTableView(
          configuration: configuration,
          showsCopyButton: style.showsTableCopyButton
        )
        .markdownMargin(top: .em(0.25), bottom: .em(style.paragraphSpacingEm))
      }
      .tableCell { configuration in
        configuration.label
          .markdownTextStyle {
            FontSize(.em(0.875))
            if configuration.row == 0 {
              FontWeight(.semibold)
            }
            BackgroundColor(nil)
          }
          .fixedSize(horizontal: false, vertical: true)
          .relativeLineSpacing(.em(0.18))
          .frame(maxWidth: maxCellWidth, alignment: .leading)
          .padding(.vertical, configuration.row == 0 ? 8 : 7)
          .padding(.leading, configuration.column == 0 ? 4 : 10)
          .padding(.trailing, 10)
      }
  }
}
