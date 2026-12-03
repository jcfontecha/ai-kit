#if os(iOS)
import Foundation
import Observation
import SwiftUI
import Testing
import UIKit
import AIKit
import AIKitProviders
@testable import AIKitElements

private struct TestHostTagKey: EnvironmentKey {
  static let defaultValue: String = "default-tag"
}

private extension EnvironmentValues {
  var testHostTag: String {
    get { self[TestHostTagKey.self] }
    set { self[TestHostTagKey.self] = newValue }
  }
}

@MainActor
private final class TagRecorder {
  var tags: [String: String] = [:]
}

@MainActor
@Observable
private final class HarnessModel {
  var messages: [ChatMessage]
  var status: ChatStatus = .ready
  var anchorsNewUserMessagesToTop: Bool = true
  var showsScrollButton: Bool = true
  var scrollToLatestRequest: Int = 0
  var isAtLatestForScrollButton: Bool = true
  var hostTag: String = "initial-tag"
  @ObservationIgnored let tagRecorder = TagRecorder()

  init(messages: [ChatMessage] = []) {
    self.messages = messages
  }
}

private struct DefaultConversationHostView: View {
  let model: HarnessModel

  var body: some View {
    Conversation(messages: model.messages, status: model.status)
      .conversationAnchorsNewUserMessagesToTop(model.anchorsNewUserMessagesToTop)
      .conversationShowsScrollToLatestButton(model.showsScrollButton)
      .conversationScrollToLatestRequest(
        Binding(
          get: { model.scrollToLatestRequest },
          set: { model.scrollToLatestRequest = $0 }
        )
      )
      .onPreferenceChange(ConversationIsAtLatestForScrollButtonPreferenceKey.self) { value in
        model.isAtLatestForScrollButton = value
      }
  }
}

private struct CustomRowHostView: View {
  let model: HarnessModel

  var body: some View {
    Conversation(messages: model.messages, status: model.status) { message in
      TaggedRow(message: message, recorder: model.tagRecorder)
    }
    .environment(\.testHostTag, model.hostTag)
  }

  private struct TaggedRow: View {
    let message: ChatMessage
    let recorder: TagRecorder
    @Environment(\.testHostTag) private var hostTag

    var body: some View {
      let _ = { recorder.tags[message.id] = hostTag }()
      let messageText = message.parts.compactMap { part -> String? in
        guard case let .text(t) = part else { return nil }
        return t.text
      }.joined()
      Text("\(message.id): \(hostTag) | \(messageText)")
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
    }
  }
}

@MainActor
private final class WindowHarness {
  let window: UIWindow
  let hostingController: UIViewController
  let model: HarnessModel

  init(
    model: HarnessModel,
    useCustomRow: Bool = false,
    safeAreaInsets: UIEdgeInsets = UIEdgeInsets(top: 59, left: 0, bottom: 34, right: 0)
  ) throws {
    self.model = model
    let rootView: AnyView = useCustomRow
      ? AnyView(CustomRowHostView(model: model))
      : AnyView(DefaultConversationHostView(model: model))

    let hc = UIHostingController(rootView: rootView)
    hc.additionalSafeAreaInsets = safeAreaInsets
    self.hostingController = hc

    let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
    self.window = UIWindow(windowScene: scene)
    window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
    window.rootViewController = hc
    window.makeKeyAndVisible()
    pump(0.12)
  }

  isolated deinit {
    window.isHidden = true
    window.rootViewController = nil
  }

  func pump(_ duration: TimeInterval = 0.08) {
    window.setNeedsLayout()
    window.layoutIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(duration))
    window.layoutIfNeeded()
  }

  func findCollectionView() throws -> UICollectionView {
    func search(_ view: UIView) -> UICollectionView? {
      if let cv = view as? UICollectionView { return cv }
      for subview in view.subviews {
        if let found = search(subview) { return found }
      }
      return nil
    }
    return try #require(search(hostingController.view))
  }

  func baseBottomInset(for cv: UICollectionView) -> CGFloat {
    let systemSafeBottom = max(0, cv.adjustedContentInset.bottom - cv.contentInset.bottom)
    return systemSafeBottom + ConversationScrollerConstants.extraBottomPadding
  }

  func distanceFromEnd(for cv: UICollectionView) -> CGFloat {
    let topInset = cv.adjustedContentInset.top
    let baseBottom = baseBottomInset(for: cv)
    let containerHeight = max(0, cv.bounds.height - topInset - baseBottom)
    return cv.contentSize.height - cv.contentOffset.y - topInset - containerHeight
  }

  func viewportMinY(forRowAt index: Int, in cv: UICollectionView) throws -> CGFloat {
    let indexPath = IndexPath(item: index, section: 0)
    let attrs = try #require(cv.layoutAttributesForItem(at: indexPath))
    return attrs.frame.minY - cv.contentOffset.y - cv.adjustedContentInset.top
  }

  func spacerHeight(for cv: UICollectionView) -> CGFloat {
    max(0, cv.contentInset.bottom - ConversationScrollerConstants.extraBottomPadding)
  }
}

