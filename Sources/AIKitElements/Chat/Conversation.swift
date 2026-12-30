import SwiftUI
import AIKit

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

private let conversationEndMarkerID = "aikit.conversation.end-marker"
private let conversationContentSpaceName = "aikit.conversation.content"

#if !os(iOS)
/// On a Mac the messages and the composer share a centered column at most this wide, padding included,
/// so lines stay readable in a wide window. The scroller stays at the window's edge.
let conversationColumnWidth: CGFloat = 720
#endif

public struct Conversation<MessageView: View>: View {
  public var messages: [ChatMessage]
  public var status: ChatStatus
  @ViewBuilder public var messageView: (ChatMessage) -> MessageView

  @Environment(\.chatTheme) private var theme
  @Environment(\.conversationBottomOverlayHeight) private var bottomOverlayHeight
  @Environment(\.conversationShowsScrollButton) private var showsScrollButton
  @Environment(\.conversationAnchorsNewUserMessagesToTop) private var anchorsNewUserMessagesToTop
  @Environment(\.conversationScrollsToSentMessages) private var scrollsToSentMessages
  @Environment(\.conversationShowsRepliesFromTheirStart) private var showsRepliesFromTheirStart
  @Environment(\.conversationPreviousItemPeek) private var previousItemPeek
  @Environment(\.conversationDebugOverlayEnabled) private var debugOverlayEnabled
  @Environment(\.conversationTopOverlayHeight) private var topOverlayHeight
  @Environment(\.conversationScrollToLatestRequest) private var scrollToLatestRequest
  @Environment(\.conversationWork) private var work
  @Environment(\.assistantMessageToolRenderers) private var toolRenderers
  @Environment(\.assistantMessageToolGroupingOverride) private var groupingOverride

  #if !os(iOS)
  @State private var position = ScrollPosition(edge: .bottom)
  @State private var scroller = ConversationScroller()
  #else
  @State private var scroller = ConversationScroller(usesSynchronousLayout: true)
  @State private var safeAreaGlobalFrame: CGRect = .zero
  #endif
  #if DEBUG
  @State private var didCopyDebugState: Bool = false
  #endif

  public init(
    messages: [ChatMessage],
    status: ChatStatus = .ready,
    @ViewBuilder messageView: @escaping (ChatMessage) -> MessageView
  ) {
    self.messages = messages
    self.status = status
    self.messageView = messageView
  }

  public init(
    messages: [ChatMessage],
    status: ChatStatus = .ready
  ) where MessageView == AnyView {
    self.init(messages: messages, status: status) { message in
      AnyView(DefaultMessageView(message: message))
    }
  }

