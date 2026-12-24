import CoreGraphics
import AIKit
import Testing

@testable import AIKitElements

private typealias K = ConversationScrollerConstants

private func geometry(
  offsetY: CGFloat = 0,
  contentHeight: CGFloat = 0,
  containerHeight: CGFloat = 600,
  topInset: CGFloat = 0,
  bottomInset: CGFloat = 24
) -> ConversationScrollGeometry {
  ConversationScrollGeometry(
    offsetY: offsetY,
    contentHeight: contentHeight,
    containerHeight: containerHeight,
    topInset: topInset,
    bottomInset: bottomInset
  )
}

private func row(_ id: String, anchor: Bool = false) -> ConversationScrollRow {
  ConversationScrollRow(id: id, isAnchor: anchor)
}

// Core resting at the end of a simple transcript: marker at 1000, viewport 600,
// no insets, end rest offset 400.
private func coreAtEnd() -> ConversationScrollerCore {
  var core = ConversationScrollerCore()
  core.endMarkerContentMaxY = 1000
  core.geometry = geometry(offsetY: 400, contentHeight: 1000)
  core.mode = .followingBottom
  return core
}

// appear [a1] at rest, then append the anchor row u1.
// em=200, rowGap 12, no padding: estRowTop = 212, target = 212 − 64 = 148,
// spacer = 148 + 600 − 200 = 548.
private func anchoredCore() -> ConversationScrollerCore {
  var core = ConversationScrollerCore()
  _ = core.handleAppear(rows: [row("a1")])
  core.endMarkerContentMaxY = 200
  core.geometry = geometry(offsetY: 0, contentHeight: 224)
  core.mode = .followingBottom
  let command = core.handleContentChange(rows: [row("a1"), row("u1", anchor: true)], rowGap: 12, bottomContentPadding: 0)
  precondition(command == .toOffset(y: 148))
  return core
}

// MARK: - At-end calibration

@Test func atEnd_isZeroAtPinRestWithInsets() {
  // Real trace from the push-nav demo: em=927 offset=151 tI=116 vH=660.
  var core = ConversationScrollerCore()
  core.endMarkerContentMaxY = 927
  core.geometry = geometry(offsetY: 151, contentHeight: 927, containerHeight: 660, topInset: 116, bottomInset: 98)
  #expect(core.distanceFromEnd == 0)
  #expect(core.isAtEnd)
}

@Test func atEnd_isTrueDuringRubberBandPastEnd() {
  var core = coreAtEnd()
  core.geometry.offsetY = 430
  #expect(core.distanceFromEnd < 0)
  #expect(core.isAtEnd)
}

@Test func atEnd_isFalseWithContentBelow() {
  var core = coreAtEnd()
  core.geometry.offsetY = 200
  #expect(core.distanceFromEnd == 200)
  #expect(core.isAtEnd == false)
}

@Test func atEnd_thresholdBoundary() {
  var core = coreAtEnd()
  core.geometry.offsetY = 400 - K.scrollEdgeThreshold
  #expect(core.isAtEnd)
  core.geometry.offsetY -= 1
  #expect(core.isAtEnd == false)
}

@Test func atEnd_ignoresSpacerSoAnchoredShortTurnCountsAtEnd() {
  // The marker sits before the tail spacer, so a freshly anchored short turn
  // (viewport extending into the spacer) still measures at/past the end.
  var core = ConversationScrollerCore()
  core.endMarkerContentMaxY = 600
  core.spacerHeight = 500
  core.geometry = geometry(offsetY: 100, contentHeight: 1100)
  #expect(core.distanceFromEnd == -100)
  #expect(core.isAtEnd)
}

// MARK: - Appear

@Test func appear_withRowsPinsEndAndMarksAnchorsHandled() {
  var core = ConversationScrollerCore()
  #expect(core.handleAppear(rows: [row("u1", anchor: true), row("a1")]) == .toEnd(animated: false))
  #expect(core.mode == .followingBottom)
  // The pre-existing anchor never re-anchors.
  core.endMarkerContentMaxY = 300
  core.geometry = geometry(offsetY: 0, contentHeight: 300)
  let next = core.handleContentChange(rows: [row("u1", anchor: true), row("a1")], rowGap: 12, bottomContentPadding: 0)
  #expect(next == nil)
  #expect(core.mode == .followingBottom)
}

@Test func appear_emptyEmitsNothing() {
  var core = ConversationScrollerCore()
  #expect(core.handleAppear(rows: []) == nil)
}

// MARK: - Release / re-pin / re-arm

@Test func release_onPureOffsetFrameOffEnd() {
  var core = coreAtEnd()
  _ = core.handleGeometryChange(geometry(offsetY: 200, contentHeight: 1000), totalDisplayCount: 0)
  #expect(core.mode == .freeScrolling)
}

@Test func churn_offTheEndRepinsInsteadOfReleasing() {
  // Keyboard churn from the real trace: container shrinks 660 -> 616 while
  // following; the frame is off the end but layout changed, so it re-pins.
  // Content height is unchanged (pure viewport churn), so the pin animates and
  // the conversation glides up with the keyboard instead of snapping.
  var core = ConversationScrollerCore()
  core.endMarkerContentMaxY = 927
  core.geometry = geometry(offsetY: 151, contentHeight: 927, containerHeight: 660, topInset: 116, bottomInset: 98)
  core.mode = .followingBottom
  let command = core.handleGeometryChange(
    geometry(offsetY: 151, contentHeight: 927, containerHeight: 616, topInset: 116, bottomInset: 142),
    totalDisplayCount: 0
  )
  #expect(command == .toEnd(animated: true))
  #expect(core.mode == .followingBottom)
}

