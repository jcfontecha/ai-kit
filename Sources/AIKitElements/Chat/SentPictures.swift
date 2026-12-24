import AIKit
import QuickLook
import SwiftUI

/// What was attached to a sent message: a card for each item of the app's own, and the pictures of nothing else as one
/// block (`ChatTheme.PictureTheme.Arrangement.group`).
struct SentAttachments: View {
  let attachments: [ChatFilePart]
  let loadsLinks: Bool

  @Environment(\.conversationPictures) private var pictures

  var body: some View {
    let (items, rest) = Self.sorted(attachments, by: pictures)
    if !items.isEmpty {
      VStack(alignment: .trailing, spacing: 6) {
        ForEach(items, id: \.item.id) { SentItem(item: $0.item, picture: $0.picture, loadsLinks: loadsLinks) }
      }
    }
    if !rest.isEmpty { SentPictures(attachments: rest, loadsLinks: loadsLinks) }
  }

  /// Each item once, with the first of its pictures, and the pictures that are of none.
  static func sorted(
    _ attachments: [ChatFilePart], by pictures: [URL: ConversationPicture]
  ) -> (items: [(item: ChatAttachedItem, picture: ChatFilePart)], rest: [ChatFilePart]) {
    var items: [(item: ChatAttachedItem, picture: ChatFilePart)] = [], rest: [ChatFilePart] = []
    for attachment in attachments {
      if case .url(let url) = attachment.data, let item = pictures[url]?.item {
        if !items.contains(where: { $0.item.id == item.id }) { items.append((item, attachment)) }
      } else {
        rest.append(attachment)
      }
    }
    return (items, rest)
  }
}

/// An item of the app's own that went with a message.
private struct SentItem: View {
  let item: ChatAttachedItem
  let picture: ChatFilePart
  let loadsLinks: Bool

  @Environment(\.conversationPictures) private var pictures
  @Environment(\.conversationItemOpen) private var open
  @Environment(\.chatTheme) private var theme
  @Environment(\.colorScheme) private var scheme

  private static let height: CGFloat = 64

  var body: some View {
    // As wide as its name, up to where that is cut.
    ViewThatFits(in: .horizontal) {
      card.fixedSize(horizontal: true, vertical: false)
      card
    }
    .frame(maxWidth: 224, alignment: .trailing)
  }

  private var card: some View {
    let facts: ConversationPicture = if case .url(let url) = picture.data { pictures[url] ?? .init() } else { .init() }
    let side = Self.height - 2 * ChatAttachedItemLabel<EmptyView>.inset
    return Button { open?(item.id) } label: {
      ChatAttachedItemLabel(item: item, height: Self.height) {
        SentPicture(
          attachment: picture, size: CGSize(width: (side * 0.7).rounded(), height: side),
          facts: .init(isFromTop: facts.isFromTop, copy: facts.copy ?? item.picture), more: 0, loadsLinks: loadsLinks)
      }
      .padding(.trailing, 14)
      .frame(height: Self.height)
      .background(theme.message.bubbleColor(in: scheme), in: .rect(cornerRadius: 13, style: .continuous))
      .contentShape(.rect(cornerRadius: 13, style: .continuous))
    }
    .buttonStyle(.plain)
    .allowsHitTesting(open != nil)
    .accessibilityLabel(item.label)
  }
}

/// The pictures of a sent message as one block.
struct SentPictures: View {
  let attachments: [ChatFilePart]
  let loadsLinks: Bool

  @Environment(\.conversationPictures) private var pictures
  @State private var opened: URL?
  @State private var files: [URL] = []
  /// The picture alone whose shape was looked for, found or not.
  @State private var read: DataContent?

  var body: some View {
    let alone = attachments.count == 1 ? attachments.first : nil
    let aspect = alone.flatMap { AttachmentThumbnail.aspect(of: $0) ?? facts($0).aspect }
    let layout = SentPicturesLayout(count: attachments.count, aspect: aspect)
    ZStack(alignment: .topLeading) {
      ForEach(Array(zip(attachments, layout.places).enumerated()), id: \.offset) { index, item in
        let (attachment, place) = item
        Button { open(index) } label: {
          SentPicture(
            attachment: attachment, size: place.size, facts: facts(attachment),
            more: index == layout.places.count - 1 ? attachments.count - layout.places.count : 0, loadsLinks: loadsLinks)
          .clipShape(layout.shape(of: place))
          .contentShape(layout.shape(of: place))
        }
        .buttonStyle(.plain)
        .offset(x: place.minX, y: place.minY)
      }
    }
    .frame(width: layout.size.width, height: layout.size.height, alignment: .topLeading)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(label)
    .accessibilityAddTraits([.isImage, .isButton])
    .accessibilityAction { open(0) }
    .quickLookPreview($opened, in: files)
    // One seen for the first time shows once its shape is known, so it is never seen changing it.
    .opacity(alone == nil || aspect != nil || read == alone?.data ? 1 : 0)
    .task(id: alone?.data) {
      guard let alone, AttachmentThumbnail.aspect(of: alone) == nil else { return }
      await AttachmentThumbnail.readAspect(of: alone)
      read = alone.data
    }
  }

