import SwiftUI
import AIKit

#if canImport(AppKit)
import AppKit
public typealias PlatformImage = NSImage
#elseif canImport(UIKit)
import UIKit
public typealias PlatformImage = UIImage
#endif

private struct FocusRequestToken: Hashable {
  var external: Int
  var `internal`: Int

  var shouldFocus: Bool { external > 0 || `internal` > 0 }
}

#if os(iOS)
private struct PromptInputiOSTextField: UIViewRepresentable {
  @Binding var text: String
  @Binding var measuredHeight: CGFloat
  /// The text's full height, before `maxVisibleLines` clamps it.
  @Binding var contentHeight: CGFloat
  let maxVisibleLines: Int
  /// Fill the height SwiftUI gives the view and scroll inside it, instead of growing line by line.
  let fillsHeight: Bool
  /// Changes when `text` is bound to a different value, such as a question's typed answer in place
  /// of the draft, so the view takes the new text even mid-edit.
  let textSource: String
  let focusRequestToken: FocusRequestToken
  let onPasteImages: (([UIImage]) -> Void)?
  let onEditingChanged: ((Bool) -> Void)?

  func makeCoordinator() -> Coordinator {
    Coordinator(
      text: $text,
      measuredHeight: $measuredHeight,
      contentHeight: $contentHeight,
      maxVisibleLines: maxVisibleLines,
      onPasteImages: onPasteImages,
      onEditingChanged: onEditingChanged
    )
  }

  func makeUIView(context: Context) -> UITextView {
    // Before the first keyboard shows, so overlays can find the window it's drawn in.
    PromptInputKeyboardHost.startTracking()
    let view = PasteAwareTextView()
    view.text = text
    view.backgroundColor = .clear
    view.clipsToBounds = true
    view.font = UIFont.preferredFont(forTextStyle: .body)
    view.delegate = context.coordinator
    view.isScrollEnabled = false
    view.showsVerticalScrollIndicator = false
    view.textContainerInset = .zero
    view.textContainer.lineFragmentPadding = 0
    view.textContainer.lineBreakMode = .byWordWrapping
    view.textContainer.widthTracksTextView = true
    view.onPasteImages = context.coordinator.onPasteImages
    view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    view.setContentHuggingPriority(.defaultLow, for: .horizontal)

    context.coordinator.lastTextViewText = view.text
    context.coordinator.lastTextSource = textSource
    context.coordinator.updateHeight(for: view)
    return view
  }

  func updateUIView(_ uiView: UITextView, context: Context) {
    context.coordinator.rebind($text)
    if textSource != context.coordinator.lastTextSource {
      context.coordinator.lastTextSource = textSource
      uiView.text = text
      context.coordinator.lastTextViewText = text
    } else if uiView.text != text {
      // Avoid clobbering the user's caret position when SwiftUI propagates changes back into UIKit.
      // This is especially noticeable for multi-line edits where the selection can jump to the end.
      let wasFirstResponder = uiView.isFirstResponder
      let hadMarkedText = (uiView.markedTextRange != nil)

      // If the user is actively composing with an IME, don't rewrite the entire text.
      // Doing so can cancel the marked text session and move the insertion point.
      //
      // Additionally: avoid rewriting `uiView.text` during normal typing. SwiftUI can call `updateUIView`
      // while UIKit is still finalizing selection changes (notably after Return). Writing text and then
      // restoring a stale selection can leave the caret "behind" the inserted newline.
      if wasFirstResponder, hadMarkedText == false, uiView.text == context.coordinator.lastTextViewText {
        // No-op: this update is just reflecting the user's typing; let UIKit own the text/selection.
      } else if wasFirstResponder == false || hadMarkedText == false {
        let previousSelection = uiView.selectedRange
        uiView.text = text
        context.coordinator.lastTextViewText = text

        if wasFirstResponder {
          let utf16Length = (uiView.text as NSString).length
          let clampedLocation = min(previousSelection.location, utf16Length)
          let clampedLength = min(previousSelection.length, max(0, utf16Length - clampedLocation))
          uiView.selectedRange = NSRange(location: clampedLocation, length: clampedLength)
        }
      }
    }
    if let pasteView = uiView as? PasteAwareTextView {
      pasteView.onPasteImages = context.coordinator.onPasteImages
    }

    context.coordinator.fillsHeight = fillsHeight
    context.coordinator.updateHeight(for: uiView)
    DispatchQueue.main.async {
      context.coordinator.updateHeight(for: uiView)
    }

    if focusRequestToken.shouldFocus, focusRequestToken != context.coordinator.lastFocusRequestToken {
      context.coordinator.lastFocusRequestToken = focusRequestToken
      DispatchQueue.main.async {
        guard uiView.window != nil else { return }
        // Only move the insertion point when we *actually* take focus.
        // If the user already placed the caret (e.g. editing in the middle of the message),
        // don't override their selection.
        guard uiView.isFirstResponder == false else { return }
        uiView.becomeFirstResponder()
        uiView.selectedRange = NSRange(location: (uiView.text as NSString).length, length: 0)
      }
    }
  }

  func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize {
    let targetWidth = proposal.width ?? uiView.bounds.width
    let resolvedWidth = max(0, targetWidth)
    context.coordinator.lastProposedWidth = resolvedWidth

    uiView.layoutIfNeeded()
    let size = uiView.sizeThatFits(CGSize(width: resolvedWidth, height: .greatestFiniteMagnitude))
    // Given a height, take it — all of it when filling, at most it otherwise — and scroll inside it.
    // Reporting the full text height here instead would make the view taller than its frame.
    guard let proposedHeight = proposal.height, proposedHeight.isFinite else {
      return CGSize(width: resolvedWidth, height: size.height)
    }
    return CGSize(width: resolvedWidth, height: fillsHeight ? proposedHeight : min(size.height, proposedHeight))
  }

  final class Coordinator: NSObject, UITextViewDelegate {
    @Binding private var text: String
    @Binding private var measuredHeight: CGFloat
    @Binding private var contentHeight: CGFloat
    private let maxVisibleLines: Int
    var fillsHeight: Bool = false
    let onPasteImages: (([UIImage]) -> Void)?
    let onEditingChanged: ((Bool) -> Void)?
    var lastProposedWidth: CGFloat = 0
    var lastFocusRequestToken: FocusRequestToken = .init(external: 0, internal: 0)
    var lastTextViewText: String = ""
    var lastTextSource: String = ""
    private var pendingCaretAfterNewline: NSRange?

    init(
      text: Binding<String>,
      measuredHeight: Binding<CGFloat>,
      contentHeight: Binding<CGFloat>,
      maxVisibleLines: Int,
      onPasteImages: (([UIImage]) -> Void)?,
      onEditingChanged: ((Bool) -> Void)?
    ) {
      self._text = text
      self._measuredHeight = measuredHeight
      self._contentHeight = contentHeight
      self.maxVisibleLines = maxVisibleLines
      self.onPasteImages = onPasteImages
      self.onEditingChanged = onEditingChanged
    }

    func rebind(_ text: Binding<String>) {
      _text = text
    }