@Test func churn_composerGrowthPinIsAnimated() {
  // The composer grows several lines: the bottom content inset rises and the
  // container shrinks with no content growth. The re-pin animates so the
  // conversation glides up rather than snapping under the growing composer.
  var core = coreAtEnd()
  let command = core.handleGeometryChange(
    geometry(offsetY: 400, contentHeight: 1000, containerHeight: 560, bottomInset: 64),
    totalDisplayCount: 0
  )
  #expect(command == .toEnd(animated: true))
  #expect(core.mode == .followingBottom)
}

@Test func churn_contentGrowthPinIsInstant() {
  // Streaming grew the content (contentHeight estimate rose, marker moved down)
  // off the end while following: the re-pin is instant so each streamed tick
  // snaps to the live edge without an animation stutter.
  var core = coreAtEnd()
  core.endMarkerContentMaxY = 1200
  let command = core.handleGeometryChange(
    geometry(offsetY: 400, contentHeight: 1300, containerHeight: 600),
    totalDisplayCount: 0
  )
  #expect(command == .toEnd(animated: false))
  #expect(core.mode == .followingBottom)
}

@Test func churn_atTheEndEmitsNothing() {
  // A growth frame the native size-change anchor already pinned in-pass
  // (marker already moved with it).
  var core = coreAtEnd()
  core.endMarkerContentMaxY = 1100
  let command = core.handleGeometryChange(geometry(offsetY: 500, contentHeight: 1100), totalDisplayCount: 0)
  #expect(command == nil)
  #expect(core.mode == .followingBottom)
}

@Test func rearm_atRealEndDropsSpacerAndFollows() {
  var core = coreAtEnd()
  core.mode = .freeScrolling
  core.spacerHeight = 500
  _ = core.handleGeometryChange(geometry(offsetY: 400, contentHeight: 1500), totalDisplayCount: 0)
  #expect(core.mode == .followingBottom)
  #expect(core.spacerHeight == 0)
}

@Test func rearm_doesNotFireDeepInsideSpacer() {
  // A grabbed anchored turn rests past the marker (inside the tail spacer).
  // isAtEnd is true there, but re-arming would drop the spacer and clamp the
  // offset against the reader's drag — must stay released.
  var core = coreAtEnd()
  core.mode = .freeScrolling
  core.spacerHeight = 500
  _ = core.handleGeometryChange(geometry(offsetY: 700, contentHeight: 1500), totalDisplayCount: 0)
  #expect(core.distanceFromEnd == -300)
  #expect(core.mode == .freeScrolling)
  #expect(core.spacerHeight == 500)
}

// MARK: - End marker events

@Test func marker_pinsWhileFollowingOffEnd() {
  var core = coreAtEnd()
  // Content grew below the fold: marker moves, geometry offset unchanged.
  let command = core.handleEndMarkerChange(contentMaxY: 1200)
  #expect(command == .toEnd(animated: false))
  #expect(core.mode == .followingBottom)
}

@Test func marker_atEndEmitsNothing() {
  var core = coreAtEnd()
  #expect(core.handleEndMarkerChange(contentMaxY: 1005) == nil)
}

@Test func marker_updatesSpacerWhileAnchored() {
  var core = anchoredCore()
  // The reply streams in below the anchored turn: marker 200 -> 400 shrinks
  // the spacer 1:1 (548 -> 348) with no command — zero movement.
  let command = core.handleEndMarkerChange(contentMaxY: 400)
  #expect(command == nil)
  #expect(core.spacerHeight == 348)
  #expect(core.mode == .anchoredToMessage)
}

// MARK: - Anchoring

@Test func anchor_appendedUserTurnPlacesTargetAndSpacer() {
  let core = anchoredCore()
  #expect(core.mode == .anchoredToMessage)
  #expect(core.anchoredRowID == "u1")
  #expect(core.spacerHeight == 548)
}

private func sent(_ id: String) -> ConversationScrollRow {
  ConversationScrollRow(id: id, isAnchor: false, takesToEnd: true)
}

@Test func sent_takesAReaderFurtherUpToTheEnd() {
  var core = coreAtEnd()
  _ = core.handleContentChange(rows: [row("a1")], rowGap: 12, bottomContentPadding: 0)
  let first = [row("a1"), sent("u1")]
  // At the end already, the size-change anchor follows natively.
  #expect(core.handleContentChange(rows: first, rowGap: 12, bottomContentPadding: 0) == nil)
  #expect(core.mode == .followingBottom)
  // A reply that arrives leaves a reader further up where they are; their own message doesn't.
  core.mode = .freeScrolling
  let answered = first + [row("a2")]
  #expect(core.handleContentChange(rows: answered, rowGap: 12, bottomContentPadding: 0) == nil)
  #expect(core.handleContentChange(rows: answered + [sent("u2")], rowGap: 12, bottomContentPadding: 0) == .toEnd(animated: true))
}

@Test func sent_leavesTheReaderWhereTheAppDoesNotAsk() {
  var core = coreAtEnd()
  _ = core.handleContentChange(rows: [row("u1"), row("a1")], rowGap: 12, bottomContentPadding: 0)
  core.mode = .freeScrolling
  #expect(core.handleContentChange(rows: [row("u1"), row("a1"), row("u2")], rowGap: 12, bottomContentPadding: 0) == nil)
  #expect(core.mode == .freeScrolling)
}