  private func facts(_ attachment: ChatFilePart) -> ConversationPicture {
    guard case .url(let url) = attachment.data else { return .init() }
    return pictures[url] ?? .init()
  }

  /// "3 photos", "2 photos and 1 clip".
  private var label: String {
    let clips = attachments.count { facts($0).clipLength != nil }, photos = attachments.count - clips
    return [(photos, "photo"), (clips, "clip")].filter { $0.0 > 0 }.map { "\($0.0) \($0.1)\($0.0 == 1 ? "" : "s")" }.joined(separator: " and ")
  }

  private func open(_ index: Int) {
    let all = attachments.enumerated().map { index, attachment in file(of: attachment, index) }
    files = all.compactMap(\.self)
    opened = all[index]
  }

  /// One that isn't on the device can't be opened.
  private func file(of attachment: ChatFilePart, _ index: Int) -> URL? {
    if case .url(let url) = attachment.data { return url.isFileURL ? url : nil }
    let data = attachmentDataForThumbnail(attachment: attachment)
    let file = URL.temporaryDirectory.appending(path: "Sent-\(index + 1)-\(attachment.filename ?? "photo.jpg")")
    return (try? data?.write(to: file)) == nil ? nil : file
  }
}

/// Where each picture of the block stands. Gaps are 4 points, and it is 224 wide at most.
struct SentPicturesLayout: Equatable {
  static let most = 6
  private static let gap: CGFloat = 4, small: CGFloat = 72, medium: CGFloat = 110, large: CGFloat = 148

  let places: [CGRect]
  let size: CGSize

  /// - Parameter aspect: Width over height of the first picture, for one that is alone.
  init(count: Int, aspect: CGFloat?) {
    let small = Self.small, medium = Self.medium, large = Self.large, gap = Self.gap
    func row(_ count: Int, _ side: CGFloat, top: CGFloat) -> [CGRect] {
      (0..<count).map { CGRect(x: CGFloat($0) * (side + gap), y: top, width: side, height: side) }
    }
    places = switch count {
    case ...0: []
    case 1:
      {
        let shape = min(max(aspect ?? 1, 4 / 5), 5 / 4)
        return [CGRect(x: 0, y: 0, width: (shape < 1 ? large * shape : large).rounded(), height: (shape > 1 ? large / shape : large).rounded())]
      }()
    case 2: row(2, medium, top: 0)
    case 3: row(1, large, top: 0) + [0, small + gap].map { CGRect(x: large + gap, y: $0, width: small, height: small) }
    case 4: row(2, small, top: 0) + row(2, small, top: small + gap)
    case 5: row(2, medium, top: 0) + row(3, small, top: medium + gap)
    default: row(3, small, top: 0) + row(3, small, top: small + gap)
    }
    size = places.reduce(CGRect.zero) { $0.union($1) }.size
  }

  /// Round at the block's own corners, and nearly square inside it.
  func shape(of place: CGRect) -> UnevenRoundedRectangle {
    func radius(_ isAtX: Bool, _ isAtY: Bool) -> CGFloat { isAtX && isAtY ? 20 : 5 }
    let isLeft = place.minX == 0, isRight = place.maxX == size.width, isTop = place.minY == 0, isBottom = place.maxY == size.height
    return UnevenRoundedRectangle(
      topLeadingRadius: radius(isLeft, isTop), bottomLeadingRadius: radius(isLeft, isBottom),
      bottomTrailingRadius: radius(isRight, isBottom), topTrailingRadius: radius(isRight, isTop), style: .continuous)
  }
}

/// One picture of the block, cropped to its place, which is there before it is.
private struct SentPicture: View {
  let attachment: ChatFilePart
  let size: CGSize
  let facts: ConversationPicture
  let more: Int
  let loadsLinks: Bool

