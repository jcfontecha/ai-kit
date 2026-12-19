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
  @ObservationIgnored private var rowResizeTask: Task<Void, Never>?

  private(set) var spacerHeight: CGFloat = 0
  private(set) var isAtEnd: Bool = true
  private(set) var isFollowing: Bool = true
  private(set) var visibleCount: Int = ConversationScrollerConstants.messagePageSize
  private(set) var anchoredMessageID: String?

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
    contentHeight: CGFloat,
    peek: CGFloat = ConversationScrollerConstants.previousItemPeek
  ) -> CGFloat? {
    let target = core.resolveAnchorPlacement(
      rowContentMinY: rowContentMinY,
      contentHeight: contentHeight,
      peek: peek
    )
    syncMirrors()
    return target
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

  func anchorRowFrame(viewportTop: CGFloat) -> ConversationScrollCommand? {
    let command = core.handleAnchorRowFrame(viewportTop: viewportTop)
    syncMirrors()
    return command
  }

  func endMarker(contentMaxY: CGFloat) -> ConversationScrollCommand? {
    let command = core.handleEndMarkerChange(contentMaxY: contentMaxY)
    syncMirrors()
    return command
  }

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
    let atEndForArrow = core.isAtEnd || core.mode == .followingBottom || core.mode == .settlingJump
    if isAtEnd != atEndForArrow { isAtEnd = atEndForArrow }
    if isFollowing != core.isFollowing { isFollowing = core.isFollowing }
    if visibleCount != core.visibleCount { visibleCount = core.visibleCount }
    if anchoredMessageID != core.anchoredRowID { anchoredMessageID = core.anchoredRowID }
  }
}