private func makeMessage(id: String, role: MessageRole, text: String) -> ChatMessage {
  ChatMessage(
    id: id,
    role: role,
    parts: [.text(.init(id: "\(id).text", text: text, state: .done))]
  )
}

private func makeTranscript(count: Int, prefix: String = "m") -> [ChatMessage] {
  (0..<count).map { index in
    let isUser = index.isMultiple(of: 2)
    let role: MessageRole = isUser ? .user : .assistant
    let body = isUser
      ? "User turn \(index): checking scroll stability and layout."
      : "Assistant reply \(index): this is a multi-line response with enough words to wrap across multiple lines inside a 390pt viewport so the transcript overflows cleanly."
    return makeMessage(id: "\(prefix)\(index)", role: role, text: body)
  }
}

@Suite(.serialized)
@MainActor
struct ConversationiOSScrollTests {

  // 1. Saved transcript open: lands at bottom (±1pt), jump arrow hidden, prior anchors ignored.
  @Test func savedTranscriptOpen_landsAtBottomAndHidesJumpButton() throws {
    let model = HarnessModel(messages: makeTranscript(count: 24))
    let harness = try WindowHarness(model: model)
    let cv = try harness.findCollectionView()

    #expect(cv.contentSize.height > cv.bounds.height)
    #expect(abs(harness.distanceFromEnd(for: cv)) <= 1.0)
    #expect(model.isAtLatestForScrollButton == true)

    // Re-publishing unchanged transcript never yanks to a prior user anchor.
    let offsetAfterOpen = cv.contentOffset.y
    model.status = .ready
    harness.pump(0.1)
    #expect(abs(cv.contentOffset.y - offsetAfterOpen) <= 1.0)
    #expect(abs(harness.distanceFromEnd(for: cv)) <= 1.0)
  }

  // 2. First send into empty chat & follow-up send: anchored in a single pass with tail spacer.
  @Test func firstSendAndFollowUpSend_anchorCleanlyWithTailSpacer() throws {
    let model = HarnessModel(messages: [])
    let harness = try WindowHarness(model: model)
    let cv = try harness.findCollectionView()

    // First send into empty chat: clamps to top padding (16pt below top safe area)
    // and reserves tail space in contentInset.bottom so the streaming reply
    // cannot drag the first turn offscreen.
    model.messages = [makeMessage(id: "u1", role: .user, text: "First prompt")]
    harness.pump(0.15)

    let firstViewportMinY = try harness.viewportMinY(forRowAt: 0, in: cv)
    #expect(abs(firstViewportMinY - 16) <= 1.0)
    #expect(harness.spacerHeight(for: cv) > 400)

    // Add a reply tall enough that the follow-up turn sits below the 64pt peek line.
    model.messages.append(
      makeMessage(
        id: "a1",
        role: .assistant,
        text: Array(repeating: "Detailed explanation paragraph for the first response.", count: 6).joined(separator: " ")
      )
    )
    harness.pump(0.15)

    // Follow-up send: should glide to exact 64pt below top safe area (±1pt)
    // with remaining tail space held in contentInset.bottom.
    model.messages.append(makeMessage(id: "u2", role: .user, text: "Follow-up question"))
    harness.pump(0.5)

    let followUpViewportMinY = try harness.viewportMinY(forRowAt: 2, in: cv)
    #expect(abs(followUpViewportMinY - ConversationScrollerConstants.previousItemPeek) <= 1.0)
    #expect(harness.spacerHeight(for: cv) > 300)
  }