  public var body: some View {
    let (displayMessages, turns) = display
    let visibleMessages = Array(displayMessages.suffix(min(scroller.visibleCount, displayMessages.count)))
    let rows = visibleMessages.map { message in
      let isSent = message.role == .user
      return ConversationScrollRow(
        id: message.id, isAnchor: anchorsNewUserMessagesToTop && isSent, takesToEnd: scrollsToSentMessages && isSent,
        replyStart: message.id == displayMessages.last?.id ? replyStart(of: message, turn: turns[message.id]) : nil)
    }

    #if os(iOS)
    ZStack(alignment: .topTrailing) {
      ConversationCollectionView(
        messages: visibleMessages,
        rows: rows,
        totalDisplayCount: displayMessages.count,
        scroller: scroller,
        theme: theme,
        topOverlayHeight: topOverlayHeight,
        bottomOverlayHeight: bottomOverlayHeight,
        safeAreaGlobalFrame: safeAreaGlobalFrame,
        showsScrollButton: showsScrollButton,
        scrollToLatestRequest: scrollToLatestRequest.wrappedValue,
        messageView: { row($0, turn: turns[$0.id]) }
      )
      .ignoresSafeArea(.container, edges: [.top, .bottom])

      // Safe-area probe: respects every SwiftUI safe area (navigation bar,
      // `.safeAreaBar`, `.safeAreaInset`, and keyboard). Comparing its global
      // frame against the collection view controller's actual view bounds
      // gives the exact top/bottom overlap without ever double-counting regions
      // outside the collection view (such as the keyboard when the view stops
      // above it).
      Color.clear
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onGeometryChange(for: CGRect.self) { proxy in
          proxy.frame(in: .global)
        } action: { _, newFrame in
          safeAreaGlobalFrame = newFrame
        }

      #if DEBUG
      if debugOverlayEnabled {
        debugOverlayButton
      }
      #endif
    }
    // Set the preference outside the scroll container: preference values set
    // deep inside the scroll subtree don't propagate reliably.
    .preference(
      key: ConversationIsAtLatestForScrollButtonPreferenceKey.self,
      value: scroller.isAtEnd
    )
    .modifier(turnTiming)
    #else
    ScrollViewReader { proxy in
      ScrollView {
        // Everything outside the LazyVStack is non-lazy and always laid out:
        // the end marker is both the layout-true content-bottom measurement
        // and the toEnd scroll target, so lazy estimate error cancels out of
        // at-end detection. The tail spacer sits after it and never counts as
        // content.
        VStack(alignment: .leading, spacing: 0) {
          LazyVStack(alignment: .leading, spacing: theme.spacing.messageRow) {
            ForEach(visibleMessages) { message in
              row(message, turn: turns[message.id])
                .id(message.id)
                .onGeometryChange(for: CGFloat.self) { proxy in
                  proxy.frame(in: .scrollView).minY
                } action: { _, minY in
                  guard message.id == scroller.anchoredMessageID else { return }
                  scroller.reportFromLayout(anchorRowViewportTop: minY) { apply($0, proxy: proxy) }
                }
            }
          }
          .padding(theme.spacing.contentPadding)
          .frame(maxWidth: conversationColumnWidth)
          .frame(maxWidth: .infinity)
          // Opening a row by hand releases the bottom: the size-change anchor turns to the top, so the
          // row grows down from the header that was clicked rather than pushing it up out of reach.
          .environment(\.conversationWillResizeRow, ConversationWillResizeRowAction(scroller: scroller))

          Color.clear
            .frame(height: 1)
            .id(conversationEndMarkerID)
            .onGeometryChange(for: CGFloat.self) { proxy in
              // Content coordinates: scroll-invariant, changes only on real
              // layout changes — never races the offset stream.
              proxy.frame(in: .named(conversationContentSpaceName)).maxY
            } action: { _, contentMaxY in
              scroller.reportFromLayout(endMarkerContentMaxY: contentMaxY) { apply($0, proxy: proxy) }
            }

          if scroller.spacerHeight > 0 {
            // Tail spacer: gives short turns enough scroll range to reach the
            // reading line, then shrinks 1:1 as the reply streams in below.
            Color.clear.frame(height: scroller.spacerHeight)
          }
        }
        .coordinateSpace(name: conversationContentSpaceName)
      }
      .scrollPosition($position)
      // Native follow: while at the live edge, content growth and viewport
      // resizes (keyboard, composer) keep the bottom pinned in the same layout
      // pass. Released modes anchor to the top so growth below never moves the
      // reader. Repeated scrollTo(edge:) pin commands cannot do this —
      // ScrollPosition is state-diffed and drops them. The opening position
      // comes from the ScrollPosition(edge: .bottom) initial value; the churn
      // and marker pins correct any drift the estimates introduce after that.
      .defaultScrollAnchor(scroller.isFollowing ? .bottom : .top, for: .sizeChanges)
      .contentMargins(.top, topOverlayHeight, for: .scrollContent)
      .contentMargins(.bottom, ConversationScrollerConstants.extraBottomPadding + bottomOverlayHeight, for: .scrollContent)
      .onScrollGeometryChange(for: ConversationScrollGeometry.self) { geometry in
        ConversationScrollGeometry(
          offsetY: geometry.contentOffset.y,
          contentHeight: geometry.contentSize.height,
          containerHeight: geometry.containerSize.height,
          topInset: geometry.contentInsets.top,
          bottomInset: geometry.contentInsets.bottom
        )
      } action: { _, newGeometry in
        scroller.reportFromLayout(geometry: (newGeometry, displayMessages.count)) { apply($0, proxy: proxy) }
      }
      .onScrollPhaseChange { _, newPhase, _ in
        apply(scroller.scrollPhase(Self.mapScrollPhase(newPhase)), proxy: proxy)
      }
      .scrollEdgeEffectStyle(.soft, for: .bottom)
      .onChange(of: previousItemPeek, initial: true) { _, peek in scroller.core.previousItemPeek = peek }
      .onAppear {
        apply(scroller.appear(rows: rows), proxy: proxy)
      }
      .onChange(of: rows) { _, newRows in
        apply(scroller.contentChange(
          rows: newRows,
          rowGap: theme.spacing.messageRow,
          bottomContentPadding: theme.spacing.contentPadding.bottom
        ), proxy: proxy)
      }
      .onChange(of: scrollToLatestRequest.wrappedValue) { _, _ in
        guard showsScrollButton else { return }
        apply(scroller.scrollToEndRequested(), proxy: proxy)
      }
      #if DEBUG
      .overlay(alignment: .topTrailing) {
        if debugOverlayEnabled {
          debugOverlayButton
        }
      }
      #endif
    }
    // Set the preference outside the ScrollViewReader: preference values set
    // deep inside the scroll subtree don't propagate reliably.
    .preference(
      key: ConversationIsAtLatestForScrollButtonPreferenceKey.self,
      value: scroller.isAtEnd
    )
    .modifier(turnTiming)
    #endif
  }