@Test func sent_isFoundInAPageThatStaysAsLong() {
  var core = coreAtEnd()
  let all = (0..<80).map { $0.isMultiple(of: 2) ? sent("m\($0)") : row("m\($0)") }
  _ = core.handleContentChange(rows: Array(all[0..<60]), rowGap: 12, bottomContentPadding: 0)
  core.mode = .freeScrolling
  // The new row pushes the first one out: 60 before, 60 after.
  #expect(core.handleContentChange(rows: Array(all[1..<61]), rowGap: 12, bottomContentPadding: 0) == .toEnd(animated: true))
  // A reply that does the same doesn't move the reader.
  core.mode = .freeScrolling
  #expect(core.handleContentChange(rows: Array(all[2..<62]), rowGap: 12, bottomContentPadding: 0) == nil)
  // Nor does a transcript that is read again under other ids.
  #expect(core.handleContentChange(rows: (0..<60).map { sent("n\($0)") }, rowGap: 12, bottomContentPadding: 0) == nil)
  #expect(core.mode == .freeScrolling)
}

@Test func anchor_estimateAccountsForBottomContentPaddingAndTopInset() {
  var core = ConversationScrollerCore()
  _ = core.handleAppear(rows: [row("a1")])
  core.endMarkerContentMaxY = 200
  core.geometry = geometry(offsetY: 0, contentHeight: 224, topInset: 70)
  let command = core.handleContentChange(rows: [row("a1"), row("u1", anchor: true)], rowGap: 12, bottomContentPadding: 16)
  // estRowTop = 200 − 16 + 12 = 196; target = 196 − 70 − 64 = 62.
  #expect(command == .toOffset(y: 62))
}

@Test func anchor_rowFrameCorrectsPlacement() {
  var core = anchoredCore()
  core.geometry.offsetY = 148 // placement landed
  // The row really laid out 26pt below the reading line (peek = 64).
  let command = core.handleAnchorRowFrame(viewportTop: 90)
  #expect(command == .toOffset(y: 174))
  // spacer = 174 + 600 − 200 = 574.
  #expect(core.spacerHeight == 574)
}

@Test func anchor_rowFrameIgnoresSubEpsilonDrift() {
  var core = anchoredCore()
  core.geometry.offsetY = 148
  #expect(core.handleAnchorRowFrame(viewportTop: 64.2) == nil)
}

@Test func anchor_spacerNeverNegativeAndModePersistsAfterExhaustion() {
  var core = anchoredCore()
  // The reply far overruns the spacer; anchoring stays engaged (new content
  // arrives offscreen) and the spacer clamps at zero.
  _ = core.handleEndMarkerChange(contentMaxY: 2000)
  #expect(core.spacerHeight == 0)
  #expect(core.mode == .anchoredToMessage)
  let command = core.handleGeometryChange(geometry(offsetY: 148, contentHeight: 2000), totalDisplayCount: 0)
  #expect(command == nil)
  #expect(core.mode == .anchoredToMessage)
}

@Test func anchor_multipleNewAnchorsWhileFollowingKeepsFollowing() {
  var core = ConversationScrollerCore()
  _ = core.handleAppear(rows: [row("a1")])
  core.endMarkerContentMaxY = 200
  core.geometry = geometry(offsetY: 0, contentHeight: 224)
  let command = core.handleContentChange(
    rows: [row("a1"), row("u1", anchor: true), row("u2", anchor: true)],
    rowGap: 12,
    bottomContentPadding: 0
  )
  #expect(command == nil)
  #expect(core.mode == .followingBottom)
  #expect(core.anchoredRowID == nil)
  // Batch members are marked handled: a later same-count update cannot anchor.
  let next = core.handleContentChange(
    rows: [row("a1"), row("u1", anchor: true), row("u2", anchor: true)],
    rowGap: 12,
    bottomContentPadding: 0
  )
  #expect(next == nil)
}

@Test func anchor_replacedMessageAnchorsExactlyOnce() {
  var core = ConversationScrollerCore()
  _ = core.handleAppear(rows: [row("u1", anchor: true), row("a1")])
  core.endMarkerContentMaxY = 300
  core.geometry = geometry(offsetY: 0, contentHeight: 300)
  // Same count, new id (edited/replaced user message).
  let first = core.handleContentChange(rows: [row("u2", anchor: true), row("a1")], rowGap: 12, bottomContentPadding: 0)
  #expect(core.mode == .anchoredToMessage)
  #expect(core.anchoredRowID == "u2")
  if case .toOffset = first {} else { Issue.record("expected a toOffset command") }
  let second = core.handleContentChange(rows: [row("u2", anchor: true), row("a1")], rowGap: 12, bottomContentPadding: 0)
  #expect(second == nil)
}

// MARK: - First content

@Test func firstContent_armsFollowingAndMarksAnchorsHandled() {
  var core = ConversationScrollerCore()
  let command = core.handleContentChange(rows: [row("u1", anchor: true), row("a1")], rowGap: 12, bottomContentPadding: 0)
  #expect(command == nil)
  #expect(core.mode == .followingBottom)
  let next = core.handleContentChange(rows: [row("u1", anchor: true), row("a1")], rowGap: 12, bottomContentPadding: 0)
  #expect(next == nil)
}

