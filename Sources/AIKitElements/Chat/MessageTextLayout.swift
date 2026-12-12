import Foundation
internal import cmark_gfm
internal import cmark_gfm_extensions

#if canImport(UIKit)
import UIKit
typealias MessageTextFont = UIFont
typealias MessageTextColor = UIColor
#elseif canImport(AppKit)
import AppKit
typealias MessageTextFont = NSFont
typealias MessageTextColor = NSColor
#endif

extension NSAttributedString.Key {
  /// What a run reads as when copied or cited, where that differs from what it draws: a list marker
  /// drawn with tabs, a line break drawn as a line separator, the gap between two paragraphs.
  static let aikitPlainText = NSAttributedString.Key("AIKitPlainText")
  /// Where the bars of the block quotes a run sits in go, as `[CGFloat]` from the leading edge. The
  /// text view draws them.
  static let aikitQuoteBars = NSAttributedString.Key("AIKitQuoteBars")
}

/// One stretch of a message's Markdown, drawn on its own.
struct MessageTextSegment {
  enum Content {
    /// Paragraphs, headings, lists and block quotes, as one selectable text, drawn `insets` in from
    /// the segment's top and bottom (a quote's padding, which text can't hold at its ends).
    case text(NSAttributedString, insets: MessageTextInsets)
    /// What MarkdownUI draws better than text can: code blocks, tables, rules, task lists, images,
    /// HTML. Its Markdown source, drawn by `AssistantMarkdown`'s theme.
    case markdown(String)
  }

  var content: Content
  /// The Markdown it was laid out from: the same source lays out the same way.
  var source: String
  /// The gap above it, from the segment before. The first segment's is 0.
  var spacingBefore: CGFloat
}

struct MessageTextInsets: Equatable {
  var top: CGFloat = 0
  var bottom: CGFloat = 0
}

/// The look of a message's text, resolved for one environment (Dynamic Type, Bold Text, color
/// scheme): what `AssistantMarkdown` draws with MarkdownUI, as text attributes.
struct MessageTextStyle {
  /// The body text size: 17 pt scaled for Dynamic Type, as MarkdownUI sizes it.
  var bodySize: CGFloat
  var textColor: MessageTextColor
  var secondaryTextColor: MessageTextColor
  var inlineCodeBackground: MessageTextColor
  var markdown: AssistantMarkdownStyle
  /// The system's Bold Text setting: every weight one step heavier, as SwiftUI draws it.
  var boldText: Bool = false

  /// Room between a list marker's column and the item's text, as SwiftUI's `Label` leaves it.
  static let listMarkerSpacing: CGFloat = 8

  /// A size in em of `size`, rounded as MarkdownUI rounds it.
  static func em(_ value: Double, of size: CGFloat) -> CGFloat {
    (CGFloat(value) * size).rounded()
  }
  /// A block quote's bar and the room after it, as `AssistantMarkdown` draws them.
  static let quoteBarWidth: CGFloat = 2.5
  static let quoteBarSpacing: CGFloat = 10
}

