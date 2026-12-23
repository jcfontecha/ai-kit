import SwiftUI
import Synchronization
import AIKit

#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

import ImageIO

public struct FileAttachment: Identifiable, Equatable {
  public var id: String
  public var filename: String?
  public var mediaType: String?

  public init(id: String, filename: String?, mediaType: String?) {
    self.id = id
    self.filename = filename
    self.mediaType = mediaType
  }
}

public struct FileAttachmentsRow: View {
  public var attachments: [FileAttachment]

  public init(attachments: [FileAttachment]) {
    self.attachments = attachments
  }

  public var body: some View {
    HStack(spacing: 8) {
      ForEach(attachments) { attachment in
        FileChip(filename: attachment.filename, mediaType: attachment.mediaType)
      }
    }
  }
}

public struct FileAttachmentPreview: View {
  public var attachment: ChatFilePart
  public var size: CGFloat
  public var cornerRadius: CGFloat
  /// Whether a picture keeps its own shape, `size` tall, rather than filling a square.
  public var keepsShape: Bool
  /// Whether a picture that is only a web address is fetched, rather than shown as an icon.
  public var loadsLinks: Bool

  @Environment(\.displayScale) private var displayScale
  @State private var thumbnail: CGImage?

  public init(
    attachment: ChatFilePart,
    size: CGFloat = 52,
    cornerRadius: CGFloat = 10,
    keepsShape: Bool = false,
    loadsLinks: Bool = false
  ) {
    self.attachment = attachment
    self.size = size
    self.cornerRadius = cornerRadius
    self.keepsShape = keepsShape
    self.loadsLinks = loadsLinks
  }

  /// Tall until the picture is read, as most pictures from a phone are.
  private var width: CGFloat {
    guard keepsShape else { return size }
    guard let thumbnail, thumbnail.height > 0 else { return size * 9 / 16 }
    return size * min(max(CGFloat(thumbnail.width) / CGFloat(thumbnail.height), 9 / 16), 16 / 9)
  }

  public var body: some View {
    ZStack {
      if let thumbnail {
        Image(decorative: thumbnail, scale: displayScale)
          .resizable()
          .scaledToFill()
          .clipped()
      } else {
        Image(systemName: iconName)
          .font(.system(size: size * 0.3, weight: .medium))
          .foregroundStyle(.secondary)
      }
    }
    .frame(width: width, height: size)
    .background(Color.secondary.opacity(0.12))
    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    .task(id: thumbnailCacheKey) {
      await loadThumbnailIfNeeded()
    }
  }

  private var iconName: String {
    if let mediaType = attachment.mediaType, mediaType.hasPrefix("image/") { return "photo" }
    return "paperclip"
  }

  private var shouldAttemptImagePreview: Bool {
    guard let mediaType = attachment.mediaType, mediaType.hasPrefix("image/") else { return false }
    return true
  }

  private var thumbnailMaxPixelSize: Int {
    Int((size * (keepsShape ? 16 / 9 : 1) * displayScale).rounded(.up))
  }

  private var thumbnailCacheKey: String {
    guard shouldAttemptImagePreview else { return "no-preview" }
    return makeAttachmentThumbnailCacheKey(attachment: attachment, maxPixelSize: thumbnailMaxPixelSize)
  }

  @MainActor
  private func loadThumbnailIfNeeded() async {
    guard shouldAttemptImagePreview else {
      thumbnail = nil
      return
    }
    thumbnail = await AttachmentThumbnail.load(attachment, maxPixelSize: thumbnailMaxPixelSize, loadsLinks: loadsLinks)
  }
}

/// A small copy of an attached picture, made off the main thread and kept while there is room.
enum AttachmentThumbnail {
  static func load(_ attachment: ChatFilePart, maxPixelSize: Int, loadsLinks: Bool) async -> CGImage? {
    let key = makeAttachmentThumbnailCacheKey(attachment: attachment, maxPixelSize: maxPixelSize)
    if let cached = await AttachmentThumbnailCache.shared.get(key) { return cached }
    // Someone is looking at its empty place. Any lower, and it waits for as long as the app is busy with something else.
    let created = await Task.detached(priority: .userInitiated) { () -> CGImage? in
      var data = attachmentDataForThumbnail(attachment: attachment)
      if data == nil, loadsLinks, case .url(let url) = attachment.data { data = try? await URLSession.shared.data(from: url).0 }
      guard let data else { return nil }
      return makeThumbnailCGImage(from: data, maxPixelSize: maxPixelSize)
    }.value
    if let created { await AttachmentThumbnailCache.shared.insert(created, for: key) }
    return created
  }

