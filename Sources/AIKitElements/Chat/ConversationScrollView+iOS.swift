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
  let safeAreaGlobalFrame: CGRect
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
      safeAreaGlobalFrame: safeAreaGlobalFrame,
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
      safeAreaGlobalFrame: safeAreaGlobalFrame,
      showsScrollButton: showsScrollButton,
      scrollToLatestRequest: scrollToLatestRequest,
      environment: context.environment,
      messageView: messageView
    )
  }
}

/// Self-sizing cell that anchors its `UIHostingController` view to the top edge at its
/// true intrinsic height (with a lower-priority bottom constraint) so expanding or collapsing
/// SwiftUI disclosures never gets vertically centered by `UIHostingContentView` during
/// `UICollectionView` height transitions.
@MainActor
private final class ConversationMessageCell: UICollectionViewCell {
  private var hostingController: UIHostingController<AnyView>?
  private weak var hostParent: UIViewController?

  override init(frame: CGRect) {
    super.init(frame: frame)
    backgroundColor = .clear
    contentView.backgroundColor = .clear
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  func configure(rootView: AnyView, parent: UIViewController) {
    // The row follows its content's height at the width it has, whatever makes it grow. Until the row catches up, the
    // content runs over its bottom edge and never up into the row above.
    let rootView = AnyView(
      rootView
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { [weak self] height in
          guard let self, abs(height - bounds.height) > 0.5 else { return }
          invalidateIntrinsicContentSize()
        }
        .frame(minHeight: 0, alignment: .top)
    )
    if let hostingController {
      if hostParent !== parent {
        hostingController.willMove(toParent: nil)
        hostingController.removeFromParent()
        parent.addChild(hostingController)
        hostingController.didMove(toParent: parent)
        hostParent = parent
      }
      hostingController.rootView = rootView
      return
    }

    let controller = UIHostingController(rootView: rootView)
    controller.sizingOptions = .intrinsicContentSize
    controller.safeAreaRegions = []
    controller.view.backgroundColor = .clear
    controller.view.translatesAutoresizingMaskIntoConstraints = false
    // The view is as high as its row, which is measured in `preferredLayoutAttributesFitting`. Its own height is still
    // that of the message this cell held before, and a shorter one would be centered in it, over the row below.
    controller.view.setContentHuggingPriority(.defaultLow, for: .vertical)
    controller.view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)

    parent.addChild(controller)
    contentView.addSubview(controller.view)
    controller.didMove(toParent: parent)

    let bottomConstraint = controller.view.bottomAnchor.constraint(equalTo: contentView.bottomAnchor)
    bottomConstraint.priority = UILayoutPriority(999)

    NSLayoutConstraint.activate([
      controller.view.topAnchor.constraint(equalTo: contentView.topAnchor),
      controller.view.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
      controller.view.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
      bottomConstraint,
    ])

    self.hostingController = controller
    self.hostParent = parent
  }

  /// The hosted view's own size is the one it would have with all the width it wants, so it says nothing when words
  /// wrap onto another line. The row is measured at the width it has.
  override func preferredLayoutAttributesFitting(
    _ layoutAttributes: UICollectionViewLayoutAttributes
  ) -> UICollectionViewLayoutAttributes {
    let fitting = super.preferredLayoutAttributesFitting(layoutAttributes)
    guard let hostingController else { return fitting }
    fitting.size.width = layoutAttributes.size.width
    fitting.size.height = hostingController.sizeThatFits(
      in: CGSize(width: layoutAttributes.size.width, height: .greatestFiniteMagnitude)).height
    return fitting
  }

  func detachIfNeeded() {
    guard let hostingController else { return }
    hostingController.willMove(toParent: nil)
    hostingController.view.removeFromSuperview()
    hostingController.removeFromParent()
    self.hostingController = nil
    self.hostParent = nil
  }
}

private final class ConversationIntrinsicCollectionView: UICollectionView {
  var onDidLayoutSubviews: (@MainActor () -> Void)?
  var onAccessibilityScrollSucceeded: (@MainActor (CGFloat, CGFloat) -> Void)?

  override func layoutSubviews() {
    super.layoutSubviews()
    onDidLayoutSubviews?()
  }

  override func accessibilityScroll(_ direction: UIAccessibilityScrollDirection) -> Bool {
    let previousOffsetY = contentOffset.y
    let didScroll = super.accessibilityScroll(direction)
    if didScroll {
      onAccessibilityScrollSucceeded?(previousOffsetY, contentOffset.y)
    }
    return didScroll
  }
}