@Test func firstContent_loneUserSendAnchorsToReadingLine() {
  // The first message sent into an empty conversation arrives as a lone anchor
  // row (the reply has not streamed yet). It must anchor like any later send —
  // not stay following, which would let the reply drag the turn offscreen.
  var core = ConversationScrollerCore()
  _ = core.handleAppear(rows: [])
  core.endMarkerContentMaxY = 100
  core.geometry = geometry(offsetY: 0, contentHeight: 124)
  let command = core.handleContentChange(rows: [row("u1", anchor: true)], rowGap: 12, bottomContentPadding: 0)
  #expect(core.mode == .anchoredToMessage)
  #expect(core.anchoredRowID == "u1")
  if case .toOffset = command {} else { Issue.record("expected a toOffset anchor placement") }
  // The anchor is marked handled, so the streamed reply arriving below never
  // re-anchors and the turn holds still.
  let next = core.handleContentChange(rows: [row("u1", anchor: true), row("a1")], rowGap: 12, bottomContentPadding: 0)
  #expect(next == nil)
  #expect(core.mode == .anchoredToMessage)
}

// MARK: - Pagination

@Test func pagination_bumpsOnceNearTopUntilRowsLand() {
  var core = ConversationScrollerCore()
  // Window shows the last 60 of 100 messages.
  _ = core.handleAppear(rows: (40..<100).map { row("m\($0)") })
  core.endMarkerContentMaxY = 5000
  core.geometry = geometry(offsetY: 110, contentHeight: 5000)
  core.mode = .freeScrolling
  _ = core.handleGeometryChange(geometry(offsetY: 100, contentHeight: 5000), totalDisplayCount: 100)
  #expect(core.visibleCount == K.messagePageSize * 2)
  // A second near-top frame BEFORE the new rows land must not bump again.
  _ = core.handleGeometryChange(geometry(offsetY: 90, contentHeight: 5000), totalDisplayCount: 100)
  #expect(core.visibleCount == K.messagePageSize * 2)
}

@Test func pagination_prependRepinsPreviousFirstRowTop() {
  var core = ConversationScrollerCore()
  _ = core.handleAppear(rows: (40..<100).map { row("m\($0)") })
  core.endMarkerContentMaxY = 5000
  core.geometry = geometry(offsetY: 100, contentHeight: 5000)
  core.mode = .freeScrolling
  _ = core.handleGeometryChange(geometry(offsetY: 90, contentHeight: 5000), totalDisplayCount: 100)
  // The older page lands: the prior first row is now deeper in the list.
  let command = core.handleContentChange(
    rows: (0..<100).map { row("m\($0)") },
    rowGap: 12,
    bottomContentPadding: 0
  )
  #expect(command == .toRowTop(id: "m40"))
}

// MARK: - User intent / jump

@Test func userIntent_releasesModeButLeavesSpacer() {
  var core = anchoredCore()
  core.userScrollIntent()
  #expect(core.mode == .freeScrolling)
  #expect(core.anchoredRowID == nil)
  #expect(core.spacerHeight == 548)
}

@Test func scrollToEndRequested_clearsSpacerAndSettles() {
  var core = anchoredCore()
  let command = core.scrollToEndRequested()
  #expect(command == .toEnd(animated: true))
  #expect(core.mode == .settlingJump)
  #expect(core.spacerHeight == 0)
  #expect(core.anchoredRowID == nil)
}

@Test func settlingJump_settlesGeometricallyAtEnd() {
  var core = coreAtEnd()
  core.mode = .settlingJump
  core.geometry.offsetY = 200
  // Mid-animation, not at end: keeps settling.
  _ = core.handleGeometryChange(geometry(offsetY: 300, contentHeight: 1000), totalDisplayCount: 0)
  #expect(core.mode == .settlingJump)
  // Arrival at the end settles into following even if no .idle phase fires.
  _ = core.handleGeometryChange(geometry(offsetY: 400, contentHeight: 1000), totalDisplayCount: 0)
  #expect(core.mode == .followingBottom)
}

// MARK: - Scroll phases

@Test func phase_interactingReleasesAllModes() {
  var core = coreAtEnd()
  _ = core.handleScrollPhase(.interacting)
  #expect(core.mode == .freeScrolling)

  var anchored = anchoredCore()
  _ = anchored.handleScrollPhase(.interacting)
  #expect(anchored.mode == .freeScrolling)
  #expect(anchored.anchoredRowID == nil)
}

@Test func phase_trackingAnimatingDeceleratingDoNotRelease() {
  var core = anchoredCore()
  #expect(core.handleScrollPhase(.tracking) == nil)
  #expect(core.handleScrollPhase(.animating) == nil)
  #expect(core.handleScrollPhase(.decelerating) == nil)
  #expect(core.mode == .anchoredToMessage)
}

@Test func phase_idleSettlesJumpIntoFollowing() {
  var core = coreAtEnd()
  core.mode = .settlingJump
  #expect(core.handleScrollPhase(.idle) == nil)
  #expect(core.mode == .followingBottom)
}

@Test func phase_idleReassertsJumpThatSettledShort() {
  var core = coreAtEnd()
  core.mode = .settlingJump
  // Lazy row estimates shifted the content mid-flight; the jump landed short.
  core.geometry.offsetY = 200
  #expect(core.handleScrollPhase(.idle) == .toEnd(animated: true))
  #expect(core.mode == .settlingJump)
}

@Test func phase_idleRearmsAtRealEnd() {
  var core = coreAtEnd()
  core.mode = .freeScrolling
  core.spacerHeight = 200
  #expect(core.handleScrollPhase(.idle) == nil)
  #expect(core.mode == .followingBottom)
  #expect(core.spacerHeight == 0)
}

// MARK: - At-latest preference

