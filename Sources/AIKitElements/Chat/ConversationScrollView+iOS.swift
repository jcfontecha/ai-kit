#if os(iOS)
import SwiftUI
import UIKit
import AIKit

struct ConversationCollectionView<MessageView: View>: UIViewControllerRepresentable {
  let messages: [ChatMessage]
  let rows: [ConversationScrollRow]
  let totalDisplayCount: Int
  let scroller: ConversationScroller
  let theme: ChatTheme
  let topOverlayHeight: CGFloat
  let bottomOverlayHeight: CGFloat
  let hostSafeAreaTop: CGFloat
  let hostSafeAreaBottom: CGFloat
  let showsScrollButton: Bool
  let scrollToLatestRequest: Int
  let messageView: (ChatMessage) -> MessageView

  func makeUIViewController(context: Context) -> ConversationCollectionViewController<MessageView> {
    let controller = ConversationCollectionViewController<MessageView>(
      scroller: scroller,
      spacing: theme.spacing
    )
    controller.applyUpdate(
      messages: messages,
      rows: rows,
      totalDisplayCount: totalDisplayCount,
      spacing: theme.spacing,
      topOverlayHeight: topOverlayHeight,
      bottomOverlayHeight: bottomOverlayHeight,
      hostSafeAreaTop: hostSafeAreaTop,
      hostSafeAreaBottom: hostSafeAreaBottom,
      showsScrollButton: showsScrollButton,
      scrollToLatestRequest: scrollToLatestRequest,
      environment: context.environment,
      messageView: messageView
    )
    return controller
  }

  func updateUIViewController(
    _ controller: ConversationCollectionViewController<MessageView>,
    context: Context
  ) {
    controller.applyUpdate(
      messages: messages,
      rows: rows,
      totalDisplayCount: totalDisplayCount,
      spacing: theme.spacing,
      topOverlayHeight: topOverlayHeight,
      bottomOverlayHeight: bottomOverlayHeight,
      hostSafeAreaTop: hostSafeAreaTop,
      hostSafeAreaBottom: hostSafeAreaBottom,
      showsScrollButton: showsScrollButton,
      scrollToLatestRequest: scrollToLatestRequest,
      environment: context.environment,
      messageView: messageView
    )
  }
}

private final class ConversationIntrinsicCollectionView: UICollectionView {
  var onDidLayoutSubviews: (() -> Void)?

  override func layoutSubviews() {
    super.layoutSubviews()
    onDidLayoutSubviews?()
  }
}

@MainActor
final class ConversationCollectionViewController<MessageView: View>: UIViewController, UICollectionViewDelegate {
  private enum Section: Hashable {
    case main
  }

  private let scroller: ConversationScroller
  private var spacing: ChatTheme.Spacing
  private var topOverlayHeight: CGFloat = 0
  private var bottomOverlayHeight: CGFloat = 0
  private var hostSafeAreaTop: CGFloat = 0
  private var hostSafeAreaBottom: CGFloat = 0
  private var showsScrollButton: Bool = false
  private var lastScrollToLatestRequest: Int = 0
  private var totalDisplayCount: Int = 0

  private var hostEnvironment: EnvironmentValues?
  private var messageView: ((ChatMessage) -> MessageView)?

  private var currentMessages: [ChatMessage] = []
  private var messagesByID: [String: ChatMessage] = [:]
  private var lastRows: [ConversationScrollRow] = []

  private var hasAppeared: Bool = false
  private var pendingCommand: ConversationScrollCommand?
  private var isApplyingProgrammaticChange: Bool = false
  private var isProgrammaticScrollAnimating: Bool = false
  private var isSyncingFromScrollCallback: Bool = false
  private var appliedSpacerHeight: CGFloat = 0
  private var lastObservedContentHeight: CGFloat = -1
  private var lastObservedBoundsSize: CGSize = .zero
  private var lastObservedAdjustedInset: UIEdgeInsets = .zero

