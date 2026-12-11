import SwiftUI
import AIKit

// MARK: - Citing

extension PromptInputQuote {
  /// Markdown as a reader sees it: the words without their marks (`**`, `##`, `>`, fences, links' targets), each
  /// block on its own line, list items with a bullet or their number, line breaks kept. Cite quotes what the message
  /// says, not how it was written.
  static func plainText(fromMarkdown markdown: String) -> String {
    guard let attributed = try? AttributedString(markdown: markdown) else { return markdown }
    var text = ""
    var previous: [PresentationIntent.IntentType] = []
    for run in attributed.runs {
      let blocks = run.presentationIntent?.components ?? []
      if blocks.first?.kind == .thematicBreak { continue }
      if blocks.first?.identity != previous.first?.identity {
        while text.last?.isNewline == true { text.removeLast() }
        if text.isEmpty == false { text += separator(between: previous, and: blocks) }
        text += lead(of: blocks, after: previous)
      }
      let isSoftBreak = run.inlinePresentationIntent?.contains(.softBreak) == true
      text += isSoftBreak ? "\n" : String(attributed[run.range].characters)
      previous = blocks
    }
    return text.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  /// Cells of one row share a line, rows of a table and items of a list sit on their own lines, and anything else
  /// starts a new paragraph.
  private static func separator(
    between previous: [PresentationIntent.IntentType],
    and next: [PresentationIntent.IntentType]
  ) -> String {
    func shared(_ isKind: (PresentationIntent.Kind) -> Bool) -> Bool {
      guard let identity = next.last(where: { isKind($0.kind) })?.identity else { return false }
      return previous.last(where: { isKind($0.kind) })?.identity == identity
    }
    if shared(\.isTableRow) { return " | " }
    if shared(\.isTable) || shared(\.isList) { return "\n" }
    return "\n\n"
  }

  /// What a block starts with: a list item's bullet or number, or the indent of a later paragraph in the same item.
  private static func lead(
    of blocks: [PresentationIntent.IntentType],
    after previous: [PresentationIntent.IntentType]
  ) -> String {
    guard let index = blocks.firstIndex(where: \.kind.isListItem),
          case .listItem(let ordinal) = blocks[index].kind else { return "" }
    let indent = String(repeating: "  ", count: blocks.filter(\.kind.isListItem).count - 1)
    guard blocks[index].identity != previous.first(where: \.kind.isListItem)?.identity else { return indent + "  " }
    let isOrdered = blocks.dropFirst(index + 1).first?.kind == .orderedList
    return indent + (isOrdered ? "\(ordinal). " : "• ")
  }
}

private extension PresentationIntent.Kind {
  var isListItem: Bool {
    if case .listItem = self { return true }
    return false
  }

  var isList: Bool { self == .orderedList || self == .unorderedList }

  var isTable: Bool {
    if case .table = self { return true }
    return false
  }

  var isTableRow: Bool {
    switch self {
    case .tableRow, .tableHeaderRow: true
    default: false
    }
  }
}

/// A quote on its way into the composer, and the comment being written on it. Cite on an assistant
/// message starts one; tapping a quote already attached starts one on it, to edit its comment.
struct PromptInputCiting: Equatable {
  var quote: PromptInputQuote
  /// The attachment the comment edits; nil for a new citation, attached once the comment is done.
  var attachmentID: UUID?
  var comment: String
  /// Tells the text view it holds the comment now, not the draft.
  let id = UUID()

  init(quote: PromptInputQuote, attachmentID: UUID? = nil) {
    self.quote = quote
    self.attachmentID = attachmentID
    comment = quote.comment
  }

  /// The quote with its comment, as it goes into the attachments.
  var attachedQuote: PromptInputQuote {
    var quote = quote
    quote.comment = comment.trimmingCharacters(in: .whitespacesAndNewlines)
    return quote
  }

  static let placeholder = "Add an optional comment…"

  var title: String { attachmentID == nil ? "Cite" : "Edit comment" }