@MainActor
private func makeConversationCollectionLayout(spacing: ChatTheme.Spacing) -> UICollectionViewCompositionalLayout {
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

@MainActor
final class ConversationCollectionViewController<MessageView: View>: UIViewController, UICollectionViewDelegate {
  private enum Section: Hashable {
    case main
  }

  private let scroller: ConversationScroller
  private var spacing: ChatTheme.Spacing
  private var topOverlayHeight: CGFloat = 0
  private var bottomOverlayHeight: CGFloat = 0
  private var safeAreaGlobalFrame: CGRect = .zero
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
      collectionViewLayout: makeConversationCollectionLayout(spacing: spacing)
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
    view.onAccessibilityScrollSucceeded = { [weak self] previousOffsetY, currentOffsetY in
      self?.handleAccessibilityScrollSucceeded(previousOffsetY: previousOffsetY, currentOffsetY: currentOffsetY)
    }
    return view
  }()

  private lazy var dataSource: UICollectionViewDiffableDataSource<Section, String> = {
    let registration = UICollectionView.CellRegistration<ConversationMessageCell, String> { [weak self] cell, _, messageID in
      guard let self,
            let message = self.messagesByID[messageID],
            let builder = self.messageView else {
        return
      }
      let capturedEnvironment = self.hostEnvironment
      let rootView = AnyView(
        builder(message)
          .id(message.id)
          .frame(maxWidth: .infinity, alignment: .topLeading)
          .transformEnvironment(\.self) { target in
            if let capturedEnvironment {
              target = capturedEnvironment
            }
          }
      )
      cell.configure(rootView: rootView, parent: self)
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

    scroller.replyStartChanged = { [weak self] in self?.reconcileLayoutState(force: true) }

    // Touch dataSource lazily so it attaches before any snapshot is applied.
    _ = dataSource
  }

  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    reconcileLayoutState(force: safeAreaGlobalFrame.height > 0)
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
    safeAreaGlobalFrame: CGRect,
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
    collectionView.topEdgeEffect.style = environment.conversationSoftensTopEdge ? .soft : .automatic
    scroller.core.previousItemPeek = environment.conversationPreviousItemPeek
    self.messageView = messageView
    self.totalDisplayCount = totalDisplayCount
    self.showsScrollButton = showsScrollButton

    if self.spacing.messageRow != spacing.messageRow || self.spacing.contentPadding != spacing.contentPadding {
      self.spacing = spacing
      collectionView.setCollectionViewLayout(makeConversationCollectionLayout(spacing: spacing), animated: false)
    }

    let insetsChanged = self.topOverlayHeight != topOverlayHeight
      || self.bottomOverlayHeight != bottomOverlayHeight
      || abs(self.safeAreaGlobalFrame.minY - safeAreaGlobalFrame.minY) > ConversationScrollerConstants.positionEpsilon
      || abs(self.safeAreaGlobalFrame.maxY - safeAreaGlobalFrame.maxY) > ConversationScrollerConstants.positionEpsilon
      || abs(self.safeAreaGlobalFrame.width - safeAreaGlobalFrame.width) > ConversationScrollerConstants.positionEpsilon
    self.topOverlayHeight = topOverlayHeight
    self.bottomOverlayHeight = bottomOverlayHeight
    self.safeAreaGlobalFrame = safeAreaGlobalFrame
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

    // Always include currently visible cells alongside any changed message IDs
    // so host `@Environment` values or closure captures refresh even when they
    // change in the same render as streaming chunks, new IDs, or inset updates.
    let visibleIDs = collectionView.indexPathsForVisibleItems.compactMap { dataSource.itemIdentifier(for: $0) }
    let reconfigureIDs: [String] = if isSyncingFromScrollCallback && changedContentIDs.isEmpty {
      []
    } else {
      Array(Set(changedContentIDs).union(visibleIDs))
    }

    if idsChanged {
      let survivingIDs = Set(previousIDs).intersection(newIDs)
      let reconfigurable = reconfigureIDs.filter { survivingIDs.contains($0) }
      applySnapshot(ids: newIDs, reconfigureIDs: reconfigurable)
    } else if reconfigureIDs.isEmpty == false {
      reconfigureItems(reconfigureIDs)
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
  /// do not always flow into `UIViewController.safeAreaInsets` when the
  /// collection view extends full-bleed underneath them. Converting the
  /// safe-area probe's global frame into `view.bounds` computes the exact
  /// top/bottom overlap against `view`'s real bounds (including sheet scale
  /// transforms) and never double-counts keyboard height when `view` already
  /// ends above the keyboard.
  private var safeAreaFrameInView: CGRect? {
    guard view.window != nil,
          view.bounds.width > 0,
          view.bounds.height > 0,
          safeAreaGlobalFrame.width > 0,
          safeAreaGlobalFrame.height > 0 else {
      return nil
    }
    let converted = view.convert(safeAreaGlobalFrame, from: nil)
    guard converted.minY < view.bounds.maxY, converted.maxY > view.bounds.minY else {
      return nil
    }
    return converted
  }

  private var swiftUISafeAreaBarExtraTop: CGFloat {
    guard let safeInView = safeAreaFrameInView else { return 0 }
    let occludedTop = max(0, safeInView.minY - view.bounds.minY)
    let uiKitSystemTop = max(0, collectionView.adjustedContentInset.top - collectionView.contentInset.top)
    return max(0, occludedTop - uiKitSystemTop)
  }

  private var swiftUISafeAreaBarExtraBottom: CGFloat {
    guard let safeInView = safeAreaFrameInView else { return 0 }
    let occludedBottom = max(0, view.bounds.maxY - safeInView.maxY)
    let uiKitSystemBottom = max(0, collectionView.adjustedContentInset.bottom - collectionView.contentInset.bottom)
    return max(0, occludedBottom - uiKitSystemBottom)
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
      bottomInset: baseBottomInset,
      replyStartY: replyStartY
    )
  }

  private func syncCoreGeometryFromCollectionView() {
    let geometry = currentGeometry()
    scroller.core.geometry = geometry
    scroller.core.endMarkerContentMaxY = geometry.contentHeight
  }

  private var replyStartY: CGFloat? {
    guard let last = lastRows.last, let part = last.replyStart, let start = scroller.replyStart,
      start.messageID == last.id, start.part == part
    else { return nil }
    return contentMinY(forRowID: last.id).map { $0 + start.y }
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

    case .toAnchorRow(let id, _, let animated):
      executeAnchorToRow(id: id, animated: animated)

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
      let targetY = scroller.core.mode == .followingBottom ? scroller.core.followOffsetY : scroller.core.realEndOffsetY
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

  private func executeAnchorToRow(id: String, animated: Bool) {
    guard let indexPath = dataSource.indexPath(for: id) else { return }
    performProgrammaticUpdate {
      let startingOffsetY = collectionView.contentOffset.y

      // Materialize and self-size every intermediate row along the path to
      // `indexPath` by stepping through laid-out item indices inside a single
      // disabled-actions transaction. Stepping by laid-out item index rather
      // than fixed pixel increments handles arbitrarily tall rows in one pass
      // so `finalTargetOffsetY` uses real heights before the glide begins.
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      collectionView.layoutIfNeeded()

      let visibleItems = collectionView.indexPathsForVisibleItems.map(\.item)
      if let maxVisible = visibleItems.max(), indexPath.item > maxVisible {
        var cursor = maxVisible
        while cursor < indexPath.item {
          let nextItem = min(indexPath.item, cursor + 1)
          let nextPath = IndexPath(item: nextItem, section: 0)
          collectionView.scrollToItem(at: nextPath, at: .top, animated: false)
          collectionView.layoutIfNeeded()
          var laidOutMax = collectionView.indexPathsForVisibleItems.map(\.item).max() ?? nextItem
          if laidOutMax < nextItem {
            collectionView.scrollToItem(at: nextPath, at: .top, animated: false)
            collectionView.layoutIfNeeded()
            laidOutMax = collectionView.indexPathsForVisibleItems.map(\.item).max() ?? nextItem
          }
          cursor = max(nextItem, laidOutMax)
        }
      } else if let minVisible = visibleItems.min(), indexPath.item < minVisible {
        var cursor = minVisible
        while cursor > indexPath.item {
          let nextItem = max(indexPath.item, cursor - 1)
          let nextPath = IndexPath(item: nextItem, section: 0)
          collectionView.scrollToItem(at: nextPath, at: .bottom, animated: false)
          collectionView.layoutIfNeeded()
          var laidOutMin = collectionView.indexPathsForVisibleItems.map(\.item).min() ?? nextItem
          if laidOutMin > nextItem {
            collectionView.scrollToItem(at: nextPath, at: .bottom, animated: false)
            collectionView.layoutIfNeeded()
            laidOutMin = collectionView.indexPathsForVisibleItems.map(\.item).min() ?? nextItem
          }
          cursor = min(nextItem, laidOutMin)
        }
      } else if visibleItems.isEmpty {
        var cursor = -1
        while cursor < indexPath.item {
          let nextItem = min(indexPath.item, cursor + 1)
          let nextPath = IndexPath(item: nextItem, section: 0)
          collectionView.scrollToItem(at: nextPath, at: .top, animated: false)
          collectionView.layoutIfNeeded()
          let laidOutMax = collectionView.indexPathsForVisibleItems.map(\.item).max() ?? nextItem
          cursor = max(nextItem, laidOutMax)
        }
      }

      collectionView.scrollToItem(at: indexPath, at: .top, animated: false)
      collectionView.layoutIfNeeded()

      syncCoreGeometryFromCollectionView()
      guard let attributes = collectionView.layoutAttributesForItem(at: indexPath) else {
        collectionView.contentOffset = CGPoint(x: 0, y: startingOffsetY)
        CATransaction.commit()
        return
      }

      let rowMinY = attributes.frame.minY
      let contentHeight = collectionView.contentSize.height
      guard let targetOffsetY = scroller.resolveAnchorPlacement(
        rowContentMinY: rowMinY,
        contentHeight: contentHeight
      ) else {
        collectionView.contentOffset = CGPoint(x: 0, y: startingOffsetY)
        CATransaction.commit()
        return
      }

      applyContentInsetsFromCore()
      // Settle the final target viewport so the peeking row above
      // `indexPath` is also measured with its real height before gliding.
      collectionView.contentOffset = CGPoint(x: 0, y: targetOffsetY)
      collectionView.layoutIfNeeded()

      let finalTargetOffsetY: CGFloat
      if let settledAttrs = collectionView.layoutAttributesForItem(at: indexPath),
         let resolved = scroller.resolveAnchorPlacement(
           rowContentMinY: settledAttrs.frame.minY,
           contentHeight: collectionView.contentSize.height
         ) {
        applyContentInsetsFromCore()
        finalTargetOffsetY = resolved
      } else {
        finalTargetOffsetY = targetOffsetY
      }

      if animated, abs(finalTargetOffsetY - startingOffsetY) > ConversationScrollerConstants.positionEpsilon {
        // Restore the reader's starting offset before committing the disabled-
        // actions transaction so the single visible animation starts cleanly
        // from where they were reading and lands directly on the reading line.
        collectionView.contentOffset = CGPoint(x: 0, y: startingOffsetY)
        CATransaction.commit()
        isProgrammaticScrollAnimating = true
        collectionView.setContentOffset(CGPoint(x: 0, y: finalTargetOffsetY), animated: true)
      } else {
        collectionView.contentOffset = CGPoint(x: 0, y: finalTargetOffsetY)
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

      // Converge in up to 3 synchronous layout passes so any newly visible
      // self-sizing cells above `referenceID` settle inside the same frame.
      for _ in 0..<3 {
        collectionView.layoutIfNeeded()
        guard let updatedMinY = contentMinY(forRowID: referenceID) else { break }
        let adjustedY = ConversationScrollerCore.adjustedOffsetForPrepend(
          currentOffsetY: previousOffsetY,
          previousRowContentMinY: previousRowContentMinY,
          updatedRowContentMinY: updatedMinY,
          minOffsetY: -topInset
        )
        if abs(adjustedY - collectionView.contentOffset.y) <= ConversationScrollerConstants.positionEpsilon {
          break
        }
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
          let targetY = scroller.core.followOffsetY
          if abs(collectionView.contentOffset.y - targetY) > ConversationScrollerConstants.positionEpsilon {
            performProgrammaticUpdate {
              collectionView.contentOffset = CGPoint(x: 0, y: targetY)
              syncCoreGeometryFromCollectionView()
              recordObservedLayout()
            }
          }
        } else {
          moveWithComposer()
        }
      } else {
        let targetY = scroller.core.followOffsetY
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

  /// The composer grows and shrinks on a spring as it gains and loses the
  /// keyboard, while its safe area reaches the conversation as one change.
  /// The latest messages stay on the composer by moving on the same spring.
  /// A scroll of UIKit's own ends early when the keyboard's change comes, and
  /// the messages jump.
  private func moveWithComposer() {
    let targetY = scroller.core.followOffsetY
    guard abs(collectionView.contentOffset.y - targetY) > ConversationScrollerConstants.positionEpsilon else { return }
    performProgrammaticUpdate {
      UIView.animate(springDuration: 0.3, bounce: 0, options: .allowUserInteraction) {
        self.collectionView.contentOffset = CGPoint(x: 0, y: targetY)
      }
      syncCoreGeometryFromCollectionView()
      recordObservedLayout()
    }
  }

  private func restoreAnchoredOffsetIfNeeded() {
    guard scroller.core.mode == .anchoredToMessage,
          !collectionView.isDragging,
          !collectionView.isTracking,
          !isProgrammaticScrollAnimating else { return }

    syncCoreGeometryFromCollectionView()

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

  private func handleUserScrollIntent() {
    isProgrammaticScrollAnimating = false
    isSyncingFromScrollCallback = true
    defer { isSyncingFromScrollCallback = false }
    scroller.userScrollIntent()
  }

  private func handleAccessibilityScrollSucceeded(previousOffsetY: CGFloat, currentOffsetY: CGFloat) {
    // Only release follow/anchor if UIKit accepted the scroll and either UIKit
    // will animate on subsequent frames or an in-flight programmatic animation
    // was interrupted without landing at the real bottom. Synchronous jumps
    // without an in-flight animation were already handled by `scrollViewDidScroll`.
    let offsetMovedSynchronously = abs(currentOffsetY - previousOffsetY) > ConversationScrollerConstants.positionEpsilon
    if !offsetMovedSynchronously {
      handleUserScrollIntent()
    } else if isProgrammaticScrollAnimating {
      isProgrammaticScrollAnimating = false
      syncCoreGeometryFromCollectionView()
      let landedAtRealEnd = abs(scroller.core.realEndOffsetY - currentOffsetY) <= ConversationScrollerConstants.scrollEdgeThreshold
      if !(scroller.core.mode == .followingBottom && landedAtRealEnd) {
        handleUserScrollIntent()
      }
    }
  }

  func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
    handleUserScrollIntent()
  }

  func scrollViewShouldScrollToTop(_ scrollView: UIScrollView) -> Bool {
    handleUserScrollIntent()
    return true
  }

  func scrollViewDidScroll(_ scrollView: UIScrollView) {
    guard !isApplyingProgrammaticChange else { return }
    guard collectionView.bounds.height > 0 else { return }

    isSyncingFromScrollCallback = true
    defer { isSyncingFromScrollCallback = false }

    let geometry = currentGeometry()
    let viewportUnchanged = abs(collectionView.bounds.size.width - lastObservedBoundsSize.width) <= ConversationScrollerConstants.positionEpsilon
      && abs(collectionView.bounds.size.height - lastObservedBoundsSize.height) <= ConversationScrollerConstants.positionEpsilon
      && abs(collectionView.adjustedContentInset.top - lastObservedAdjustedInset.top) <= ConversationScrollerConstants.positionEpsilon
      && abs(collectionView.adjustedContentInset.bottom - lastObservedAdjustedInset.bottom) <= ConversationScrollerConstants.positionEpsilon
    let previousOffsetY = scroller.core.geometry.offsetY
    let offsetChanged = abs(geometry.offsetY - previousOffsetY) > ConversationScrollerConstants.positionEpsilon

    let isInstantExternalScroll = !scrollView.isDragging
      && !scrollView.isDecelerating
      && !scrollView.isTracking
      && !isProgrammaticScrollAnimating
      && viewportUnchanged
      && offsetChanged

    // Non-drag offset changes with an unchanged viewport/inset outside any
    // programmatic scroll (e.g. VoiceOver focus navigation, accessibility
    // scroll, status-bar scroll-to-top, or trackpad scroll) are user intent—
    // even if newly materialized cells adjust `contentSize.height`.
    if isInstantExternalScroll,
       scroller.core.mode == .followingBottom || scroller.core.mode == .anchoredToMessage {
      scroller.userScrollIntent()
    }

    if isInstantExternalScroll {
      // Sync the current content height before geometry/re-arm checks so
      // self-sizing during an accessibility scroll evaluates distance and
      // `.idle` against the live real end rather than a stale marker.
      scroller.core.endMarkerContentMaxY = geometry.contentHeight
    }

    let command = scroller.geometryChange(
      geometry,
      totalDisplayCount: totalDisplayCount,
      isUserDragging: scrollView.isDragging
    )
    // An offset-only accessibility scroll that moves closer to the real bottom
    // (from older messages above OR from inside a retained tail spacer below)
    // does not emit end-dragging/end-decelerating callbacks, so settle it as
    // idle here to re-arm bottom follow immediately.
    if isInstantExternalScroll, scroller.core.mode == .freeScrolling {
      let realEndY = scroller.core.realEndOffsetY
      let movedCloserToRealEnd = abs(realEndY - geometry.offsetY) < abs(realEndY - previousOffsetY)
      if movedCloserToRealEnd {
        _ = scroller.scrollPhase(.idle)
      }
    }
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
    if scroller.core.mode == .anchoredToMessage {
      restoreAnchoredOffsetIfNeeded()
      recordObservedLayout()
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

}
#endif