  private lazy var collectionView: ConversationIntrinsicCollectionView = {
    let view = ConversationIntrinsicCollectionView(
      frame: .zero,
      collectionViewLayout: Self.makeLayout(spacing: spacing)
    )
    view.backgroundColor = .clear
    view.alwaysBounceVertical = true
    view.showsHorizontalScrollIndicator = false
    view.allowsSelection = false
    view.keyboardDismissMode = .interactive
    view.contentInsetAdjustmentBehavior = .automatic
    view.selfSizingInvalidation = .enabledIncludingConstraints
    view.bottomEdgeEffect.style = .soft
    view.delegate = self
    view.onDidLayoutSubviews = { [weak self] in
      self?.handleCollectionViewDidLayoutSubviews()
    }
    return view
  }()

  private lazy var dataSource: UICollectionViewDiffableDataSource<Section, String> = {
    let registration = UICollectionView.CellRegistration<UICollectionViewCell, String> { [weak self] cell, _, messageID in
      guard let self,
            let message = self.messagesByID[messageID],
            let builder = self.messageView else {
        return
      }
      let capturedEnvironment = self.hostEnvironment
      cell.backgroundConfiguration = .clear()
      cell.contentConfiguration = UIHostingConfiguration {
        builder(message)
          .frame(maxWidth: .infinity, alignment: .leading)
          .transformEnvironment(\.self) { target in
            if let capturedEnvironment {
              target = capturedEnvironment
            }
          }
      }
      .margins(.all, 0)
      .minSize(width: 0, height: 0)
      .background(.clear)
    }

    return UICollectionViewDiffableDataSource<Section, String>(
      collectionView: collectionView
    ) { collectionView, indexPath, messageID in
      collectionView.dequeueConfiguredReusableCell(
        using: registration,
        for: indexPath,
        item: messageID
      )
    }
  }()

  init(scroller: ConversationScroller, spacing: ChatTheme.Spacing) {
    self.scroller = scroller
    self.spacing = spacing
    super.init(nibName: nil, bundle: nil)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .clear

    collectionView.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(collectionView)
    NSLayoutConstraint.activate([
      collectionView.topAnchor.constraint(equalTo: view.topAnchor),
      collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
    ])

    // Register as the primary scroll view for navigation bars, `.safeAreaBar`,
    // and sheet detent scrolling (`chatSheetDefaults()`).
    setContentScrollView(collectionView)

    // Touch dataSource lazily so it attaches before any snapshot is applied.
    _ = dataSource
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    reconcileLayoutState()
  }

  override func viewSafeAreaInsetsDidChange() {
    super.viewSafeAreaInsetsDidChange()
    reconcileLayoutState()
  }

  // MARK: - SwiftUI update bridge

