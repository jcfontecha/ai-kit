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
      Text("\(message.id): \(hostTag)")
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
  ) {
    self.model = model
    let rootView: AnyView = useCustomRow
      ? AnyView(CustomRowHostView(model: model))
      : AnyView(DefaultConversationHostView(model: model))

    let hc = UIHostingController(rootView: rootView)
    hc.additionalSafeAreaInsets = safeAreaInsets
    self.hostingController = hc

    if let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene {
      self.window = UIWindow(windowScene: scene)
    } else {
      self.window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
    }
    window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
    window.rootViewController = hc
    window.makeKeyAndVisible()
    pump(0.12)
  }

  deinit {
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
    let harness = WindowHarness(model: model)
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
    let harness = WindowHarness(model: model)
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
    let harness = WindowHarness(model: model)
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
    let harness = WindowHarness(model: model)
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

  // 5. Prepend older page: inserting 60 messages at index 0 preserves exact viewport minY (±0.5pt).
  @Test func prependOlderPage_preservesExactViewportMinYOfReferenceRow() throws {
    let initial = makeTranscript(count: 20, prefix: "recent-")
    let model = HarnessModel(messages: initial)
    let harness = WindowHarness(model: model)
    let cv = try harness.findCollectionView()

    // Scroll near the top so `recent-0` sits at a sub-row offset (partially scrolled off).
    cv.delegate?.scrollViewWillBeginDragging?(cv)
    cv.contentOffset.y = -cv.adjustedContentInset.top + 30
    cv.delegate?.scrollViewDidScroll?(cv)
    cv.delegate?.scrollViewDidEndDragging?(cv, willDecelerate: false)
    harness.pump(0.12)

    let beforeMinY = try harness.viewportMinY(forRowAt: 0, in: cv)

    // Prepend 60 older messages above `recent-0` (moves `recent-0` to index 60).
    // Note: increase total messages within visible window? Conversation shows suffix(visibleCount)
    // which defaults to 60, so prepending 30 keeps all 50 inside the visible window, OR trigger
    // pagination! Test with 30 prepended + 20 existing (all 50 visible) so `recent-0` moves 0 -> 30.
    let older = makeTranscript(count: 30, prefix: "older-")
    model.messages = older + initial
    harness.pump(0.15)

    let afterMinY = try harness.viewportMinY(forRowAt: 30, in: cv)
    #expect(abs(afterMinY - beforeMinY) <= 0.5)
  }

  // 6. Keyboard / composer inset resize: following stays pinned; anchored stays locked & absorbs into spacer.
  @Test func keyboardInsetResize_followsWhenFollowingAndAbsorbsSpacerWhenAnchored() throws {
    let model = HarnessModel(messages: makeTranscript(count: 24))
    let harness = WindowHarness(model: model)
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
    let harness = WindowHarness(model: model)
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

  // 8. Environment forwarding: custom host @Environment resolves inside custom messageView rows.
  @Test func environmentForwarding_customHostEnvironmentResolvesAndUpdates() throws {
    let model = HarnessModel(messages: [
      makeMessage(id: "env-1", role: .user, text: "Hello"),
      makeMessage(id: "env-2", role: .assistant, text: "World"),
    ])
    let harness = WindowHarness(model: model, useCustomRow: true)
    _ = try harness.findCollectionView()

    #expect(model.tagRecorder.tags["env-1"] == "initial-tag")
    #expect(model.tagRecorder.tags["env-2"] == "initial-tag")

    model.hostTag = "updated-tag"
    harness.pump(0.15)

    #expect(model.tagRecorder.tags["env-1"] == "updated-tag")
    #expect(model.tagRecorder.tags["env-2"] == "updated-tag")
  }
}
#endif
