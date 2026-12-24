import AIKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import XCTest

@testable import AIKitElements

final class SentPicturesTests: XCTestCase {
  private func layout(_ count: Int, _ aspect: CGFloat? = nil) -> SentPicturesLayout { .init(count: count, aspect: aspect) }

  func testAPictureAloneStaysNearItsShape() {
    XCTAssertEqual(layout(1, 9 / 16).size, CGSize(width: 118, height: 148))
    XCTAssertEqual(layout(1, 1).size, CGSize(width: 148, height: 148))
    XCTAssertEqual(layout(1, 16 / 9).size, CGSize(width: 148, height: 118))
    XCTAssertEqual(layout(1).size, CGSize(width: 148, height: 148))
  }

  func testTheBlockIsNeverWiderThan224AndItsPicturesAreSquares() {
    XCTAssertEqual((2...8).map { layout($0).size }, [
      CGSize(width: 224, height: 110), CGSize(width: 224, height: 148), CGSize(width: 148, height: 148), CGSize(width: 224, height: 186),
      CGSize(width: 224, height: 148), CGSize(width: 224, height: 148), CGSize(width: 224, height: 148),
    ])
    for count in 2...20 {
      let places = layout(count).places
      XCTAssertEqual(places.count, min(count, SentPicturesLayout.most))
      XCTAssertTrue(places.allSatisfy { $0.width == $0.height })
      for (index, place) in places.enumerated() {
        XCTAssertFalse(places[(index + 1)...].contains { $0.insetBy(dx: -3, dy: -3).intersects(place) }, "\(count)")
      }
    }
  }

  func testOnlyTheBlocksOwnCornersAreRound() {
    let three = layout(3), corners = three.places.map { three.shape(of: $0).cornerRadii }
    XCTAssertEqual(corners.map(\.topLeading), [20, 5, 5])
    XCTAssertEqual(corners.map(\.bottomLeading), [20, 5, 5])
    XCTAssertEqual(corners.map(\.topTrailing), [5, 20, 5])
    XCTAssertEqual(corners.map(\.bottomTrailing), [5, 5, 20])
  }

  func testAShapeIsKnownOnceItWasRead() async throws {
    let file = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).jpg")
    defer { try? FileManager.default.removeItem(at: file) }
    let context = try XCTUnwrap(CGContext(
      data: nil, width: 40, height: 30, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    let written = try XCTUnwrap(CGImageDestinationCreateWithURL(file as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
    // Taken with the phone upright: stored on its side.
    CGImageDestinationAddImage(written, try XCTUnwrap(context.makeImage()), [kCGImagePropertyOrientation: 6] as CFDictionary)
    XCTAssertTrue(CGImageDestinationFinalize(written))

    let bytes = try Data(contentsOf: file)
    for data in [DataContent.url(file), .base64(bytes.base64EncodedString()), .data(bytes)] {
      let picture = ChatFilePart(data: data, filename: file.lastPathComponent, mediaType: "image/jpeg")
      XCTAssertNil(AttachmentThumbnail.aspect(of: picture))
      await AttachmentThumbnail.readAspect(of: picture)
      XCTAssertEqual(AttachmentThumbnail.aspect(of: picture), 0.75)
    }
    let link = ChatFilePart(data: .url(try XCTUnwrap(URL(string: "https://example.com/a.jpg"))), mediaType: "image/jpeg")
    await AttachmentThumbnail.readAspect(of: link)
    XCTAssertNil(AttachmentThumbnail.aspect(of: link))
  }

  /// A rendered view runs no tasks, so what it shows is what is there from the first moment.
  @MainActor func testACopyShowsBeforeTheAttachmentIsRead() throws {
    let context = try XCTUnwrap(CGContext(
      data: nil, width: 90, height: 160, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: 90, height: 160))
    let copy = try XCTUnwrap(context.makeImage())
    func middle(of count: Int, _ copy: CGImage?) throws -> [UInt8] {
      let urls = try (0..<count).map { try XCTUnwrap(URL(string: "attachment:\($0)")) }
      let view = SentPictures(attachments: urls.map { ChatFilePart(data: .url($0), mediaType: "image/jpeg") }, loadsLinks: false)
        .conversationPictures(Dictionary(uniqueKeysWithValues: urls.map { ($0, ConversationPicture(copy: copy)) }))
      let drawn = try XCTUnwrap(ImageRenderer(content: view).cgImage)
      XCTAssertEqual(CGSize(width: drawn.width, height: drawn.height), layout(count, copy == nil ? nil : 9 / 16).size)
      var pixel = [UInt8](repeating: 0, count: 4)
      let one = try XCTUnwrap(CGContext(
        data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
      // The middle of the first picture.
      let side = layout(count, 9 / 16).places[0]
      one.draw(drawn, in: CGRect(x: -side.midX, y: side.midY - CGFloat(drawn.height), width: CGFloat(drawn.width), height: CGFloat(drawn.height)))
      return pixel
    }
    for count in [1, 9] {
      let shown = try middle(of: count, copy)
      XCTAssertTrue(shown[0] > 200 && shown[1] < 60 && shown[2] < 60, "\(shown)")
      let empty = try middle(of: count, nil)
      XCTAssertFalse(empty[0] > 200 && empty[1] < 60, "\(empty)")
    }
  }

  func testTheRowStaysTheDefault() {
    guard case .row = ChatTheme.standard.message.pictures.arrangement else { return XCTFail("A sent message's pictures stand in a row") }
  }
}

final class SentAttachmentsTests: XCTestCase {
  func testThePicturesOfAnItemAreOneCardAndTheOthersStayABlock() throws {
    let urls = try (0..<5).map { try XCTUnwrap(URL(string: "file:///\($0).jpg")) }
    let note = ChatAttachedItem(id: "note 1", title: "Ferry"), page = ChatAttachedItem(id: "page 2", title: "Bread", detail: "Saved")
    let pictures: [URL: ConversationPicture] = [urls[0]: .init(item: page), urls[1]: .init(item: page), urls[3]: .init(item: note), urls[4]: .init(clipLength: 3)]
    let (items, rest) = SentAttachments.sorted(urls.map { ChatFilePart(data: .url($0), mediaType: "image/jpeg") }, by: pictures)
    XCTAssertEqual(items.map(\.item), [page, note])
    XCTAssertEqual(items.map(\.picture.data), [.url(urls[0]), .url(urls[3])])
    XCTAssertEqual(rest.map(\.data), [.url(urls[2]), .url(urls[4])])
  }

  func testAnItemIsSaidByItsNameAndKind() {
    XCTAssertEqual(PromptInputAttachmentChip(attachment: .init(.item(.init(id: "1", title: "Bread", detail: "Saved")))).accessibilityLabel, "Bread, Saved")
    XCTAssertEqual(PromptInputAttachmentChip(attachment: .init(.item(.init(id: "1", title: "Bread")))).accessibilityLabel, "Bread")
  }
}