  // 3. Streaming reply growth (short -> overflowing): anchored row stays locked (±0.5pt)
  // while contentInset.bottom shrinks 1:1 to 0; overflow stays anchored (no yank).
  @Test func streamingReplyGrowth_locksAnchoredRowAndShrinksSpacerToZero() throws {
    let model = HarnessModel(messages: makeTranscript(count: 6))
    let harness = try WindowHarness(model: model)
    let cv = try harness.findCollectionView()

    let anchorIndex = model.messages.count
    model.messages.append(makeMessage(id: "u-stream", role: .user, text: "Stream a long answer"))
    harness.pump(0.5)

    let anchoredMinY = try harness.viewportMinY(forRowAt: anchorIndex, in: cv)
    #expect(abs(anchoredMinY - ConversationScrollerConstants.previousItemPeek) <= 1.0)

    var previousSpacer = harness.spacerHeight(for: cv)
    #expect(previousSpacer > 300)

    let replyID = "a-stream"
    model.messages.append(makeMessage(id: replyID, role: .assistant, text: "Chunk 1."))
    harness.pump(0.12)

    let chunkCounts = [3, 8, 16, 40]
    for count in chunkCounts {
      let text = (1...count).map { "Line \($0): streaming content growing smoothly below the anchored user message." }.joined(separator: "\n")
      model.messages[model.messages.count - 1] = makeMessage(id: replyID, role: .assistant, text: text)
      harness.pump(0.12)

      let currentMinY = try harness.viewportMinY(forRowAt: anchorIndex, in: cv)
      #expect(abs(currentMinY - anchoredMinY) <= 0.5)

      let currentSpacer = harness.spacerHeight(for: cv)
      #expect(currentSpacer <= previousSpacer + 0.5)
      previousSpacer = currentSpacer
    }

    // Overflowed viewport: spacer hit 0, row still anchored (no yank), jump button visible.
    #expect(harness.spacerHeight(for: cv) <= 0.5)
    let finalMinY = try harness.viewportMinY(forRowAt: anchorIndex, in: cv)
    #expect(abs(finalMinY - anchoredMinY) <= 0.5)
    #expect(model.isAtLatestForScrollButton == false)
  }

  // 4. User drag interruption: releases mode without dropping spacer; returning to real end re-arms and clears spacer.
  @Test func userDragInterruption_preservesSpacerUntilReturningToRealEnd() throws {
    let model = HarnessModel(messages: makeTranscript(count: 8))
    let harness = try WindowHarness(model: model)
    let cv = try harness.findCollectionView()

    model.messages.append(makeMessage(id: "u-drag", role: .user, text: "Anchor then drag"))
    harness.pump(0.5)

    let spacerBeforeDrag = harness.spacerHeight(for: cv)
    #expect(spacerBeforeDrag > 300)

    // Simulate user drag upward out of anchor mode.
    cv.delegate?.scrollViewWillBeginDragging?(cv)
    cv.contentOffset.y -= 60
    cv.delegate?.scrollViewDidScroll?(cv)
    cv.delegate?.scrollViewDidEndDragging?(cv, willDecelerate: false)
    harness.pump(0.1)

    // Spacer must remain untouched so content doesn't clamp/snap under the reader.
    #expect(abs(harness.spacerHeight(for: cv) - spacerBeforeDrag) <= 0.5)

    // Scroll back to the real content end and settle -> follow re-arms and clears spacer.
    let realEndOffsetY = cv.contentSize.height - cv.adjustedContentInset.top - (cv.bounds.height - cv.adjustedContentInset.top - harness.baseBottomInset(for: cv))
    cv.contentOffset.y = realEndOffsetY
    cv.delegate?.scrollViewDidScroll?(cv)
    cv.delegate?.scrollViewDidEndDecelerating?(cv)
    harness.pump(0.1)

    #expect(harness.spacerHeight(for: cv) <= 0.5)
    #expect(abs(harness.distanceFromEnd(for: cv)) <= 1.0)

    // Appending a new assistant chunk while re-armed keeps following bottom.
    model.messages.append(makeMessage(id: "a-after-rearm", role: .assistant, text: "New reply after re-arming follow mode."))
    harness.pump(0.15)
    #expect(abs(harness.distanceFromEnd(for: cv)) <= 1.0)
  }

  // 5. Real upward pagination from a >60-row transcript preserves exact viewport minY (±0.5pt).
  @Test func prependOlderPage_preservesExactViewportMinYOfReferenceRow() throws {
    let model = HarnessModel(messages: makeTranscript(count: 100, prefix: "p-"))
    let harness = try WindowHarness(model: model)
    let cv = try harness.findCollectionView()

    // Initial page renders only the newest 60 messages (`p-40` .. `p-99`).
    #expect(cv.numberOfItems(inSection: 0) == ConversationScrollerConstants.messagePageSize)

    // Scroll close to the top, just outside `loadOlderTopThreshold` (300pt),
    // so `p-40` is materialized at index 0 before paging triggers.
    let topInset = cv.adjustedContentInset.top
    cv.delegate?.scrollViewWillBeginDragging?(cv)
    cv.contentOffset.y = -topInset + 340
    cv.delegate?.scrollViewDidScroll?(cv)
    harness.pump(0.12)
    #expect(cv.numberOfItems(inSection: 0) == ConversationScrollerConstants.messagePageSize)

    let prePageContentMinY = try #require(cv.layoutAttributesForItem(at: IndexPath(item: 0, section: 0))).frame.minY

    // Cross the top threshold (`offsetY + topInset < 300`) to trigger real
    // automatic pagination (`visibleCount`: 60 -> 120, loading all 100 rows).
    let triggerOffsetY = -topInset + 120
    let expectedViewportMinY = prePageContentMinY - triggerOffsetY - topInset
    cv.contentOffset.y = triggerOffsetY
    cv.delegate?.scrollViewDidScroll?(cv)
    cv.delegate?.scrollViewDidEndDragging?(cv, willDecelerate: false)
    harness.pump(0.2)

    // `p-40` moved from index 0 to index 40, keeping its exact viewport minY.
    #expect(cv.numberOfItems(inSection: 0) == 100)
    let afterMinY = try harness.viewportMinY(forRowAt: 40, in: cv)
    #expect(abs(afterMinY - expectedViewportMinY) <= 0.5)
  }