  func applyUpdate(
    messages: [ChatMessage],
    rows: [ConversationScrollRow],
    totalDisplayCount: Int,
    spacing: ChatTheme.Spacing,
    topOverlayHeight: CGFloat,
    bottomOverlayHeight: CGFloat,
    hostSafeAreaTop: CGFloat,
    hostSafeAreaBottom: CGFloat,
    showsScrollButton: Bool,
    scrollToLatestRequest: Int,
    environment: EnvironmentValues,
    messageView: @escaping (ChatMessage) -> MessageView
  ) {
    loadViewIfNeeded()

    let previousMessages = currentMessages
    let previousMessagesByID = messagesByID
    let previousIDs = previousMessages.map(\.id)
    let newIDs = messages.map(\.id)

    // Capture prepend reference BEFORE mutating snapshot or layout.
    let previousFirstID = previousIDs.first
    let previousFirstContentMinY: CGFloat? = previousFirstID.flatMap { contentMinY(forRowID: $0) }
    let previousOffsetY = collectionView.contentOffset.y

    self.hostEnvironment = environment
    self.messageView = messageView
    self.totalDisplayCount = totalDisplayCount
    self.showsScrollButton = showsScrollButton

    if self.spacing.messageRow != spacing.messageRow || self.spacing.contentPadding != spacing.contentPadding {
      self.spacing = spacing
      collectionView.setCollectionViewLayout(Self.makeLayout(spacing: spacing), animated: false)
    }

    let insetsChanged = self.topOverlayHeight != topOverlayHeight
      || self.bottomOverlayHeight != bottomOverlayHeight
      || abs(self.hostSafeAreaTop - hostSafeAreaTop) > ConversationScrollerConstants.positionEpsilon
      || abs(self.hostSafeAreaBottom - hostSafeAreaBottom) > ConversationScrollerConstants.positionEpsilon
    self.topOverlayHeight = topOverlayHeight
    self.bottomOverlayHeight = bottomOverlayHeight
    self.hostSafeAreaTop = hostSafeAreaTop
    self.hostSafeAreaBottom = hostSafeAreaBottom
    if insetsChanged {
      applyContentInsetsFromCore()
    }

    currentMessages = messages
    messagesByID = Dictionary(uniqueKeysWithValues: messages.map { ($0.id, $0) })

    let idsChanged = (previousIDs != newIDs)
    let changedContentIDs: [String] = messages.compactMap { message in
      guard let old = previousMessagesByID[message.id], old != message else { return nil }
      return message.id
    }
    let rowsChanged = (rows != lastRows)
    lastRows = rows

    let scrollToLatestTriggered = scrollToLatestRequest != lastScrollToLatestRequest
    lastScrollToLatestRequest = scrollToLatestRequest

    if hasAppeared == false {
      hasAppeared = true
      applyContentInsetsFromCore()
      applySnapshot(ids: newIDs, reconfigureIDs: [])

      let appearCommand = scroller.appear(rows: rows)
      if let appearCommand {
        if collectionView.bounds.height > 0 {
          execute(appearCommand)
        } else {
          pendingCommand = appearCommand
        }
      }
      return
    }

    let contentCommand: ConversationScrollCommand? = if rowsChanged {
      scroller.contentChange(
        rows: rows,
        rowGap: spacing.messageRow,
        bottomContentPadding: spacing.contentPadding.bottom
      )
    } else {
      nil
    }

    if idsChanged {
      let existingIDs = Set(previousIDs)
      let reconfigurable = changedContentIDs.filter { existingIDs.contains($0) }
      applySnapshot(ids: newIDs, reconfigureIDs: reconfigurable)
    } else if changedContentIDs.isEmpty == false {
      reconfigureItems(changedContentIDs)
    } else if !isSyncingFromScrollCallback && !scrollToLatestTriggered && !insetsChanged {
      // `updateUIViewController` fired with unchanged messages (for example,
      // an injected `@Environment` value or host closure capture changed).
      let visibleIDs = collectionView.indexPathsForVisibleItems.compactMap { dataSource.itemIdentifier(for: $0) }
      if visibleIDs.isEmpty == false {
        reconfigureItems(visibleIDs)
      }
    }

    if let contentCommand {
      if case .preserveRowOffset(let referenceID) = contentCommand,
         let oldMinY = previousFirstContentMinY,
         referenceID == previousFirstID {
        executePreserveRowOffset(
          referenceID: referenceID,
          previousOffsetY: previousOffsetY,
          previousRowContentMinY: oldMinY
        )
      } else if collectionView.bounds.height > 0 {
        execute(contentCommand)
      } else {
        pendingCommand = contentCommand
      }
    } else if idsChanged || changedContentIDs.isEmpty == false || insetsChanged {
      if collectionView.bounds.height > 0 {
        if idsChanged || changedContentIDs.isEmpty == false {
          performProgrammaticUpdate {
            collectionView.layoutIfNeeded()
          }
        }
        reconcileLayoutState(force: insetsChanged)
      }
    }

    if scrollToLatestTriggered, showsScrollButton {
      let jumpCommand = scroller.scrollToEndRequested()
      if collectionView.bounds.height > 0 {
        execute(jumpCommand)
      } else {
        pendingCommand = jumpCommand
      }
    }
  }