  /// The composer's primary button while it holds the comment.
  var actionLabel: String { attachmentID == nil ? "Attach" : "Save" }
}

/// Asks the composer to cite a quote. Each request carries a new id, so citing the same words twice
/// still starts a second citation.
struct PromptInputCiteRequest: Equatable {
  let id = UUID()
  let quote: PromptInputQuote
}

private struct PromptInputCiteRequestKey: EnvironmentKey {
  static let defaultValue: PromptInputCiteRequest? = nil
}

extension EnvironmentValues {
  var promptInputCiteRequest: PromptInputCiteRequest? {
    get { self[PromptInputCiteRequestKey.self] }
    set { self[PromptInputCiteRequestKey.self] = newValue }
  }
}

/// The composer's header while it holds a comment: what it is doing with Cancel, then the quote.
struct PromptInputCitingHeader: View {
  let citing: PromptInputCiting
  let onCancel: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .firstTextBaseline, spacing: 10) {
        Text(citing.title)
          .font(.caption)
          .foregroundStyle(.secondary)

        Spacer(minLength: 0)

        Button("Cancel", action: onCancel)
          .buttonStyle(.plain)
          .font(.caption)
          .foregroundStyle(.secondary)
          .accessibilityLabel(citing.attachmentID == nil ? "Cancel citation" : "Cancel editing the comment")
      }

      PromptInputQuoteBlock(text: citing.quote.text, lineLimit: 4)
    }
  }
}

/// Quoted words beside the quote bar, as Markdown draws a block quote.
struct PromptInputQuoteBlock: View {
  let text: String
  var lineLimit: Int

  var body: some View {
    HStack(spacing: 8) {
      RoundedRectangle(cornerRadius: 1)
        .fill(Color.aikitBlockquoteBar)
        .frame(width: 2)
      Text(text)
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .lineLimit(lineLimit)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    .fixedSize(horizontal: false, vertical: true)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Quote: \(text)")
  }
}

// MARK: - Sent quotes

private struct ConversationUserMessageQuotesKey: EnvironmentKey {
  static let defaultValue = ConversationUserMessageQuotesStore(value: nil)
}

struct ConversationUserMessageQuotesStore: @unchecked Sendable {
  var value: ((ChatMessage) -> [PromptInputQuote])?
}

extension EnvironmentValues {
  var conversationUserMessageQuotes: ((ChatMessage) -> [PromptInputQuote])? {
    get { self[ConversationUserMessageQuotesKey.self].value }
    set { self[ConversationUserMessageQuotesKey.self] = .init(value: newValue) }
  }
}

public extension View {
  /// The quotes a sent message cited, each drawn above its bubble with the comment it was sent with.
  /// The host reads them from wherever it keeps them with the message (its metadata, say).
  func conversationUserMessageQuotes(_ quotes: @escaping (ChatMessage) -> [PromptInputQuote]) -> some View {
    environment(\.conversationUserMessageQuotes, quotes)
  }
}

/// A quote a sent message cited, and the comment it was sent with, above the message's bubble. `Conversation` draws
/// these from `conversationUserMessageQuotes`; a host that draws a message of its own (inside an answer, say) places
/// them above its `UserBubble` the same way.
public struct UserMessageQuoteCard: View {
  public let quote: PromptInputQuote

  @Environment(\.colorScheme) private var colorScheme

  public init(quote: PromptInputQuote) {
    self.quote = quote
  }

  public var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      PromptInputQuoteBlock(text: quote.text, lineLimit: 3)
      if quote.comment.isEmpty == false {
        Text(quote.comment)
          .font(.subheadline)
          .foregroundStyle(.primary)
          .frame(maxWidth: .infinity, alignment: .leading)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 10)
    .frame(maxWidth: 280, alignment: .leading)
    .background {
      RoundedRectangle(cornerRadius: 14, style: .continuous)
        .strokeBorder(Color.secondary.opacity(colorScheme == .dark ? 0.35 : 0.22), lineWidth: 1)
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(quote.comment.isEmpty ? "Quote: \(quote.text)" : "Quote: \(quote.text). Your comment: \(quote.comment)")
  }
}