  // 6. Keyboard / composer inset resize: following stays pinned; anchored stays locked & absorbs into spacer.
  @Test func keyboardInsetResize_followsWhenFollowingAndAbsorbsSpacerWhenAnchored() throws {
    let model = HarnessModel(messages: makeTranscript(count: 24))
    let harness = try WindowHarness(model: model)
    let cv = try harness.findCollectionView()

    // Part A: Following bottom -> keyboard opens (+260pt bottom safe area) -> stays pinned at bottom.
    #expect(abs(harness.distanceFromEnd(for: cv)) <= 1.0)
    harness.hostingController.additionalSafeAreaInsets = UIEdgeInsets(top: 59, left: 0, bottom: 294, right: 0)
    harness.pump(0.45)
    #expect(abs(harness.distanceFromEnd(for: cv)) <= 1.5)

    // Dismiss keyboard back to 34pt.
    harness.hostingController.additionalSafeAreaInsets = UIEdgeInsets(top: 59, left: 0, bottom: 34, right: 0)
    harness.pump(0.45)
    #expect(abs(harness.distanceFromEnd(for: cv)) <= 1.5)

    // Part B: Anchored -> keyboard opens (+260pt) -> anchored row stays fixed, spacer shrinks by 260pt.
    let anchorIndex = model.messages.count
    model.messages.append(makeMessage(id: "u-kb", role: .user, text: "Test keyboard while anchored"))
    harness.pump(0.5)

    let anchoredMinYBefore = try harness.viewportMinY(forRowAt: anchorIndex, in: cv)
    let spacerBefore = harness.spacerHeight(for: cv)
    #expect(abs(anchoredMinYBefore - ConversationScrollerConstants.previousItemPeek) <= 1.0)
    #expect(spacerBefore > 300)

    harness.hostingController.additionalSafeAreaInsets = UIEdgeInsets(top: 59, left: 0, bottom: 294, right: 0)
    harness.pump(0.2)

    let anchoredMinYOpen = try harness.viewportMinY(forRowAt: anchorIndex, in: cv)
    let spacerOpen = harness.spacerHeight(for: cv)
    #expect(abs(anchoredMinYOpen - anchoredMinYBefore) <= 1.0)
    #expect(abs((spacerBefore - spacerOpen) - 260) <= 1.5)

    // Dismiss keyboard -> anchored row stays fixed and spacer restores.
    harness.hostingController.additionalSafeAreaInsets = UIEdgeInsets(top: 59, left: 0, bottom: 34, right: 0)
    harness.pump(0.2)

    let anchoredMinYAfterDismiss = try harness.viewportMinY(forRowAt: anchorIndex, in: cv)
    let spacerAfterDismiss = harness.spacerHeight(for: cv)
    #expect(abs(anchoredMinYAfterDismiss - anchoredMinYBefore) <= 1.0)
    #expect(abs(spacerAfterDismiss - spacerBefore) <= 1.5)
  }

  // 7. Top-overscroll contentSize stability: bouncing to -80pt produces zero contentSize.height churn.
  @Test func topOverscroll_hasZeroContentSizeHeightChurn() throws {
    let model = HarnessModel(messages: makeTranscript(count: 30))
    let harness = try WindowHarness(model: model)
    let cv = try harness.findCollectionView()

    // Scroll to the top so top items are materialized.
    cv.delegate?.scrollViewWillBeginDragging?(cv)
    let topOffset = -cv.adjustedContentInset.top
    cv.contentOffset.y = topOffset
    cv.delegate?.scrollViewDidScroll?(cv)
    cv.delegate?.scrollViewDidEndDragging?(cv, willDecelerate: false)
    harness.pump(0.15)

    let baselineHeight = cv.contentSize.height
    for bounce in [-20.0, -40.0, -60.0, -80.0, -40.0, 0.0] {
      cv.contentOffset.y = topOffset + bounce
      cv.delegate?.scrollViewDidScroll?(cv)
      harness.pump(0.04)
      #expect(abs(cv.contentSize.height - baselineHeight) <= 0.5)
    }
  }