  // MARK: - Snapshot & layout helpers

  private func applySnapshot(ids: [String], reconfigureIDs: [String]) {
    var snapshot = NSDiffableDataSourceSnapshot<Section, String>()
    snapshot.appendSections([.main])
    snapshot.appendItems(ids, toSection: .main)
    if reconfigureIDs.isEmpty == false {
      snapshot.reconfigureItems(reconfigureIDs)
    }
    UIView.performWithoutAnimation {
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      dataSource.apply(snapshot, animatingDifferences: false)
      CATransaction.commit()
    }
  }

  private func reconfigureItems(_ ids: [String]) {
    var snapshot = dataSource.snapshot()
    let validIDs = ids.filter { snapshot.indexOfItem($0) != nil }
    guard validIDs.isEmpty == false else { return }
    snapshot.reconfigureItems(validIDs)
    UIView.performWithoutAnimation {
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      dataSource.apply(snapshot, animatingDifferences: false)
      CATransaction.commit()
    }
  }

  /// SwiftUI safe-area bars (`.safeAreaBar(edge: .bottom)` / `.safeAreaInset`)
  /// contribute to the host `ZStack`'s `safeAreaInsets` without always flowing
  /// into `UIViewController.safeAreaInsets` when the collection view extends
  /// full-bleed underneath them. Compute only the non-overlapping delta so we
  /// reserve the composer bar cleanly without ever double-counting UIKit's own
  /// safe area.
  private var swiftUISafeAreaBarExtraTop: CGFloat {
    let uiKitSystemTop = max(0, collectionView.adjustedContentInset.top - collectionView.contentInset.top)
    return max(0, hostSafeAreaTop - uiKitSystemTop)
  }

  private var swiftUISafeAreaBarExtraBottom: CGFloat {
    let uiKitSystemBottom = max(0, collectionView.adjustedContentInset.bottom - collectionView.contentInset.bottom)
    return max(0, hostSafeAreaBottom - uiKitSystemBottom)
  }

  private var baseContentTopInset: CGFloat {
    topOverlayHeight + swiftUISafeAreaBarExtraTop
  }

  private var baseContentBottomInset: CGFloat {
    ConversationScrollerConstants.extraBottomPadding + bottomOverlayHeight + swiftUISafeAreaBarExtraBottom
  }

  @discardableResult
  private func applyContentInsetsFromCore() -> Bool {
    let targetSpacer = max(0, scroller.core.spacerHeight)
    let targetTop = baseContentTopInset
    let targetBottom = baseContentBottomInset + targetSpacer
    let insetsDiffer = abs(collectionView.contentInset.top - targetTop) > ConversationScrollerConstants.positionEpsilon
      || abs(collectionView.contentInset.bottom - targetBottom) > ConversationScrollerConstants.positionEpsilon
      || abs(appliedSpacerHeight - targetSpacer) > ConversationScrollerConstants.positionEpsilon

    guard insetsDiffer else { return false }

    performProgrammaticUpdate {
      appliedSpacerHeight = targetSpacer
      collectionView.contentInset = UIEdgeInsets(
        top: targetTop,
        left: 0,
        bottom: targetBottom,
        right: 0
      )
      collectionView.verticalScrollIndicatorInsets = UIEdgeInsets(
        top: targetTop,
        left: 0,
        bottom: bottomOverlayHeight + swiftUISafeAreaBarExtraBottom,
        right: 0
      )
      lastObservedAdjustedInset = collectionView.adjustedContentInset
    }
    return true
  }

