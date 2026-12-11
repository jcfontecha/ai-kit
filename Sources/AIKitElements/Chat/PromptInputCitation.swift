import SwiftUI
import AIKit

// MARK: - Citing

extension PromptInputQuote {
  /// Markdown as a reader sees it: the words without their marks (`**`, links' targets), line breaks kept. Cite
  /// quotes what the message says, not how it was written.
  static func plainText(fromMarkdown markdown: String) -> String {
    let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
    guard let attributed = try? AttributedString(markdown: markdown, options: options) else { return markdown }
    return String(attributed.characters)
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

/// A quote a sent message cited, and the comment it was sent with, above the message's bubble.
struct UserMessageQuoteCard: View {
  let quote: PromptInputQuote

  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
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