/// Lays a message's Markdown out the way `AssistantMarkdown` does, as attributed text a text view can
/// select: same parser (cmark-gfm with GitHub's extensions, as MarkdownUI configures it), same block
/// margins (the larger of one block's bottom and the next one's top), same fonts, line spacing,
/// list markers and quote indents. Blocks text can't draw well stay with MarkdownUI, in their own
/// segments.
enum MessageTextLayout {
  static func segments(markdown: String, style: MessageTextStyle) -> [MessageTextSegment] {
    let source = markdown
      .replacingOccurrences(of: "\r\n", with: "\n")
      .replacingOccurrences(of: "\r", with: "\n")
    let lines = source.split(separator: "\n", omittingEmptySubsequences: false)
    // Link reference definitions (`[image]: https://…`, not footnotes), which resolve references anywhere in the
    // message.
    let referenceDefinitions = lines
      .filter { $0.range(of: #"^ {0,3}\[[^\]^][^\]]*\]:[ \t]*\S"#, options: .regularExpression) != nil }
      .joined(separator: "\n")

    return MarkdownDocument.parse(source) { document -> [MessageTextSegment] in
      let metrics = MarginMetrics(style: style)
      var segments: [MessageTextSegment] = []
      var textRun: [MarkdownNode] = []
      var richRun: [MarkdownNode] = []
      var lastBottom: CGFloat?

      func spacing(before node: MarkdownNode) -> CGFloat {
        guard let lastBottom else { return 0 }
        return max(metrics.margins(node).top ?? 0, lastBottom)
      }

      func source(from first: MarkdownNode, to last: MarkdownNode) -> String {
        let start = min(max(0, first.startLine - 1), lines.count - 1)
        var end = min(lines.count - 1, max(start, last.endLine - 1))
        // A list's range can end on the blank line after it.
        while end > start, lines[end].allSatisfy(\.isWhitespace) {
          end -= 1
        }
        return lines[start...end].joined(separator: "\n")
      }

      func flushText() {
        guard let first = textRun.first, let last = textRun.last else { return }
        let gap = spacing(before: first)
        let builder = MessageTextBuilder(style: style, metrics: metrics)
        if let (text, insets) = builder.build(textRun) {
          segments.append(.init(
            content: .text(text, insets: insets),
            source: source(from: first, to: last),
            spacingBefore: gap
          ))
          lastBottom = metrics.margins(last).bottom ?? 0
        }
        textRun.removeAll()
      }

      func flushRich() {
        guard let first = richRun.first, let last = richRun.last else { return }
        let gap = spacing(before: first)
        let text = source(from: first, to: last)
        // MarkdownUI parses the slice again on its own: the message's reference definitions go with it (they draw
        // nothing), or `![photo][image]` would show as written.
        let markdown = referenceDefinitions.isEmpty ? text : text + "\n\n" + referenceDefinitions
        segments.append(.init(content: .markdown(markdown), source: text, spacingBefore: gap))
        lastBottom = metrics.margins(last).bottom ?? 0
        richRun.removeAll()
      }

      for node in document.children {
        if node.isDrawnByMarkdownUI {
          flushText()
          richRun.append(node)
        } else {
          flushRich()
          textRun.append(node)
        }
      }
      flushText()
      flushRich()
      return segments
    } ?? []
  }

  /// A user's message: plain words in the body font, no Markdown.
  static func plainText(_ text: String, style: MessageTextStyle) -> NSAttributedString {
    let paragraph = NSMutableParagraphStyle()
    paragraph.lineBreakMode = .byWordWrapping
    let font = MessageTextFont.systemFont(ofSize: style.bodySize, weight: style.boldText ? .semibold : .regular)
    return NSAttributedString(string: text, attributes: [
      .font: font,
      .foregroundColor: style.textColor,
      .paragraphStyle: paragraph,
    ])
  }

  /// The words in `range` as a reader would copy them: list markers as `• ` or `1. `, line breaks
  /// and paragraph gaps as newlines, no tabs.
  static func readableText(_ attributed: NSAttributedString, range: NSRange) -> String {
    let full = NSRange(location: 0, length: attributed.length)
    let clamped = NSIntersectionRange(range, full)
    guard clamped.length > 0 else { return "" }
    var result = ""
    let string = attributed.string as NSString
    attributed.enumerateAttribute(.aikitPlainText, in: clamped) { value, runRange, _ in
      if let replacement = value as? String {
        // A marker or break partly selected still reads whole, once.
        result += replacement
      } else {
        result += string.substring(with: runRange)
      }
    }
    return result.trimmingCharacters(in: .whitespacesAndNewlines)
  }
}

// MARK: - Margins

/// Each block's margins, as `AssistantMarkdown`'s theme sets them and MarkdownUI merges them: a
/// block's own margin, or a larger one any block inside it asks for.
private struct MarginMetrics {
  let style: MessageTextStyle

  var bodySize: CGFloat { style.bodySize.rounded() }
  var paragraphBottom: CGFloat { em(style.markdown.paragraphSpacingEm) }

  /// `value` em of the body size.
  func em(_ value: Double) -> CGFloat { MessageTextStyle.em(value, of: bodySize) }

  /// A heading's size relative to the body.
  func headingScale(_ level: Int) -> Double {
    let scale = style.markdown.headingScale
    return switch level {
    case 1: scale.h1
    case 2: scale.h2
    case 3: scale.h3
    case 4: scale.h4
    case 5: scale.h5
    default: scale.h6
    }
  }

  func headingSize(_ level: Int) -> CGFloat {
    (bodySize * CGFloat(headingScale(level))).rounded()
  }

  func margins(_ node: MarkdownNode) -> (top: CGFloat?, bottom: CGFloat?) {
    var own: (top: CGFloat?, bottom: CGFloat?)
    switch node.type {
    case .paragraph, .htmlBlock:
      own = (0, paragraphBottom)
    case .heading:
      let size = headingSize(node.headingLevel)
      let em: (Double, Double) = switch node.headingLevel {
      case 1: (1.05, 0.4)
      case 2: (0.95, 0.35)
      case 3: (0.85, 0.3)
      case 4: (0.75, 0.25)
      default: (0.7, 0.25)
      }
      own = (MessageTextStyle.em(em.0, of: size), MessageTextStyle.em(em.1, of: size))
    case .item, .taskListItem:
      own = (0, self.em(style.markdown.listItemSpacingEm))
    case .blockquote:
      own = (self.em(0.2), paragraphBottom)
    case .codeBlock:
      own = (self.em(0.2), paragraphBottom)
    case .table:
      own = (self.em(0.25), paragraphBottom)
    case .thematicBreak:
      own = (self.em(0.85), self.em(0.85))
    default:
      own = (nil, nil)
    }
    guard node.type.isContainer else { return own }
    for child in node.children {
      let inner = margins(child)
      own.top = [own.top, inner.top].compactMap { $0 }.max()
      own.bottom = [own.bottom, inner.bottom].compactMap { $0 }.max()
    }
    return own
  }
}

// MARK: - Text

private final class MessageTextBuilder {
  private struct Paragraph {
    var text: NSMutableAttributedString
    var style: NSMutableParagraphStyle
    /// Which top-level list the paragraph is in: lines of one list copy without a blank line between.
    var list: Int?
    var spacingAfter: CGFloat = 0
    var paddingBefore: CGFloat = 0
    var paddingAfter: CGFloat = 0
  }

  private struct Context {
    var headIndent: CGFloat = 0
    var quoteBars: [CGFloat] = []
    var listLevel = 0
    var list: Int?
    var isTight = false
    var isSecondary = false
  }

  private struct Marker {
    var content: NSAttributedString
    var readable: String
    /// Where the marker's column starts and where it ends; the marker sits against its end.
    var columnStart: CGFloat
    var columnEnd: CGFloat
  }

  private struct InlineStyle {
    /// Relative to the body size, as MarkdownUI multiplies em sizes before rounding.
    var scale: Double = 1
    var isBold = false
    var isItalic = false
    var isCode = false
    var isStrikethrough = false
    var link: URL?
    var color: MessageTextColor
  }

  private let style: MessageTextStyle
  private let metrics: MarginMetrics
  private var paragraphs: [Paragraph] = []
  /// The marker of the list item being drawn, until its first line takes it.
  private var pendingMarker: Marker?
  private var listCount = 0

  init(style: MessageTextStyle, metrics: MarginMetrics) {
    self.style = style
    self.metrics = metrics
  }

  func build(_ nodes: [MarkdownNode]) -> (NSAttributedString, MessageTextInsets)? {
    guard renderSequence(nodes, Context()) != nil,
          let firstParagraph = paragraphs.first,
          let lastParagraph = paragraphs.last
    else { return nil }
    let result = NSMutableAttributedString()
    for index in paragraphs.indices {
      let paragraph = paragraphs[index]
      let isLast = index == paragraphs.count - 1
      let gap = isLast ? 0 : paragraph.spacingAfter + paragraph.paddingAfter + paragraphs[index + 1].paddingBefore
      // TextKit puts a line's spacing above it, the first line of a paragraph's too; SwiftUI's
      // `Text` only puts it between a paragraph's own lines.
      paragraph.style.paragraphSpacing = isLast ? 0 : gap - paragraphs[index + 1].style.lineSpacing
      let text = paragraph.text
      if isLast == false {
        let next = paragraphs[index + 1]
        let readable = paragraph.list != nil && paragraph.list == next.list ? "\n" : "\n\n"
        var attributes = text.length > 0 ? text.attributes(at: text.length - 1, effectiveRange: nil) : [:]
        attributes[.aikitPlainText] = readable
        attributes[.link] = nil
        text.append(NSAttributedString(string: "\n", attributes: attributes))
      }
      text.addAttribute(.paragraphStyle, value: paragraph.style, range: NSRange(location: 0, length: text.length))
      result.append(text)
    }
    return (result, MessageTextInsets(top: firstParagraph.paddingBefore, bottom: lastParagraph.paddingAfter))
  }

  // MARK: Blocks

  @discardableResult
  private func renderSequence(_ nodes: [MarkdownNode], _ context: Context) -> ClosedRange<Int>? {
    var previous: (node: MarkdownNode, range: ClosedRange<Int>)?
    var first: Int?
    for node in nodes {
      guard let range = renderBlock(node, context) else { continue }
      if let previous {
        let top = metrics.margins(node).top ?? 0
        let bottom = context.isTight ? 0 : (metrics.margins(previous.node).bottom ?? 0)
        paragraphs[previous.range.upperBound].spacingAfter = max(top, bottom)
      }
      first = first ?? range.lowerBound
      previous = (node, range)
    }
    guard let first, let previous else { return nil }
    return first...previous.range.upperBound
  }

  private func renderBlock(_ node: MarkdownNode, _ context: Context) -> ClosedRange<Int>? {
    switch node.type {
    case .paragraph:
      let base = InlineStyle(color: color(context))
      return appendParagraph(inlines(node, base), context, lineSpacing: metrics.em(style.markdown.lineSpacingEm))

    case .heading:
      let level = node.headingLevel
      var base = InlineStyle(scale: metrics.headingScale(level), color: level >= 6 ? style.secondaryTextColor : color(context))
      base.isBold = true
      let lineSpacing = MessageTextStyle.em(0.15, of: metrics.headingSize(level))
      return appendParagraph(inlines(node, base), context, lineSpacing: lineSpacing)

    case .list:
      return renderList(node, context)

    case .blockquote:
      var inner = context
      inner.quoteBars.append(context.headIndent)
      inner.headIndent += MessageTextStyle.quoteBarWidth + MessageTextStyle.quoteBarSpacing
      inner.isSecondary = true
      guard let range = renderSequence(node.children, inner) else { return nil }
      // The quote's text sits 1pt in from the top and bottom of its bar.
      paragraphs[range.lowerBound].paddingBefore += 1
      paragraphs[range.upperBound].paddingAfter += 1
      return range

    default:
      // Only blocks text draws reach here; anything else keeps its words.
      let base = InlineStyle(color: color(context))
      let literal = node.literal ?? ""
      return appendParagraph(
        NSMutableAttributedString(string: literal.trimmingCharacters(in: .newlines), attributes: attributes(base)),
        context,
        lineSpacing: metrics.em(style.markdown.lineSpacingEm)
      )
    }
  }

  private func renderList(_ node: MarkdownNode, _ context: Context) -> ClosedRange<Int>? {
    let items = node.children
    guard items.isEmpty == false else { return nil }
    let level = context.listLevel + 1
    let isOrdered = node.isOrderedList
    let start = node.listStart
    let markerColor = color(context)
    let markers: [NSAttributedString] = items.indices.map { index in
      isOrdered
        ? NSAttributedString(string: "\(start + index).", attributes: [
          .font: monospacedDigitFont(size: metrics.bodySize),
          .foregroundColor: markerColor,
        ])
        : bullet(level: level, color: markerColor)
    }
    let widest = markers.map { ceil($0.size().width) }.max() ?? 0
    let markerWidth = max(metrics.em(1.5), widest)

    var itemContext = context
    itemContext.listLevel = level
    if context.list == nil {
      listCount += 1
      itemContext.list = listCount
    }
    itemContext.isTight = node.isTightList
    itemContext.headIndent = context.headIndent + markerWidth + MessageTextStyle.listMarkerSpacing

    var previous: (node: MarkdownNode, range: ClosedRange<Int>)?
    var first: Int?
    for (index, item) in items.enumerated() {
      let indent = String(repeating: "  ", count: level - 1)
      pendingMarker = Marker(
        content: markers[index],
        readable: indent + (isOrdered ? "\(start + index). " : "• "),
        columnStart: context.headIndent,
        columnEnd: context.headIndent + markerWidth
      )
      let range = renderSequence(item.children, itemContext)
        ?? appendParagraph(NSMutableAttributedString(), itemContext, lineSpacing: 0)
      pendingMarker = nil
      if let previous {
        let top = metrics.margins(item).top ?? 0
        let bottom = itemContext.isTight ? 0 : (metrics.margins(previous.node).bottom ?? 0)
        paragraphs[previous.range.upperBound].spacingAfter = max(top, bottom)
      }
      first = first ?? range.lowerBound
      previous = (item, range)
    }
    guard let first, let previous else { return nil }
    return first...previous.range.upperBound
  }

  /// MarkdownUI's markers by depth (a disc, then a circle, then a square), as the same symbols at a
  /// third of the body size, centred on the first line.
  private func bullet(level: Int, color: MessageTextColor) -> NSAttributedString {
    let name = switch level {
    case 1: "circle.fill"
    case 2: "circle"
    default: "square.fill"
    }
    let pointSize = (metrics.bodySize / 3).rounded()
    let lineFont = font(InlineStyle(color: color))
    #if canImport(UIKit)
    let configuration = UIImage.SymbolConfiguration(pointSize: pointSize)
    let image = UIImage(systemName: name, withConfiguration: configuration)?
      .withTintColor(color, renderingMode: .alwaysOriginal)
    #else
    let configuration = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .regular)
      .applying(.init(paletteColors: [color]))
    let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
      .withSymbolConfiguration(configuration)
    #endif
    guard let image else {
      return NSAttributedString(string: "\u{2022}", attributes: [.font: lineFont, .foregroundColor: color])
    }
    let attachment = NSTextAttachment()
    attachment.image = image
    let size = image.size
    let lineCenter = (lineFont.ascender + lineFont.descender) / 2
    attachment.bounds = CGRect(x: 0, y: lineCenter - size.height / 2, width: size.width, height: size.height)
    let marker = NSMutableAttributedString(attachment: attachment)
    marker.addAttributes([.font: lineFont, .foregroundColor: color], range: NSRange(location: 0, length: marker.length))
    return marker
  }

  private func appendParagraph(
    _ text: NSMutableAttributedString,
    _ context: Context,
    lineSpacing: CGFloat
  ) -> ClosedRange<Int> {
    let paragraphStyle = NSMutableParagraphStyle()
    paragraphStyle.lineSpacing = lineSpacing
    paragraphStyle.headIndent = context.headIndent
    paragraphStyle.firstLineHeadIndent = context.headIndent
    paragraphStyle.lineBreakMode = .byWordWrapping

    let content = NSMutableAttributedString()
    if let marker = pendingMarker {
      pendingMarker = nil
      paragraphStyle.firstLineHeadIndent = marker.columnStart
      paragraphStyle.tabStops = [
        NSTextTab(textAlignment: .right, location: marker.columnEnd),
        NSTextTab(textAlignment: .left, location: context.headIndent),
      ]
      let tab = NSAttributedString(string: "\t", attributes: [.font: font(InlineStyle(color: color(context)))])
      let drawn = NSMutableAttributedString(attributedString: tab)
      drawn.append(marker.content)
      drawn.append(tab)
      drawn.addAttribute(.aikitPlainText, value: marker.readable, range: NSRange(location: 0, length: drawn.length))
      content.append(drawn)
    }
    content.append(text)
    if context.quoteBars.isEmpty == false {
      content.addAttribute(.aikitQuoteBars, value: context.quoteBars, range: NSRange(location: 0, length: content.length))
    }
    paragraphs.append(Paragraph(text: content, style: paragraphStyle, list: context.list))
    let index = paragraphs.count - 1
    return index...index
  }

  private func color(_ context: Context) -> MessageTextColor {
    context.isSecondary ? style.secondaryTextColor : style.textColor
  }

  // MARK: Inlines

  private func inlines(_ node: MarkdownNode, _ base: InlineStyle) -> NSMutableAttributedString {
    let result = NSMutableAttributedString()
    var skipsLeadingWhitespace = false

    func append(_ string: String, _ inline: InlineStyle, readable: String? = nil) {
      var string = string
      if skipsLeadingWhitespace {
        skipsLeadingWhitespace = false
        string = String(string.drop { $0 == " " || $0 == "\t" })
      }
      guard string.isEmpty == false else { return }
      var attributes = attributes(inline)
      if let readable { attributes[.aikitPlainText] = readable }
      result.append(NSAttributedString(string: string, attributes: attributes))
    }

    func lineBreak(_ inline: InlineStyle) {
      // A line separator breaks the line inside the paragraph, without a paragraph's spacing.
      append("\u{2028}", inline, readable: "\n")
    }

    func walk(_ node: MarkdownNode, _ inline: InlineStyle) {
      switch node.type {
      case .text:
        append(node.literal ?? "", inline)
      case .softBreak:
        if skipsLeadingWhitespace {
          skipsLeadingWhitespace = false
        } else {
          append(" ", inline)
        }
      case .lineBreak:
        lineBreak(inline)
      case .code:
        var code = inline
        code.isCode = true
        append(node.literal ?? "", code)
      case .htmlInline:
        let html = node.literal ?? ""
        if Self.isLineBreakTag(html) {
          lineBreak(inline)
          skipsLeadingWhitespace = true
        } else {
          append(html, inline)
        }
      case .emphasis:
        var emphasis = inline
        emphasis.isItalic = true
        node.children.forEach { walk($0, emphasis) }
      case .strong:
        var strong = inline
        strong.isBold = true
        node.children.forEach { walk($0, strong) }
      case .strikethrough:
        var struck = inline
        struck.isStrikethrough = true
        node.children.forEach { walk($0, struck) }
      case .link:
        var link = inline
        link.link = node.url.flatMap { URL(string: $0) }
        node.children.forEach { walk($0, link) }
      default:
        // An image's description, or an inline this text doesn't style: its words.
        node.children.forEach { walk($0, inline) }
      }
    }

    node.children.forEach { walk($0, base) }
    return result
  }

  private static func isLineBreakTag(_ html: String) -> Bool {
    let name = html
      .trimmingCharacters(in: CharacterSet(charactersIn: "</> "))
      .split(whereSeparator: { $0 == " " || $0 == "/" })
      .first
    return name?.lowercased() == "br"
  }

  private func attributes(_ inline: InlineStyle) -> [NSAttributedString.Key: Any] {
    var attributes: [NSAttributedString.Key: Any] = [
      .font: font(inline),
      .foregroundColor: inline.color,
    ]
    if inline.isCode {
      attributes[.backgroundColor] = style.inlineCodeBackground
    }
    if inline.isStrikethrough {
      attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
    }
    if let link = inline.link {
      attributes[.link] = link
    }
    return attributes
  }

  // MARK: Fonts

  private func weight(bold: Bool) -> MessageTextFont.Weight {
    switch (bold, style.boldText) {
    case (false, false): .regular
    case (true, false), (false, true): .semibold
    case (true, true): .bold
    }
  }

  private func font(_ inline: InlineStyle) -> MessageTextFont {
    let weight = weight(bold: inline.isBold)
    let scale = inline.isCode ? inline.scale * 0.86 : inline.scale
    let size = (metrics.bodySize * CGFloat(scale)).rounded()
    let base: MessageTextFont = inline.isCode
      ? .monospacedSystemFont(ofSize: size, weight: weight)
      : .systemFont(ofSize: size, weight: weight)
    guard inline.isItalic else { return base }
    return Self.italic(base)
  }

  private func monospacedDigitFont(size: CGFloat) -> MessageTextFont {
    .monospacedDigitSystemFont(ofSize: size, weight: weight(bold: false))
  }

  private static func italic(_ font: MessageTextFont) -> MessageTextFont {
    #if canImport(UIKit)
    let traits = font.fontDescriptor.symbolicTraits.union(.traitItalic)
    guard let descriptor = font.fontDescriptor.withSymbolicTraits(traits) else { return font }
    return UIFont(descriptor: descriptor, size: font.pointSize)
    #else
    let descriptor = font.fontDescriptor.withSymbolicTraits(font.fontDescriptor.symbolicTraits.union(.italic))
    return NSFont(descriptor: descriptor, size: font.pointSize) ?? font
    #endif
  }
}

// MARK: - cmark

/// A node of a parsed Markdown document. Valid only inside `MarkdownDocument.parse`'s closure.
struct MarkdownNode {
  enum NodeType: String {
    case document
    case blockquote = "block_quote"
    case list
    case item
    case codeBlock = "code_block"
    case htmlBlock = "html_block"
    case customBlock = "custom_block"
    case paragraph
    case heading
    case thematicBreak = "thematic_break"
    case text
    case softBreak = "softbreak"
    case lineBreak = "linebreak"
    case code
    case htmlInline = "html_inline"
    case customInline = "custom_inline"
    case emphasis = "emph"
    case strong
    case link
    case image
    case strikethrough
    case table
    case tableHead = "table_header"
    case tableRow = "table_row"
    case tableCell = "table_cell"
    case taskListItem = "tasklist"
    case unknown

