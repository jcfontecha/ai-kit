import SwiftUI
import AIKit

/// Something attached to the composer's next message: a file, or a quote cited from the
/// conversation.
public struct PromptInputAttachment: Identifiable, Equatable, Sendable {
  public enum Content: Equatable, Sendable {
    case file(ChatFilePart)
    case quote(String)
  }

  public var id: UUID
  public var content: Content

  public init(id: UUID = UUID(), _ content: Content) {
    self.id = id
    self.content = content
  }

  public static func file(_ file: ChatFilePart) -> PromptInputAttachment {
    .init(.file(file))
  }

  public static func quote(_ text: String) -> PromptInputAttachment {
    .init(.quote(text))
  }

  /// The file, if this is one.
  public var file: ChatFilePart? {
    guard case let .file(file) = content else { return nil }
    return file
  }

  /// The quoted text, if this is a quote.
  public var quote: String? {
    guard case let .quote(text) = content else { return nil }
    return text
  }
}

// MARK: - Chip

/// An attachment as the composer shows it: a photo as its thumbnail, a quote or any other file on a
/// rounded card. The open composer lays these out in its header with a remove button; at rest it
/// tucks smaller, opaque copies of them behind its top edge.
struct PromptInputAttachmentChip: View {
  let attachment: PromptInputAttachment
  /// Opaque, for a card drawn over the conversation rather than inside the composer's glass.
  var isOpaque = false
  var onRemove: (() -> Void)?

  static let height: CGFloat = 52
  static let cardWidth: CGFloat = 150
  private static let cornerRadius: CGFloat = 10

  @Environment(\.colorScheme) private var colorScheme

  static func width(for attachment: PromptInputAttachment) -> CGFloat {
    showsThumbnail(attachment) ? height : cardWidth
  }

  private static func showsThumbnail(_ attachment: PromptInputAttachment) -> Bool {
    attachment.file?.mediaType?.hasPrefix("image/") == true
  }

  private var shape: RoundedRectangle {
    RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
  }

  /// The same gray as `FileAttachmentPreview`'s; opaque, it's laid on the background color.
  private var fill: some ShapeStyle {
    Color.secondary.opacity(isOpaque && colorScheme == .dark ? 0.24 : 0.12)
  }