  #if !os(iOS)
  private func apply(_ command: ConversationScrollCommand?, proxy: ScrollViewProxy) {
    guard let command else { return }
    // Commands are emitted from geometry/layout callbacks, where a proxy
    // scroll is a no-op; hop off the current update before executing.
    Task { @MainActor in
      switch command {
      case .toEnd(let animated):
        if animated {
          withAnimation(.easeOut(duration: 0.2)) {
            proxy.scrollTo(conversationEndMarkerID, anchor: .bottom)
          }
        } else {
          proxy.scrollTo(conversationEndMarkerID, anchor: .bottom)
        }
      case .toOffset(let y):
        // The core computes offsets in ScrollGeometry.contentOffset space;
        // ScrollPosition.scrollTo(y:) lands at contentOffset = y − topInset
        // (verified in the sheet demo: commanded 10948.3, landed 10878.3 with
        // topInset 70). Translate so the command means what the core computed.
        position.scrollTo(y: y + scroller.core.geometry.topInset)
      case .toRowTop(let id), .preserveRowOffset(let id):
        proxy.scrollTo(id, anchor: .top)
      case .toAnchorRow(let id, _, _):
        proxy.scrollTo(id, anchor: .top)
      }
    }
  }

  private static func mapScrollPhase(_ phase: ScrollPhase) -> ConversationScrollPhase {
    switch phase {
    case .idle: return .idle
    case .tracking: return .tracking
    case .interacting: return .interacting
    case .animating: return .animating
    case .decelerating: return .decelerating
    @unknown default: return .idle
    }
  }
  #endif

  private var display: (messages: [ChatMessage], turns: [String: TurnWork]) {
    let shown = messages.filter { $0.role != .system }
    guard let work else { return (shown, [:]) }
    let grouping = groupingOverride.resolve(in: theme)
    return TurnWork.display(
      shown, status: status, splitting: grouping?.alwaysVisibleDataTypes ?? [],
      visibleTools: Set(toolRenderers.keys).union(grouping?.answerToolNames ?? []), work: work.work)
  }

  private var turnTiming: TurnTiming {
    TurnTiming(
      key: work == nil ? nil : TurnWork.key(of: messages.filter { $0.role != .system }),
      isRunning: status == .submitted || status == .streaming)
  }

  private func replyStart(of message: ChatMessage, turn: TurnWork?) -> String? {
    guard showsRepliesFromTheirStart, message.role == .assistant else { return nil }
    return if let turn { turn.replyPlace.map { "part-\($0)" } } else { ReplyStart.part(in: message.parts) }
  }

  private func row(_ message: ChatMessage, turn: TurnWork?) -> some View {
    Group {
      if turn != nil, message.id == TurnWork.rowID {
        AssistantMessage(parts: message.parts)
      } else {
        messageView(message)
      }
    }
    .environment(\.turnWork, turn)
    .modifier(ReplyStartReader(part: replyStart(of: message, turn: turn), scroller: scroller, messageID: message.id))
    // The header holds still as its lines open below it, on iPhone too.
    .transformEnvironment(\.conversationWillResizeRow) { if turn != nil { $0 = .init(scroller: scroller) } }
  }

  #if DEBUG
  private var debugOverlayButton: some View {
    Button {
      copyConversationDebugStateToPasteboard()
    } label: {
      HStack(spacing: 8) {
        Text("DBG")
          .font(.system(size: 12, weight: .semibold, design: .monospaced))
        Text(didCopyDebugState ? "Copied" : "Copy state")
          .font(.system(size: 12, weight: .regular))
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 8)
      .glassEffect(.clear.interactive(), in: .capsule)
      .shadow(color: .black.opacity(0.12), radius: 8, x: 0, y: 2)
    }
    .buttonStyle(.plain)
    .padding(.trailing, 10)
    .padding(.top, 10)
  }

  private func copyConversationDebugStateToPasteboard() {
    let text = debugStateString()

    #if canImport(UIKit)
    UIPasteboard.general.string = text
    #elseif canImport(AppKit)
    let pb = NSPasteboard.general
    pb.clearContents()
    pb.setString(text, forType: .string)
    #endif

    didCopyDebugState = true
    Task { @MainActor in
      try? await Task.sleep(nanoseconds: 900_000_000)
      didCopyDebugState = false
    }
  }