  // 8. Environment forwarding: custom host @Environment resolves and updates even in the same render as streaming.
  @Test func environmentForwarding_customHostEnvironmentResolvesAndUpdates() throws {
    let model = HarnessModel(messages: [
      makeMessage(id: "env-1", role: .user, text: "Hello"),
      makeMessage(id: "env-2", role: .assistant, text: "World"),
    ])
    let harness = try WindowHarness(model: model, useCustomRow: true)
    _ = try harness.findCollectionView()

    #expect(model.tagRecorder.tags["env-1"] == "initial-tag")
    #expect(model.tagRecorder.tags["env-2"] == "initial-tag")

    // Update BOTH the injected environment AND the streaming message in the
    // exact same render: unchanged sibling row `env-1` must also refresh.
    model.hostTag = "updated-tag"
    model.messages[1] = makeMessage(id: "env-2", role: .assistant, text: "World streaming update")
    harness.pump(0.15)

    #expect(model.tagRecorder.tags["env-1"] == "updated-tag")
    #expect(model.tagRecorder.tags["env-2"] == "updated-tag")
  }

  // 9. Sending from several screens above a variable-height tail lands on the reading line in one pass.
  @Test func sendFromSeveralScreensAboveVariableHeightTail_landsInSinglePass() throws {
    let initial = makeTranscript(count: 20, prefix: "top-")
    let model = HarnessModel(messages: initial)
    let harness = try WindowHarness(model: model)
    let cv = try harness.findCollectionView()

    // Scroll all the way to the top (several screens above the bottom).
    cv.delegate?.scrollViewWillBeginDragging?(cv)
    cv.contentOffset.y = -cv.adjustedContentInset.top
    cv.delegate?.scrollViewDidScroll?(cv)
    cv.delegate?.scrollViewDidEndDragging?(cv, willDecelerate: false)
    harness.pump(0.12)

    // Append a very tall multi-screen row followed by a variable-height
    // unmeasured tail while the reader stays at the top.
    let megaTallRow = makeMessage(
      id: "tail-mega-tall",
      role: .assistant,
      text: (1...240).map { "Mega tall line \($0): multi-screen assistant output that spans many viewports." }.joined(separator: "\n")
    )
    let tallTail: [ChatMessage] = [megaTallRow] + (0..<12).map { index in
      let isUser = index.isMultiple(of: 2)
      let text = isUser
        ? "Short tail question \(index)"
        : Array(repeating: "Tall unmeasured assistant paragraph \(index) with many words so its real height far exceeds the 64pt layout estimate.", count: 6).joined(separator: " ")
      return makeMessage(id: "tail-\(index)", role: isUser ? .user : .assistant, text: text)
    }
    model.messages.append(contentsOf: tallTail)
    harness.pump(0.12)

    // Now send a new user message while still scrolled near the top.
    let anchorIndex = model.messages.count
    model.messages.append(makeMessage(id: "u-far-send", role: .user, text: "Sent from far above"))
    // Pump briefly so `executeAnchorToRow` resolves and starts the glide,
    // then capture the pre-landing measured row minY to verify zero drift
    // during the animation itself.
    harness.pump(0.03)
    let preLandingRowMinY = try #require(
      cv.layoutAttributesForItem(at: IndexPath(item: anchorIndex, section: 0))
    ).frame.minY

    harness.pump(0.6)