// The arrow's value travels up as a preference past whatever the host layered
// between the conversation and the composer. Those siblings report the default,
// so the reduction has to be order-independent.

@Test func atLatestPreference_offTheEndSurvivesASiblingReportingTheDefault() {
  var value = ConversationIsAtLatestForScrollButtonPreferenceKey.defaultValue
  ConversationIsAtLatestForScrollButtonPreferenceKey.reduce(value: &value) { false }
  ConversationIsAtLatestForScrollButtonPreferenceKey.reduce(value: &value) { true }
  #expect(value == false)
}

@Test func atLatestPreference_atTheEndStaysAtTheEnd() {
  var value = ConversationIsAtLatestForScrollButtonPreferenceKey.defaultValue
  ConversationIsAtLatestForScrollButtonPreferenceKey.reduce(value: &value) { true }
  #expect(value)
}

// MARK: - Synchronous UIKit layout semantics

private func syncCoreAtEnd() -> ConversationScrollerCore {
  var core = ConversationScrollerCore(usesSynchronousLayout: true)
  _ = core.handleAppear(rows: [row("u0", anchor: true), row("a0")])
  core.endMarkerContentMaxY = 1000
  core.geometry = geometry(offsetY: 284, contentHeight: 1000, containerHeight: 600, topInset: 116, bottomInset: 98)
  core.mode = .followingBottom
  return core
}

@Test func syncLayout_anchorEmitsToAnchorRowAndResolvesExactOffsetInOnePass() {
  var core = syncCoreAtEnd()
  let command = core.handleContentChange(
    rows: [row("u0", anchor: true), row("a0"), row("u1", anchor: true)],
    rowGap: 16,
    bottomContentPadding: 16
  )
  #expect(command == .toAnchorRow(id: "u1", peek: K.previousItemPeek, animated: true))
  #expect(core.mode == .anchoredToMessage)
  #expect(core.anchoredRowID == "u1")

  // UIKit lays out u1 at content minY = 1016, total contentHeight = 1080.
  // target = 1016 - topInset(116) - peek(64) = 836.
  // spacer = 836 + 116 + 600 - 1080 = 472.
  let target = core.resolveAnchorPlacement(rowContentMinY: 1016, contentHeight: 1080)
  #expect(target == 836)
  #expect(core.spacerHeight == 472)
  #expect(core.anchoredTargetOffset == 836)
}

@Test func syncLayout_noPeekPutsTheSentMessageAtTheTop() {
  var core = syncCoreAtEnd()
  core.previousItemPeek = 0
  _ = core.handleContentChange(
    rows: [row("u0", anchor: true), row("a0"), row("u1", anchor: true)],
    rowGap: 16,
    bottomContentPadding: 16
  )
  // 1016 - topInset(116), with nothing of the previous turn above it.
  #expect(core.resolveAnchorPlacement(rowContentMinY: 1016, contentHeight: 1080) == 900)
}

@Test func syncLayout_firstSendIntoEmptyChatClampsToNegativeTopInsetAndReservesSpacer() {
  var core = ConversationScrollerCore(usesSynchronousLayout: true)
  _ = core.handleAppear(rows: [])
  core.geometry = geometry(offsetY: -116, contentHeight: 0, containerHeight: 600, topInset: 116, bottomInset: 98)

  let command = core.handleContentChange(
    rows: [row("u1", anchor: true)],
    rowGap: 16,
    bottomContentPadding: 16
  )
  #expect(command == .toAnchorRow(id: "u1", peek: K.previousItemPeek, animated: true))
  #expect(core.mode == .anchoredToMessage)

  // First row sits at contentPadding.top = 16; clamping to -topInset (-116)
  // keeps it visible below the nav bar instead of scrolling under it.
  // spacer = -116 + 116 + 600 - 80 = 520.
  let target = core.resolveAnchorPlacement(rowContentMinY: 16, contentHeight: 80)
  #expect(target == -116)
  #expect(core.spacerHeight == 520)
}

@Test func syncLayout_keyboardGrowthAbsorbsIntoSpacerWhileAnchored() {
  var core = syncCoreAtEnd()
  _ = core.handleContentChange(
    rows: [row("u0", anchor: true), row("a0"), row("u1", anchor: true)],
    rowGap: 16,
    bottomContentPadding: 16
  )
  let target = core.resolveAnchorPlacement(rowContentMinY: 1016, contentHeight: 1080)
  #expect(target == 836)
  #expect(core.spacerHeight == 472)

  // Keyboard rises 300pt: bottomInset 98 -> 398, containerHeight 600 -> 300.
  // Spacer shrinks 1:1 (472 -> 172) while anchoredTargetOffset stays 836.
  let command = core.handleGeometryChange(
    geometry(offsetY: 836, contentHeight: 1080, containerHeight: 300, topInset: 116, bottomInset: 398),
    totalDisplayCount: 3,
    isUserDragging: false
  )
  #expect(command == nil)
  #expect(core.mode == .anchoredToMessage)
  #expect(core.spacerHeight == 172)
  #expect(core.anchoredTargetOffset == 836)

  // Keyboard dismisses back to 98: containerHeight 300 -> 600 restores spacer to 472.
  let dismissCommand = core.handleGeometryChange(
    geometry(offsetY: 836, contentHeight: 1080, containerHeight: 600, topInset: 116, bottomInset: 98),
    totalDisplayCount: 3,
    isUserDragging: false
  )
  #expect(dismissCommand == nil)
  #expect(core.mode == .anchoredToMessage)
  #expect(core.spacerHeight == 472)
}