    func textViewDidChange(_ textView: UITextView) {
      lastTextViewText = textView.text
      text = textView.text
      updateHeight(for: textView)

      if let pending = pendingCaretAfterNewline {
        pendingCaretAfterNewline = nil
        DispatchQueue.main.async {
          let hasMarkedText = (textView.markedTextRange != nil)
          guard textView.isFirstResponder, hasMarkedText == false else { return }

          let utf16Length = (textView.text as NSString).length
          let clampedLocation = min(pending.location, utf16Length)
          textView.selectedRange = NSRange(location: clampedLocation, length: 0)

          // When the text view is in "expanding" mode (`isScrollEnabled == false`), `scrollRangeToVisible`
          // can temporarily push `contentOffset` while SwiftUI is still updating the view height. That leaves
          // the text visually shifted upward even after the container grows.
          if textView.isScrollEnabled {
            textView.scrollRangeToVisible(textView.selectedRange)
          } else {
            textView.setContentOffset(.zero, animated: false)
          }
        }
      }
    }

    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
      // Hitting return can race layout/height updates; in some cases the selection doesn't advance reliably and
      // subsequent typing inserts before the newline. Record the expected post-insert caret and apply it once the
      // text change has landed.
      if text == "\n" {
        pendingCaretAfterNewline = NSRange(location: range.location + 1, length: 0)
      }
      return true
    }

    func textViewDidBeginEditing(_ textView: UITextView) {
      onEditingChanged?(true)
    }

    func textViewDidEndEditing(_ textView: UITextView) {
      onEditingChanged?(false)
    }

    func updateHeight(for textView: UITextView) {
      let width = (textView.bounds.width > 0) ? textView.bounds.width : lastProposedWidth
      guard width > 0 else { return }

      textView.layoutIfNeeded()
      let contentSize = textView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))

      if abs(contentSize.height - contentHeight) > 0.5 {
        contentHeight = contentSize.height
      }

      // Cap the visible height to keep the composer from growing too tall. Filling, the cap is
      // whatever height SwiftUI gave the view.
      let lineHeight = textView.font?.lineHeight ?? 17
      let maxHeight = fillsHeight && textView.bounds.height > 0
        ? textView.bounds.height
        : ceil(lineHeight * CGFloat(max(1, maxVisibleLines)))
      let clampedHeight = min(contentSize.height, maxHeight)

      // Allow internal scrolling only once we exceed the max height.
      let shouldScroll = contentSize.height > (maxHeight + 0.5)
      if textView.isScrollEnabled != shouldScroll {
        let wasScrollEnabled = textView.isScrollEnabled
        textView.isScrollEnabled = shouldScroll
        textView.showsVerticalScrollIndicator = shouldScroll

        if wasScrollEnabled, shouldScroll == false {
          textView.setContentOffset(.zero, animated: false)
        }
      }

      if shouldScroll == false, abs(textView.contentOffset.y) > 0.5 {
        textView.setContentOffset(.zero, animated: false)
      }

      guard abs(clampedHeight - measuredHeight) > 0.5 else { return }
      measuredHeight = clampedHeight
    }
  }

  final class PasteAwareTextView: UITextView {
    var onPasteImages: (([UIImage]) -> Void)?
    private var lastKnownWidth: CGFloat = 0

    override func layoutSubviews() {
      super.layoutSubviews()

      let width = bounds.width
      guard width > 0, width != lastKnownWidth else { return }

      lastKnownWidth = width
      textContainer.size = CGSize(width: width, height: .greatestFiniteMagnitude)
      invalidateIntrinsicContentSize()
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
      if action == #selector(paste(_:)) {
        if let images = UIPasteboard.general.images, images.isEmpty == false {
          return true
        }
      }
      return super.canPerformAction(action, withSender: sender)
    }

    override func paste(_ sender: Any?) {
      if let images = UIPasteboard.general.images, images.isEmpty == false {
        onPasteImages?(images)
        return
      }
      super.paste(sender)
    }
  }
}
#endif

// MARK: - Keyboard helpers

#if os(iOS)
@MainActor
private func dismissKeyboard() {
  UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
}
#endif

#if os(macOS)
private struct PromptInputMacTextField: NSViewRepresentable {
  @Binding var text: String
  let focusRequestToken: FocusRequestToken
  let onPasteImages: (([NSImage]) -> Void)?
  let onEditingChanged: ((Bool) -> Void)?

  func makeCoordinator() -> Coordinator {
    Coordinator(text: $text, onPasteImages: onPasteImages, onEditingChanged: onEditingChanged)
  }

  func makeNSView(context: Context) -> NSTextField {
    let field = FocusReportingTextField(string: text)
    field.onBecomeFirstResponder = { context.coordinator.onEditingChanged?(true) }
    field.isBordered = false
    field.drawsBackground = false
    field.focusRingType = .none
    field.font = NSFont.preferredFont(forTextStyle: .body)
    field.delegate = context.coordinator
    return field
  }

  func updateNSView(_ nsView: NSTextField, context: Context) {
    context.coordinator.rebind($text)
    if nsView.stringValue != text {
      nsView.stringValue = text
    }

    if focusRequestToken.shouldFocus, focusRequestToken != context.coordinator.lastFocusRequestToken {
      context.coordinator.lastFocusRequestToken = focusRequestToken
      DispatchQueue.main.async {
        guard nsView.window != nil else { return }
        nsView.window?.makeFirstResponder(nsView)
      }
    }
  }

  /// `controlTextDidBeginEditing` waits for the first keystroke; the composer opens on focus.
  final class FocusReportingTextField: NSTextField {
    var onBecomeFirstResponder: (() -> Void)?

    override func becomeFirstResponder() -> Bool {
      let became = super.becomeFirstResponder()
      if became { onBecomeFirstResponder?() }
      return became
    }
  }

  final class Coordinator: NSObject, NSTextFieldDelegate {
    @Binding private var text: String
    let onPasteImages: (([NSImage]) -> Void)?
    let onEditingChanged: ((Bool) -> Void)?
    var lastFocusRequestToken: FocusRequestToken = .init(external: 0, internal: 0)

    init(
      text: Binding<String>,
      onPasteImages: (([NSImage]) -> Void)?,
      onEditingChanged: ((Bool) -> Void)?
    ) {
      self._text = text
      self.onPasteImages = onPasteImages
      self.onEditingChanged = onEditingChanged
    }

    func rebind(_ text: Binding<String>) {
      _text = text
    }

    func controlTextDidChange(_ notification: Notification) {
      guard let field = notification.object as? NSTextField else { return }
      text = field.stringValue
    }

    func controlTextDidEndEditing(_ notification: Notification) {
      onEditingChanged?(false)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
      guard commandSelector == #selector(NSText.paste(_:)) else { return false }

      let pasteboard = NSPasteboard.general
      let objects = pasteboard.readObjects(forClasses: [NSImage.self], options: nil) as? [NSImage] ?? []
      if objects.isEmpty == false {
        onPasteImages?(objects)
        return true
      }
      return false
    }
  }
}
#endif

/// The composer's content: text, `+`, model picker, accessories and send/stop in one surface.
///
/// Empty and unfocused, it is a single row — `+`, a centered placeholder, and the stop button while a
/// reply streams. Focused or holding anything, it opens into two rows: the text on top, and `+`, the
/// model picker, the accessories and send below. Long text adds a toggle that fills the screen.
public struct PromptInputField: View {
  @Binding public var text: String
  public var status: ChatStatus
  public var placeholder: String
  public var attachments: [ChatFilePart]
  public var editing: PromptInputEditingContext?
  public var expandedBottomBar: AnyView?
  /// A monotonically increasing token; bump it to request focus on the prompt input.
  public var focusRequestID: Binding<Int>?
  public var onPasteImages: (([PlatformImage]) -> Void)?
  public var onSend: (String) -> Void
  public var onStop: () -> Void