  private static let aspects = Mutex<[String: CGFloat]>([:])

  /// Width over height as the picture is shown, if it was read before (`readAspect(of:)`).
  static func aspect(of attachment: ChatFilePart) -> CGFloat? {
    aspects.withLock { $0[attachmentKeyFragment(attachment: attachment)] }
  }

  /// Reads a picture's width over height from the start of its file, off the main thread, and keeps it for `aspect(of:)`.
  /// One that is only a web address has none.
  static func readAspect(of attachment: ChatFilePart) async {
    await Task.detached(priority: .userInitiated) {
      guard let aspect = storedAspect(of: attachment) else { return }
      aspects.withLock { $0[attachmentKeyFragment(attachment: attachment)] = aspect }
    }.value
  }

  private static func storedAspect(of attachment: ChatFilePart) -> CGFloat? {
    let source: CGImageSource? = if case .url(let url) = attachment.data {
      url.isFileURL ? CGImageSourceCreateWithURL(url as CFURL, nil) : nil
    } else {
      attachmentDataForThumbnail(attachment: attachment).flatMap { CGImageSourceCreateWithData($0 as CFData, nil) }
    }
    guard let source, let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          let width = facts[kCGImagePropertyPixelWidth] as? CGFloat, let height = facts[kCGImagePropertyPixelHeight] as? CGFloat,
          width > 0, height > 0 else { return nil }
    let isTurned = (facts[kCGImagePropertyOrientation] as? UInt32).map { $0 >= 5 } ?? false
    return isTurned ? height / width : width / height
  }
}

public struct FileAttachmentPreviewRow: View {
  public var attachments: [ChatFilePart]
  public var size: CGFloat
  public var cornerRadius: CGFloat
  public var alignment: HorizontalAlignment
  public var keepsShape: Bool
  public var loadsLinks: Bool

  public init(
    attachments: [ChatFilePart],
    size: CGFloat = 52,
    cornerRadius: CGFloat = 10,
    alignment: HorizontalAlignment = .leading,
    keepsShape: Bool = false,
    loadsLinks: Bool = false
  ) {
    self.attachments = attachments
    self.size = size
    self.cornerRadius = cornerRadius
    self.alignment = alignment
    self.keepsShape = keepsShape
    self.loadsLinks = loadsLinks
  }

  public var body: some View {
    if attachments.count <= 3 {
      HStack(spacing: 8) {
        if alignment == .trailing { Spacer(minLength: 0) }
        ForEach(Array(attachments.enumerated()), id: \.offset) { _, attachment in
          FileAttachmentPreview(attachment: attachment, size: size, cornerRadius: cornerRadius, keepsShape: keepsShape, loadsLinks: loadsLinks)
        }
        if alignment == .leading { Spacer(minLength: 0) }
      }
      .frame(maxWidth: .infinity, alignment: alignment == .trailing ? .trailing : .leading)
    } else {
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 8) {
          if alignment == .trailing { Spacer(minLength: 0) }
          ForEach(Array(attachments.enumerated()), id: \.offset) { _, attachment in
            FileAttachmentPreview(attachment: attachment, size: size, cornerRadius: cornerRadius, keepsShape: keepsShape, loadsLinks: loadsLinks)
          }
          if alignment == .leading { Spacer(minLength: 0) }
        }
        .padding(.leading, 2)
        .padding(.trailing, 4)
      }
    }
  }
}

func attachmentDataForThumbnail(attachment: ChatFilePart) -> Data? {
  switch attachment.data {
  case .data(let data):
    return data
  case .base64(let base64):
    return Data(base64Encoded: base64)
  case .url(let url):
    guard url.isFileURL else { return nil }
    return try? Data(contentsOf: url)
  }
}

