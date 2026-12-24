import SwiftUI

/// Something of the app's own that goes with a message, such as a note or a saved page. The composer and the conversation
/// show it as a small card with its picture and name.
public struct ChatAttachedItem: Identifiable, Equatable, Sendable {
  public var id: String
  /// Its name.
  public var title: String
  /// What kind of thing it is, under the name.
  public var detail: String?
  public var picture: CGImage?

  public init(id: String, title: String, detail: String? = nil, picture: CGImage? = nil) {
    self.id = id
    self.title = title
    self.detail = detail
    self.picture = picture
  }

  var label: String { [title, detail].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: ", ") }
}

/// The picture of an item with its name beside it, `height` tall with 6 points around the picture.
struct ChatAttachedItemLabel<Picture: View>: View {
  let item: ChatAttachedItem
  let height: CGFloat
  @ViewBuilder let picture: Picture

  static var inset: CGFloat { 6 }

  var body: some View {
    let side = height - 2 * Self.inset
    HStack(spacing: 9) {
      Color.secondary.opacity(0.12)
        .overlay { picture }
        .frame(width: (side * 0.7).rounded(), height: side)
        .clipShape(.rect(cornerRadius: 7, style: .continuous))
      VStack(alignment: .leading, spacing: 2) {
        Text(item.title)
          .font(.caption.weight(.semibold))
          // One long word, such as a handle, ends in … and isn't broken in two.
          .lineLimit(item.title.contains(" ") && (item.detail == nil || height > 56) ? 2 : 1)
          .multilineTextAlignment(.leading)
        if let detail = item.detail {
          Text(detail)
            .font(.caption2)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
      }
    }
    .padding(.leading, Self.inset)
  }
}