@Test func syncLayout_keyboardGrowthExceedingSpacerClampsAtZeroAndStaysAnchored() {
  var core = syncCoreAtEnd()
  _ = core.handleContentChange(
    rows: [row("u0", anchor: true), row("a0"), row("u1", anchor: true)],
    rowGap: 16,
    bottomContentPadding: 16
  )
  _ = core.resolveAnchorPlacement(rowContentMinY: 1016, contentHeight: 1450)
  // spacer = 836 + 116 + 600 - 1450 = 102.
  #expect(core.spacerHeight == 102)

  // Keyboard rises 300pt: spacer clamps cleanly to 0, mode stays anchored.
  let command = core.handleGeometryChange(
    geometry(offsetY: 836, contentHeight: 1450, containerHeight: 300, topInset: 116, bottomInset: 398),
    totalDisplayCount: 3,
    isUserDragging: false
  )
  #expect(command == nil)
  #expect(core.mode == .anchoredToMessage)
  #expect(core.spacerHeight == 0)
}

@Test func syncLayout_userDragCancelsAnimatedAnchorAndPreservesSpacer() {
  var core = syncCoreAtEnd()
  let command = core.handleContentChange(
    rows: [row("u0", anchor: true), row("a0"), row("u1", anchor: true)],
    rowGap: 16,
    bottomContentPadding: 16
  )
  #expect(command == .toAnchorRow(id: "u1", peek: K.previousItemPeek, animated: true))
  _ = core.resolveAnchorPlacement(rowContentMinY: 1016, contentHeight: 1080)
  #expect(core.spacerHeight == 472)

  // User grabs the scroll view mid-glide.
  core.userScrollIntent()
  #expect(core.mode == .freeScrolling)
  #expect(core.anchoredRowID == nil)
  #expect(core.anchoredTargetOffset == nil)
  #expect(core.spacerHeight == 472)

  // Dragging across the real end while finger is still down keeps spacer intact.
  _ = core.handleGeometryChange(
    geometry(offsetY: 364, contentHeight: 1080, containerHeight: 600, topInset: 116, bottomInset: 98),
    totalDisplayCount: 3,
    isUserDragging: true
  )
  #expect(core.mode == .freeScrolling)
  #expect(core.spacerHeight == 472)

  // Once idle at the real end, follow re-arms and clears the spacer.
  #expect(core.handleScrollPhase(.idle) == nil)
  #expect(core.mode == .followingBottom)
  #expect(core.spacerHeight == 0)
}

@Test func syncLayout_nonDragOffsetShiftDoesNotReleaseFollow() {
  var core = syncCoreAtEnd()
  // Even without a contentHeight change, isUserDragging == false never
  // falsely drops .followingBottom into .freeScrolling.
  let command = core.handleGeometryChange(
    geometry(offsetY: 200, contentHeight: 1000, containerHeight: 600, topInset: 116, bottomInset: 98),
    totalDisplayCount: 2,
    isUserDragging: false
  )
  #expect(core.mode == .followingBottom)
  #expect(command == .toEnd(animated: false))
}

@Test func syncLayout_prependEmitsPreserveRowOffsetAndComputesExactDelta() {
  var core = ConversationScrollerCore(usesSynchronousLayout: true)
  _ = core.handleAppear(rows: (60..<120).map { row("m\($0)") })
  core.endMarkerContentMaxY = 5000
  core.geometry = geometry(offsetY: -80, contentHeight: 5000, containerHeight: 600, topInset: 116, bottomInset: 98)
  core.mode = .freeScrolling

  let command = core.handleContentChange(
    rows: (0..<120).map { row("m\($0)") },
    rowGap: 16,
    bottomContentPadding: 16
  )
  #expect(command == .preserveRowOffset(id: "m60"))

  // m60 moved from content minY 16 -> 3216 (+3200pt). Preserving its exact
  // sub-row viewport position shifts offsetY -80 -> 3120.
  let adjusted = ConversationScrollerCore.adjustedOffsetForPrepend(
    currentOffsetY: -80,
    previousRowContentMinY: 16,
    updatedRowContentMinY: 3216,
    minOffsetY: -116
  )
  #expect(adjusted == 3120)
  // Verify viewport minY is identical: (16 - (-80) - 116) == (3216 - 3120 - 116) == -20.
  let beforeViewportMinY: CGFloat = 16 - (-80) - 116
  let afterViewportMinY: CGFloat = 3216 - adjusted - 116
  #expect(beforeViewportMinY == afterViewportMinY)
}

@Test func syncLayout_upwardFlickFromWithin8ptOfEndDoesNotRearmOrPullBack() {
  var core = syncCoreAtEnd()
  // User begins an upward flick right at the bottom (spacerHeight == 0).
  core.userScrollIntent()
  #expect(core.mode == .freeScrolling)

  // First drag frame moves 4pt up (still within 8pt of the end).
  let dragCommand = core.handleGeometryChange(
    geometry(offsetY: 280, contentHeight: 1000, containerHeight: 600, topInset: 116, bottomInset: 98),
    totalDisplayCount: 2,
    isUserDragging: true
  )
  #expect(dragCommand == nil)
  #expect(core.mode == .freeScrolling)

  // Finger lifts and deceleration carries the viewport past 8pt off-end
  // (`isUserDragging == false`). Must NOT pull back to bottom!
  let decelCommand = core.handleGeometryChange(
    geometry(offsetY: 240, contentHeight: 1000, containerHeight: 600, topInset: 116, bottomInset: 98),
    totalDisplayCount: 2,
    isUserDragging: false
  )
  #expect(decelCommand == nil)
  #expect(core.mode == .freeScrolling)
}