private func makeThumbnailCGImage(from data: Data, maxPixelSize: Int) -> CGImage? {
  guard maxPixelSize > 0 else { return nil }
  let sourceOptions: [CFString: Any] = [
    kCGImageSourceShouldCache: false,
    kCGImageSourceShouldCacheImmediately: false,
  ]
  guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions as CFDictionary) else { return nil }

  let thumbnailOptions: [CFString: Any] = [
    kCGImageSourceCreateThumbnailFromImageAlways: true,
    kCGImageSourceCreateThumbnailWithTransform: true,
    kCGImageSourceShouldCacheImmediately: true,
    kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
  ]
  return CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary)
}

private actor AttachmentThumbnailCache {
  static let shared = AttachmentThumbnailCache()

  private let cache: NSCache<NSString, CGImageBox> = {
    let cache = NSCache<NSString, CGImageBox>()
    cache.countLimit = 256
    cache.totalCostLimit = 48 * 1024 * 1024
    return cache
  }()

  func get(_ key: String) -> CGImage? {
    cache.object(forKey: key as NSString)?.image
  }

  func insert(_ image: CGImage, for key: String) {
    let cost = image.bytesPerRow * image.height
    cache.setObject(CGImageBox(image), forKey: key as NSString, cost: cost)
  }
}

private final class CGImageBox: NSObject {
  let image: CGImage
  init(_ image: CGImage) { self.image = image }
}

private func makeAttachmentThumbnailCacheKey(attachment: ChatFilePart, maxPixelSize: Int) -> String {
  "\(maxPixelSize)|\(attachmentKeyFragment(attachment: attachment))"
}

private func attachmentKeyFragment(attachment: ChatFilePart) -> String {
  let mediaType = attachment.mediaType ?? "unknown"
  let filename = attachment.filename ?? "nil"
  return "\(mediaType)|\(filename)|\(dataSignature(attachment.data))"
}

private func dataSignature(_ data: DataContent) -> String {
  switch data {
  case .data(let bytes):
    return "d:\(bytes.count):\(dataEdgeSignature(bytes))"
  case .base64(let base64):
    return "b64:\(base64.utf8.count):\(stringEdgeSignature(base64))"
  case .url(let url):
    return "u:\(url.absoluteString)"
  }
}

private func dataEdgeSignature(_ data: Data) -> String {
  guard data.isEmpty == false else { return "empty" }
  let prefix = dataUInt64Prefix(data)
  let suffix = dataUInt64Suffix(data)
  return String(format: "%016llx:%016llx", prefix, suffix)
}

private func stringEdgeSignature(_ string: String) -> String {
  guard string.isEmpty == false else { return "empty" }
  let prefix = String(string.prefix(16))
  let suffix = String(string.suffix(16))
  return "\(prefix):\(suffix)"
}

private func dataUInt64Prefix(_ data: Data) -> UInt64 {
  var value: UInt64 = 0
  let count = min(8, data.count)
  for i in 0..<count {
    value |= UInt64(data[data.startIndex.advanced(by: i)]) << (UInt64(i) * 8)
  }
  return value
}

private func dataUInt64Suffix(_ data: Data) -> UInt64 {
  var value: UInt64 = 0
  let count = min(8, data.count)
  for i in 0..<count {
    value |= UInt64(data[data.endIndex.advanced(by: -(count - i))]) << (UInt64(i) * 8)
  }
  return value
}

public struct FileChip: View {
  public var filename: String?
  public var mediaType: String?

  public init(filename: String?, mediaType: String?) {
    self.filename = filename
    self.mediaType = mediaType
  }

  public var body: some View {
    HStack(spacing: 6) {
      Image(systemName: iconName)
        .font(.caption)
      Text(filename ?? defaultLabel)
        .font(.caption)
        .lineLimit(1)
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 6)
    .background {
      Capsule().fill(Color.secondary.opacity(0.12))
    }
  }

  private var iconName: String {
    if let mediaType, mediaType.hasPrefix("image/") { return "photo" }
    return "paperclip"
  }

  private var defaultLabel: String {
    if let mediaType, mediaType.hasPrefix("image/") { return "Image" }
    return "File"
  }
}
