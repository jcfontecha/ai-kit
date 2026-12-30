import AVFoundation
import SwiftUI
import AIKit

#if canImport(AppKit)
import AppKit
public typealias PlatformImage = NSImage
#elseif canImport(UIKit)
import UIKit
public typealias PlatformImage = UIImage
#endif

/// A change of binding must replace the native editor's text even during an active composition.
enum PromptInputTextSource: Equatable {
  case draft(Int)
  case citation(UUID)
  case question(PromptInputQuestionDrafts.Key, String, Int)
}

struct FocusRequestToken: Hashable {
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
  let textSource: PromptInputTextSource
  let focusRequestToken: FocusRequestToken
  /// Goes up for VoiceOver to come to the field, which doesn't start editing.
  let voiceOverRequestID: Int
  /// Off, touches pass through to the glass behind, which opens the field when tapped.
  let acceptsTouches: Bool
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
    context.coordinator.lastVoiceOverRequestID = voiceOverRequestID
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
      pasteView.acceptsTouches = acceptsTouches
    }

    context.coordinator.fillsHeight = fillsHeight
    context.coordinator.maxVisibleLines = maxVisibleLines
    // Measuring publishes both heights to SwiftUI. Wait for this update to finish and the field to take its width.
    DispatchQueue.main.async { [weak coordinator = context.coordinator, weak uiView] in
      guard let uiView else { return }
      coordinator?.updateHeight(for: uiView)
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

    if voiceOverRequestID != context.coordinator.lastVoiceOverRequestID {
      context.coordinator.lastVoiceOverRequestID = voiceOverRequestID
      DispatchQueue.main.async {
        guard uiView.window != nil else { return }
        UIAccessibility.post(notification: .layoutChanged, argument: uiView)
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
    var maxVisibleLines: Int
    var fillsHeight: Bool = false
    let onPasteImages: (([UIImage]) -> Void)?
    let onEditingChanged: ((Bool) -> Void)?
    var lastProposedWidth: CGFloat = 0
    var lastFocusRequestToken: FocusRequestToken = .init(external: 0, internal: 0)
    var lastVoiceOverRequestID = 0
    var lastTextViewText: String = ""
    var lastTextSource: PromptInputTextSource?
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
    var acceptsTouches = true
    private var lastKnownWidth: CGFloat = 0

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
      acceptsTouches || isFirstResponder ? super.hitTest(point, with: event) : nil
    }

    // VoiceOver's double tap, which would otherwise land on the glass behind.
    override func accessibilityActivate() -> Bool {
      guard acceptsTouches == false, isFirstResponder == false else { return super.accessibilityActivate() }
      return becomeFirstResponder()
    }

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

/// The composer's content: text, `+`, model picker, accessories and send/stop in one surface.
///
/// Empty and unfocused, it is a single row — `+`, a centered placeholder, and the stop button while a
/// reply streams. Focused or holding text, it opens into two rows: the text on top, and `+`, the
/// model picker, the accessories and send below. Long text adds a toggle that fills the screen.
///
/// On macOS it is always open: the text on top, its row of controls below, unless the theme keeps it in one row
/// (`ComposerTheme.staysInOneRow`). Return sends; Shift-Return
/// and Option-Return start a new line; Escape leaves an edit or a comment on a quote.
public struct PromptInputField: View {
  @Binding public var text: String
  public var status: ChatStatus
  public var placeholder: String
  @Binding public var attachments: [PromptInputAttachment]
  public var editing: PromptInputEditingContext?
  public var expandedBottomBar: AnyView?
  /// A monotonically increasing token; bump it to request focus on the prompt input.
  public var focusRequestID: Binding<Int>?
  public var onPasteImages: (([PlatformImage]) -> Void)?
  public var onSend: (String) -> Void
  public var onStop: () -> Void

  @Environment(\.promptInputSurfaceFocusRequest) private var surfaceFocusRequest
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @Environment(\.chatSheetDetentSelection) private var chatSheetDetentSelection
  @Environment(\.chatSheetSupportedDetents) private var chatSheetSupportedDetents
  @Environment(\.chatSheetKeepsExpandedOnSend) private var chatSheetKeepsExpandedOnSend
  @Environment(\.chatTheme) private var chatTheme
  @Environment(\.promptInputAddMenu) private var addMenu
  @Environment(\.promptInputRestingControl) private var restingControl
  @Environment(\.promptInputModelPicker) private var modelPicker
  @Environment(\.promptInputCustomHeader) private var customHeader
  @Environment(\.promptInputSendLabel) private var sendLabel
  @Environment(\.promptInputQuestion) private var questionStore
  @Environment(\.promptInputDictationModel) private var dictationModel
  @Environment(\.promptInputDictationEvents) private var dictationEvents
  @Environment(\.promptInputDraftID) private var draftID
  @Environment(\.promptInputCiteRequest) private var citeRequest
  @Environment(\.promptInputOpens) private var opens
  @Environment(\.openURL) private var openURL

  private var metrics: PromptInputMetrics { chatTheme.composer.metrics }
  private var controlIconPadding: CGFloat { (metrics.circleSize - metrics.circleGlyphSize) / 2 }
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
  @State private var localQuestionSession = PromptInputQuestionSession()
  @State private var questionAutoAdvanceTask: Task<Void, Never>?
  @State private var questionSelectionCount = 0
  @AccessibilityFocusState private var voiceOver: PromptInputVoiceOverTarget?
  @State private var voiceOverRequestID = 0
  @State private var voiceOverTask: Task<Void, Never>?
  /// For a draft without a name.
  @State private var ownDictation = PromptInputDictation()
  @State private var composerID = UUID()
  /// The press on the microphone (or on send, recording) under way.
  @State private var micPress: MicPress?
  @GestureState private var micIsPressed = false
  @State private var micPressLocation: CGPoint = .zero
  @State private var holdTask: Task<Void, Never>?
  /// Waiting on the microphone permission alert; cancelled if the dictation goes away meanwhile.
  @State private var permissionTask: Task<Void, Never>?
  @State private var composerWidth: CGFloat = 0
  /// Bumped when a transcript lands in the draft, so the text view takes it even while editing.
  @State private var dictationInsertions = 0
  /// The draft with a transcript in it, until `text` reads it back: the text view is only told
  /// to take the draft once it can see it.
  @State private var dictatedDraft: String?
  @State private var dictationStarts = 0
  @State private var showsMicrophoneAccessAlert = false
  /// A quote on its way into the attachments: the field holds its comment, the draft waits.
  @State private var citing: PromptInputCiting?

  private enum MicPress {
    /// The press started the recording; held past the delay, letting go sends.
    case recording
    /// A press on send while recording hands-free.
    case sending
    case ignored
  }

  /// Held this long, the microphone records only while pressed.
  private let holdDelay: Duration = .milliseconds(300)
  private static let coordinateSpace = "PromptInputField"

  public init(
    text: Binding<String>,
    status: ChatStatus,
    placeholder: String = "Message",
    attachments: Binding<[PromptInputAttachment]> = .constant([]),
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
    self._attachments = attachments
    self.editing = editing
    self.expandedBottomBar = expandedBottomBar
    self.focusRequestID = focusRequestID
    self.onPasteImages = onPasteImages
    self.onSend = onSend
    self.onStop = onStop
  }

  public var body: some View {
    PromptInputLayout(
      isExpanded: isExpanded, fillsHeight: isFullScreen, isDictating: isDictating, startsAtEdge: opens != nil || staysInOneRow, metrics: metrics
    ) {
      if editing != nil || showsAttachmentsRow || customHeader.isPresent || questionRequest != nil || citing != nil {
        header
          .disabled(isLocked)
          .opacity(isDictating ? 0 : 1)
          .accessibilityHidden(isDictating)
          // A question leaves with the whole header, so the header carries its quick exit.
          .transition(questionRequest != nil ? questionPanelTransition : .opacity)
          .layoutValue(key: PromptInputSlotKey.self, value: .header)
      }
      composerField
        .disabled(isFieldDisabled)
        // Hidden, not removed, while dictating: the text view keeps focus and the keyboard stays up.
        // Covered rather than `allowsHitTesting(false)`, which takes the focus away.
        .opacity(isDictating ? 0 : 1)
        .overlay {
          if isDictating { Color.clear.contentShape(.rect) }
        }
        .accessibilityHidden(isDictating)
        .layoutValue(key: PromptInputSlotKey.self, value: .field)
      // Dictating, it is the way to cancel, with a question in the composer too.
      if isDictating || ((showsAddButton || showsRestingControl) && questionRequest == nil && citing == nil) {
        leadingControl
          .layoutValue(key: PromptInputSlotKey.self, value: .add)
      }
      accessories
        .disabled(isLocked || questionRequest != nil || citing != nil)
        .opacity(isExpanded && isDictating == false && isFullScreen == false && questionRequest == nil && citing == nil ? 1 : 0)
        .accessibilityHidden(isDictating)
        .layoutValue(key: PromptInputSlotKey.self, value: .accessories)
      if isDictating {
        dictationMiddle
          .transition(.opacity)
          .layoutValue(key: PromptInputSlotKey.self, value: .waveform)
      }
      trailingControl
        .layoutValue(key: PromptInputSlotKey.self, value: .trailing)
      if showsFullScreenToggle {
        fullScreenToggle
          .layoutValue(key: PromptInputSlotKey.self, value: .fullScreenToggle)
      }
    }
    .background {
      // All of the row around its controls, not only the words.
      if let opens, isDictating == false {
        Color.clear.contentShape(.rect).onTapGesture { opens() }.accessibilityHidden(true)
      }
    }
    .coordinateSpace(.named(Self.coordinateSpace))
    .onGeometryChange(for: CGFloat.self, of: \.size.width) { composerWidth = $0 }
    .animation(.smooth(duration: 0.3), value: isExpanded)
    .animation(.smooth(duration: 0.35), value: isFullScreen)
    .preference(key: PromptInputExpandedKey.self, value: isExpanded)
    .preference(key: PromptInputFocusedKey.self, value: isFocused)
    .preference(key: PromptInputDictatingKey.self, value: isDictating)
    .preference(key: PromptInputCitingKey.self, value: citing != nil)
    .preference(key: PromptInputDictationPromptKey.self, value: dictationPrompt)
    .animation(.snappy(duration: 0.2), value: trailingKind)
    .animation(.snappy(duration: 0.2), value: showsFullScreenToggle)
    .animation(.smooth(duration: 0.4), value: questionRequest?.id)
    .animation(.smooth(duration: 0.3), value: citing?.id)
    .animation(.snappy(duration: 0.2), value: dictation.cancelsOnRelease)
    .transaction { transaction in
      if reduceMotion {
        transaction.animation = nil
        transaction.disablesAnimations = true
      }
    }
    .sensoryFeedback(.selection, trigger: questionSelectionCount)
    .sensoryFeedback(.impact(weight: .medium), trigger: dictationStarts)
    .sensoryFeedback(.selection, trigger: dictation.cancelsOnRelease) { _, _ in dictation.isHolding }
    .sensoryFeedback(.error, trigger: dictation.failures)
    .onChange(of: micIsPressed) { _, isPressed in
      guard isPressed == false, micPress != nil else { return }
      // The press ended without `onEnded`, taken by the system: whatever was recording carries on
      // hands-free.
      micPress = nil
      holdTask?.cancel()
      guard dictation.isHolding else { return }
      withAnimation(.smooth(duration: 0.3)) {
        dictation.isHolding = false
        dictation.cancelsOnRelease = false
      }
    }
    .task(id: dictationModel?.id) {
      // Only for somebody who has dictated before: it can be a download.
      if let dictationModel, AVAudioApplication.shared.recordPermission == .granted { dictation.prepare(dictationModel) }
    }
    // Words on their way go by the model, the draft and the question there are when they land.
    .onChange(of: [dictationModel?.id, questionRequest?.id]) {
      if let dictationComposer { dictation.appeared(dictationComposer) } else { dictation.disappeared(composerID) }
    }
    .onChange(of: draftID) { old, _ in
      (old.map(PromptInputDictation.of) ?? ownDictation).disappeared(composerID)
      if let dictationComposer { dictation.appeared(dictationComposer) }
    }
    .onChange(of: text) { _, newValue in
      guard let draft = dictatedDraft else { return }
      dictatedDraft = nil
      if newValue == draft { dictationInsertions += 1 }
    }
    .alert("Microphone access is off", isPresented: $showsMicrophoneAccessAlert) {
      Button("Open Settings", action: openMicrophoneSettings)
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("Allow microphone access in Settings to dictate.")
    }
    .onChange(of: surfaceFocusRequest) { _, _ in
      guard isFieldDisabled == false else { return }
      internalFocusRequestID += 1
    }
    .onChange(of: questionKey, initial: true) { _, key in
      questionAutoAdvanceTask?.cancel()
      localQuestionSession = PromptInputQuestionSession(requestID: key?.requestID)
      // A question takes the composer: a comment half written gives way to it.
      if key != nil { citing = nil }
    }
    .onChange(of: voiceOverQuestion, initial: true) { old, new in
      moveVoiceOver(to: .after(old, shown: new, draftID: draftID))
    }
    .onChange(of: citeRequest?.id) { _, _ in
      guard let citeRequest else { return }
      // While a question or dictation holds the field, the quote is attached as it is; a tap on it adds a comment
      // later.
      guard questionRequest == nil, isDictating == false else {
        withAnimation(.smooth(duration: 0.3)) { attachments.append(PromptInputAttachment(.quote(citeRequest.quote))) }
        return
      }
      beginCiting(PromptInputCiting(quote: citeRequest.quote))
    }
    .onAppear {
      if let dictationComposer { dictation.appeared(dictationComposer) }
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
      voiceOverTask?.cancel()
      holdTask?.cancel()
      permissionTask?.cancel()
      dictation.disappeared(composerID)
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

  /// Collapsed is the resting pill: nothing typed, nothing being edited, no question, not focused.
  /// Attachments leave it resting; the style tucks them behind it. Without a send button it is part of
  /// a form, and keeps them in view. One that opens a larger composer never leaves it.
  private var isExpanded: Bool {
    guard opens == nil else { return false }
    #if os(macOS)
    return staysInOneRow == false || customHeader.isPresent || editing != nil || questionRequest != nil || citing != nil
      || attachments.isEmpty == false
    #else
    return isFocused || isFullScreen || text.isEmpty == false || customHeader.isPresent
      || editing != nil || questionRequest != nil || citing != nil
      || (attachments.isEmpty == false && (surfaceFocusRequest == nil || chatTheme.composer.showsSend == false))
    #endif
  }

  private var staysInOneRow: Bool {
    #if os(macOS)
    chatTheme.composer.staysInOneRow
    #else
    false
    #endif
  }

  /// While a comment is written the header shows only its quote.
  private var showsAttachmentsRow: Bool {
    attachments.isEmpty == false && isExpanded && citing == nil
  }

  private var isBusy: Bool {
    status == .streaming || status == .submitted
  }

  /// A reply in flight locks the composer, except to answer a question the agent is waiting on or
  /// to finish a comment on a quote.
  private var isLocked: Bool {
    isBusy && questionRequest == nil && citing == nil
  }

  private var isFieldDisabled: Bool {
    isLocked || activeQuestion?.allowsCustomAnswer == false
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
      if let questionRequest, let questionKey {
        PromptInputQuestionPanel(
          request: questionRequest,
          session: questionSession,
          onSelect: selectQuestionOption,
          onToggleCollapsed: {
            withAnimation(.smooth(duration: 0.35)) { questionSession.isCollapsed.toggle() }
          },
          onDismiss: questionStore.onDismiss.map { dismiss in
            {
              clearQuestionDraft()
              dismiss()
            }
          },
          onAdvance: advanceQuestion,
          voiceOver: $voiceOver,
          key: questionKey
        )
        .transition(questionPanelTransition)
      }
      if let editing {
        editingRow(editing)
      }
      if let citing {
        PromptInputCitingHeader(citing: citing, onCancel: cancelCiting)
          .transition(.opacity)
      }
      if let headerView = customHeader.view, customHeader.isPresent {
        headerView
      }
      if showsAttachmentsRow {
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
        ForEach(attachments) { attachment in
          PromptInputAttachmentChip(
            attachment: attachment,
            onRemove: {
              withAnimation(.smooth(duration: 0.25)) {
                attachments.removeAll { $0.id == attachment.id }
              }
            },
            onEdit: attachment.quote.map { quote in
              { beginCiting(PromptInputCiting(quote: quote, attachmentID: attachment.id)) }
            }
          )
          .transition(.opacity.combined(with: .scale(scale: 0.9)))
        }
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  // MARK: Text

  @ViewBuilder
  private var composerField: some View {
    if let opens {
      openingField(opens)
    } else {
      editableField
    }
  }

  /// The draft in one line, or the placeholder. The row behind it takes the tap.
  private func openingField(_ opens: @escaping @MainActor () -> Void) -> some View {
    Text(text.isEmpty ? resolvedPlaceholder : text)
      .font(.body)
      .foregroundStyle(text.isEmpty ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
      .lineLimit(1)
      .minimumScaleFactor(text.isEmpty ? 0.6 : 1)
      .frame(maxWidth: .infinity, alignment: .leading)
      .allowsHitTesting(false)
      .accessibilityElement()
      .accessibilityLabel(resolvedPlaceholder)
      .accessibilityValue(text)
      .accessibilityAddTraits(.isButton)
      .accessibilityAction { opens() }
  }

  @ViewBuilder
  private var editableField: some View {
    textView
      .overlay(alignment: .top) {
        if fieldText.wrappedValue.isEmpty {
          // Centered on the pill while collapsed, then slides to the leading edge as it opens. A new
          // placeholder crossfades with the old in place, one text whose words change, so a host can
          // change it often (and again mid-fade) without it snapping or moving the field. Typing
          // takes it away at once; it fades back in once the field has settled.
          Text(resolvedPlaceholder)
            .contentTransition(.opacity)
            .animation(.easeInOut(duration: 0.25), value: resolvedPlaceholder)
            .transition(.asymmetric(
              insertion: .opacity.animation(.smooth(duration: 0.25).delay(0.2)),
              removal: .opacity.animation(.easeOut(duration: 0.08))
            ))
            .font(.body)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: isExpanded || staysInOneRow || chatTheme.composer.fill != nil ? .leading : .center)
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
      // Eight lines of the largest text are taller than what the keyboard leaves, and push the controls under it.
      maxVisibleLines: dynamicTypeSize.isAccessibilitySize ? 4 : 8,
      fillsHeight: isFullScreen,
      textSource: fieldTextSource,
      focusRequestToken: resolvedFocusRequestToken,
      voiceOverRequestID: voiceOverRequestID,
      acceptsTouches: isExpanded || surfaceFocusRequest == nil,
      onPasteImages: onPasteImages,
      onEditingChanged: { isEditing in
        // Everything around the field hears of it a frame late. Without this the glass is at its new height at once, and stands
        // there until the keyboard comes.
        withAnimation(.smooth(duration: 0.3)) { isFocused = isEditing }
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
    PromptInputMacTextView(
      text: fieldText,
      maxVisibleLines: 10,
      textSource: fieldTextSource,
      focusRequestToken: resolvedFocusRequestToken,
      voiceOverRequestID: voiceOverRequestID,
      onPasteImages: onPasteImages,
      onEditingChanged: { isFocused = $0 },
      onSubmit: submitFromKeyboard,
      onCancel: cancelFromKeyboard
    )
    .accessibilityLabel(resolvedPlaceholder)
    .frame(maxWidth: .infinity, alignment: .topLeading)
    #endif
  }

  /// Which text the field is bound to: a question's answer, a comment on a quote, or the draft. A new
  /// value replaces the field's text even mid-edit.
  private var fieldTextSource: PromptInputTextSource {
    if let questionKey, let activeQuestion { return .question(questionKey, activeQuestion.id, dictationInsertions) }
    if let citing { return .citation(citing.id) }
    return .draft(dictationInsertions)
  }

  #if os(macOS)
  /// Return presses the trailing button: send, update the message being edited, move on to the next
  /// question, or attach the quote. Nothing while a reply streams or dictation runs.
  /// Returns whether Return did something here. In a composer without a send button it is a new line.
  private func submitFromKeyboard() -> Bool {
    guard isDictating == false else { return true }
    switch trailingKind {
    case .stop:
      break
    case .commit:
      if sendEnabled { commitEdit() }
    case .send:
      guard chatTheme.composer.showsSend || questionRequest != nil || citing != nil else { return false }
      if sendButtonIsEnabled { pressSend() }
    }
    return true
  }

  /// Escape leaves a comment on a quote, then an edit. Returns whether it left one.
  private func cancelFromKeyboard() -> Bool {
    if citing != nil {
      cancelCiting()
      return true
    }
    if let editing {
      editing.onCancel()
      return true
    }
    return false
  }
  #endif

  #if os(iOS)
  private var bodyLineHeight: CGFloat {
    ceil(UIFont.preferredFont(forTextStyle: .body).lineHeight)
  }
  #endif

  private var showsFullScreenToggle: Bool {
    #if os(iOS)
    isDictating == false
      && (isFullScreen || (isExpanded && iOSTextContentHeight > bodyLineHeight * fullScreenToggleLineThreshold + 1))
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
        .frame(width: metrics.toggleSize, height: metrics.toggleSize)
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

  /// The resting control stands in for `+` while the field doesn't have the keyboard, a draft or
  /// not, and isn't dictating.
  private var showsRestingControl: Bool {
    restingControl != nil && isFocused == false && isDictating == false
  }

  /// `+`, which turns a quarter of the way round into the × that cancels a dictation. At rest a
  /// host's resting control can stand in its place.
  private var leadingControl: some View {
    ZStack {
      if showsAddButton {
        addButton
          .disabled(isLocked || isDictating)
          .rotationEffect(.degrees(isDictating ? 45 : 0))
          .scaleEffect(isDictating ? 0.85 : 1)
          .opacity(isDictating || isFullScreen || showsRestingControl ? 0 : 1)
          .accessibilityHidden(isDictating || showsRestingControl)
      }
      if showsRestingControl, let restingControl {
        restingControl
          .transition(.opacity)
      }
      if isDictating {
        dictationCancelButton
          .transition(.modifier(
            active: PromptInputTurn(degrees: -45, opacity: 0),
            identity: PromptInputTurn(degrees: 0, opacity: 1)
          ))
      }
    }
    .frame(width: metrics.controlSize, height: metrics.controlSize)
  }

  private var dictationCancelButton: some View {
    let cancels = dictation.cancelsOnRelease
    return Button(action: cancelDictation) {
      Image(systemName: "plus")
        .font(.system(size: metrics.glyphSize, weight: .regular))
        .rotationEffect(.degrees(45))
        .scaleEffect(0.85)
        .foregroundStyle(cancels ? AnyShapeStyle(Color.red) : AnyShapeStyle(.primary))
        .frame(width: metrics.circleSize + 2, height: metrics.circleSize + 2)
        .background {
          Circle().fill(cancels ? AnyShapeStyle(Color.red.opacity(0.22)) : AnyShapeStyle(.quaternary))
        }
        .contentShape(.circle)
    }
    .buttonStyle(.plain)
    .accessibilityLabel("Cancel dictation")
  }

  // MARK: Dictation

  /// The draft's, which outlives this composer, or this one's.
  private var dictation: PromptInputDictation { draftID.map(PromptInputDictation.of) ?? ownDictation }

  private var isDictating: Bool {
    dictation.isActive
  }

  private var hasDictationFailed: Bool {
    if case .failed = dictation.phase { true } else { false }
  }

  /// The waveform between the controls, or what there is to say instead.
  private var dictationMiddle: some View {
    ZStack {
      if let message = dictation.message {
        Text(message)
          .font(.subheadline)
          .foregroundStyle(.secondary)
          .lineLimit(1)
          .minimumScaleFactor(0.6)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.leading, 4)
          .transition(.opacity)
      } else {
        PromptInputDictationWaveform(dictation: dictation)
          .transition(.opacity)
      }
    }
    .animation(.smooth(duration: 0.2), value: dictation.message)
  }

  /// What went wrong is beside it, in the same row.
  private var dictationRetryButton: some View {
    Button {
      guard let dictationComposer else { return }
      withAnimation(.smooth(duration: 0.3)) { dictation.tryAgain(in: dictationComposer) }
    } label: {
      Text("Try again")
        .font(.subheadline.weight(.semibold))
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 14)
        .frame(minHeight: metrics.circleSize)
        .foregroundStyle(.primary)
        .background(Capsule().fill(.quaternary))
        .contentShape(.capsule)
    }
    .buttonStyle(.plain)
    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    .transition(.opacity)
  }

  /// The microphone shows where send would, for a new message with no question waiting.
  private var showsMicrophone: Bool {
    dictationModel != nil && trailingKind == .send && citing == nil
      && (questionRequest == nil || (asksPlainly && activeQuestion?.allowsCustomAnswer == true))
  }

  /// The microphone wears the `+` button's color, dimmed with it when `+` has no menu.
  private var microphoneOpacity: Double {
    addMenu == nil && showsAddButton ? PromptInputAddButton.unavailableOpacity : 1
  }

  /// With a microphone, send only shows once there's something to send, unless the theme keeps it
  /// showing grayed out (`ComposerTheme.emptySendVisibility`). Next, Submit and Attach always show.
  private var showsSendButton: Bool {
    guard isDictating == false else { return false }
    if questionRequest != nil, asksPlainly { return hasTypedAnswer || activeQuestion?.multiSelect == true }
    if questionRequest != nil || citing != nil { return true }
    guard chatTheme.composer.showsSend else { return false }
    if sendEnabled { return true }
    switch chatTheme.composer.emptySendVisibility {
    case .disabled?: return true
    case .hidden?: return false
    case nil: return showsMicrophone == false
    }
  }

  /// What the button that ends a dictation does with the words.
  private var dictationOutcome: PromptInputDictationOutcome { chatTheme.composer.showsSend || questionRequest != nil ? .send : .insert }

  private var dictationPrompt: PromptInputDictationPrompt? {
    // The composer in front says it, when two on screen have the same draft.
    guard dictation.isHolding, dictation.isInFront(composerID) else { return nil }
    if dictation.cancelsOnRelease { return .releaseToCancel }
    return dictationOutcome == .send ? .releaseToSend : nil
  }

  /// The microphone at rest, and send while recording: one control, so a finger held on the
  /// microphone keeps its press as it turns into send.
  private var dictationControl: some View {
    let cancels = dictation.cancelsOnRelease
    let isSending = dictation.phase == .transcribing(dictationOutcome)
    return ZStack {
      Image(systemName: "mic")
        .font(.system(size: metrics.glyphSize, weight: .regular))
        .foregroundStyle(.primary)
        #if os(macOS)
        .frame(width: metrics.controlSize, height: metrics.controlSize)
        .promptInputHoverHighlight()
        #endif
        .scaleEffect(isDictating ? 0.5 : 1)
        .opacity(isDictating ? 0 : microphoneOpacity)
      ZStack {
        if isSending {
          PromptInputDictationSpinner()
        } else {
          Image(systemName: dictationOutcome == .send ? "arrow.up" : "checkmark")
            .dynamicTypeSize(.large)
            .frame(width: metrics.circleGlyphSize, height: metrics.circleGlyphSize)
        }
      }
      .foregroundStyle(cancels ? AnyShapeStyle(.primary) : AnyShapeStyle(enabledControlForeground))
      .frame(width: metrics.circleSize, height: metrics.circleSize)
      .background {
        Circle().fill(cancels ? AnyShapeStyle(.quaternary) : AnyShapeStyle(enabledControlBackground))
      }
      .scaleEffect(isDictating ? 1 : 0.4)
      .opacity(isDictating ? 1 : 0)
    }
    .frame(width: metrics.controlSize, height: metrics.controlSize)
    .contentShape(.circle)
    .gesture(micGesture)
    .accessibilityRepresentation {
      Button(isDictating ? dictationOutcome == .send ? "Send" : "Finish dictation" : "Dictate") {
        if isDictating {
          finishDictation(dictationOutcome)
        } else {
          beginDictation(holdable: false)
        }
      }
    }
  }

  private var dictationStopButton: some View {
    let isInserting = dictation.phase == .transcribing(.insert)
    let isTranscribing = if case .transcribing = dictation.phase { true } else { false }
    return Button {
      finishDictation(.insert)
    } label: {
      ZStack {
        if isInserting {
          PromptInputDictationSpinner()
        } else {
          Image(systemName: "stop.fill")
            .font(.system(size: 12, weight: .semibold))
            .opacity(isTranscribing ? 0.4 : 1)
        }
      }
      .foregroundStyle(.primary)
      .frame(width: metrics.circleSize, height: metrics.circleSize)
      .background(Circle().fill(.quaternary))
      .contentShape(.circle)
    }
    .buttonStyle(.plain)
    .disabled(isTranscribing)
    .transition(.scale(scale: 0.6).combined(with: .opacity))
    .accessibilityLabel("Stop dictating")
  }

  /// Down on the microphone starts recording at once, so the first word isn't lost; whether the
  /// press was a tap (record hands-free) or a hold (record until let go) is settled later.
  private var micGesture: some Gesture {
    DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.coordinateSpace))
      .updating($micIsPressed) { _, isPressed, _ in isPressed = true }
      .onChanged { value in
        micPressLocation = value.location
        if micPress == nil {
          beginMicPress()
        }
        updateCancelsOnRelease()
      }
      .onEnded { value in
        endMicPress(translation: value.translation)
      }
  }

  private func beginMicPress() {
    switch dictation.phase {
    case .idle:
      micPress = beginDictation(holdable: true) ? .recording : .ignored
    case .recording:
      micPress = .sending
    case .transcribing, .failed:
      micPress = .ignored
    }
  }

  private func endMicPress(translation: CGSize) {
    let press = micPress
    micPress = nil
    holdTask?.cancel()
    switch press {
    case .recording:
      // Let go before the hold delay, it was a tap: the recording carries on hands-free.
      guard dictation.isHolding else { return }
      if dictation.cancelsOnRelease {
        cancelDictation()
      } else {
        finishDictation(dictationOutcome)
      }
    case .sending:
      // Like a button, sliding well off send lets go without sending.
      guard hypot(translation.width, translation.height) < 44 else { return }
      finishDictation(dictationOutcome)
    case .ignored, nil:
      break
    }
  }

  /// Holding, the left half of the composer is where letting go cancels.
  private func updateCancelsOnRelease() {
    guard micPress == .recording, dictation.isHolding else { return }
    let cancels = micPressLocation.x < composerWidth / 2
    guard cancels != dictation.cancelsOnRelease else { return }
    dictation.cancelsOnRelease = cancels
  }

  /// Starts recording if the microphone is allowed; asks for it the first time. Returns whether
  /// it's recording now.
  @discardableResult
  private func beginDictation(holdable: Bool) -> Bool {
    switch AVAudioApplication.shared.recordPermission {
    case .granted:
      break
    case .undetermined:
      // The permission alert takes the press, so once allowed, the recording is hands-free.
      permissionTask?.cancel()
      permissionTask = Task { @MainActor in
        let isAllowed = await AVAudioApplication.requestRecordPermission()
        guard isAllowed, Task.isCancelled == false else { return }
        beginDictation(holdable: false)
      }
      return false
    case .denied:
      showsMicrophoneAccessAlert = true
      return false
    @unknown default:
      return false
    }
    guard let dictationComposer else { return false }
    withAnimation(.smooth(duration: 0.3)) {
      dictation.start(for: .init(question: activeQuestion, in: questionRequest), in: dictationComposer)
    }
    guard dictation.phase == .recording else { return false }
    dictationStarts += 1
    guard holdable else { return true }
    holdTask?.cancel()
    holdTask = Task { @MainActor in
      try? await Task.sleep(for: holdDelay)
      guard Task.isCancelled == false, micPress == .recording, dictation.phase == .recording else { return }
      withAnimation(.smooth(duration: 0.3)) {
        dictation.isHolding = true
        updateCancelsOnRelease()
      }
    }
    return true
  }

  private func finishDictation(_ outcome: PromptInputDictationOutcome) {
    holdTask?.cancel()
    withAnimation(.smooth(duration: 0.3)) { dictation.finish(outcome, in: dictationComposer) }
  }

  /// This composer, for the dictation to bring its words to.
  private var dictationComposer: PromptInputDictation.Composer? {
    dictationModel.map { [dictation] model in
      .init(id: composerID, model: model, onEvent: dictationEvents) { transcript, destination, outcome in
        withAnimation(.smooth(duration: 0.35)) {
          dictation.reset()
          deliverDictation(transcript, to: destination, outcome)
        }
      }
    }
  }

  /// The transcript goes after what's in the field the dictation was started in; sent, if that's what
  /// it was for and anything was heard. An answer to a question that has gone since stays in the
  /// draft, unsent: it was never meant as a message.
  private func deliverDictation(
    _ transcript: String, to destination: PromptInputDictationDestination, _ outcome: PromptInputDictationOutcome
  ) {
    if let question = destination.question(in: questionRequest) {
      let typed = questionSession.draft(for: question).customAnswer
      let answer = PromptInputDictation.appending(transcript, to: typed)
      guard answer != typed else { return }
      questionSession.setCustomAnswer(answer, for: question)
      dictationInsertions += 1
      if outcome == .send, question.id == activeQuestion?.id { advanceQuestion() }
      return
    }
    let draft = PromptInputDictation.appending(transcript, to: text)
    guard draft != text else { return }
    text = draft
    if outcome == .send, destination == .draft { onSend(takeText()) } else { dictatedDraft = draft }
  }

  private func cancelDictation() {
    holdTask?.cancel()
    permissionTask?.cancel()
    guard isDictating else { return }
    withAnimation(.smooth(duration: 0.3)) {
      dictation.cancel()
    }
  }

  private func openMicrophoneSettings() {
    #if os(iOS)
    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
    #elseif os(macOS)
    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") { openURL(url) }
    #endif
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
    if questionRequest != nil || citing != nil { return .send }
    if isBusy { return .stop }
    if editing != nil { return .commit }
    return .send
  }

  /// Send's action: the next question, the quote's comment attached, or the draft sent.
  private func pressSend() {
    if questionRequest != nil {
      advanceQuestion()
    } else if citing != nil {
      finishCiting()
    } else {
      onSend(takeText(keepsKeyboard: sendLabel != nil))
    }
  }

  /// Grayed out while there's nothing to send, or the question has no answer yet.
  private var sendButtonIsEnabled: Bool {
    if questionRequest != nil { questionCanAdvance } else if citing != nil { true } else { sendEnabled }
  }

  private func commitEdit() {
    let message = takeText()
    editing?.onCommit(message)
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
      if hasDictationFailed {
        dictationRetryButton
      } else {
        if isDictating, dictationOutcome == .send {
          dictationStopButton
        }
        if showsMicrophone || isDictating {
          dictationControl
        }
      }
      switch trailingKind {
      case .stop:
        controlButton(symbol: "stop.fill", accessibilityLabel: "Stop", action: onStop)
      case .commit:
        controlButton(symbol: "checkmark", accessibilityLabel: "Update message", isEnabled: sendEnabled, action: commitEdit)
      case .send:
        if showsSendButton {
          sendButton
        }
      }
      // The agent can still be stopped while it waits on an answer.
      if questionRequest != nil, isBusy {
        controlButton(symbol: "stop.fill", accessibilityLabel: "Stop", action: onStop)
      }
    }
    .frame(minWidth: metrics.controlSize, minHeight: metrics.controlSize)
  }

  /// Send or the host's word for it, Next and Submit while answering, or Attach while commenting on a
  /// quote. One capsule for all of them, so the circle stretches into the pill instead of swapping for it.
  private var sendButton: some View {
    let label = questionPrimaryLabel ?? citing?.actionLabel ?? sendLabel
    let isEnabled = sendButtonIsEnabled
    return Button(action: pressSend) {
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
            .dynamicTypeSize(.large)
            .frame(width: metrics.circleGlyphSize, height: metrics.circleGlyphSize)
            .transition(sendLabelTransition)
        }
      }
      .frame(minWidth: metrics.circleSize, minHeight: metrics.circleSize)
      .foregroundStyle(isEnabled ? AnyShapeStyle(enabledControlForeground) : AnyShapeStyle(.tertiary))
      .background {
        Capsule().fill(isEnabled ? AnyShapeStyle(enabledControlBackground) : AnyShapeStyle(.quaternary))
      }
      // Taps land anywhere in the row's control slot, not just on the drawn circle.
      .frame(minWidth: metrics.controlSize, minHeight: metrics.controlSize)
      .contentShape(Capsule())
      .animation(.snappy(duration: 0.2), value: isEnabled)
    }
    .buttonStyle(.plain)
    .disabled(isEnabled == false)
    // Grayed out at rest, a tap goes through to the glass behind and opens the field.
    .allowsHitTesting(isEnabled || isExpanded)
    // In a lane as wide as the row's controls, so beside the microphone the circle keeps the same
    // gap from the edge as from the bottom.
    .frame(minWidth: metrics.controlSize)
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
        .frame(width: metrics.circleSize, height: metrics.circleSize)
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
        .dynamicTypeSize(.large)
        .frame(width: metrics.circleGlyphSize, height: metrics.circleGlyphSize)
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

  private var questionKey: PromptInputQuestionDrafts.Key? {
    questionRequest.map { .init(draftID: draftID, requestID: $0.id) }
  }

  /// Write through on every edit, even when the sheet leaves before the next view update.
  private var questionSession: PromptInputQuestionSession {
    get {
      guard let key = questionKey, let drafts = questionStore.drafts else { return localQuestionSession }
      return drafts.wrappedValue[key]
    }
    nonmutating set {
      if let key = questionKey, let drafts = questionStore.drafts {
        drafts.wrappedValue[key] = newValue
      } else {
        localQuestionSession = newValue
      }
    }
  }

  private func clearQuestionDraft() {
    questionAutoAdvanceTask?.cancel()
    if let key = questionKey { questionStore.drafts?.wrappedValue.remove(key) }
  }

  /// The question on screen. Until the session catches up with a new request, its first.
  private var activeQuestion: AskUserQuestion? {
    guard let questionRequest else { return nil }
    let index = questionSession.requestID == questionRequest.id ? questionSession.index : 0
    return questionRequest.questions[min(index, questionRequest.questions.count - 1)]
  }

  /// The question VoiceOver is brought to, for a host that keeps its drafts.
  private var voiceOverQuestion: PromptInputVoiceOverTarget? {
    guard questionStore.drafts != nil, let questionKey, let activeQuestion else { return nil }
    return .question(questionKey, activeQuestion.id)
  }

  /// Once what it goes to is there.
  private func moveVoiceOver(to target: PromptInputVoiceOverTarget?) {
    voiceOverTask?.cancel()
    // Dictating, the question and the field are both hidden from it.
    guard let target, isDictating == false else { return }
    voiceOverTask = Task { @MainActor in
      try? await Task.sleep(for: focusDelay)
      guard Task.isCancelled == false else { return }
      if target == .field { voiceOverRequestID += 1 } else { voiceOver = target }
    }
  }

  private var asksPlainly: Bool { chatTheme.composer.questionStyle == .plain }

  private var hasTypedAnswer: Bool {
    guard let activeQuestion else { return false }
    return questionSession.draft(for: activeQuestion).customAnswer.contains { $0.isWhitespace == false }
  }

  private var isLastQuestion: Bool {
    guard let questionRequest else { return true }
    return questionSession.index >= questionRequest.questions.count - 1
  }

  /// While answering, the field holds the question's typed answer, and while citing, the comment on
  /// the quote; the draft waits underneath.
  private var fieldText: Binding<String> {
    if let activeQuestion {
      return Binding(
        get: { questionSession.draft(for: activeQuestion).customAnswer },
        set: {
          questionAutoAdvanceTask?.cancel()
          questionSession.setCustomAnswer($0, for: activeQuestion)
        }
      )
    }
    if citing != nil {
      return Binding(
        get: { citing?.comment ?? "" },
        set: { citing?.comment = $0 }
      )
    }
    return $text
  }

  private var resolvedPlaceholder: String {
    if citing != nil, questionRequest == nil { return PromptInputCiting.placeholder }
    guard let activeQuestion else { return placeholder }
    if activeQuestion.allowsCustomAnswer == false { return "Choose an option above" }
    if let placeholder = activeQuestion.customAnswerPlaceholder { return placeholder }
    if activeQuestion.options.isEmpty { return "Type your answer" }
    return "Type your own answer"
  }

  private var questionPrimaryLabel: String? {
    guard let questionRequest else { return nil }
    // Pictures say what is picked, and the arrow sends them.
    if asksPlainly, questionRequest.questions.count == 1, activeQuestion?.isAnsweredWithPictures == true { return nil }
    return isLastQuestion ? "Submit" : "Next"
  }

  private var questionCanAdvance: Bool {
    guard let questionRequest, let activeQuestion else { return false }
    if isLastQuestion { return questionSession.answers(for: questionRequest.questions) != nil }
    return PromptInputQuestionSession.answer(for: activeQuestion, draft: questionSession.drafts[activeQuestion.id]) != nil
  }

  /// Picking a single choice moves on by itself, a beat later so the pick is seen landing.
  private func selectQuestionOption(_ question: AskUserQuestion, _ id: String) {
    questionAutoAdvanceTask?.cancel()
    #if os(iOS)
    // Picking means typing is over; the field also only takes the cleared answer once unfocused.
    dismissKeyboard()
    #endif
    var displaced: String?
    withAnimation(.snappy(duration: 0.28)) {
      displaced = questionSession.toggle(id, in: question)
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
    clearQuestionDraft()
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

  // MARK: Citing

  /// The field takes the comment and the keyboard, the draft waiting underneath. A comment already under way on
  /// another quote is kept: that quote is attached with it first.
  private func beginCiting(_ next: PromptInputCiting) {
    guard isDictating == false else { return }
    if citing != nil { finishCiting() }
    withAnimation(.smooth(duration: 0.3)) { citing = next }
    scheduleFocus()
  }

  /// The quote goes into the attachments with its comment, or the attachment takes its new comment,
  /// and the field is back on the draft with the keyboard still up.
  private func finishCiting() {
    guard let citing else { return }
    let quote = citing.attachedQuote
    withAnimation(.smooth(duration: 0.3)) {
      if let id = citing.attachmentID, let index = attachments.firstIndex(where: { $0.id == id }) {
        attachments[index].content = .quote(quote)
      } else {
        attachments.append(PromptInputAttachment(.quote(quote)))
      }
      self.citing = nil
    }
  }

  private func cancelCiting() {
    withAnimation(.smooth(duration: 0.3)) { citing = nil }
  }

  /// Clears the field for a send or a commit and hands back what was in it.
  private func takeText(keepsKeyboard: Bool = false) -> String {
    let msg = text
    text = ""
    isFullScreen = false
    #if os(iOS)
    keepChatSheetExpandedIfConfigured()
    if !keepsKeyboard { dismissKeyboard() }
    #endif
    return msg
  }

  private func keepChatSheetExpandedIfConfigured() {
    guard chatSheetKeepsExpandedOnSend else { return }
    guard chatSheetSupportedDetents.contains(.large) else { return }
    chatSheetDetentSelection?.wrappedValue = .large
  }
}

/// The composer's glass, shared with the controls that float beside it: the system's regular
/// glass, the same at rest and open, in light and dark. A theme tint colors it.
enum PromptInputSurface {
  static func glass(theme: ChatTheme, interactive: Bool = true) -> Glass {
    let glass = Glass.regular.tint(theme.composer.surfaceTint)
    return interactive ? glass.interactive() : glass
  }
}

#if os(iOS)
/// The composer's interactive glass, from UIKit. It lights up only under touches that reach it, so
/// at rest the text view lets them through, and a tap here opens the field. Not interactive, it stays
/// still under a touch and a tap still opens the field.
private struct PromptInputGlassSurface: UIViewRepresentable {
  var tint: Color?
  var isInteractive: Bool = true
  var cornerRadius: CGFloat
  var onTap: () -> Void

  func makeCoordinator() -> Coordinator { Coordinator() }

  func makeUIView(context: Context) -> UIVisualEffectView {
    let view = UIVisualEffectView()
    view.cornerConfiguration = .uniformCorners(radius: .fixed(cornerRadius))
    let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped))
    tap.delegate = context.coordinator
    view.addGestureRecognizer(tap)
    return view
  }

  func updateUIView(_ view: UIVisualEffectView, context: Context) {
    context.coordinator.onTap = onTap
    // A new effect ends a press in flight, so only for a new tint or interactivity.
    guard view.effect == nil
      || context.coordinator.tint != tint
      || context.coordinator.isInteractive != isInteractive
    else { return }
    context.coordinator.tint = tint
    context.coordinator.isInteractive = isInteractive
    let effect = UIGlassEffect(style: .regular)
    effect.isInteractive = isInteractive
    effect.tintColor = tint.map { UIColor($0) }
    view.effect = effect
  }

  final class Coordinator: NSObject, UIGestureRecognizerDelegate {
    var onTap: () -> Void = {}
    var tint: Color?
    var isInteractive = true

    @objc func tapped() { onTap() }

    // Alongside the glass's own press.
    func gestureRecognizer(
      _ gestureRecognizer: UIGestureRecognizer,
      shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool {
      true
    }
  }
}
#endif

/// Set by a surface drawn around the field that shows its attachments at rest and takes taps on
/// the resting field (on iOS); bumped to open the field. Without one, attachments open the field.
private struct PromptInputSurfaceFocusRequestKey: EnvironmentKey {
  static let defaultValue: Int? = nil
}

extension EnvironmentValues {
  var promptInputSurfaceFocusRequest: Int? {
    get { self[PromptInputSurfaceFocusRequestKey.self] }
    set { self[PromptInputSurfaceFocusRequestKey.self] = newValue }
  }
}

/// Whether the field is open (focused or holding something), for the surface drawn around it.
struct PromptInputExpandedKey: PreferenceKey {
  static var defaultValue: Bool { false }

  static func reduce(value: inout Bool, nextValue: () -> Bool) {
    value = value || nextValue()
  }
}

/// Whether the field has the keyboard (`onPromptInputFocusChange`).
struct PromptInputFocusedKey: PreferenceKey {
  static var defaultValue: Bool { false }

  static func reduce(value: inout Bool, nextValue: () -> Bool) {
    value = value || nextValue()
  }
}

/// Whether the composer is dictating (`onPromptInputDictationChange`).
struct PromptInputDictatingKey: PreferenceKey {
  static var defaultValue: Bool { false }

  static func reduce(value: inout Bool, nextValue: () -> Bool) {
    value = value || nextValue()
  }
}

/// Whether the composer holds a comment on a quote (`onPromptInputCitingChange`).
struct PromptInputCitingKey: PreferenceKey {
  static var defaultValue: Bool { false }

  static func reduce(value: inout Bool, nextValue: () -> Bool) {
    value = value || nextValue()
  }
}

public extension View {
  /// Calls `action` as the field of the composer inside this view gains or loses the keyboard. It
  /// answers for that field alone, whatever else on screen starts editing.
  func onPromptInputFocusChange(_ action: @escaping (Bool) -> Void) -> some View {
    onPreferenceChange(PromptInputFocusedKey.self) { action($0) }
  }

  /// Calls `action` as the composer inside this view starts or stops dictating, held or hands-free.
  /// While it dictates, its row holds dictation's own controls (cancel, stop, send), so a host that
  /// lays something over the resting composer can step aside.
  func onPromptInputDictationChange(_ action: @escaping (Bool) -> Void) -> some View {
    onPreferenceChange(PromptInputDictatingKey.self) { action($0) }
  }

  /// Calls `action` as the composer inside this view starts or stops taking a comment on a quote
  /// (Cite, or a tap on an attached quote). Meanwhile its trailing button attaches the quote, so a
  /// host that lays its own button there can step aside.
  func onPromptInputCitingChange(_ action: @escaping (Bool) -> Void) -> some View {
    onPreferenceChange(PromptInputCitingKey.self) { action($0) }
  }
}

// MARK: - Layout

enum PromptInputSlot {
  case header, field, add, accessories, waveform, trailing, fullScreenToggle
}

struct PromptInputSlotKey: LayoutValueKey {
  static let defaultValue: PromptInputSlot = .field
}

/// The composer's measures, by the theme's `ComposerTheme.Size`.
struct PromptInputMetrics: Equatable {
  /// A control's slot in the row, which takes its taps.
  var controlSize: CGFloat
  /// The circle drawn in a slot: send, stop, dictation's controls.
  var circleSize: CGFloat
  /// The symbol inside a circle.
  var circleGlyphSize: CGFloat
  /// `+` and the microphone.
  var glyphSize: CGFloat
  var waveformHeight: CGFloat
  var collapsedHeight: CGFloat
  /// Text sits this far in from the surface edge once expanded.
  var textInset: CGFloat
  var textTop: CGFloat
  var rowHeight: CGFloat
  /// Controls sit this far in from the surface edge.
  var controlInset: CGFloat
  var bottomInset: CGFloat
  var toggleSize: CGFloat = 28
  var headerSpacing: CGFloat = 10
  var rowSpacing: CGFloat = 4

  /// Concentric with the controls in the corners.
  var surfaceCornerRadius: CGFloat { controlInset + controlSize / 2 }

  #if os(macOS)
  static let regular = PromptInputMetrics(
    controlSize: 30, circleSize: 26, circleGlyphSize: 13, glyphSize: 15, waveformHeight: 18, collapsedHeight: 42,
    textInset: 14, textTop: 12, rowHeight: 38, controlInset: 6, bottomInset: 2)
  static let large = regular
  #else
  static let regular = PromptInputMetrics(
    controlSize: 36, circleSize: 30, circleGlyphSize: 16, glyphSize: 18, waveformHeight: 22, collapsedHeight: 48,
    textInset: 16, textTop: 14, rowHeight: 44, controlInset: 6, bottomInset: 2)
  static let large = PromptInputMetrics(
    controlSize: 38, circleSize: 38, circleGlyphSize: 18, glyphSize: 19, waveformHeight: 22, collapsedHeight: 54,
    textInset: 18, textTop: 15, rowHeight: 46, controlInset: 8, bottomInset: 4)
  #endif
}

extension ChatTheme.ComposerTheme {
  var metrics: PromptInputMetrics { size == .large ? .large : .regular }

  /// The flat color the composer is drawn in, when it isn't glass.
  var fill: Color? {
    if case .fill(let color) = surface { color } else { nil }
  }
}

/// Places the composer's parts in one of its two arrangements. One layout for both — rather than an
/// `HStack` that becomes a `VStack` — keeps the text view's identity, so focus and the keyboard
/// survive the change, and lets SwiftUI animate every part from one arrangement to the other.
struct PromptInputLayout: Layout {
  var isExpanded: Bool
  var fillsHeight: Bool
  /// One row of cancel, waveform, stop and send, whichever arrangement it came from. The bar keeps
  /// that arrangement's bottom row in place: the composer folds down onto it and unfolds from it.
  var isDictating: Bool = false
  /// Collapsed, with no `+`, the text starts where it does expanded, rather than after a lane as wide as the controls'.
  var startsAtEdge: Bool = false

  var metrics: PromptInputMetrics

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

    let control = metrics.controlSize
    let hasAdd = subview(.add) != nil
    let controlLane = metrics.controlInset + control + 4
    // Send is a circle, but answering a question it grows into a labelled pill beside Previous.
    let trailingWidth = max(control, subview(.trailing)?.sizeThatFits(.init(width: nil, height: control)).width ?? control)
    let trailingLane = metrics.controlInset + trailingWidth + 4
    var frames: [PromptInputSlot: CGRect] = [:]
    let height: CGFloat

    if isDictating {
      height = metrics.collapsedHeight
      let mid = height / 2
      frames[.add] = CGRect(x: metrics.controlInset, y: mid - control / 2, width: control, height: control)
      frames[.trailing] = CGRect(
        x: width - metrics.controlInset - trailingWidth,
        y: mid - control / 2,
        width: trailingWidth,
        height: control
      )
      frames[.waveform] = CGRect(
        x: controlLane,
        y: mid - metrics.waveformHeight / 2,
        width: max(0, width - controlLane - trailingLane),
        height: metrics.waveformHeight
      )
      // Hidden underneath, where they'll be when the composer unfolds again.
      let textWidth = width - metrics.textInset * 2
      let fieldHeight = subview(.field)?.sizeThatFits(.init(width: textWidth, height: nil)).height ?? 0
      frames[.field] = CGRect(x: metrics.textInset, y: mid - fieldHeight / 2, width: textWidth, height: fieldHeight)
      let accessoriesX = hasAdd ? metrics.controlInset + control + 2 : metrics.textInset - 6
      frames[.accessories] = CGRect(
        x: accessoriesX,
        y: mid - metrics.rowHeight / 2,
        width: max(0, width - accessoriesX - trailingLane),
        height: metrics.rowHeight
      )
      frames[.header] = CGRect(x: metrics.textInset, y: 0, width: textWidth, height: 0)
      frames[.fullScreenToggle] = CGRect(x: width - 10 - metrics.toggleSize, y: 8, width: metrics.toggleSize, height: metrics.toggleSize)
    } else if isExpanded {
      var y = metrics.textTop
      let hasToggle = subview(.fullScreenToggle) != nil
      let textWidth = width - metrics.textInset * 2

      // The full-screen toggle owns the top-right corner; whatever sits first leaves room for it.
      let besideToggleWidth = textWidth - (hasToggle ? metrics.toggleSize : 0)

      if let header = subview(.header) {
        let size = header.sizeThatFits(.init(width: besideToggleWidth, height: nil))
        frames[.header] = CGRect(x: metrics.textInset, y: y, width: besideToggleWidth, height: size.height)
        y += size.height + metrics.headerSpacing
      }

      let fieldWidth = besideToggleWidth
      let measuredField = subview(.field)?.sizeThatFits(.init(width: fieldWidth, height: nil)).height ?? 0
      let fieldHeight: CGFloat
      if fillsHeight, let proposedHeight, proposedHeight.isFinite {
        fieldHeight = max(proposedHeight - y - metrics.rowSpacing - metrics.rowHeight - metrics.bottomInset, measuredField)
      } else {
        fieldHeight = measuredField
      }
      frames[.field] = CGRect(x: metrics.textInset, y: y, width: fieldWidth, height: fieldHeight)
      y += fieldHeight + metrics.rowSpacing

      let rowMid = y + metrics.rowHeight / 2
      frames[.add] = CGRect(x: metrics.controlInset, y: rowMid - control / 2, width: control, height: control)
      let accessoriesX = hasAdd ? metrics.controlInset + control + 2 : metrics.textInset - 6
      frames[.accessories] = CGRect(
        x: accessoriesX,
        y: y,
        width: max(0, width - accessoriesX - trailingLane),
        height: metrics.rowHeight
      )
      frames[.trailing] = CGRect(
        x: width - metrics.controlInset - trailingWidth,
        y: rowMid - control / 2,
        width: trailingWidth,
        height: control
      )
      // A dictation's waveform fades out in the bottom row it was recorded in.
      frames[.waveform] = CGRect(
        x: controlLane,
        y: rowMid - metrics.waveformHeight / 2,
        width: max(0, width - controlLane - trailingLane),
        height: metrics.waveformHeight
      )
      frames[.fullScreenToggle] = CGRect(
        x: width - 10 - metrics.toggleSize,
        y: 8,
        width: metrics.toggleSize,
        height: metrics.toggleSize
      )
      height = y + metrics.rowHeight + metrics.bottomInset
    } else {
      // The field spans the space between the lanes, so the placeholder sits centered between the
      // controls, `+` or not. The trailing lane widens when send shows beside the microphone; equal
      // lanes would take that width from both sides and cut a longer placeholder short.
      let leadingLane = startsAtEdge && hasAdd == false ? metrics.textInset : controlLane
      let fieldWidth = max(0, width - leadingLane - trailingLane)
      let fieldHeight = subview(.field)?.sizeThatFits(.init(width: fieldWidth, height: nil)).height ?? 0
      height = max(metrics.collapsedHeight, fieldHeight + 24)
      // Beside several lines the controls stand at the last one, as they do under them.
      let rowMid = height - metrics.collapsedHeight / 2

      frames[.field] = CGRect(x: leadingLane, y: (height - fieldHeight) / 2, width: fieldWidth, height: fieldHeight)
      frames[.add] = CGRect(x: metrics.controlInset, y: rowMid - control / 2, width: control, height: control)
      frames[.trailing] = CGRect(
        x: width - metrics.controlInset - trailingWidth,
        y: rowMid - control / 2,
        width: trailingWidth,
        height: control
      )
      frames[.waveform] = CGRect(
        x: controlLane,
        y: rowMid - metrics.waveformHeight / 2,
        width: max(0, width - controlLane - trailingLane),
        height: metrics.waveformHeight
      )
      // Hidden while collapsed; parked where they appear so they fade in without travelling.
      let accessoriesX = hasAdd ? metrics.controlInset + control + 2 : metrics.textInset - 6
      frames[.accessories] = CGRect(
        x: accessoriesX,
        y: rowMid - metrics.rowHeight / 2,
        width: max(0, width - accessoriesX - controlLane),
        height: metrics.rowHeight
      )
      frames[.header] = CGRect(x: metrics.textInset, y: 0, width: width - metrics.textInset * 2, height: 0)
      frames[.fullScreenToggle] = CGRect(x: width - 10 - metrics.toggleSize, y: 8, width: metrics.toggleSize, height: metrics.toggleSize)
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

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.chatTheme) private var chatTheme
  @Environment(\.promptInputQuestion) private var questionStore

  private var cornerRadius: CGFloat { chatTheme.composer.metrics.surfaceCornerRadius }
  private let bottomInset: CGFloat = 4

  /// The resting pill sits this much further in from each side; it widens when it opens.
  private let compactInset: CGFloat = 12

  @State private var fieldIsExpanded = false
  @State private var surfaceFocusRequest = 0

  /// The field reports itself open a frame late; a question opens it in the same frame, so the
  /// question never lays out at the resting width.
  private var isExpanded: Bool {
    fieldIsExpanded || questionStore.activeRequest != nil
  }

  /// A plain rounded rectangle, not a `ConcentricRectangle`: pressed, the interactive glass draws
  /// its highlight in a concentric shape resolved with rounder corners, a second surface inside
  /// the glass.
  private var surfaceShape: RoundedRectangle {
    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
  }

  /// At rest, attachments peek out from behind the composer's top edge.
  private var showsPeek: Bool {
    chatTheme.composer.fill == nil && configuration.attachments.wrappedValue.isEmpty == false && isExpanded == false
  }

  /// The field on the composer's glass. On iOS the glass comes from UIKit: pressed, SwiftUI's
  /// interactive glass keeps part of its glow after the finger lifts, then drops it in one frame,
  /// a flash just as the composer finishes opening. UIKit's fades out.
  @ViewBuilder
  private func surface(_ field: some View) -> some View {
    if let fill = chatTheme.composer.fill {
      field
        .clipShape(surfaceShape)
        .background(fill, in: surfaceShape)
    } else {
      glass(field)
    }
  }

  @ViewBuilder
  private func glass(_ field: some View) -> some View {
    #if os(iOS)
    field
      .clipShape(surfaceShape)
      .background {
        PromptInputGlassSurface(
          tint: chatTheme.composer.surfaceTint,
          isInteractive: chatTheme.composer.surfaceIsInteractive,
          cornerRadius: cornerRadius
        ) {
          surfaceFocusRequest += 1
        }
      }
      .background { surfaceShadow }
    #else
    // Still under the pointer: a click in a text area places the caret, it doesn't press the glass.
    field
      .clipShape(surfaceShape)
      .glassEffect(PromptInputSurface.glass(theme: chatTheme, interactive: false), in: surfaceShape)
      .shadow(color: .black.opacity(0.1), radius: 10, x: 0, y: 0)
    #endif
  }

  #if os(iOS)
  /// Drawn behind the glass rather than with `shadow` around it, which holds UIKit's press glow on
  /// and then drops it in one frame, like SwiftUI's. Only outside the glass, which would show it.
  private var surfaceShadow: some View {
    surfaceShape
      .fill(.black)
      .shadow(color: .black.opacity(0.1), radius: 10, x: 0, y: 0)
      .mask {
        ZStack {
          Rectangle().padding(-40)
          surfaceShape.blendMode(.destinationOut)
        }
        .compositingGroup()
      }
  }
  #endif

  var body: some View {
    surface(PromptInputField(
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
    .environment(\.promptInputSurfaceFocusRequest, chatTheme.composer.fill == nil ? surfaceFocusRequest : nil)
    .onPreferenceChange(PromptInputExpandedKey.self) { fieldIsExpanded = $0 })
    // Behind the glass, over the conversation, framed like the surface.
    .background(alignment: .topLeading) {
      if chatTheme.composer.fill == nil {
        PromptInputAttachmentPeek(
          attachments: configuration.attachments.wrappedValue,
          isHidden: isExpanded,
          onTap: { surfaceFocusRequest += 1 }
        )
      }
    }
    .padding(.horizontal, isExpanded || chatTheme.composer.fill != nil ? 0 : compactInset)
    .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: isExpanded)
    // Out here, so the glass grows and shrinks with the question rather than snapping to its size.
    .animation(reduceMotion ? nil : .smooth(duration: 0.4), value: questionStore.activeRequest?.id)
    .padding(.bottom, bottomInset)
    .promptInputDictationPrompt()
    // The bar keeps room above the composer for the cards, so accessories and the scroll-to-latest
    // arrow ride above them and the conversation's last line clears them.
    .padding(.top, showsPeek ? PromptInputAttachmentPeekLayout.reservedHeight : 0)
    .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: showsPeek)
    .sensoryFeedback(.impact(weight: .light), trigger: configuration.attachments.wrappedValue.count) { old, new in
      new > old
    }
  }
}

public struct PromptInput: View {
  @Binding public var text: String
  public var status: ChatStatus
  public var placeholder: String
  @Binding public var attachments: [PromptInputAttachment]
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
    attachments: Binding<[PromptInputAttachment]> = .constant([]),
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
    self._attachments = attachments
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
    attachments: Binding<[PromptInputAttachment]> = .constant([]),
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
      attachments: $attachments,
      editing: editing,
      expandedBottomBar: expandedBottomBar,
      focusRequestID: focusRequestID,
      onPasteImages: onPasteImages,
      onSend: onSend,
      onStop: onStop
    ))
  }
}

private struct PromptInputSendLabelKey: EnvironmentKey {
  static let defaultValue: String? = nil
}

extension EnvironmentValues {
  var promptInputSendLabel: String? {
    get { self[PromptInputSendLabelKey.self] }
    set { self[PromptInputSendLabelKey.self] = newValue }
  }
}

private struct PromptInputOpensKey: EnvironmentKey {
  static var defaultValue: (@MainActor () -> Void)? { nil }
}

extension EnvironmentValues {
  /// Opens the larger composer this one stands for.
  var promptInputOpens: (@MainActor () -> Void)? {
    get { self[PromptInputOpensKey.self] }
    set { self[PromptInputOpensKey.self] = newValue }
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
  /// A word on the composer's send button in place of its arrow, for a message that does something of
  /// its own, such as Open. `nil` is the arrow. The keyboard stays up for the action to put away, so a
  /// sheet the action closes leaves together with it.
  func promptInputSendLabel(_ label: String?) -> some View {
    environment(\.promptInputSendLabel, label)
  }

  /// Keeps the composer in one row, its draft on one line, for a field that stands for a larger composer somewhere else,
  /// such as in a sheet. A tap on the row calls `action`, which opens that one; nothing is typed here. The microphone
  /// and send work in place: `onSend` gets the draft, typed or said.
  func promptInputOpens(_ action: @escaping @MainActor () -> Void) -> some View {
    environment(\.promptInputOpens, action)
  }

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

  /// The composer under `content`, a conversation. Given `attachments`, an assistant message's menu
  /// offers Cite: the composer takes a comment on the message's words and attaches both as a quote,
  /// and tapping an attached quote edits its comment. A host's own `assistantMessageOnCite` inside
  /// takes Cite over.
  func chatComposer(
    text: Binding<String>,
    status: ChatStatus,
    placeholder: String = "Message",
    attachments: Binding<[PromptInputAttachment]>? = nil,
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
    attachments: Binding<[PromptInputAttachment]>? = nil,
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
    attachments: Binding<[PromptInputAttachment]>? = nil,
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
    attachments: Binding<[PromptInputAttachment]>? = nil,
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
  /// Nil when the host keeps no attachments: then there is nowhere to cite to.
  let attachments: Binding<[PromptInputAttachment]>?
  let editing: PromptInputEditingContext?
  let focusRequestID: Binding<Int>?
  let onPasteImages: (([PlatformImage]) -> Void)?
  var height: Binding<CGFloat>?
  let showsScrollToLatestButton: Bool
  let onSend: (String) -> Void
  let onStop: () -> Void
  let expandedBottomBar: AnyView?

  @Environment(\.promptInputAccessories) private var accessories
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  @State private var measuredHeight: CGFloat = 0
  @State private var isAtLatestForScrollButton: Bool = true
  @State private var scrollToLatestRequest: Int = 0
  /// The accessory whose panel is open, if any.
  @State private var expandedAccessoryID: UUID?
  /// Holding the microphone, "Release to send" takes the scroll-to-latest arrow's place.
  @State private var isHoldingToDictate = false
  /// The latest Cite on a message in the conversation, for the composer to take up.
  @State private var citeRequest: PromptInputCiteRequest?

  /// The composer's own height, under the accessories' row in the bar.
  @State private var promptInputHeight: CGFloat = 0

  private var accessoryIsExpanded: Bool { expandedAccessoryID != nil }

  /// The bar's padding around its stack, and the gap between the accessories' row and the composer.
  private static let barPadding: CGFloat = 8
  private static let stackSpacing: CGFloat = 8

  /// Room for the accessories' pills, if there are any, above the composer. The pills themselves are drawn over
  /// the bar (`accessoryLayer`), not in it.
  private var composerStack: some View {
    VStack(spacing: Self.stackSpacing) {
      if accessories.isEmpty == false {
        Color.clear
          .frame(height: PromptInputAccessoryRow.pillHeight)
          .accessibilityHidden(true)
      }
      PromptInput(
        text: $text,
        status: status,
        placeholder: placeholder,
        attachments: attachments ?? .constant([]),
        editing: editing,
        focusRequestID: focusRequestID,
        onPasteImages: onPasteImages,
        onSend: onSend,
        onStop: onStop,
        expandedBottomBar: expandedBottomBar
      )
      .environment(\.promptInputCiteRequest, citeRequest)
      .onGeometryChange(for: CGFloat.self, of: \.size.height) { promptInputHeight = $0 }
      // Opening the composer folds the accessory's panel away.
      .onPreferenceChange(PromptInputExpandedKey.self) { composerIsOpen in
        if composerIsOpen { collapseAccessory() }
      }
      .onPreferenceChange(PromptInputDictationPromptKey.self) { prompt in
        isHoldingToDictate = prompt != nil
      }
    }
    .animation(.smooth(duration: 0.3), value: accessories.map(\.id))
    .onChange(of: accessories.map(\.id)) { _, ids in
      if let expandedAccessoryID, ids.contains(expandedAccessoryID) == false {
        self.expandedAccessoryID = nil
      }
    }
  }

  /// The accessories' pills, over the room the bar keeps for them. They are drawn over the bar rather than in it:
  /// the bar takes touches only inside its own frame, and a pill's panel grows up out of it over the conversation,
  /// where its rows still need to take taps.
  private var accessoryLayer: some View {
    Group {
      if accessories.isEmpty == false {
        PromptInputAccessoryRow(accessories: accessories, expandedID: $expandedAccessoryID)
          .padding(.horizontal, 12)
          #if !os(iOS)
          .frame(maxWidth: conversationColumnWidth)
          #endif
          .padding(.bottom, Self.barPadding + promptInputHeight + Self.stackSpacing)
          .transition(.opacity.combined(with: .scale(scale: 0.8, anchor: .bottom)))
      }
    }
    .animation(.smooth(duration: 0.3), value: accessories.map(\.id))
  }

  /// While the accessory's panel is open, a tap on the conversation only folds it away.
  private var accessoryDismissLayer: some View {
    Group {
      if accessoryIsExpanded {
        Color.clear
          .contentShape(.rect)
          .onTapGesture { collapseAccessory() }
          .accessibilityHidden(true)
      }
    }
  }

  private func collapseAccessory() {
    guard accessoryIsExpanded else { return }
    withAnimation(reduceMotion ? nil : .smooth(duration: 0.35)) { expandedAccessoryID = nil }
  }

  func body(content: Content) -> some View {
    let resolvedHeight = height?.wrappedValue ?? measuredHeight
    // Keep placement deterministic: a fixed gap above the composer.
    // (Smaller = closer to the prompt input.)
    let scrollButtonGapAboveComposer: CGFloat = 6
    let scrollButtonBottomPadding = max(0, resolvedHeight + scrollButtonGapAboveComposer)

    #if os(iOS)
    citing(content)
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
      .overlay { accessoryDismissLayer }
      .safeAreaBar(edge: .bottom) {
        composerStack
          .padding(.horizontal, 12)
          .padding(.vertical, Self.barPadding)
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
      .overlay(alignment: .bottom) { accessoryLayer }
      .overlay(alignment: .bottom) {
        if showsScrollToLatestButton, isAtLatestForScrollButton == false, accessoryIsExpanded == false, isHoldingToDictate == false {
          Button {
            scrollToLatestRequest += 1
          } label: {
            Image(systemName: "arrow.down")
              .font(.system(size: 13, weight: .semibold))
              .frame(width: 32, height: 32)
              .glassEffect(PromptInputSurface.glass(theme: chatTheme), in: .circle)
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
      .animation(.easeInOut(duration: 0.2), value: isHoldingToDictate)
    #else
    citing(content)
      // `safeAreaInset` reserves the bar's height in the scroll view's bottom content inset;
      // `conversationBottomOverlayHeight` on top of it would reserve it twice.
      .conversationShowsScrollToLatestButton(showsScrollToLatestButton)
      .conversationScrollToLatestRequest($scrollToLatestRequest)
      .onPreferenceChange(ConversationIsAtLatestForScrollButtonPreferenceKey.self) { newValue in
        isAtLatestForScrollButton = newValue
      }
      .overlay { accessoryDismissLayer }
      .safeAreaInset(edge: .bottom) {
        composerStack
          .padding(.horizontal, 12)
          .padding(.top, Self.barPadding)
          .padding(.bottom, Self.barPadding)
          // In the conversation's column, centered in a wide window.
          .frame(maxWidth: conversationColumnWidth)
          .frame(maxWidth: .infinity)
          .onGeometryChange(for: CGFloat.self, of: \.size.height) { updateMeasuredHeight($0) }
      }
      .overlay(alignment: .bottom) { accessoryLayer }
      .overlay(alignment: .bottom) {
        if showsScrollToLatestButton, isAtLatestForScrollButton == false, accessoryIsExpanded == false, isHoldingToDictate == false {
          Button {
            scrollToLatestRequest += 1
          } label: {
            Image(systemName: "arrow.down")
              .font(.system(size: 13, weight: .semibold))
              .frame(width: 32, height: 32)
              .glassEffect(PromptInputSurface.glass(theme: chatTheme), in: .circle)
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
      .animation(.easeInOut(duration: 0.2), value: isHoldingToDictate)
    #endif
  }

  private func updateMeasuredHeight(_ newHeight: CGFloat) {
    measuredHeight = newHeight
    height?.wrappedValue = newHeight
  }

  /// With attachments to cite into, an assistant message's Cite hands its words to the composer.
  @ViewBuilder
  private func citing(_ content: Content) -> some View {
    if attachments != nil {
      content.environment(\.assistantMessageCiteHandlers, .init(
        message: { text, messageID in
          citeRequest = PromptInputCiteRequest(quote: PromptInputQuote(
            text: PromptInputQuote.plainText(fromMarkdown: text), messageID: messageID))
        },
        selection: { text, messageID in
          // Selected words are already plain: quote them as they read.
          citeRequest = PromptInputCiteRequest(quote: PromptInputQuote(text: text, messageID: messageID))
        }
      ))
    } else {
      content
    }
  }
}

// Height measurement is handled in-place (GeometryReader) to avoid preference propagation issues across `safeAreaInset`.