@Test func syncLayout_shortTranscriptRearmsFollowAfterBounce() {
  var core = ConversationScrollerCore(usesSynchronousLayout: true)
  _ = core.handleAppear(rows: [row("u1", anchor: true), row("a1")])
  core.endMarkerContentMaxY = 200
  core.geometry = geometry(offsetY: -116, contentHeight: 200, containerHeight: 600, topInset: 116, bottomInset: 98)

  // Reader slightly bounces a short transcript and lets go.
  core.userScrollIntent()
  #expect(core.mode == .freeScrolling)

  // Settles back at the only resting offset (-116). Clamped `realEndOffsetY`
  // equals -116, so `.idle` re-arms follow even though raw distanceFromEnd is -400.
  #expect(core.distanceFromEnd == -400)
  #expect(core.handleScrollPhase(.idle) == nil)
  #expect(core.mode == .followingBottom)
}

@Test func syncLayout_deletingOrClearingAnchoredTurnClearsAnchorTargetAndSpacer() {
  var core = syncCoreAtEnd()
  let rows = [row("u1", anchor: true), row("a1"), row("u2", anchor: true)]
  _ = core.handleContentChange(rows: rows, rowGap: 16, bottomContentPadding: 24)
  _ = core.resolveAnchorPlacement(rowContentMinY: 1000, contentHeight: 1060)
  #expect(core.mode == .anchoredToMessage)
  #expect(core.anchoredRowID == "u2")
  #expect(core.spacerHeight > 0)

  // Deleting the anchored message clears its anchor, target, and spacer.
  _ = core.handleContentChange(rows: [row("u1", anchor: true), row("a1")], rowGap: 16, bottomContentPadding: 24)
  #expect(core.anchoredRowID == nil)
  #expect(core.anchoredTargetOffset == nil)
  #expect(core.spacerHeight == 0)
  #expect(core.mode == .followingBottom)

  // Re-anchor then clear the entire transcript: spacer must stay 0 even after
  // subsequent empty geometry updates.
  _ = core.handleContentChange(rows: [row("u1", anchor: true), row("a1"), row("u3", anchor: true)], rowGap: 16, bottomContentPadding: 24)
  _ = core.resolveAnchorPlacement(rowContentMinY: 1000, contentHeight: 1060)
  #expect(core.spacerHeight > 0)

  _ = core.handleContentChange(rows: [], rowGap: 16, bottomContentPadding: 24)
  _ = core.handleGeometryChange(
    geometry(offsetY: -116, contentHeight: 0, containerHeight: 600, topInset: 116, bottomInset: 98),
    totalDisplayCount: 0,
    isUserDragging: false
  )
  #expect(core.anchoredRowID == nil)
  #expect(core.anchoredTargetOffset == nil)
  #expect(core.spacerHeight == 0)
  #expect(core.mode == .followingBottom)

  // Combined prepend + anchor deletion in a single update clears the stale
  // anchor and spacer while still returning `.preserveRowOffset`.
  _ = core.handleContentChange(rows: [row("u1", anchor: true), row("a1"), row("u4", anchor: true)], rowGap: 16, bottomContentPadding: 24)
  _ = core.resolveAnchorPlacement(rowContentMinY: 1000, contentHeight: 1060)
  #expect(core.anchoredRowID == "u4")
  #expect(core.spacerHeight > 0)

  let prependCommand = core.handleContentChange(
    rows: [row("old-0", anchor: true), row("u1", anchor: true), row("a1")],
    rowGap: 16,
    bottomContentPadding: 24
  )
  #expect(prependCommand == .preserveRowOffset(id: "u1"))
  #expect(core.anchoredRowID == nil)
  #expect(core.anchoredTargetOffset == nil)
  #expect(core.spacerHeight == 0)
}

// MARK: - Rows opened by hand

@Test func rowResize_releasesFollowAndHoldsThroughItsOwnGrowth() {
  var core = coreAtEnd()
  core.rowResizeBegan()
  #expect(core.mode == .freeScrolling)
  #expect(core.isFollowing == false)

  // The row's first frame of growth: content grows while the reader is still at the end.
  _ = core.handleGeometryChange(geometry(offsetY: 400, contentHeight: 1040), totalDisplayCount: 10)
  #expect(core.mode == .freeScrolling)
  _ = core.handleScrollPhase(.idle)
  #expect(core.mode == .freeScrolling)
}

@Test func rowResize_holdEndsWhenTheReaderScrolls() {
  var core = coreAtEnd()
  core.rowResizeBegan()
  core.endMarkerContentMaxY = 1200
  _ = core.handleGeometryChange(geometry(offsetY: 400, contentHeight: 1200), totalDisplayCount: 10)

  // Scrolling back to the new end re-arms follow.
  _ = core.handleGeometryChange(geometry(offsetY: 600, contentHeight: 1200), totalDisplayCount: 10)
  #expect(core.mode == .followingBottom)
}

@Test func rowResize_holdEndsOnScrollToLatest() {
  var core = coreAtEnd()
  core.rowResizeBegan()
  #expect(core.scrollToEndRequested() == .toEnd(animated: true))
  core.endMarkerContentMaxY = 1000
  _ = core.handleGeometryChange(geometry(offsetY: 400, contentHeight: 1000), totalDisplayCount: 10)
  #expect(core.mode == .followingBottom)
}