    /// Blocks whose margins MarkdownUI merges with the blocks inside them.
    var isContainer: Bool {
      switch self {
      case .document, .blockquote, .list, .item, .taskListItem: true
      default: false
      }
    }
  }

  fileprivate let pointer: UnsafeMutablePointer<cmark_node>

  var type: NodeType {
    NodeType(rawValue: String(cString: cmark_node_get_type_string(pointer))) ?? .unknown
  }

  var children: [MarkdownNode] {
    var result: [MarkdownNode] = []
    var child = cmark_node_first_child(pointer)
    while let node = child {
      result.append(MarkdownNode(pointer: node))
      child = cmark_node_next(node)
    }
    return result
  }

  var literal: String? { cmark_node_get_literal(pointer).map { String(cString: $0) } }
  var url: String? { cmark_node_get_url(pointer).map { String(cString: $0) } }
  var startLine: Int { Int(cmark_node_get_start_line(pointer)) }
  var endLine: Int { Int(cmark_node_get_end_line(pointer)) }
  var headingLevel: Int { Int(cmark_node_get_heading_level(pointer)) }
  var isOrderedList: Bool { cmark_node_get_list_type(pointer) == CMARK_ORDERED_LIST }
  var listStart: Int { max(0, Int(cmark_node_get_list_start(pointer))) }
  var isTightList: Bool { cmark_node_get_list_tight(pointer) != 0 }