  var body: some View {
    content
      .frame(width: Self.width(for: attachment), height: Self.height)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(accessibilityLabel)
      .background {
        if isOpaque { shape.fill(Color.platformBackground) }
      }
      .overlay(alignment: .topTrailing) {
        if let onRemove {
          Button(action: onRemove) {
            Image(systemName: "xmark")
              .font(.system(size: 8, weight: .bold))
              .foregroundStyle(.white)
              .frame(width: 16, height: 16)
              .background(.black.opacity(0.55), in: Circle())
              .padding(4)
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .accessibilityLabel("Remove \(name)")
        }
      }
  }

  @ViewBuilder
  private var content: some View {
    switch attachment.content {
    case .file(let file) where Self.showsThumbnail(attachment):
      FileAttachmentPreview(attachment: file, size: Self.height, cornerRadius: Self.cornerRadius)
    case .file(let file):
      HStack(spacing: 8) {
        Image(systemName: "doc")
          .font(.title3)
          .foregroundStyle(.secondary)
        VStack(alignment: .leading, spacing: 1) {
          Text(file.filename ?? "File")
            .font(.caption.weight(.semibold))
          Text(Self.detail(of: file))
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
        .lineLimit(1)
      }
      .modifier(CardLayout(trailingPadding: trailingPadding, fill: fill, shape: shape))
    case .quote(let text):
      HStack(spacing: 7) {
        RoundedRectangle(cornerRadius: 1)
          .fill(.secondary)
          .frame(width: 2)
        Text(text)
          .font(.caption)
          .lineLimit(2)
      }
      .fixedSize(horizontal: false, vertical: true)
      .modifier(CardLayout(trailingPadding: trailingPadding, fill: fill, shape: shape))
    }
  }

  /// Leaves room for the remove button.
  private var trailingPadding: CGFloat {
    onRemove == nil ? 10 : 24
  }

  private struct CardLayout<Fill: ShapeStyle>: ViewModifier {
    let trailingPadding: CGFloat
    let fill: Fill
    let shape: RoundedRectangle

    func body(content: Content) -> some View {
      content
        .padding(.leading, 10)
        .padding(.trailing, trailingPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(fill, in: shape)
    }
  }

  /// "PDF · 2.1 MB": the file's kind, and its size when it's at hand.
  static func detail(of file: ChatFilePart) -> String {
    let fileExtension = file.filename.map { ($0 as NSString).pathExtension } ?? ""
    let kind = fileExtension.isEmpty
      ? (file.mediaType?.split(separator: "/").last.map(String.init) ?? "File")
      : fileExtension
    let size: Int? = switch file.data {
    case .data(let data): data.count
    case .base64(let base64): base64.count / 4 * 3
    case .url: nil
    }
    guard let size else { return kind.uppercased() }
    return "\(kind.uppercased()) · \(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))"
  }

  var accessibilityLabel: String {
    if let quote = attachment.quote { "Quote: \(quote)" } else { name }
  }

  /// "Photo", the file's name, or "Quote".
  private var name: String {
    switch attachment.content {
    case .file where Self.showsThumbnail(attachment): "Photo"
    case .file(let file): file.filename ?? "File"
    case .quote: "Quote"
    }
  }
}

// MARK: - Peek

/// The attachments while the composer rests: its chips, smaller and opaque, tucked behind its top
/// edge and peeking out from the leading side. Each tilts a little; the newest sits right of and in
/// front of the others. Drawn behind the composer, sized to it.
struct PromptInputAttachmentPeek: View {
  let attachments: [PromptInputAttachment]
  /// While the composer is open the cards sink behind it, and its header lays the chips out.
  let isHidden: Bool
  let onTap: () -> Void

  @Environment(\.promptInputAttachmentsShowThroughGlass) private var showsThroughGlass

  var body: some View {
    GeometryReader { proxy in
      let cards = PromptInputAttachmentPeekLayout.cards(for: attachments, composerWidth: proxy.size.width)
      ZStack(alignment: .topLeading) {
        ForEach(Array(attachments.enumerated()), id: \.element.id) { index, attachment in
          let card = cards[index]
          PromptInputAttachmentChip(attachment: attachment, isOpaque: true)
            .scaleEffect(PromptInputAttachmentPeekLayout.scale, anchor: .topLeading)
            .frame(width: card.size.width, height: card.size.height, alignment: .topLeading)
            .shadow(color: .black.opacity(0.2), radius: 1.5, y: 1)
            .rotationEffect(card.tilt, anchor: UnitPoint(x: 0.5, y: 0.85))
            .offset(x: card.x, y: isHidden ? PromptInputAttachmentPeekLayout.sunkOffset : -card.peek)
            .opacity(isHidden ? 0 : 1)
            .zIndex(Double(index))
            .onTapGesture(perform: onTap)
            .accessibilityAddTraits(.isButton)
            // Dropped in from above, it springs a little too deep into the pocket and settles back.
            .transition(.asymmetric(
              insertion: .offset(y: -56).combined(with: .opacity),
              removal: .offset(y: -28).combined(with: .opacity)
            ))
        }
      }
      .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
      // Cut off: nothing of a card shows below the composer's top edge.
      .mask(alignment: .bottom) {
        Rectangle()
          .frame(height: proxy.size.height + 200)
          .offset(y: showsThroughGlass ? 0 : -proxy.size.height)
      }
    }
    // Sunk behind the open composer, the cards are only decoration: its header has the chips.
    .accessibilityHidden(isHidden)
    .allowsHitTesting(!isHidden)
    .animation(.spring(duration: 0.5, bounce: 0.3), value: attachments.map(\.id))
    .animation(.smooth(duration: 0.35), value: isHidden)
  }
}

/// Where each resting card goes, measured from the composer's top-leading corner.
enum PromptInputAttachmentPeekLayout {
  /// The cards are the open composer's chips at this size.
  static let scale: CGFloat = 0.8
  /// The first card's leading edge, in from the composer's.
  static let leadingInset: CGFloat = 22
  /// Each card behind the newest shows at most this much of its leading edge…
  static let maxReveal: CGFloat = 76
  /// …until they reach this fraction of the composer's width, after which they overlap more.
  static let maxWidthFraction: CGFloat = 0.9
  /// How far each card peeks above the composer, and its tilt, by its place in the row. Adding an
  /// attachment never changes the ones before it.
  static let peeks: [CGFloat] = [27, 24, 26, 23, 28, 25, 24, 27, 25]
  static let tilts: [Double] = [-3, 2.5, -2, 3, -2.5, 2, -3.5, 2.5, -1.5]
  /// The room the bar keeps above the composer for the cards: the tallest peek and a tilted corner.
  static let reservedHeight: CGFloat = 32
  /// How far below the composer's top edge the cards sink while it's open.
  static let sunkOffset: CGFloat = 10

  struct Card: Equatable {
    var x: CGFloat
    var peek: CGFloat
    var tilt: Angle
    var size: CGSize
  }

  static func cards(for attachments: [PromptInputAttachment], composerWidth: CGFloat) -> [Card] {
    let sizes = attachments.map {
      CGSize(
        width: PromptInputAttachmentChip.width(for: $0) * scale,
        height: PromptInputAttachmentChip.height * scale
      )
    }
    guard let last = sizes.last else { return [] }

    var xs: [CGFloat] = []
    var x = leadingInset
    for size in sizes {
      xs.append(x)
      x += min(size.width * 0.8, maxReveal)
    }

    let limit = composerWidth * maxWidthFraction
    if let lastX = xs.last, lastX > leadingInset, lastX + last.width > limit {
      let squeeze = max(0, (limit - last.width - leadingInset) / (lastX - leadingInset))
      xs = xs.map { leadingInset + ($0 - leadingInset) * squeeze }
    }

    return sizes.indices.map { index in
      Card(
        x: xs[index],
        peek: peeks[index % peeks.count],
        tilt: .degrees(tilts[index % tilts.count]),
        size: sizes[index]
      )
    }
  }
}

// MARK: - Environment

private struct PromptInputAttachmentsShowThroughGlassKey: EnvironmentKey {
  static let defaultValue = false
}

extension EnvironmentValues {
  var promptInputAttachmentsShowThroughGlass: Bool {
    get { self[PromptInputAttachmentsShowThroughGlassKey.self] }
    set { self[PromptInputAttachmentsShowThroughGlassKey.self] = newValue }
  }
}

public extension View {
  /// Prototype, to compare against the default before one of them goes: draws the tucked part of
  /// the resting attachments behind the composer's glass, refracted, instead of cutting the cards
  /// off at its top edge.
  @_spi(Prototype)
  func promptInputAttachmentsShowThroughGlass(_ showsThrough: Bool = true) -> some View {
    environment(\.promptInputAttachmentsShowThroughGlass, showsThrough)
  }
}