  @Environment(\.chatSheetDetentSelection) private var chatSheetDetentSelection
  @Environment(\.chatSheetSupportedDetents) private var chatSheetSupportedDetents
  @Environment(\.chatSheetKeepsExpandedOnSend) private var chatSheetKeepsExpandedOnSend
  @Environment(\.chatTheme) private var chatTheme
  @Environment(\.promptInputAddMenu) private var addMenu
  @Environment(\.promptInputModelPicker) private var modelPicker
  @Environment(\.promptInputCustomHeader) private var customHeader
  @Environment(\.promptInputQuestion) private var questionStore

  private let controlSize: CGFloat = 30
  private let controlIconSize: CGFloat = 16
  private var controlIconPadding: CGFloat { (controlSize - controlIconSize) / 2 }
  private let focusDelay: Duration = .milliseconds(350)
  /// Past this many lines the full-screen toggle appears.
  private let fullScreenToggleLineThreshold: CGFloat = 3

  #if os(iOS)
  @State private var iOSTextViewHeight: CGFloat = 0
  @State private var iOSTextContentHeight: CGFloat = 0
  #endif
  @State private var internalFocusRequestID: Int = 0
  @State private var focusTask: Task<Void, Never>?
  @State private var isFocused: Bool = false
  @State private var isFullScreen: Bool = false
  @State private var questionSession = PromptInputQuestionSession()
  @State private var questionAutoAdvanceTask: Task<Void, Never>?
  @State private var questionSelectionCount = 0

  public init(
    text: Binding<String>,
    status: ChatStatus,
    placeholder: String = "Message",
    attachments: [ChatFilePart] = [],
    editing: PromptInputEditingContext? = nil,
    expandedBottomBar: AnyView? = nil,
    focusRequestID: Binding<Int>? = nil,
    onPasteImages: (([PlatformImage]) -> Void)? = nil,
    onSend: @escaping (String) -> Void,
    onStop: @escaping () -> Void
  ) {
    self._text = text
    self.status = status
    self.placeholder = placeholder
    self.attachments = attachments
    self.editing = editing
    self.expandedBottomBar = expandedBottomBar
    self.focusRequestID = focusRequestID
    self.onPasteImages = onPasteImages
    self.onSend = onSend
    self.onStop = onStop
  }

  public var body: some View {
    PromptInputLayout(isExpanded: isExpanded, fillsHeight: isFullScreen) {
      if editing != nil || attachments.isEmpty == false || customHeader.isPresent || questionRequest != nil {
        header
          .disabled(isLocked)
          // A question leaves with the whole header, so the header carries its quick exit.
          .transition(questionRequest != nil ? questionPanelTransition : .opacity)
          .layoutValue(key: PromptInputSlotKey.self, value: .header)
      }
      composerField
        .disabled(isLocked || activeQuestion?.allowsCustomAnswer == false)
        .layoutValue(key: PromptInputSlotKey.self, value: .field)
      if showsAddButton, questionRequest == nil {
        addButton
          .disabled(isLocked)
          .opacity(isFullScreen ? 0 : 1)
          .layoutValue(key: PromptInputSlotKey.self, value: .add)
      }
      accessories
        .disabled(isLocked || questionRequest != nil)
        .opacity(isExpanded && isFullScreen == false && questionRequest == nil ? 1 : 0)
        .layoutValue(key: PromptInputSlotKey.self, value: .accessories)
      trailingControl
        .layoutValue(key: PromptInputSlotKey.self, value: .trailing)
      if showsFullScreenToggle {
        fullScreenToggle
          .layoutValue(key: PromptInputSlotKey.self, value: .fullScreenToggle)
      }
    }
    .animation(.smooth(duration: 0.3), value: isExpanded)
    .animation(.smooth(duration: 0.35), value: isFullScreen)
    .preference(key: PromptInputExpandedKey.self, value: isExpanded)
    .animation(.snappy(duration: 0.2), value: trailingKind)
    .animation(.snappy(duration: 0.2), value: showsFullScreenToggle)
    .animation(.smooth(duration: 0.4), value: questionRequest?.id)
    .sensoryFeedback(.selection, trigger: questionSelectionCount)
    .onChange(of: questionRequest?.id, initial: true) { _, newID in
      questionAutoAdvanceTask?.cancel()
      questionSession = PromptInputQuestionSession(requestID: newID)
    }
    .onAppear {
      if editing != nil {
        scheduleFocus()
      } else {
        internalFocusRequestID = 0
      }
    }
    .onChange(of: editing != nil) { _, newValue in
      if newValue {
        scheduleFocus()
      } else {
        focusTask?.cancel()
        focusTask = nil
        internalFocusRequestID = 0
        isFocused = false
        #if os(iOS)
        dismissKeyboard()
        #endif
      }
    }
    .onDisappear {
      questionAutoAdvanceTask?.cancel()
      focusTask?.cancel()
      focusTask = nil
      internalFocusRequestID = 0
      isFocused = false
    }
    .onChange(of: text) { _, newValue in
      guard newValue.isEmpty else { return }
      isFullScreen = false
      #if os(iOS)
      iOSTextViewHeight = 0
      iOSTextContentHeight = 0
      #endif
    }
    #if os(iOS)
    .onChange(of: status) { _, newValue in
      // If the input was focused when we started streaming/submitting, UIKit may restore first responder when
      // the view becomes enabled again. Explicitly dismiss to avoid the keyboard popping back up.
      if newValue == .streaming || newValue == .submitted {
        dismissKeyboard()
      }
    }
    #endif
  }

  /// Collapsed is the resting pill: nothing typed, nothing attached, nothing being edited, no
  /// question, not focused.
  private var isExpanded: Bool {
    isFocused || isFullScreen || text.isEmpty == false || attachments.isEmpty == false || customHeader.isPresent
      || editing != nil || questionRequest != nil
  }

  private var isBusy: Bool {
    status == .streaming || status == .submitted
  }

  /// A reply in flight locks the composer, except to answer a question the agent is waiting on.
  private var isLocked: Bool {
    isBusy && questionRequest == nil
  }

  private func scheduleFocus() {
    focusTask?.cancel()
    focusTask = Task { @MainActor in
      try? await Task.sleep(for: focusDelay)
      guard Task.isCancelled == false else { return }
      internalFocusRequestID += 1
    }
  }

  private var resolvedFocusRequestToken: FocusRequestToken {
    .init(
      external: focusRequestID?.wrappedValue ?? 0,
      internal: internalFocusRequestID
    )
  }

  private var sendEnabled: Bool {
    text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false || attachments.isEmpty == false || customHeader.isPresent
  }

  // MARK: Header

  private var header: some View {
    VStack(alignment: .leading, spacing: 10) {
      if let questionRequest {
        PromptInputQuestionPanel(
          request: questionRequest,
          session: questionSession,
          onSelect: selectQuestionOption,
          onToggleCollapsed: {
            withAnimation(.smooth(duration: 0.35)) { questionSession.isCollapsed.toggle() }
          },
          onDismiss: questionStore.onDismiss
        )
        .transition(questionPanelTransition)
      }
      if let editing {
        editingRow(editing)
      }
      if let headerView = customHeader.view, customHeader.isPresent {
        headerView
      }
      if attachments.isEmpty == false {
        attachmentsRow
      }
    }
  }