  private func debugStateString() -> String {
    let core = scroller.core
    let geometry = core.geometry

    return [
      "AIKitElements.Conversation debug",
      "status=\(status)",
      "mode=\(core.mode)",
      "isAtEnd=\(core.isAtEnd)",
      "distanceFromEnd=\(String(format: "%.1f", core.distanceFromEnd))",
      "endMarkerContentMaxY=\(String(format: "%.1f", core.endMarkerContentMaxY))",
      "spacerHeight=\(String(format: "%.1f", core.spacerHeight))",
      "anchoredMessageID=\(core.anchoredRowID ?? "nil")",
      "geometry.offsetY=\(String(format: "%.1f", geometry.offsetY))",
      "geometry.contentHeight=\(String(format: "%.1f", geometry.contentHeight))",
      "geometry.containerHeight=\(String(format: "%.1f", geometry.containerHeight))",
      "geometry.topInset=\(String(format: "%.1f", geometry.topInset))",
      "geometry.bottomInset=\(String(format: "%.1f", geometry.bottomInset))",
      "visibleCount=\(core.visibleCount)",
      "displayMessages.count=\(display.messages.count)",
    ].joined(separator: "\n")
  }
  #endif

  private struct DefaultMessageView: View {
    let message: ChatMessage

    @Environment(\.conversationOnEditUserMessage) private var onEditUserMessage
    @Environment(\.conversationUserMessageQuotes) private var userMessageQuotes
    @Environment(\.conversationTextSelection) private var textSelection
    @Environment(\.chatTheme) private var chatTheme

    private var pictures: ChatTheme.PictureTheme { chatTheme.message.pictures }

    /// With selectable words, Edit is in their edit menu instead of a long-press menu.
    private var showsMessageMenu: Bool {
      #if os(iOS)
      textSelection == false || userText(message).isEmpty
      #else
      true
      #endif
    }

    var body: some View {
      switch message.role {
      case .user:
        HStack(alignment: .top) {
          Spacer(minLength: 24)
          VStack(alignment: .trailing, spacing: pictures.arrangement == .group ? 6 : 8) {
            if userAttachments(message).isEmpty == false {
              switch pictures.arrangement {
              case .row:
                FileAttachmentPreviewRow(
                  attachments: userAttachments(message), size: pictures.height, cornerRadius: pictures.cornerRadius,
                  alignment: .trailing, keepsShape: pictures.keepsShape, loadsLinks: pictures.loadsLinks)
              case .group:
                SentAttachments(attachments: userAttachments(message), loadsLinks: pictures.loadsLinks)
              }
            }
            ForEach(Array((userMessageQuotes?(message) ?? []).enumerated()), id: \.offset) { _, quote in
              UserMessageQuoteCard(quote: quote)
            }
            if userText(message).isEmpty == false {
              UserBubble(text: userText(message), messageID: message.id)
                .environment(\.userBubbleOnEdit, onEditUserMessage.map { onEdit in { onEdit(message) } })
            }
          }
          .contentShape(Rectangle())
          .messageContextMenu(isEnabled: showsMessageMenu) {
            if let onEditUserMessage {
              Button("Edit") {
                onEditUserMessage(message)
              }
            }
          }
        }

      case .assistant:
        HStack(alignment: .top) {
          AssistantMessage(
            messageID: message.id,
            parts: message.parts,
            workDuration: ToolWorkPresentation.extractWorkDuration(from: message.metadata)
          )
        }

      case .system:
        Text(messageText(message))
          .font(.caption)
          .foregroundStyle(.secondary)
          .frame(maxWidth: .infinity, alignment: .leading)

      case .tool:
        Text("Tool role message")
          .font(.caption)
          .foregroundStyle(.secondary)
          .frame(maxWidth: .infinity, alignment: .leading)

      @unknown default:
        Text("Unsupported role: \(message.role.rawValue)")
          .font(.caption)
          .foregroundStyle(.secondary)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
    }
  }

  private static func messageText(_ message: ChatMessage) -> String {
    message.parts.compactMap { part in
      guard case let .text(text) = part else { return nil }
      return text.text
    }.joined()
  }

  private static func userText(_ message: ChatMessage) -> String {
    message.parts.compactMap { part in
      guard case let .text(text) = part else { return nil }
      return text.text
    }.joined()
  }

  private static func userAttachments(_ message: ChatMessage) -> [ChatFilePart] {
    message.parts.compactMap { part in
      guard case let .file(file) = part else { return nil }
      return file
    }
  }
}
