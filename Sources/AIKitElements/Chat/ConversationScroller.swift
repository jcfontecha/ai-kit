import CoreGraphics
import Foundation
import Observation

// Thin @Observable wrapper over ConversationScrollerCore. The core is the hot
// path and is @ObservationIgnored so mutating it at scroll rate never
// invalidates the view; the observable mirrors are written only when a value the
// view actually renders changes.
@MainActor
@Observable
final class ConversationScroller {
  @ObservationIgnored var core: ConversationScrollerCore
  /// Where the words of each reply begin in its row, by its message.
  @ObservationIgnored private(set) var replyStarts: [String: (part: String, y: CGFloat)] = [:]
  @ObservationIgnored var replyStartChanged: () -> Void = {}
  @ObservationIgnored private var rowResizeTask: Task<Void, Never>?

  private(set) var spacerHeight: CGFloat = 0
  private(set) var isAtEnd: Bool = true
  private(set) var isFollowing: Bool = true
  private(set) var visibleCount: Int = ConversationScrollerConstants.messagePageSize
  private(set) var anchoredMessageID: String?

  #if !os(iOS)
  /// What layout has reported since the last settle.
  private struct Reported {
    var geometry: ConversationScrollGeometry?
    var totalDisplayCount = 0
    var endMarkerContentMaxY: CGFloat?
    var anchorRowViewportTop: CGFloat?
  }

  @ObservationIgnored private var reported = Reported()
  @ObservationIgnored private var settling: Task<Void, Never>?
  #endif

  init(usesSynchronousLayout: Bool = false) {
    self.core = ConversationScrollerCore(usesSynchronousLayout: usesSynchronousLayout)
  }

  func appear(rows: [ConversationScrollRow]) -> ConversationScrollCommand? {
    let command = core.handleAppear(rows: rows)
    syncMirrors()
    return command
  }

  func contentChange(
    rows: [ConversationScrollRow],
    rowGap: CGFloat,
    bottomContentPadding: CGFloat
  ) -> ConversationScrollCommand? {
    let command = core.handleContentChange(
      rows: rows,
      rowGap: rowGap,
      bottomContentPadding: bottomContentPadding
    )
    syncMirrors()
    return command
  }

  func geometryChange(
    _ geometry: ConversationScrollGeometry,
    totalDisplayCount: Int,
    isUserDragging: Bool? = nil
  ) -> ConversationScrollCommand? {
    let command = core.handleGeometryChange(
      geometry,
      totalDisplayCount: totalDisplayCount,
      isUserDragging: isUserDragging
    )
    syncMirrors()
    return command
  }

  func resolveAnchorPlacement(
    rowContentMinY: CGFloat,
    contentHeight: CGFloat
  ) -> CGFloat? {
    let target = core.resolveAnchorPlacement(
      rowContentMinY: rowContentMinY,
      contentHeight: contentHeight
    )
    syncMirrors()
    return target
  }

  func replyStarts(at y: CGFloat, with part: String, in messageID: String) {
    replyStarts[messageID] = (part, y)
    replyStartChanged()
  }

  func userScrollIntent() {
    core.userScrollIntent()
    syncMirrors()
  }

  func rowResizeBegan() {
    core.rowResizeBegan()
    syncMirrors()
    // A disclosure's reveal runs about a quarter of a second.
    rowResizeTask?.cancel()
    rowResizeTask = Task { [weak self] in
      try? await Task.sleep(for: .milliseconds(350))
      guard Task.isCancelled == false, let self else { return }
      self.core.rowResizeSettled()
      self.syncMirrors()
    }
  }

  func endMarker(contentMaxY: CGFloat) -> ConversationScrollCommand? {
    let command = core.handleEndMarkerChange(contentMaxY: contentMaxY)
    syncMirrors()
    return command
  }

  #if !os(iOS)
  /// Takes in a scroll, end marker or anchored row position that SwiftUI reports while it lays the
  /// conversation out, and decides on the last of each once that layout is over.
  ///
  /// Deciding at once would feed the layout that is still running: a position passed through on the
  /// way (the offset before the size-change anchor has moved it) reads as the reader scrolling
  /// away, that changes the anchor, the anchor moves the offset, and so on until AppKit stops the
  /// app for laying one window out too many times.
  func reportFromLayout(
    geometry: (ConversationScrollGeometry, totalDisplayCount: Int)? = nil,
    endMarkerContentMaxY: CGFloat? = nil,
    anchorRowViewportTop: CGFloat? = nil,
    perform: @escaping @MainActor (ConversationScrollCommand) -> Void
  ) {
    if let geometry { (reported.geometry, reported.totalDisplayCount) = geometry }
    if let endMarkerContentMaxY { reported.endMarkerContentMaxY = endMarkerContentMaxY }
    if let anchorRowViewportTop { reported.anchorRowViewportTop = anchorRowViewportTop }
    guard settling == nil else { return }
    settling = Task { [weak self] in
      guard let self else { return }
      self.settling = nil
      if let command = self.settle() { perform(command) }
    }
  }

  private func settle() -> ConversationScrollCommand? {
    let last = reported
    reported = Reported()
    var command: ConversationScrollCommand?
    // The end first: how far the reader is from it is measured against this layout's end.
    if let end = last.endMarkerContentMaxY { core.endMarkerContentMaxY = end }
    if let geometry = last.geometry {
      command = core.handleGeometryChange(geometry, totalDisplayCount: last.totalDisplayCount)
    }
    if let end = last.endMarkerContentMaxY {
      command = core.handleEndMarkerChange(contentMaxY: end) ?? command
    }
    if let top = last.anchorRowViewportTop {
      command = core.handleAnchorRowFrame(viewportTop: top) ?? command
    }
    syncMirrors()
    return command
  }
  #endif

  func scrollToEndRequested() -> ConversationScrollCommand {
    let command = core.scrollToEndRequested()
    syncMirrors()
    return command
  }

  func scrollPhase(_ phase: ConversationScrollPhase) -> ConversationScrollCommand? {
    let command = core.handleScrollPhase(phase)
    syncMirrors()
    return command
  }

  private func syncMirrors() {
    if spacerHeight != core.spacerHeight { spacerHeight = core.spacerHeight }
    // The mirror feeds the jump-to-latest arrow. While following or jumping,
    // off-end frames are churn about to be re-pinned, not a reader position —
    // publishing them flickers the preference, and an edge emitted during a
    // sheet-presentation transaction is lost by onPreferenceChange, leaving
    // the arrow stuck. Only released modes report a real off-end position.
    let atEndForArrow = core.isAtEnd || (core.mode == .followingBottom && core.holdsReplyStart == false) || core.mode == .settlingJump
    if isAtEnd != atEndForArrow { isAtEnd = atEndForArrow }
    if isFollowing != core.isFollowing { isFollowing = core.isFollowing }
    if visibleCount != core.visibleCount { visibleCount = core.visibleCount }
    if anchoredMessageID != core.anchoredRowID { anchoredMessageID = core.anchoredRowID }
  }
}