  @Environment(\.chatTheme) private var theme
  @Environment(\.colorScheme) private var scheme
  @Environment(\.displayScale) private var displayScale
  @State private var picture: CGImage?
  @State private var isMissing = false

  var body: some View {
    theme.message.bubbleColor(in: scheme)
      .overlay(alignment: facts.isFromTop ? .top : .center) {
        if let picture = picture ?? facts.copy {
          Image(decorative: picture, scale: displayScale).resizable().scaledToFill().transition(.opacity)
        } else if isMissing {
          Image(systemName: isPicture ? "photo" : "paperclip").font(.system(size: 20, weight: .medium)).foregroundStyle(.secondary)
        }
      }
      .overlay(alignment: .bottomTrailing) {
        if let length = facts.clipLength, more == 0 {
          Text(Duration.seconds(length), format: .time(pattern: .minuteSecond))
            .font(.system(size: 11, weight: .semibold)).monospacedDigit()
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.5), radius: 2)
            .padding(.trailing, 9)
            .padding(.bottom, 8)
        }
      }
      .overlay {
        if more > 0 {
          Color.black.opacity(0.45)
            .overlay { Text("+\(more)").font(.system(size: 20, weight: .semibold)).foregroundStyle(.white) }
        }
      }
      .frame(width: size.width, height: size.height)
      .task(id: attachment.data) {
        // A tall or wide one fills its place by its shorter side.
        let side = Int((max(size.width, size.height) * 16 / 9 * displayScale).rounded(.up))
        let read = isPicture ? await AttachmentThumbnail.load(attachment, maxPixelSize: side, loadsLinks: loadsLinks) : nil
        guard !Task.isCancelled else { return }
        // In a copy's place it is only sharper.
        withAnimation(facts.copy == nil ? .easeOut(duration: 0.2) : nil) { (picture, isMissing) = (read, read == nil) }
      }
  }

  private var isPicture: Bool { attachment.mediaType?.hasPrefix("image/") == true }
}

/// What the app knows of a sent picture, for the `.group` arrangement (`conversationPictures(_:)`).
public struct ConversationPicture: Equatable, Sendable {
  /// How long the clip is, in seconds, that the picture stands for. It is shown over it.
  public var clipLength: Double?
  /// Whether what doesn't fit is cut from its bottom, as for one with a title at its top, rather than evenly.
  public var isFromTop: Bool
  /// What of the app's own the picture is of. The pictures of one item show as one card with its name, over the message's
  /// other pictures. A tap on it is `onConversationItemOpen(_:)`'s.
  public var item: ChatAttachedItem?
  /// The picture itself, small and upright, when the app has it at hand. It shows from the first moment, until the
  /// attachment has been read, and for good when that can't be.
  public var copy: CGImage?

  public init(clipLength: Double? = nil, isFromTop: Bool = false, item: ChatAttachedItem? = nil, copy: CGImage? = nil) {
    self.clipLength = clipLength
    self.isFromTop = isFromTop
    self.item = item
    self.copy = copy
  }

  /// The copy's width over its height.
  var aspect: CGFloat? { copy.flatMap { $0.height > 0 ? CGFloat($0.width) / CGFloat($0.height) : nil } }
}

private struct ConversationPicturesKey: EnvironmentKey {
  static let defaultValue: [URL: ConversationPicture] = [:]
}

private struct ConversationItemOpenKey: EnvironmentKey {
  static let defaultValue: (@MainActor @Sendable (String) -> Void)? = nil
}

extension EnvironmentValues {
  var conversationItemOpen: (@MainActor @Sendable (String) -> Void)? {
    get { self[ConversationItemOpenKey.self] }
    set { self[ConversationItemOpenKey.self] = newValue }
  }

  var conversationPictures: [URL: ConversationPicture] {
    get { self[ConversationPicturesKey.self] }
    set { self[ConversationPicturesKey.self] = newValue }
  }
}

public extension View {
  /// Opens an item of the app's own that went with a message (`ConversationPicture.item`), by its ID. Without this its card
  /// does nothing.
  func onConversationItemOpen(_ open: (@MainActor @Sendable (_ item: String) -> Void)?) -> some View {
    environment(\.conversationItemOpen, open)
  }

  /// Says what the pictures of sent messages are, by their addresses, in the `.group` arrangement.
  func conversationPictures(_ pictures: [URL: ConversationPicture]) -> some View {
    environment(\.conversationPictures, pictures)
  }
}