  private func currentGeometry() -> ConversationScrollGeometry {
    let adjusted = collectionView.adjustedContentInset
    let systemBottomSafeArea = max(0, adjusted.bottom - collectionView.contentInset.bottom)
    let baseBottomInset = systemBottomSafeArea + baseContentBottomInset
    let topInset = adjusted.top
    let containerHeight = max(0, collectionView.bounds.height - topInset - baseBottomInset)
    return ConversationScrollGeometry(
      offsetY: collectionView.contentOffset.y,
      contentHeight: collectionView.contentSize.height,
      containerHeight: containerHeight,
      topInset: topInset,
      bottomInset: baseBottomInset
    )
  }

  private func syncCoreGeometryFromCollectionView() {
    let geometry = currentGeometry()
    scroller.core.geometry = geometry
    scroller.core.endMarkerContentMaxY = geometry.contentHeight
  }

  private func contentMinY(forRowID id: String) -> CGFloat? {
    guard let indexPath = dataSource.indexPath(for: id) else { return nil }
    return collectionView.layoutAttributesForItem(at: indexPath)?.frame.minY
  }

  private func performProgrammaticUpdate(_ body: () -> Void) {
    let wasApplying = isApplyingProgrammaticChange
    isApplyingProgrammaticChange = true
    defer { isApplyingProgrammaticChange = wasApplying }
    body()
  }

  // MARK: - Command execution

  private func execute(_ command: ConversationScrollCommand) {
    switch command {
    case .toEnd(let animated):
      executeScrollToEnd(animated: animated)

    case .toOffset(let y):
      performProgrammaticUpdate {
        applyContentInsetsFromCore()
        collectionView.contentOffset = CGPoint(x: 0, y: y)
        syncCoreGeometryFromCollectionView()
      }

    case .toRowTop(let id):
      guard let indexPath = dataSource.indexPath(for: id) else { return }
      performProgrammaticUpdate {
        collectionView.layoutIfNeeded()
        guard let minY = collectionView.layoutAttributesForItem(at: indexPath)?.frame.minY else { return }
        let topInset = collectionView.adjustedContentInset.top
        collectionView.contentOffset = CGPoint(x: 0, y: max(-topInset, minY - topInset))
        syncCoreGeometryFromCollectionView()
      }

    case .toAnchorRow(let id, let peek, let animated):
      executeAnchorToRow(id: id, peek: peek, animated: animated)

    case .preserveRowOffset(let id):
      guard let indexPath = dataSource.indexPath(for: id) else { return }
      performProgrammaticUpdate {
        collectionView.layoutIfNeeded()
        guard let minY = collectionView.layoutAttributesForItem(at: indexPath)?.frame.minY else { return }
        let topInset = collectionView.adjustedContentInset.top
        collectionView.contentOffset = CGPoint(x: 0, y: max(-topInset, minY - topInset))
        syncCoreGeometryFromCollectionView()
      }
    }
  }

  private func executeScrollToEnd(animated: Bool) {
    performProgrammaticUpdate {
      applyContentInsetsFromCore()
      collectionView.layoutIfNeeded()

      if !animated, let lastID = currentMessages.last?.id, let lastIndexPath = dataSource.indexPath(for: lastID) {
        // First scroll to the last item so bottom cells self-size with real
        // heights before computing the exact resting offset.
        collectionView.scrollToItem(at: lastIndexPath, at: .bottom, animated: false)
        collectionView.layoutIfNeeded()
      }

      syncCoreGeometryFromCollectionView()
      let targetY = scroller.core.realEndOffsetY
      let currentY = collectionView.contentOffset.y

      if abs(targetY - currentY) <= ConversationScrollerConstants.positionEpsilon {
        collectionView.contentOffset = CGPoint(x: 0, y: targetY)
        syncCoreGeometryFromCollectionView()
        if scroller.core.mode == .settlingJump {
          _ = scroller.scrollPhase(.idle)
        }
      } else if animated {
        isProgrammaticScrollAnimating = true
        collectionView.setContentOffset(CGPoint(x: 0, y: targetY), animated: true)
      } else {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        collectionView.contentOffset = CGPoint(x: 0, y: targetY)
        CATransaction.commit()
        syncCoreGeometryFromCollectionView()
      }

      recordObservedLayout()
    }
  }