@Test func rowResize_settledResumesFollowWhenTheEndIsStillInView() {
  var core = coreAtEnd()
  core.rowResizeBegan()
  // The row fit: the end marker grew by less than the edge threshold below the viewport.
  core.endMarkerContentMaxY = 1004
  _ = core.handleGeometryChange(geometry(offsetY: 400, contentHeight: 1004), totalDisplayCount: 10)
  core.rowResizeSettled()
  #expect(core.mode == .followingBottom)
}

@Test func rowResize_settledResumesFollowInAShortConversation() {
  var core = ConversationScrollerCore()
  core.endMarkerContentMaxY = 300
  core.geometry = geometry(offsetY: 0, contentHeight: 300)
  core.mode = .followingBottom
  core.rowResizeBegan()
  // The row grew, and the whole transcript still fits in the 600pt viewport.
  core.endMarkerContentMaxY = 420
  _ = core.handleGeometryChange(geometry(offsetY: 0, contentHeight: 420), totalDisplayCount: 3)
  core.rowResizeSettled()
  #expect(core.mode == .followingBottom)
}

@Test func rowResize_settledKeepsAVisibleTailSpacer() {
  var core = anchoredCore()
  core.rowResizeBegan()
  core.rowResizeSettled()
  #expect(core.spacerHeight > 0)
  #expect(core.mode == .freeScrolling)
}

@Test func rowResize_settledKeepsTheReaderWhenTheRowPushedTheEndAway() {
  var core = coreAtEnd()
  core.rowResizeBegan()
  core.endMarkerContentMaxY = 1300
  _ = core.handleGeometryChange(geometry(offsetY: 400, contentHeight: 1300), totalDisplayCount: 10)
  core.rowResizeSettled()
  #expect(core.mode == .freeScrolling)
}

// MARK: - Replies read from their start

/// 1000 of content in a 200pt viewport, whose last reply begins at 700: its end rests at 800, its first line at 688.
private func readingCore(offsetY: CGFloat, start: CGFloat? = 700) -> ConversationScrollerCore {
  var core = ConversationScrollerCore(usesSynchronousLayout: true)
  _ = core.handleAppear(rows: [row("u1"), row("a1")])
  core.endMarkerContentMaxY = 1000
  core.geometry = geometry(offsetY: offsetY, contentHeight: 1000, containerHeight: 200)
  core.geometry.replyStartY = start
  return core
}

@Test func replyStart_followsTheEndUntilTheFirstLineIsAtTheTop() {
  // Room for all of it: the end, as without a start.
  #expect(readingCore(offsetY: 800, start: 830).followOffsetY == 800)
  #expect(readingCore(offsetY: 800, start: nil).followOffsetY == 800)
  let core = readingCore(offsetY: 800)
  #expect(core.followOffsetY == 700 - K.replyStartMargin)
  #expect(core.holdsReplyStart)
}

@Test func replyStart_holdsAsTheReplyGrowsAndFollowsWorkBelowIt() {
  var core = readingCore(offsetY: 688)
  var next = core.geometry
  next.contentHeight = 1100
  core.endMarkerContentMaxY = 1100
  #expect(core.handleGeometryChange(next, totalDisplayCount: 2, isUserDragging: false) == nil)
  #expect(core.mode == .followingBottom)
  next.contentHeight = 1130
  next.replyStartY = nil
  core.endMarkerContentMaxY = 1130
  #expect(core.handleGeometryChange(next, totalDisplayCount: 2, isUserDragging: false) == .toEnd(animated: false))
  #expect(core.followOffsetY == 930)
}

@Test func replyStart_leavesAReaderAtTheEndOfTheReply() {
  var core = readingCore(offsetY: 688)
  _ = core.scrollToEndRequested()
  core.geometry.offsetY = 800
  _ = core.handleScrollPhase(.idle)
  #expect(core.mode == .freeScrolling)
  _ = core.handleScrollPhase(.idle)
  #expect(core.mode == .freeScrolling)
  core.geometry.offsetY = 690
  _ = core.handleScrollPhase(.idle)
  #expect(core.mode == .followingBottom)
}

@Test func replyStart_isFollowedAfterASendFromFurtherUp() {
  var core = readingCore(offsetY: 100)
  core.userScrollIntent()
  let sent = ConversationScrollRow(id: "u2", isAnchor: false, takesToEnd: true)
  #expect(core.handleContentChange(rows: [row("u1"), row("a1"), sent], rowGap: 12, bottomContentPadding: 0) == .toEnd(animated: true))
  core.geometry.offsetY = 800
  _ = core.handleScrollPhase(.idle)
  #expect(core.mode == .followingBottom)
}

@Test func replyStart_aRowClosedAtTheEndLeavesTheReaderThere() {
  var core = readingCore(offsetY: 800)
  core.rowResizeBegan()
  core.rowResizeSettled()
  #expect(core.mode == .freeScrolling)
}

@Test func replyStart_isTheFirstWordsAfterTheWork() {
  func text(_ words: String) -> ChatMessagePart { .text(.init(id: words, text: words, state: .done)) }
  let work = ChatMessagePart.reasoning(.init(id: "r", text: "Hm.", state: .done)), slides = ChatMessagePart.data(.init(type: "data-slides", id: "s", data: .null))
  #expect(ReplyStart.part(in: [work]) == nil)
  #expect(ReplyStart.part(in: [work, text("Here they are.")]) == "part-1")
  #expect(ReplyStart.part(in: [work, slides, text(" "), text("One."), slides, text("Two.")]) == "part-3")
  #expect(ReplyStart.part(in: [text("I'll look."), work]) == nil)
}