  /// Blocks drawn by MarkdownUI rather than as selectable text: code, tables, rules, HTML, task
  /// lists, images, and any block holding one of them.
  var isDrawnByMarkdownUI: Bool {
    switch type {
    case .paragraph, .heading:
      return containsImage
    case .list:
      return children.contains { $0.type == .taskListItem || $0.isDrawnByMarkdownUI }
    case .item, .blockquote:
      return children.contains { $0.isDrawnByMarkdownUI }
    default:
      return true
    }
  }

  private var containsImage: Bool {
    children.contains { $0.type == .image || $0.containsImage }
  }
}

enum MarkdownDocument {
  /// Parses `markdown` as MarkdownUI does and hands `body` the document node.
  static func parse<Result>(_ markdown: String, _ body: (MarkdownNode) -> Result) -> Result? {
    cmark_gfm_core_extensions_ensure_registered()
    guard let parser = cmark_parser_new(CMARK_OPT_DEFAULT) else { return nil }
    defer { cmark_parser_free(parser) }
    for name in ["autolink", "strikethrough", "tagfilter", "tasklist", "table"] {
      if let syntaxExtension = cmark_find_syntax_extension(name) {
        cmark_parser_attach_syntax_extension(parser, syntaxExtension)
      }
    }
    cmark_parser_feed(parser, markdown, markdown.utf8.count)
    guard let document = cmark_parser_finish(parser) else { return nil }
    defer { cmark_node_free(document) }
    return body(MarkdownNode(pointer: document))
  }
}
