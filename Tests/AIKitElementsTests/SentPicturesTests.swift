import AIKit
import ImageIO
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

  func testTheRowStaysTheDefault() {
    guard case .row = ChatTheme.standard.message.pictures.arrangement else { return XCTFail("A sent message's pictures stand in a row") }
  }
}