  private func executeAnchorToRow(id: String, peek: CGFloat, animated: Bool) {
    guard let indexPath = dataSource.indexPath(for: id) else { return }
    performProgrammaticUpdate {
      collectionView.layoutIfNeeded()
      syncCoreGeometryFromCollectionView()

      guard let attributes = collectionView.layoutAttributesForItem(at: indexPath) else { return }
      let rowMinY = attributes.frame.minY
      let contentHeight = collectionView.contentSize.height
      guard let targetOffsetY = scroller.resolveAnchorPlacement(
        rowContentMinY: rowMinY,
        contentHeight: contentHeight,
        peek: peek
      ) else { return }

      applyContentInsetsFromCore()

      let currentOffsetY = collectionView.contentOffset.y
      if abs(targetOffsetY - currentOffsetY) <= ConversationScrollerConstants.positionEpsilon {
        collectionView.contentOffset = CGPoint(x: 0, y: targetOffsetY)
        syncCoreGeometryFromCollectionView()
      } else if animated {
        isProgrammaticScrollAnimating = true
        collectionView.setContentOffset(CGPoint(x: 0, y: targetOffsetY), animated: true)
      } else {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        collectionView.contentOffset = CGPoint(x: 0, y: targetOffsetY)
        CATransaction.commit()
        syncCoreGeometryFromCollectionView()
      }

      recordObservedLayout()
    }
  }

  private func executePreserveRowOffset(
    referenceID: String,
    previousOffsetY: CGFloat,
    previousRowContentMinY: CGFloat
  ) {
    performProgrammaticUpdate {
      CATransaction.begin()
      CATransaction.setDisableActions(true)

      let topInset = collectionView.adjustedContentInset.top
      let targetViewportMinY = previousRowContentMinY - previousOffsetY - topInset

      // Converge in up to 3 synchronous layout passes so any newly visible
      // self-sizing cells above `referenceID` settle inside the same frame.
      for _ in 0..<3 {
        collectionView.layoutIfNeeded()
        guard let updatedMinY = contentMinY(forRowID: referenceID) else { break }
        let currentViewportMinY = updatedMinY - collectionView.contentOffset.y - topInset
        let residual = currentViewportMinY - targetViewportMinY
        if abs(residual) <= ConversationScrollerConstants.positionEpsilon {
          break
        }
        let adjustedY = max(-topInset, collectionView.contentOffset.y + residual)
        collectionView.contentOffset = CGPoint(x: 0, y: adjustedY)
      }

      CATransaction.commit()

      syncCoreGeometryFromCollectionView()
      recordObservedLayout()
    }
  }

  // MARK: - Synchronous layout reconciliation

  private func handleCollectionViewDidLayoutSubviews() {
    reconcileLayoutState()
  }

