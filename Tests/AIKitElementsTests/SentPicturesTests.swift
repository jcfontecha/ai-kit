import AIKit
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

  func testTheRowStaysTheDefault() {
    guard case .row = ChatTheme.standard.message.pictures.arrangement else { return XCTFail("A sent message's pictures stand in a row") }
  }
}