    // With no post-animation correction snap in `scrollViewDidEndScrollingAnimation`,
    // landing within ±1pt of 64pt AND matching `preLandingRowMinY` proves
    // single-pass measured resolution with zero mid-flight drift.
    let postLandingRowMinY = try #require(
      cv.layoutAttributesForItem(at: IndexPath(item: anchorIndex, section: 0))
    ).frame.minY
    #expect(abs(postLandingRowMinY - preLandingRowMinY) <= 1.0)
    let viewportMinY = try harness.viewportMinY(forRowAt: anchorIndex, in: cv)
    #expect(abs(viewportMinY - ConversationScrollerConstants.previousItemPeek) <= 1.0)
  }

  // 10. Short transcript bounce re-arms follow so a growing reply stays pinned to bottom.
  @Test func shortTranscriptBounce_rearmsFollowAndTracksGrowingReply() throws {
    let model = HarnessModel(messages: [
      makeMessage(id: "s-u1", role: .user, text: "Hi"),
      makeMessage(id: "s-a1", role: .assistant, text: "Hello!"),
    ])
    let harness = try WindowHarness(model: model)
    let cv = try harness.findCollectionView()

    // Simulate a brief bounce on the short transcript and settling back to rest.
    let restOffset = -cv.adjustedContentInset.top
    cv.delegate?.scrollViewWillBeginDragging?(cv)
    cv.contentOffset.y = restOffset - 24
    cv.delegate?.scrollViewDidScroll?(cv)
    cv.contentOffset.y = restOffset
    cv.delegate?.scrollViewDidScroll?(cv)
    cv.delegate?.scrollViewDidEndDecelerating?(cv)
    harness.pump(0.12)

    // Streaming reply grows past the viewport: because follow re-armed at rest,
    // the transcript stays pinned to the bottom instead of stranding at the top.
    let longReply = (1...35).map { "Line \($0): overflowing reply after short transcript bounce." }.joined(separator: "\n")
    model.messages[1] = makeMessage(id: "s-a1", role: .assistant, text: longReply)
    harness.pump(0.2)

    #expect(cv.contentSize.height > cv.bounds.height)
    #expect(abs(harness.distanceFromEnd(for: cv)) <= 1.5)
  }

  // 11. Accessibility / non-drag scroll releases follow AND re-arms when returning to real end from both above and inside a retained spacer.
  @Test func accessibilityScroll_releasesFollowAndRearmsAtBottom() throws {
    let model = HarnessModel(messages: makeTranscript(count: 24))
    let harness = try WindowHarness(model: model)
    let cv = try harness.findCollectionView()

    #expect(abs(harness.distanceFromEnd(for: cv)) <= 1.0)

    // Part 0: A declined VoiceOver scroll (e.g. horizontal on a vertical list)
    // returns `false` and must NOT release follow.
    #expect(cv.accessibilityScroll(.left) == false)
    model.messages.append(makeMessage(id: "a-after-declined-a11y", role: .assistant, text: "Still pinned after declined accessibility scroll."))
    harness.pump(0.15)
    #expect(abs(harness.distanceFromEnd(for: cv)) <= 1.5)
    let pinnedOffsetY = cv.contentOffset.y

    // Part A: VoiceOver scrolling upward moves `contentOffset.y` with `isDragging == false`
    // and without firing `scrollViewWillBeginDragging`.
    let targetOffsetY = pinnedOffsetY - 260
    cv.contentOffset.y = targetOffsetY
    cv.delegate?.scrollViewDidScroll?(cv)
    harness.pump(0.15)

    // Must release follow and stay scrolled away from the bottom (no snap-back).
    #expect(harness.distanceFromEnd(for: cv) > 100)
    #expect(cv.contentOffset.y < pinnedOffsetY - 100)
    #expect(model.isAtLatestForScrollButton == false)

    // Now VoiceOver navigates back down to the real bottom without drag/deceleration
    // callbacks -> follow must re-arm so the next streaming reply stays pinned.
    let realEndOffsetY = cv.contentSize.height - cv.adjustedContentInset.top
      - (cv.bounds.height - cv.adjustedContentInset.top - harness.baseBottomInset(for: cv))
    cv.contentOffset.y = realEndOffsetY
    cv.delegate?.scrollViewDidScroll?(cv)
    harness.pump(0.1)
    #expect(model.isAtLatestForScrollButton == true)

    model.messages.append(makeMessage(id: "a-after-a11y", role: .assistant, text: "Streaming chunk after VoiceOver returned from above."))
    harness.pump(0.15)
    #expect(abs(harness.distanceFromEnd(for: cv)) <= 1.5)

    // Part B: Anchor a sent user turn so a tail spacer exists, release follow
    // inside the retained spacer (`offsetY > realEndOffsetY`), then return UP
    // to `realEndOffsetY` via an offset-only accessibility scroll.
    model.messages.append(makeMessage(id: "u-a11y-spacer", role: .user, text: "Anchored turn for spacer return"))
    harness.pump(0.6)
    let anchoredBaseBottom = harness.baseBottomInset(for: cv)
    #expect(cv.adjustedContentInset.bottom > anchoredBaseBottom + 50)

    // Release follow while parked deep inside the retained spacer.
    let spacerRealEndY = cv.contentSize.height - cv.adjustedContentInset.top
      - (cv.bounds.height - cv.adjustedContentInset.top - anchoredBaseBottom)
    #expect(cv.contentOffset.y > spacerRealEndY + 20)
    cv.contentOffset.y -= 20
    cv.delegate?.scrollViewDidScroll?(cv)
    harness.pump(0.1)
    #expect(cv.adjustedContentInset.bottom > anchoredBaseBottom + 50)

    // Returning UP (decreasing `offsetY`) to `spacerRealEndY` must re-arm follow
    // and drop the retained tail spacer.
    cv.contentOffset.y = spacerRealEndY
    cv.delegate?.scrollViewDidScroll?(cv)
    harness.pump(0.15)
    #expect(abs(cv.adjustedContentInset.bottom - anchoredBaseBottom) <= 1.5)

    model.messages.append(makeMessage(id: "a-after-spacer-a11y", role: .assistant, text: "Reply after returning from inside spacer."))
    harness.pump(0.15)
    #expect(abs(harness.distanceFromEnd(for: cv)) <= 1.5)
  }

  // 12. Deleting visible messages or clearing an anchored transcript updates cleanly with zero leftover tail spacer.
  @Test func deletingVisibleMessagesAndClearingTranscript_updatesCleanly() throws {
    let model = HarnessModel(messages: makeTranscript(count: 6))
    let harness = try WindowHarness(model: model)
    let cv = try harness.findCollectionView()
    #expect(cv.numberOfItems(inSection: 0) == 6)

    // Remove the last two (visible) messages.
    model.messages.removeLast(2)
    harness.pump(0.12)
    #expect(cv.numberOfItems(inSection: 0) == 4)

    // Send a user message to enter anchored mode with a non-zero tail spacer.
    model.messages.append(makeMessage(id: "u-anchored-clear", role: .user, text: "Anchored before clear"))
    harness.pump(0.6)
    let baseBottom = harness.baseBottomInset(for: cv)
    #expect(cv.adjustedContentInset.bottom > baseBottom + 50)

    // Clear the entire transcript while anchored: must not crash and must drop
    // the tail spacer so no blank scrollable tail remains.
    model.messages = []
    harness.pump(0.15)
    #expect(cv.numberOfItems(inSection: 0) == 0)
    #expect(abs(cv.adjustedContentInset.bottom - harness.baseBottomInset(for: cv)) <= 1.5)
  }

  // 13. A top-inset or preceding-row height change during an anchor animation reconciles cleanly on completion.
  @Test func anchorAnimation_reconcilesOnCompletionWhenLayoutChangesMidFlight() throws {
    let model = HarnessModel(messages: makeTranscript(count: 14))
    let harness = try WindowHarness(model: model)
    let cv = try harness.findCollectionView()

    // Scroll several rows above the end so the send triggers an animated glide.
    cv.delegate?.scrollViewWillBeginDragging?(cv)
    cv.contentOffset.y = -cv.adjustedContentInset.top
    cv.delegate?.scrollViewDidScroll?(cv)
    cv.delegate?.scrollViewDidEndDragging?(cv, willDecelerate: false)
    harness.pump(0.12)

    let anchorIndex = model.messages.count
    model.messages.append(makeMessage(id: "u-midflight", role: .user, text: "Anchored with mid-flight layout change"))
    harness.pump(0.03)

    // Mid-animation: expand both the top safe-area inset AND a preceding row.
    harness.hostingController.additionalSafeAreaInsets.top = 44
    model.messages[anchorIndex - 1] = makeMessage(
      id: model.messages[anchorIndex - 1].id,
      role: .assistant,
      text: (1...10).map { "Expanded mid-flight line \($0) shifting the anchored row downward." }.joined(separator: "\n")
    )
    harness.pump(0.65)

    let viewportMinY = try harness.viewportMinY(forRowAt: anchorIndex, in: cv)
    #expect(abs(viewportMinY - ConversationScrollerConstants.previousItemPeek) <= 1.5)
  }

  // 14. Full-bleed `.chatComposer` (`.safeAreaBar`) in NavigationStack and Sheet never double-counts bottom inset.
  @Test func chatComposerSafeAreaBar_fullBleedAndKeyboardResizeNeverDoubleCountsInset() throws {
    func findAll<T: UIView>(_ type: T.Type, in root: UIView) -> [T] {
      var out: [T] = []
      if let v = root as? T { out.append(v) }
      for sub in root.subviews { out.append(contentsOf: findAll(type, in: sub)) }
      return out
    }

    func pump(_ seconds: TimeInterval = 0.25) {
      RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
    let window = UIWindow(windowScene: scene)
    window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)

    let model = ChatComposerHarnessModel(messages: makeTranscript(count: 20))
    let hc = UIHostingController(rootView: ChatComposerHarnessStackView(model: model))
    window.rootViewController = hc
    window.makeKeyAndVisible()
    defer {
      hc.dismiss(animated: false)
      window.endEditing(true)
      window.isHidden = true
      window.rootViewController = nil
      pump(0.1)
    }

    pump(0.4)

    func assertLastRowPinnedRightAboveComposer(fileID: String = #fileID, filePath: String = #filePath, line: Int = #line, column: Int = #column) throws {
      let cv = try #require(findAll(UICollectionView.self, in: window).last)
      let composerTextView = try #require(findAll(UITextView.self, in: window).last)
      let cvWinFrame = cv.convert(cv.bounds, to: window)
      let composerWinFrame = composerTextView.convert(composerTextView.bounds, to: window)
      let lastIndex = IndexPath(item: cv.numberOfItems(inSection: 0) - 1, section: 0)
      let lastAttr = try #require(cv.layoutAttributesForItem(at: lastIndex))
      let lastWinMaxY = cv.convert(CGPoint(x: 0, y: lastAttr.frame.maxY), to: window).y
      let gapToComposer = composerWinFrame.minY - lastWinMaxY

      // Content must extend full-bleed underneath the composer bar.
      #expect(cvWinFrame.maxY >= composerWinFrame.maxY - 2.0, sourceLocation: SourceLocation(fileID: fileID, filePath: filePath, line: line, column: column))
      // Bottom inset must match only the actual overlap below the composer top
      // inside `cvWinFrame` (never double-counting a region outside `cvWinFrame`).
      let expectedOverlap = max(0, cvWinFrame.maxY - composerWinFrame.minY)
      #expect(cv.adjustedContentInset.bottom <= expectedOverlap + 60.0, "Bottom inset \(cv.adjustedContentInset.bottom) exceeded actual overlap \(expectedOverlap)", sourceLocation: SourceLocation(fileID: fileID, filePath: filePath, line: line, column: column))
      // Last row must rest right above the composer (extraBottomPadding + bar padding),
      // never pushed hundreds of points up behind the navigation bar.
      #expect(gapToComposer >= 8.0 && gapToComposer <= 90.0, "Expected last row right above composer, got gap=\(gapToComposer)pt, adjustedBottom=\(cv.adjustedContentInset.bottom)", sourceLocation: SourceLocation(fileID: fileID, filePath: filePath, line: line, column: column))
    }

    // 1) Full-screen NavigationStack + .chatComposer at rest.
    try assertLastRowPinnedRightAboveComposer()

    // 2a) Safe-area keyboard inset (328pt) on hosting controller while CV extends full height.
    hc.additionalSafeAreaInsets.bottom = 328
    pump(0.4)
    try assertLastRowPinnedRightAboveComposer()
    hc.additionalSafeAreaInsets.bottom = 0
    pump(0.4)
    try assertLastRowPinnedRightAboveComposer()

    // 2b) Viewport shrinks by 328pt above keyboard while .safeAreaBar rides the bottom edge.
    model.simulatedKeyboardHeight = 328
    pump(0.4)
    try assertLastRowPinnedRightAboveComposer()
    model.simulatedKeyboardHeight = 0
    pump(0.4)
    try assertLastRowPinnedRightAboveComposer()

    // 3) Resizable UISheetPresentationController (.medium/.large) + NavigationStack + .chatComposer.
    let sheetModel = ChatComposerHarnessModel(messages: makeTranscript(count: 20))
    let sheetVC = UIHostingController(rootView: ChatComposerHarnessStackView(model: sheetModel))
    if let sheet = sheetVC.sheetPresentationController {
      sheet.detents = [.medium(), .large()]
      sheet.selectedDetentIdentifier = .medium
    }
    hc.present(sheetVC, animated: false)
    pump(0.5)
    try assertLastRowPinnedRightAboveComposer()

    // 4a) Sheet expands to `.large` with 328pt bottom safe area inset.
    sheetVC.sheetPresentationController?.selectedDetentIdentifier = .large
    sheetVC.additionalSafeAreaInsets.bottom = 328
    pump(0.5)
    try assertLastRowPinnedRightAboveComposer()

    // 4b) Sheet at `.large` shrunk above 328pt keyboard.
    sheetVC.additionalSafeAreaInsets.bottom = 0
    sheetModel.simulatedKeyboardHeight = 328
    pump(0.5)
    try assertLastRowPinnedRightAboveComposer()

    hc.dismiss(animated: false)
    pump(0.2)
  }
}

@MainActor
@Observable
private final class ChatComposerHarnessModel {
  var messages: [ChatMessage]
  var text: String = ""
  var simulatedKeyboardHeight: CGFloat = 0

  init(messages: [ChatMessage]) {
    self.messages = messages
  }
}

private struct ChatComposerHarnessStackView: View {
  @Bindable var model: ChatComposerHarnessModel

  var body: some View {
    VStack(spacing: 0) {
      NavigationStack {
        Conversation(messages: model.messages, status: .ready)
          .chatComposer(
            text: $model.text,
            status: .ready,
            showsScrollToLatestButton: true,
            onSend: { _ in },
            onStop: {}
          )
          .navigationTitle("Chat")
          .navigationBarTitleDisplayMode(.inline)
      }
      if model.simulatedKeyboardHeight > 0 {
        Color.clear
          .frame(height: model.simulatedKeyboardHeight)
          .ignoresSafeArea(.container, edges: .bottom)
      }
    }
  }
}
#endif