  private func reconcileLayoutState(force: Bool = false) {
    guard !isApplyingProgrammaticChange else { return }
    guard collectionView.bounds.height > 0 else { return }

    if let pending = pendingCommand {
      pendingCommand = nil
      execute(pending)
      return
    }

    // Re-sync insets first in case UIKit's safeAreaInsets changed (which can
    // alter `swiftUISafeAreaBarExtraBottom`).
    let appliedInsetsChanged = applyContentInsetsFromCore()

    let contentHeight = collectionView.contentSize.height
    let boundsSize = collectionView.bounds.size
    let adjustedInset = collectionView.adjustedContentInset

    let contentHeightChanged = abs(contentHeight - lastObservedContentHeight) > ConversationScrollerConstants.positionEpsilon
    let boundsChanged = abs(boundsSize.width - lastObservedBoundsSize.width) > ConversationScrollerConstants.positionEpsilon
      || abs(boundsSize.height - lastObservedBoundsSize.height) > ConversationScrollerConstants.positionEpsilon
    let insetChanged = appliedInsetsChanged
      || abs(adjustedInset.top - lastObservedAdjustedInset.top) > ConversationScrollerConstants.positionEpsilon
      || abs(adjustedInset.bottom - lastObservedAdjustedInset.bottom) > ConversationScrollerConstants.positionEpsilon

    guard force || contentHeightChanged || boundsChanged || insetChanged else { return }
    recordObservedLayout()

    isSyncingFromScrollCallback = true
    defer { isSyncingFromScrollCallback = false }

    if contentHeightChanged {
      _ = scroller.endMarker(contentMaxY: contentHeight)
    }

    let geometry = currentGeometry()
    let isDragging = collectionView.isDragging
    let command = scroller.geometryChange(
      geometry,
      totalDisplayCount: totalDisplayCount,
      isUserDragging: isDragging
    )

    applyContentInsetsFromCore()

    // While anchored (and not actively dragging or animating), keep the
    // anchored turn pinned to its target offset if a keyboard dismiss / bounds
    // growth temporarily clamped `contentOffset.y` before the spacer expanded,
    // or if the anchored row's own `frame.minY` shifted slightly after layout.
    if scroller.core.mode == .anchoredToMessage {
      restoreAnchoredOffsetIfNeeded()
      recordObservedLayout()
      return
    }

    // While following bottom (and not dragged), pin synchronously in the same
    // layout pass so streaming growth and keyboard/composer resizes never lag
    // by a frame.
    if scroller.core.mode == .followingBottom, !isDragging, !collectionView.isTracking {
      if case .toEnd(let animated) = command, animated, !contentHeightChanged {
        if UIView.inheritedAnimationDuration > 0 {
          let targetY = scroller.core.realEndOffsetY
          if abs(collectionView.contentOffset.y - targetY) > ConversationScrollerConstants.positionEpsilon {
            performProgrammaticUpdate {
              collectionView.contentOffset = CGPoint(x: 0, y: targetY)
              syncCoreGeometryFromCollectionView()
              recordObservedLayout()
            }
          }
        } else {
          executeScrollToEnd(animated: true)
        }
      } else {
        let targetY = scroller.core.realEndOffsetY
        if abs(collectionView.contentOffset.y - targetY) > ConversationScrollerConstants.positionEpsilon {
          performProgrammaticUpdate {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            collectionView.contentOffset = CGPoint(x: 0, y: targetY)
            CATransaction.commit()
            syncCoreGeometryFromCollectionView()
            recordObservedLayout()
          }
        }
      }
    } else if let command {
      execute(command)
    }

    recordObservedLayout()
  }

  private func restoreAnchoredOffsetIfNeeded() {
    guard scroller.core.mode == .anchoredToMessage,
          !collectionView.isDragging,
          !collectionView.isTracking,
          !isProgrammaticScrollAnimating else { return }

    guard let anchoredID = scroller.core.anchoredRowID,
          let actualMinY = contentMinY(forRowID: anchoredID),
          let resolvedTarget = scroller.resolveAnchorPlacement(
            rowContentMinY: actualMinY,
            contentHeight: collectionView.contentSize.height
          ) else { return }

    applyContentInsetsFromCore()
    if abs(collectionView.contentOffset.y - resolvedTarget) > ConversationScrollerConstants.positionEpsilon {
      performProgrammaticUpdate {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        collectionView.contentOffset = CGPoint(x: 0, y: resolvedTarget)
        CATransaction.commit()
        syncCoreGeometryFromCollectionView()
      }
    }
  }

  private func recordObservedLayout() {
    lastObservedContentHeight = collectionView.contentSize.height
    lastObservedBoundsSize = collectionView.bounds.size
    lastObservedAdjustedInset = collectionView.adjustedContentInset
  }

