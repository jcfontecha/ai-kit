#if os(macOS)
import XCTest
@testable import AIKitElements

/// What SwiftUI reports while it lays a conversation out is decided on once, after that layout. The positions are
/// from a real Claude Code chat in Slate for Mac, whose window AppKit stopped for never settling.
@MainActor
final class ConversationScrollerLayoutTests: XCTestCase {
  private func geometry(offsetY: CGFloat, contentHeight: CGFloat = 1093.5) -> ConversationScrollGeometry {
    ConversationScrollGeometry(offsetY: offsetY, contentHeight: contentHeight, containerHeight: 758, topInset: 66, bottomInset: 124)
  }

  private func report(_ scroller: ConversationScroller, offsetY: CGFloat, contentHeight: CGFloat = 1093.5, end: CGFloat? = nil) {
    scroller.reportFromLayout(
      geometry: (geometry(offsetY: offsetY, contentHeight: contentHeight), 4), endMarkerContentMaxY: end) { _ in }
  }

  private func settle() async { for _ in 0..<20 { await Task.yield() } }

  private func following() async -> ConversationScroller {
    let scroller = ConversationScroller()
    _ = scroller.appear(rows: [.init(id: "u", isAnchor: false), .init(id: "a", isAnchor: false)])
    report(scroller, offsetY: 249.5, contentHeight: 1073.5, end: 1073.5)
    await settle()
    XCTAssertTrue(scroller.isFollowing)
    return scroller
  }

  func testAnOffsetPassedThroughDuringLayoutDoesntReleaseFollow() async {
    let scroller = await following()
    // The reply grows 20 pt; the offset lands, is put back, and lands again before the layout is over.
    for (offset, end) in [(249.5, 1093.5), (269.5, nil), (249.5, nil), (269.5, nil)] as [(CGFloat, CGFloat?)] {
      report(scroller, offsetY: offset, end: end)
      XCTAssertTrue(scroller.isFollowing, "nothing is decided while the layout runs")
    }
    await settle()
    XCTAssertTrue(scroller.isFollowing)
    XCTAssertTrue(scroller.isAtEnd)
  }

  func testScrollingAwayReleasesFollowAndComingBackTakesItUp() async {
    let scroller = await following()
    report(scroller, offsetY: 100, contentHeight: 1073.5)
    await settle()
    XCTAssertFalse(scroller.isFollowing)
    XCTAssertFalse(scroller.isAtEnd)
    report(scroller, offsetY: 249.5, contentHeight: 1073.5)
    await settle()
    XCTAssertTrue(scroller.isFollowing)
  }

  /// A scroll bar drag reports no phase, so in the frame the reply also grew it can't be told from layout.
  func testADragInTheFrameTheReplyGrewReleasesFollowOnItsNextMove() async {
    let scroller = await following()
    report(scroller, offsetY: 269.5, end: 1093.5)
    report(scroller, offsetY: 180)
    await settle()
    report(scroller, offsetY: 170)
    await settle()
    XCTAssertFalse(scroller.isFollowing)
  }

  func testAMissedPinIsPerformedOnce() async {
    let scroller = await following()
    var commands: [ConversationScrollCommand] = []
    scroller.reportFromLayout(endMarkerContentMaxY: 1200) { commands.append($0) }
    scroller.reportFromLayout(geometry: (geometry(offsetY: 249.5, contentHeight: 1300), 4), endMarkerContentMaxY: 1300) { commands.append($0) }
    XCTAssertEqual(commands, [])
    await settle()
    XCTAssertEqual(commands, [.toEnd(animated: false)])
  }
}
#endif