  private func editingRow(_ editing: PromptInputEditingContext) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 10) {
      Text(editing.title)
        .font(.caption)
        .foregroundStyle(.secondary)

      Spacer(minLength: 0)

      Button("Cancel") {
        editing.onCancel()
      }
      .buttonStyle(.plain)
      .font(.caption)
      .foregroundStyle(.secondary)
      .accessibilityLabel("Cancel editing")
    }
  }

  private var attachmentsRow: some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 8) {
        ForEach(Array(attachments.enumerated()), id: \.offset) { _, attachment in
          FileAttachmentPreview(attachment: attachment, size: 52, cornerRadius: 10)
        }
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  // MARK: Text

  @ViewBuilder
  private var composerField: some View {
    textView
      .overlay(alignment: .top) {
        if fieldText.wrappedValue.isEmpty {
          // Centered on the pill while collapsed, then slides to the leading edge as it opens. A
          // new placeholder replaces the old rather than crossfading through it, since the two sit
          // in different places mid-move.
          Text(resolvedPlaceholder)
            .id(resolvedPlaceholder)
            .transition(.asymmetric(
              insertion: .opacity.animation(.smooth(duration: 0.25).delay(0.2)),
              removal: .opacity.animation(.easeOut(duration: 0.08))
            ))
            .font(.body)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: isExpanded ? .leading : .center)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
      }
  }

  @ViewBuilder
  private var textView: some View {
    #if os(iOS)
    // One frame for both modes: branching here would give the text view a new identity and drop focus.
    let lineHeight = max(iOSTextViewHeight, bodyLineHeight)
    PromptInputiOSTextField(
      text: fieldText,
      measuredHeight: $iOSTextViewHeight,
      contentHeight: $iOSTextContentHeight,
      maxVisibleLines: 8,
      fillsHeight: isFullScreen,
      textSource: activeQuestion.map { "question:\(questionRequest?.id ?? ""):\($0.id)" } ?? "draft",
      focusRequestToken: resolvedFocusRequestToken,
      onPasteImages: onPasteImages,
      onEditingChanged: { isEditing in
        isFocused = isEditing
        guard isEditing else { return }
        keepChatSheetExpandedIfConfigured()
      }
    )
    .font(.body)
    .accessibilityLabel(resolvedPlaceholder)
    .frame(
      maxWidth: .infinity,
      minHeight: bodyLineHeight,
      idealHeight: lineHeight,
      maxHeight: isFullScreen ? .infinity : lineHeight,
      alignment: .topLeading
    )
    #else
    PromptInputMacTextField(
      text: fieldText,
      focusRequestToken: resolvedFocusRequestToken,
      onPasteImages: onPasteImages,
      onEditingChanged: { isEditing in
        isFocused = isEditing
      }
    )
    .accessibilityLabel(resolvedPlaceholder)
    #endif
  }

  #if os(iOS)
  private var bodyLineHeight: CGFloat {
    ceil(UIFont.preferredFont(forTextStyle: .body).lineHeight)
  }
  #endif

  private var showsFullScreenToggle: Bool {
    #if os(iOS)
    isFullScreen || (isExpanded && iOSTextContentHeight > bodyLineHeight * fullScreenToggleLineThreshold + 1)
    #else
    false
    #endif
  }

  private var fullScreenToggle: some View {
    Button {
      isFullScreen.toggle()
    } label: {
      Image(systemName: isFullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(.secondary)
        .frame(width: PromptInputLayout.toggleSize, height: PromptInputLayout.toggleSize)
        .contentShape(.rect)
    }
    .buttonStyle(.plain)
    .transition(.opacity)
    .accessibilityLabel(isFullScreen ? "Collapse" : "Expand")
  }

  // MARK: Bottom row

  private var addButtonVisibility: ChatTheme.ControlVisibility {
    chatTheme.composer.addButton?.unavailableVisibility ?? .disabled
  }

  private var showsAddButton: Bool {
    addMenu != nil || addButtonVisibility == .disabled
  }

  private var addButton: some View {
    PromptInputAddButton(menu: addMenu)
  }

  private var accessories: some View {
    HStack(spacing: 4) {
      if let modelPicker {
        PromptInputModelLabel(
          configuration: modelPicker,
          controlForeground: enabledControlForeground,
          controlBackground: enabledControlBackground
        )
      }
      if let expandedBottomBar {
        expandedBottomBar
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    .accessibilityHidden(isExpanded == false)
  }

  private enum TrailingKind: Equatable {
    case stop, commit, send
  }

  private var trailingKind: TrailingKind {
    if questionRequest != nil { return .send }
    if isBusy { return .stop }
    if editing != nil { return .commit }
    return .send
  }

  private var enabledControlForeground: Color {
    if let themed = chatTheme.composer.sendButton?.foreground { return themed }
    #if os(iOS) || os(tvOS) || os(watchOS)
    return Color(uiColor: .systemBackground)
    #elseif os(macOS)
    return Color(nsColor: .windowBackgroundColor)
    #else
    return Color.white
    #endif
  }

  private var enabledControlBackground: Color {
    if let themed = chatTheme.composer.sendButton?.background { return themed }
    #if os(iOS) || os(tvOS) || os(watchOS)
    return Color(uiColor: .label)
    #elseif os(macOS)
    return Color(nsColor: .labelColor)
    #else
    return Color.black
    #endif
  }

  private var trailingControl: some View {
    HStack(spacing: 6) {
      if questionRequest != nil, questionSession.index > 0 {
        questionBackButton
      }
      switch trailingKind {
      case .stop:
        controlButton(symbol: "stop.fill", accessibilityLabel: "Stop", action: onStop)
      case .commit:
        controlButton(symbol: "checkmark", accessibilityLabel: "Update message", isEnabled: sendEnabled) {
          let msg = takeText()
          editing?.onCommit(msg)
        }
      case .send:
        sendButton
      }
      // The agent can still be stopped while it waits on an answer.
      if questionRequest != nil, isBusy {
        controlButton(symbol: "stop.fill", accessibilityLabel: "Stop", action: onStop)
      }
    }
    .frame(minWidth: PromptInputLayout.controlSize, minHeight: PromptInputLayout.controlSize)
  }

  /// Send, or Next and Submit while answering. One capsule for all three, so the circle stretches
  /// into the pill instead of swapping for it.
  private var sendButton: some View {
    let label = questionPrimaryLabel
    let isEnabled = label == nil ? sendEnabled : questionCanAdvance
    return Button {
      if label == nil {
        // Grayed out while there's nothing to send.
        onSend(takeText())
      } else {
        advanceQuestion()
      }
    } label: {
      ZStack {
        if let label {
          Text(label)
            .font(.subheadline.weight(.semibold))
            .contentTransition(.interpolate)
            .fixedSize()
            .padding(.horizontal, 16)
            .transition(sendLabelTransition)
        } else {
          Image(systemName: "arrow.up")
            .frame(width: controlIconSize, height: controlIconSize)
            .transition(sendLabelTransition)
        }
      }
      .frame(minWidth: controlSize, minHeight: controlSize)
      .foregroundStyle(isEnabled ? AnyShapeStyle(enabledControlForeground) : AnyShapeStyle(.tertiary))
      .background {
        Capsule().fill(isEnabled ? AnyShapeStyle(enabledControlBackground) : AnyShapeStyle(.quaternary))
      }
      .contentShape(Capsule())
      .animation(.snappy(duration: 0.2), value: isEnabled)
    }
    .buttonStyle(.plain)
    .disabled(isEnabled == false)
    .transition(.scale(scale: 0.6).combined(with: .opacity))
    .accessibilityLabel(label ?? "Send")
  }

  /// Leaves quickly, so the question isn't seen squeezed inside the composer as it shrinks back.
  private var questionPanelTransition: AnyTransition {
    .asymmetric(
      insertion: .opacity.combined(with: .scale(scale: 0.96, anchor: .bottom)),
      removal: .opacity.combined(with: .blurred).animation(.easeOut(duration: 0.1))
    )
  }

  /// The arrow and the label never show together: the old one is gone before the new one fades in.
  private var sendLabelTransition: AnyTransition {
    .asymmetric(
      insertion: .opacity.combined(with: .scale(scale: 0.8)).animation(.smooth(duration: 0.25).delay(0.12)),
      removal: .opacity.animation(.easeOut(duration: 0.08))
    )
  }

  private var questionBackButton: some View {
    Button {
      moveQuestion(to: questionSession.index - 1)
    } label: {
      Image(systemName: "chevron.left")
        .font(.system(size: 14, weight: .semibold))
        .foregroundStyle(.primary)
        .frame(width: controlSize, height: controlSize)
        .background(Circle().fill(.quaternary))
        .contentShape(Circle())
    }
    .buttonStyle(.plain)
    .transition(.scale(scale: 0.6).combined(with: .opacity))
    .accessibilityLabel("Previous question")
  }

  private func controlButton(
    symbol: String,
    accessibilityLabel: String,
    isEnabled: Bool = true,
    action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      Image(systemName: symbol)
        .frame(width: controlIconSize, height: controlIconSize)
        .padding(controlIconPadding)
        .foregroundStyle(isEnabled ? AnyShapeStyle(enabledControlForeground) : AnyShapeStyle(.tertiary))
        .background {
          Circle().fill(isEnabled ? AnyShapeStyle(enabledControlBackground) : AnyShapeStyle(.quaternary))
        }
        .contentShape(Circle())
        .animation(.snappy(duration: 0.2), value: isEnabled)
    }
    .buttonStyle(.plain)
    .disabled(isEnabled == false)
    .transition(.scale(scale: 0.6).combined(with: .opacity))
    .accessibilityLabel(accessibilityLabel)
  }

  // MARK: Question

  private var questionRequest: AskUserQuestionRequest? {
    questionStore.activeRequest
  }

  /// The question on screen. Until the session catches up with a new request, its first.
  private var activeQuestion: AskUserQuestion? {
    guard let questionRequest else { return nil }
    let index = questionSession.requestID == questionRequest.id ? questionSession.index : 0
    return questionRequest.questions[min(index, questionRequest.questions.count - 1)]
  }

  private var isLastQuestion: Bool {
    guard let questionRequest else { return true }
    return questionSession.index >= questionRequest.questions.count - 1
  }

  /// While answering, the field holds the question's typed answer; the draft waits underneath.
  private var fieldText: Binding<String> {
    guard let activeQuestion else { return $text }
    return Binding(
      get: { questionSession.draft(for: activeQuestion).customAnswer },
      set: { questionSession.setCustomAnswer($0, for: activeQuestion) }
    )
  }

  private var resolvedPlaceholder: String {
    guard let activeQuestion else { return placeholder }
    if activeQuestion.allowsCustomAnswer == false { return "Choose an option above" }
    if activeQuestion.options.isEmpty { return "Type your answer" }
    return "Type your own answer"
  }

  private var questionPrimaryLabel: String? {
    guard questionRequest != nil else { return nil }
    return isLastQuestion ? "Submit" : "Next"
  }

  private var questionCanAdvance: Bool {
    guard let questionRequest, let activeQuestion else { return false }
    if isLastQuestion { return questionSession.answers(for: questionRequest.questions) != nil }
    return PromptInputQuestionSession.answer(for: activeQuestion, draft: questionSession.drafts[activeQuestion.id]) != nil
  }

  /// Picking a single choice moves on by itself, a beat later so the pick is seen landing.
  private func selectQuestionOption(_ question: AskUserQuestion, _ label: String) {
    questionAutoAdvanceTask?.cancel()
    #if os(iOS)
    // Picking means typing is over; the field also only takes the cleared answer once unfocused.
    dismissKeyboard()
    #endif
    var displaced: String?
    withAnimation(.snappy(duration: 0.28)) {
      displaced = questionSession.toggle(label, in: question)
    }
    questionSelectionCount += 1
    // A typed answer the pick replaced goes to the draft rather than being lost.
    if let displaced {
      let draft = text.trimmingCharacters(in: .whitespacesAndNewlines)
      text = draft.isEmpty ? displaced : "\(draft)\n\n\(displaced)"
    }
    guard question.multiSelect == false else { return }
    questionAutoAdvanceTask = Task { @MainActor in
      try? await Task.sleep(for: .milliseconds(200))
      guard Task.isCancelled == false else { return }
      advanceQuestion()
    }
  }

  /// Next question, or on the last one, sends every answer.
  private func advanceQuestion() {
    questionAutoAdvanceTask?.cancel()
    guard let questionRequest, questionCanAdvance else { return }
    guard isLastQuestion else {
      moveQuestion(to: questionSession.index + 1)
      return
    }
    guard let answers = questionSession.answers(for: questionRequest.questions) else { return }
    #if os(iOS)
    dismissKeyboard()
    #endif
    questionStore.onSubmit(answers)
  }

  private func moveQuestion(to index: Int) {
    questionAutoAdvanceTask?.cancel()
    // The direction lands first, so the question leaving slides the right way too.
    questionSession.movesForward = index > questionSession.index
    Task { @MainActor in
      withAnimation(.smooth(duration: 0.4)) {
        questionSession.index = index
      }
    }
  }

  /// Clears the field for a send or a commit and hands back what was in it.
  private func takeText() -> String {
    let msg = text
    text = ""
    isFullScreen = false
    #if os(iOS)
    keepChatSheetExpandedIfConfigured()
    dismissKeyboard()
    #endif
    return msg
  }

  private func keepChatSheetExpandedIfConfigured() {
    guard chatSheetKeepsExpandedOnSend else { return }
    guard chatSheetSupportedDetents.contains(.large) else { return }
    chatSheetDetentSelection?.wrappedValue = .large
  }
}

/// The composer's glass, shared with the controls that float beside it.
enum PromptInputSurface {
  /// Clear glass, so whatever scrolls underneath stays sharp, tinted toward the background so it
  /// doesn't compete with the composer's own text: lightly at rest, more once it's open and holds
  /// what's being typed. A theme tint gets frosted glass.
  static func glass(theme: ChatTheme, expanded: Bool) -> Glass {
    if let tint = theme.composer.surfaceTint {
      return .regular.tint(tint).interactive()
    }
    let opacity = expanded
      ? theme.composer.openTintOpacity ?? defaultOpenTint
      : theme.composer.restingTintOpacity ?? defaultRestingTint
    return .clear.tint(backgroundColor.opacity(opacity)).interactive()
  }

  static let defaultRestingTint = 0.55
  static let defaultOpenTint = 0.55
  /// The opacity of the material under the open composer's clear glass.
  static let defaultOpenFrost = 0.55

  static func openFrost(theme: ChatTheme) -> Double {
    theme.composer.openFrost ?? defaultOpenFrost
  }

  private static var backgroundColor: Color {
    #if os(iOS)
    Color(uiColor: .systemBackground)
    #elseif os(macOS)
    Color(nsColor: .windowBackgroundColor)
    #else
    Color.white
    #endif
  }
}

/// Whether the field is open (focused or holding something), for the surface drawn around it.
struct PromptInputExpandedKey: PreferenceKey {
  static var defaultValue: Bool { false }

  static func reduce(value: inout Bool, nextValue: () -> Bool) {
    value = value || nextValue()
  }
}

// MARK: - Layout

private enum PromptInputSlot {
  case header, field, add, accessories, trailing, fullScreenToggle
}

private struct PromptInputSlotKey: LayoutValueKey {
  static let defaultValue: PromptInputSlot = .field
}

/// Places the composer's parts in one of its two arrangements. One layout for both — rather than an
/// `HStack` that becomes a `VStack` — keeps the text view's identity, so focus and the keyboard
/// survive the change, and lets SwiftUI animate every part from one arrangement to the other.
struct PromptInputLayout: Layout {
  var isExpanded: Bool
  var fillsHeight: Bool

  static let controlSize: CGFloat = 36
  static let toggleSize: CGFloat = 28
  /// Controls sit this far in from the surface edge.
  private static let controlInset: CGFloat = 6
  private static let collapsedHeight: CGFloat = 48
  /// Text sits this far in from the surface edge once expanded.
  private static let textInset: CGFloat = 16
  private static let textTop: CGFloat = 14
  private static let headerSpacing: CGFloat = 10
  private static let rowSpacing: CGFloat = 4
  private static let rowHeight: CGFloat = 44
  private static let bottomInset: CGFloat = 2

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let width = proposal.replacingUnspecifiedDimensions().width
    let height = arrangement(width: width, proposedHeight: proposal.height, subviews: subviews).height
    return CGSize(width: width, height: height)
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    let plan = arrangement(width: bounds.width, proposedHeight: bounds.height, subviews: subviews)
    for (subview, frame) in zip(subviews, plan.frames) {
      subview.place(
        at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
        proposal: ProposedViewSize(frame.size)
      )
    }
  }

  private func arrangement(
    width: CGFloat,
    proposedHeight: CGFloat?,
    subviews: Subviews
  ) -> (frames: [CGRect], height: CGFloat) {
    func subview(_ slot: PromptInputSlot) -> LayoutSubview? {
      subviews.first { $0[PromptInputSlotKey.self] == slot }
    }

    let control = Self.controlSize
    let hasAdd = subview(.add) != nil
    let controlLane = Self.controlInset + control + 4
    // Send is a circle, but answering a question it grows into a labelled pill beside Previous.
    let trailingWidth = max(control, subview(.trailing)?.sizeThatFits(.init(width: nil, height: control)).width ?? control)
    let trailingLane = Self.controlInset + trailingWidth + 4
    var frames: [PromptInputSlot: CGRect] = [:]
    let height: CGFloat

    if isExpanded {
      var y = Self.textTop
      let hasToggle = subview(.fullScreenToggle) != nil
      let textWidth = width - Self.textInset * 2

      // The full-screen toggle owns the top-right corner; whatever sits first leaves room for it.
      let besideToggleWidth = textWidth - (hasToggle ? Self.toggleSize : 0)

      if let header = subview(.header) {
        let size = header.sizeThatFits(.init(width: besideToggleWidth, height: nil))
        frames[.header] = CGRect(x: Self.textInset, y: y, width: besideToggleWidth, height: size.height)
        y += size.height + Self.headerSpacing
      }

      let fieldWidth = besideToggleWidth
      let measuredField = subview(.field)?.sizeThatFits(.init(width: fieldWidth, height: nil)).height ?? 0
      let fieldHeight: CGFloat
      if fillsHeight, let proposedHeight, proposedHeight.isFinite {
        fieldHeight = max(proposedHeight - y - Self.rowSpacing - Self.rowHeight - Self.bottomInset, measuredField)
      } else {
        fieldHeight = measuredField
      }
      frames[.field] = CGRect(x: Self.textInset, y: y, width: fieldWidth, height: fieldHeight)
      y += fieldHeight + Self.rowSpacing

      let rowMid = y + Self.rowHeight / 2
      frames[.add] = CGRect(x: Self.controlInset, y: rowMid - control / 2, width: control, height: control)
      let accessoriesX = hasAdd ? Self.controlInset + control + 2 : Self.textInset - 6
      frames[.accessories] = CGRect(
        x: accessoriesX,
        y: y,
        width: max(0, width - accessoriesX - trailingLane),
        height: Self.rowHeight
      )
      frames[.trailing] = CGRect(
        x: width - Self.controlInset - trailingWidth,
        y: rowMid - control / 2,
        width: trailingWidth,
        height: control
      )
      frames[.fullScreenToggle] = CGRect(
        x: width - 10 - Self.toggleSize,
        y: 8,
        width: Self.toggleSize,
        height: Self.toggleSize
      )
      height = y + Self.rowHeight + Self.bottomInset
    } else {
      // Equal lanes either side keep the placeholder centered on the pill, `+` or not.
      let leading = controlLane
      let fieldWidth = max(0, width - leading - controlLane)
      let fieldHeight = subview(.field)?.sizeThatFits(.init(width: fieldWidth, height: nil)).height ?? 0
      height = max(Self.collapsedHeight, fieldHeight + 24)
      let mid = height / 2

      frames[.field] = CGRect(x: leading, y: mid - fieldHeight / 2, width: fieldWidth, height: fieldHeight)
      frames[.add] = CGRect(x: Self.controlInset, y: mid - control / 2, width: control, height: control)
      frames[.trailing] = CGRect(
        x: width - Self.controlInset - control,
        y: mid - control / 2,
        width: control,
        height: control
      )
      // Hidden while collapsed; parked where they appear so they fade in without travelling.
      let accessoriesX = hasAdd ? Self.controlInset + control + 2 : Self.textInset - 6
      frames[.accessories] = CGRect(
        x: accessoriesX,
        y: mid - Self.rowHeight / 2,
        width: max(0, width - accessoriesX - controlLane),
        height: Self.rowHeight
      )
      frames[.header] = CGRect(x: Self.textInset, y: 0, width: width - Self.textInset * 2, height: 0)
      frames[.fullScreenToggle] = CGRect(x: width - 10 - Self.toggleSize, y: 8, width: Self.toggleSize, height: Self.toggleSize)
    }

    return (subviews.map { frames[$0[PromptInputSlotKey.self]] ?? .zero }, height)
  }
}

public struct StandardPromptInputStyle: PromptInputStyle {
  public init() {}

  public func makeBody(configuration: PromptInputStyleConfiguration) -> some View {
    StandardPromptInput(configuration: configuration)
  }
}

private struct StandardPromptInput: View {
  let configuration: PromptInputStyleConfiguration

  @Environment(\.chatTheme) private var chatTheme
  @Environment(\.promptInputQuestion) private var questionStore

  private let cornerRadius: CGFloat = 24
  private let bottomInset: CGFloat = 4

  /// The resting pill is only this wide; it widens to the full width when it opens.
  private let compactMaxWidth: CGFloat = 300

  @State private var fieldIsExpanded = false

  /// The field reports itself open a frame late; a question opens it in the same frame, so the
  /// question never lays out at the resting width.
  private var isExpanded: Bool {
    fieldIsExpanded || questionStore.activeRequest != nil
  }

  private var surfaceGlass: Glass {
    PromptInputSurface.glass(theme: chatTheme, expanded: isExpanded)
  }

  /// Corners near the screen's edge follow its curve; the rest keep `cornerRadius`.
  private var surfaceShape: ConcentricRectangle {
    ConcentricRectangle(corners: .concentric(minimum: .fixed(cornerRadius)))
  }

  var body: some View {
    PromptInputField(
      text: configuration.text,
      status: configuration.status,
      placeholder: configuration.placeholder,
      attachments: configuration.attachments,
      editing: configuration.editing,
      expandedBottomBar: configuration.expandedBottomBar,
      focusRequestID: configuration.focusRequestID,
      onPasteImages: configuration.onPasteImages,
      onSend: configuration.onSend,
      onStop: configuration.onStop
    )
    .onPreferenceChange(PromptInputExpandedKey.self) { fieldIsExpanded = $0 }
    .background {
      // Glass is either clear or fully frosted, with no amount in between; a faded material under
      // the composer's content gives the open composer a little frost.
      if chatTheme.composer.surfaceTint == nil {
        Rectangle()
          .fill(.ultraThinMaterial)
          .opacity(isExpanded ? PromptInputSurface.openFrost(theme: chatTheme) : 0)
      }
    }
    .clipShape(surfaceShape)
    .glassEffect(surfaceGlass, in: surfaceShape)
    .frame(maxWidth: isExpanded ? .infinity : compactMaxWidth)
    .animation(.smooth(duration: 0.3), value: isExpanded)
    // Out here, so the glass grows and shrinks with the question rather than snapping to its size.
    .animation(.smooth(duration: 0.4), value: questionStore.activeRequest?.id)
    .padding(.bottom, bottomInset)
    .shadow(color: .black.opacity(0.1), radius: 10, x: 0, y: 0)
  }
}

public struct PromptInput: View {
  @Binding public var text: String
  public var status: ChatStatus
  public var placeholder: String
  public var attachments: [ChatFilePart]
  public var editing: PromptInputEditingContext?
  public var expandedBottomBar: AnyView?
  /// A monotonically increasing token; bump it to request focus on the prompt input.
  public var focusRequestID: Binding<Int>?
  public var onPasteImages: (([PlatformImage]) -> Void)?
  public var onSend: (String) -> Void
  public var onStop: () -> Void

  @Environment(\.promptInputStyle) private var style

  public init(
    text: Binding<String>,
    status: ChatStatus,
    placeholder: String = "Message",
    attachments: [ChatFilePart] = [],
    editing: PromptInputEditingContext? = nil,
    focusRequestID: Binding<Int>? = nil,
    onPasteImages: (([PlatformImage]) -> Void)? = nil,
    onSend: @escaping (String) -> Void,
    onStop: @escaping () -> Void,
    expandedBottomBar: AnyView? = nil
  ) {
    self._text = text
    self.status = status
    self.placeholder = placeholder
    self.attachments = attachments
    self.editing = editing
    self.focusRequestID = focusRequestID
    self.expandedBottomBar = expandedBottomBar
    self.onPasteImages = onPasteImages
    self.onSend = onSend
    self.onStop = onStop
  }

  public init<ExpandedBottomBar: View>(
    text: Binding<String>,
    status: ChatStatus,
    placeholder: String = "Message",
    attachments: [ChatFilePart] = [],
    editing: PromptInputEditingContext? = nil,
    focusRequestID: Binding<Int>? = nil,
    onPasteImages: (([PlatformImage]) -> Void)? = nil,
    onSend: @escaping (String) -> Void,
    onStop: @escaping () -> Void,
    @ViewBuilder expandedBottomBar: () -> ExpandedBottomBar
  ) {
    self.init(
      text: text,
      status: status,
      placeholder: placeholder,
      attachments: attachments,
      editing: editing,
      focusRequestID: focusRequestID,
      onPasteImages: onPasteImages,
      onSend: onSend,
      onStop: onStop,
      expandedBottomBar: AnyView(expandedBottomBar())
    )
  }

  public var body: some View {
    style.makeBody(configuration: .init(
      text: $text,
      status: status,
      placeholder: placeholder,
      attachments: attachments,
      editing: editing,
      expandedBottomBar: expandedBottomBar,
      focusRequestID: focusRequestID,
      onPasteImages: onPasteImages,
      onSend: onSend,
      onStop: onStop
    ))
  }
}

/// Custom header content (such as host-defined attachment chips) placed above the text field
/// inside `StandardPromptInputStyle`. When `isPresent` is `true`, the composer stays open and
/// allows sending even before text is typed.
struct PromptInputCustomHeaderStore: @unchecked Sendable {
  var isPresent: Bool = false
  var view: AnyView?
}

private struct PromptInputCustomHeaderKey: EnvironmentKey {
  static let defaultValue = PromptInputCustomHeaderStore()
}

extension EnvironmentValues {
  var promptInputCustomHeader: PromptInputCustomHeaderStore {
    get { self[PromptInputCustomHeaderKey.self] }
    set { self[PromptInputCustomHeaderKey.self] = newValue }
  }
}

public extension View {
  /// Places custom header content (e.g., host attachment chips) above the composer text field
  /// inside `PromptInput`. Passing `isPresent: true` opens the composer and enables sending.
  func promptInputHeader<Header: View>(
    isPresent: Bool,
    @ViewBuilder _ content: () -> Header
  ) -> some View {
    environment(
      \.promptInputCustomHeader,
      PromptInputCustomHeaderStore(isPresent: isPresent, view: isPresent ? AnyView(content()) : nil)
    )
  }

  func chatComposer(
    text: Binding<String>,
    status: ChatStatus,
    placeholder: String = "Message",
    attachments: [ChatFilePart] = [],
    editing: PromptInputEditingContext? = nil,
    focusRequestID: Binding<Int>? = nil,
    onPasteImages: (([PlatformImage]) -> Void)? = nil,
    showsScrollToLatestButton: Bool = true,
    onSend: @escaping (String) -> Void,
    onStop: @escaping () -> Void,
    expandedBottomBar: AnyView? = nil
  ) -> some View {
    modifier(ChatComposerModifier(
      text: text,
      status: status,
      placeholder: placeholder,
      attachments: attachments,
      editing: editing,
      focusRequestID: focusRequestID,
      onPasteImages: onPasteImages,
      height: nil,
      showsScrollToLatestButton: showsScrollToLatestButton,
      onSend: onSend,
      onStop: onStop,
      expandedBottomBar: expandedBottomBar
    ))
  }

  func chatComposer<ExpandedBottomBar: View>(
    text: Binding<String>,
    status: ChatStatus,
    placeholder: String = "Message",
    attachments: [ChatFilePart] = [],
    editing: PromptInputEditingContext? = nil,
    focusRequestID: Binding<Int>? = nil,
    onPasteImages: (([PlatformImage]) -> Void)? = nil,
    showsScrollToLatestButton: Bool = true,
    onSend: @escaping (String) -> Void,
    onStop: @escaping () -> Void,
    @ViewBuilder expandedBottomBar: () -> ExpandedBottomBar
  ) -> some View {
    chatComposer(
      text: text,
      status: status,
      placeholder: placeholder,
      attachments: attachments,
      editing: editing,
      focusRequestID: focusRequestID,
      onPasteImages: onPasteImages,
      showsScrollToLatestButton: showsScrollToLatestButton,
      onSend: onSend,
      onStop: onStop,
      expandedBottomBar: AnyView(expandedBottomBar())
    )
  }

  func promptInputBottomBar(
    text: Binding<String>,
    status: ChatStatus,
    attachments: [ChatFilePart] = [],
    editing: PromptInputEditingContext? = nil,
    focusRequestID: Binding<Int>? = nil,
    onPasteImages: (([PlatformImage]) -> Void)? = nil,
    height: Binding<CGFloat>,
    onSend: @escaping (String) -> Void,
    onStop: @escaping () -> Void,
    expandedBottomBar: AnyView? = nil
  ) -> some View {
    modifier(
      ChatComposerModifier(
        text: text,
        status: status,
        placeholder: "Message",
        attachments: attachments,
        editing: editing,
        focusRequestID: focusRequestID,
        onPasteImages: onPasteImages,
        height: height,
        showsScrollToLatestButton: false,
        onSend: onSend,
        onStop: onStop,
          expandedBottomBar: expandedBottomBar
      )
    )
  }

  func promptInputBottomBar<ExpandedBottomBar: View>(
    text: Binding<String>,
    status: ChatStatus,
    attachments: [ChatFilePart] = [],
    editing: PromptInputEditingContext? = nil,
    focusRequestID: Binding<Int>? = nil,
    onPasteImages: (([PlatformImage]) -> Void)? = nil,
    height: Binding<CGFloat>,
    onSend: @escaping (String) -> Void,
    onStop: @escaping () -> Void,
    @ViewBuilder expandedBottomBar: () -> ExpandedBottomBar
  ) -> some View {
    promptInputBottomBar(
      text: text,
      status: status,
      attachments: attachments,
      editing: editing,
      focusRequestID: focusRequestID,
      onPasteImages: onPasteImages,
      height: height,
      onSend: onSend,
      onStop: onStop,
      expandedBottomBar: AnyView(expandedBottomBar())
    )
  }
}

private struct ChatComposerModifier: ViewModifier {
  @Environment(\.chatTheme) private var chatTheme
  @Binding var text: String
  let status: ChatStatus
  let placeholder: String
  let attachments: [ChatFilePart]
  let editing: PromptInputEditingContext?
  let focusRequestID: Binding<Int>?
  let onPasteImages: (([PlatformImage]) -> Void)?
  var height: Binding<CGFloat>?
  let showsScrollToLatestButton: Bool
  let onSend: (String) -> Void
  let onStop: () -> Void
  let expandedBottomBar: AnyView?

  @State private var measuredHeight: CGFloat = 0
  @State private var isAtLatestForScrollButton: Bool = true
  @State private var scrollToLatestRequest: Int = 0

  func body(content: Content) -> some View {
    let resolvedHeight = height?.wrappedValue ?? measuredHeight
    // Keep placement deterministic: a fixed gap above the composer.
    // (Smaller = closer to the prompt input.)
    let scrollButtonGapAboveComposer: CGFloat = 6
    let scrollButtonBottomPadding = max(0, resolvedHeight + scrollButtonGapAboveComposer)

    #if os(iOS)
    content
      // **No `.ignoresSafeArea(.container, edges: .bottom)` here.** Taking the content under the
      // bottom container inset also takes it out of the keyboard inset the bar below is placed
      // against: measured 2026-09-11 on iOS 26.5, the bar landed 25.3pt under the raised
      // keyboard's own top edge, with the inline-prediction bar drawn over the composer's lower
      // half.
      //
      // **And no `conversationBottomOverlayHeight` with it.** `safeAreaBar` already adds the bar's
      // height to the scroll view's bottom content inset; publishing it again reserved a second
      // copy (measured 2026-09-14 on iOS 26.5: a 198pt bottom inset where the bar, the home
      // indicator and the 24pt of breathing room account for 124 — the last message came to rest
      // 118pt above the bar where 42 was the breath).
      // The overlay height is for a host that floats a bar the safe area knows nothing about.
      .conversationShowsScrollToLatestButton(showsScrollToLatestButton)
      .conversationScrollToLatestRequest($scrollToLatestRequest)
      .onPreferenceChange(ConversationIsAtLatestForScrollButtonPreferenceKey.self) { newValue in
        isAtLatestForScrollButton = newValue
      }
      .safeAreaBar(edge: .bottom) {
        PromptInput(
          text: $text,
          status: status,
          placeholder: placeholder,
          attachments: attachments,
          editing: editing,
          focusRequestID: focusRequestID,
          onPasteImages: onPasteImages,
          onSend: onSend,
          onStop: onStop,
              expandedBottomBar: expandedBottomBar
        )
          .padding(.horizontal, 12)
          .padding(.vertical, 8)
          .background {
            GeometryReader { proxy in
              Color.clear
                .onAppear { updateMeasuredHeight(proxy.size.height) }
                .onChange(of: proxy.size.height) { _, newHeight in
                  updateMeasuredHeight(newHeight)
                }
            }
          }
      }
      .overlay(alignment: .bottom) {
        if showsScrollToLatestButton, isAtLatestForScrollButton == false {
          Button {
            scrollToLatestRequest += 1
          } label: {
            Image(systemName: "arrow.down")
              .font(.system(size: 13, weight: .semibold))
              .frame(width: 32, height: 32)
              // Matches the composer at rest.
              .glassEffect(PromptInputSurface.glass(theme: chatTheme, expanded: false), in: .circle)
              .contentShape(Circle())
              .shadow(color: .black.opacity(0.2), radius: 10, x: 0, y: 0)
          }
          .buttonStyle(.plain)
          .padding(.bottom, scrollButtonBottomPadding)
          .accessibilityLabel("Scroll to latest")
          .transition(.opacity)
        }
      }
      .animation(.easeInOut(duration: 0.2), value: isAtLatestForScrollButton)
    #else
    content
      // `safeAreaInset` reserves the bar's height in the scroll view's bottom content inset;
      // `conversationBottomOverlayHeight` on top of it would reserve it twice.
      .conversationShowsScrollToLatestButton(showsScrollToLatestButton)
      .conversationScrollToLatestRequest($scrollToLatestRequest)
      .onPreferenceChange(ConversationIsAtLatestForScrollButtonPreferenceKey.self) { newValue in
        isAtLatestForScrollButton = newValue
      }
      .safeAreaInset(edge: .bottom) {
        PromptInput(
          text: $text,
          status: status,
          placeholder: placeholder,
          attachments: attachments,
          editing: editing,
          focusRequestID: focusRequestID,
          onPasteImages: onPasteImages,
          onSend: onSend,
          onStop: onStop,
              expandedBottomBar: expandedBottomBar
        )
          .padding(.horizontal, 12)
          .padding(.top, 8)
          .padding(.bottom, 8)
          .background {
            GeometryReader { proxy in
              Color.clear
                .onAppear { updateMeasuredHeight(proxy.size.height) }
                .onChange(of: proxy.size.height) { _, newHeight in
                  updateMeasuredHeight(newHeight)
                }
            }
          }
      }
      .overlay(alignment: .bottom) {
        if showsScrollToLatestButton, isAtLatestForScrollButton == false {
          Button {
            scrollToLatestRequest += 1
          } label: {
            Image(systemName: "arrow.down")
              .font(.system(size: 13, weight: .semibold))
              .frame(width: 32, height: 32)
              // Matches the composer at rest.
              .glassEffect(PromptInputSurface.glass(theme: chatTheme, expanded: false), in: .circle)
              .contentShape(Circle())
              .shadow(color: .black.opacity(0.2), radius: 10, x: 0, y: 0)
          }
          .buttonStyle(.plain)
          .padding(.bottom, scrollButtonBottomPadding)
          .accessibilityLabel("Scroll to latest")
          .transition(.opacity)
        }
      }
      .animation(.easeInOut(duration: 0.2), value: isAtLatestForScrollButton)
    #endif
  }

  private func updateMeasuredHeight(_ newHeight: CGFloat) {
    measuredHeight = newHeight
    height?.wrappedValue = newHeight
  }
}

// Height measurement is handled in-place (GeometryReader) to avoid preference propagation issues across `safeAreaInset`.