  // MARK: - UIScrollViewDelegate

  func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
    isProgrammaticScrollAnimating = false
    isSyncingFromScrollCallback = true
    defer { isSyncingFromScrollCallback = false }
    scroller.userScrollIntent()
  }

  func scrollViewDidScroll(_ scrollView: UIScrollView) {
    guard !isApplyingProgrammaticChange else { return }
    guard collectionView.bounds.height > 0 else { return }

    isSyncingFromScrollCallback = true
    defer { isSyncingFromScrollCallback = false }

    let geometry = currentGeometry()
    let command = scroller.geometryChange(
      geometry,
      totalDisplayCount: totalDisplayCount,
      isUserDragging: scrollView.isDragging
    )
    applyContentInsetsFromCore()
    if scroller.core.mode == .anchoredToMessage, !scrollView.isDragging {
      restoreAnchoredOffsetIfNeeded()
      return
    }
    if let command, !isProgrammaticScrollAnimating {
      execute(command)
    }
  }

  func scrollViewDidChangeAdjustedContentInset(_ scrollView: UIScrollView) {
    guard !isApplyingProgrammaticChange else { return }
    reconcileLayoutState()
  }

  func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
    guard !decelerate else { return }
    handleScrollIdle()
  }

  func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
    handleScrollIdle()
  }

  func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
    isProgrammaticScrollAnimating = false
    isSyncingFromScrollCallback = true
    defer { isSyncingFromScrollCallback = false }

    syncCoreGeometryFromCollectionView()

    // If an animated anchor glide traversed estimated offscreen cells whose
    // real heights shifted the anchored row's `minY`, correct once cleanly.
    if scroller.core.mode == .anchoredToMessage,
       let anchoredID = scroller.core.anchoredRowID,
       let actualMinY = contentMinY(forRowID: anchoredID),
       let resolvedTarget = scroller.resolveAnchorPlacement(
         rowContentMinY: actualMinY,
         contentHeight: collectionView.contentSize.height
       ) {
      applyContentInsetsFromCore()
      if abs(collectionView.contentOffset.y - resolvedTarget) > ConversationScrollerConstants.positionEpsilon {
        performProgrammaticUpdate {
          collectionView.contentOffset = CGPoint(x: 0, y: resolvedTarget)
          syncCoreGeometryFromCollectionView()
        }
      }
    }

    handleScrollIdle()
  }

  private func handleScrollIdle() {
    isSyncingFromScrollCallback = true
    defer { isSyncingFromScrollCallback = false }

    let geometry = currentGeometry()
    scroller.core.geometry = geometry
    scroller.core.endMarkerContentMaxY = geometry.contentHeight

    let command = scroller.scrollPhase(.idle)
    applyContentInsetsFromCore()
    if let command {
      execute(command)
    }
  }

  // MARK: - Layout factory

  private static func makeLayout(spacing: ChatTheme.Spacing) -> UICollectionViewCompositionalLayout {
    let itemSize = NSCollectionLayoutSize(
      widthDimension: .fractionalWidth(1.0),
      heightDimension: .estimated(64)
    )
    let item = NSCollectionLayoutItem(layoutSize: itemSize)
    let groupSize = NSCollectionLayoutSize(
      widthDimension: .fractionalWidth(1.0),
      heightDimension: .estimated(64)
    )
    let group = NSCollectionLayoutGroup.vertical(layoutSize: groupSize, subitems: [item])
    let section = NSCollectionLayoutSection(group: group)
    section.interGroupSpacing = spacing.messageRow
    section.contentInsets = NSDirectionalEdgeInsets(
      top: spacing.contentPadding.top,
      leading: spacing.contentPadding.leading,
      bottom: spacing.contentPadding.bottom,
      trailing: spacing.contentPadding.trailing
    )
    return UICollectionViewCompositionalLayout(section: section)
  }
}
#endif
