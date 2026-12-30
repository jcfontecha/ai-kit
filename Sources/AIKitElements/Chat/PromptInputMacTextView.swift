#if os(macOS)
import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The Mac composer's text: an AppKit text view that grows with what's typed, up to `maxVisibleLines`,
/// then scrolls inside.
///
/// Return submits; Shift-Return and Option-Return start a new line. Escape goes to `onCancel`, and up
/// the responder chain when that doesn't take it. Images pasted or dropped on it go to `onPasteImages`
/// instead of the text.
struct PromptInputMacTextView: NSViewRepresentable {
  @Binding var text: String
  let maxVisibleLines: Int
  /// Changes when `text` is bound to a different value, such as a question's typed answer in place of
  /// the draft, so the view takes the new text even mid-edit.
  let textSource: PromptInputTextSource
  let focusRequestToken: FocusRequestToken
  /// Goes up for VoiceOver to come to the field, which doesn't take the keyboard.
  let voiceOverRequestID: Int
  let onPasteImages: (([NSImage]) -> Void)?
  let onEditingChanged: (Bool) -> Void
  /// Returns whether it took the Return. Otherwise it is a new line.
  let onSubmit: () -> Bool
  /// Escape. Returns whether it was taken.
  let onCancel: () -> Bool

  static let font = NSFont.preferredFont(forTextStyle: .body)
  static let lineHeight = ceil(NSLayoutManager().defaultLineHeight(for: font))

  func makeCoordinator() -> Coordinator {
    Coordinator(text: $text)
  }

  func makeNSView(context: Context) -> NSScrollView {
    let textView = ComposerTextView(usingTextLayoutManager: true)
    textView.isRichText = false
    textView.allowsUndo = true
    textView.drawsBackground = false
    textView.focusRingType = .none
    textView.font = Self.font
    textView.textColor = .labelColor
    textView.typingAttributes = [.font: Self.font, .foregroundColor: NSColor.labelColor]
    textView.textContainer?.lineFragmentPadding = 0
    textView.autoresizingMask = [.width]
    textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
    textView.string = text
    textView.delegate = context.coordinator

    let scrollView = ComposerScrollView()
    scrollView.drawsBackground = false
    scrollView.contentView.drawsBackground = false
    scrollView.focusRingType = .none
    scrollView.hasVerticalScroller = true
    scrollView.autohidesScrollers = true
    scrollView.documentView = textView

    context.coordinator.lastTextSource = textSource
    context.coordinator.lastVoiceOverRequestID = voiceOverRequestID
    configure(textView, context: context)
    return scrollView
  }

  func updateNSView(_ scrollView: NSScrollView, context: Context) {
    guard let textView = scrollView.documentView as? ComposerTextView else { return }
    let coordinator = context.coordinator
    coordinator.rebind($text)
    configure(textView, context: context)

    if textSource != coordinator.lastTextSource {
      coordinator.lastTextSource = textSource
      coordinator.replaceText(in: textView, with: text)
    } else if textView.string != text, textView.hasMarkedText() == false {
      // Text set from outside (sent, a dictation landing, an edit starting); the user's own typing
      // already matches.
      coordinator.replaceText(in: textView, with: text)
    }

    textView.isEditable = context.environment.isEnabled

    if focusRequestToken.shouldFocus, focusRequestToken != coordinator.lastFocusRequestToken {
      coordinator.lastFocusRequestToken = focusRequestToken
      DispatchQueue.main.async {
        guard let window = textView.window, window.firstResponder !== textView else { return }
        window.makeFirstResponder(textView)
        textView.setSelectedRange(NSRange(location: (textView.string as NSString).length, length: 0))
      }
    }

    if voiceOverRequestID != coordinator.lastVoiceOverRequestID {
      coordinator.lastVoiceOverRequestID = voiceOverRequestID
      DispatchQueue.main.async {
        guard let window = textView.window else { return }
        NSAccessibility.post(element: window, notification: .layoutChanged, userInfo: [.uiElements: [textView]])
      }
    }
  }

  func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
    guard let width = proposal.width, width.isFinite, width > 0,
          let textView = nsView.documentView as? ComposerTextView else { return nil }
    let maxHeight = Self.lineHeight * CGFloat(max(1, maxVisibleLines))
    let contentHeight = context.coordinator.measurer.height(of: textView.attributedString(), width: width, upTo: maxHeight)
    return CGSize(width: width, height: min(max(contentHeight, Self.lineHeight), maxHeight))
  }

  private func configure(_ textView: ComposerTextView, context: Context) {
    textView.onPasteImages = onPasteImages
    textView.onEditingChanged = onEditingChanged
    textView.insertionPointColor = context.environment.chatTheme.composer.cursorColor.map { NSColor($0) } ?? .textInsertionPointColor
    context.coordinator.onSubmit = onSubmit
    context.coordinator.onCancel = onCancel
  }

  @MainActor
  final class Coordinator: NSObject, NSTextViewDelegate {
    @Binding private var text: String
    var onSubmit: () -> Bool = { true }
    var onCancel: () -> Bool = { false }
    var lastFocusRequestToken = FocusRequestToken(external: 0, internal: 0)
    var lastVoiceOverRequestID = 0
    var lastTextSource: PromptInputTextSource?
    let measurer = Measurer()
    /// The field's own: text replaced from outside (a send, a question's answer) drops only its history.
    private let undoManager = UndoManager()

    init(text: Binding<String>) {
      self._text = text
    }

    func rebind(_ text: Binding<String>) {
      _text = text
    }

    func replaceText(in textView: NSTextView, with newText: String) {
      undoManager.removeAllActions()
      let selection = textView.selectedRange()
      textView.string = newText
      let length = (newText as NSString).length
      textView.setSelectedRange(NSRange(location: min(selection.location, length), length: 0))
      textView.enclosingScrollView?.invalidateIntrinsicContentSize()
    }

    func undoManager(for view: NSTextView) -> UndoManager? {
      undoManager
    }

    func textDidChange(_ notification: Notification) {
      guard let textView = notification.object as? NSTextView else { return }
      text = textView.string
      textView.enclosingScrollView?.invalidateIntrinsicContentSize()
    }

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
      switch selector {
      case #selector(NSResponder.insertNewline(_:)):
        // Return finishes an input method's composition first.
        guard textView.hasMarkedText() == false else { return false }
        if NSApp.currentEvent?.modifierFlags.contains(.shift) == true || onSubmit() == false {
          textView.insertNewlineIgnoringFieldEditor(nil)
        }
        return true
      case #selector(NSResponder.cancelOperation(_:)):
        // Unhandled, a text view's Escape offers word completions; it goes up the chain instead, to
        // a host's `onExitCommand`, without a beep when nothing there takes it either.
        if onCancel() == false {
          _ = textView.nextResponder?.tryToPerform(selector, with: nil)
        }
        return true
      default:
        return false
      }
    }
  }

  /// The height text takes at a width, laid out apart from the field. SwiftUI asks about several widths before it
  /// settles on one, and a field laid out at a width it wasn't given shows its lines cut off.
  @MainActor
  final class Measurer {
    private let storage = NSTextContentStorage()
    private let layoutManager = NSTextLayoutManager()
    private let container = NSTextContainer()

    init() {
      container.lineFragmentPadding = 0
      layoutManager.textContainer = container
      storage.addTextLayoutManager(layoutManager)
    }

    /// The text's height, or some height past `limit` when it's taller.
    func height(of text: NSAttributedString, width: CGFloat, upTo limit: CGFloat) -> CGFloat {
      container.size = CGSize(width: width, height: .greatestFiniteMagnitude)
      storage.attributedString = text
      return layoutManager.height(upTo: limit)
    }
  }

  /// Holds the text at exactly the width it shows, and scrolls only once there is more than fits.
  ///
  /// Its scroll bar lies over the text and goes away again, also on a Mac set to always show scroll bars: one with a
  /// column of its own would narrow the text and stand beside a single line.
  final class ComposerScrollView: NSScrollView {
    override var scrollerStyle: NSScroller.Style {
      get { .overlay }
      set { super.scrollerStyle = .overlay }
    }

    override func tile() {
      super.tile()
      guard let textView = documentView as? NSTextView else { return }
      let shown = contentView.bounds.size
      if textView.frame.width != shown.width {
        textView.setFrameSize(NSSize(width: shown.width, height: textView.frame.height))
      }
      // The text view rounds its height up while the composer grows or shrinks and keeps it, a point the field would
      // scroll by.
      if textView.frame.height != shown.height, let layout = textView.textLayoutManager,
         layout.height(upTo: shown.height) <= shown.height {
        textView.setFrameSize(shown)
      }
    }
  }

  final class ComposerTextView: NSTextView {
    var onPasteImages: (([NSImage]) -> Void)?
    var onEditingChanged: ((Bool) -> Void)?
    private var tookInitialFocus = false

    override func becomeFirstResponder() -> Bool {
      let became = super.becomeFirstResponder()
      if became { onEditingChanged?(true) }
      return became
    }

    override func resignFirstResponder() -> Bool {
      let resigned = super.resignFirstResponder()
      if resigned { onEditingChanged?(false) }
      return resigned
    }

    /// Opening with nothing else focused, the window types into the composer.
    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      guard tookInitialFocus == false, let window else { return }
      tookInitialFocus = true
      DispatchQueue.main.async { [weak self] in
        guard let self, isEditable, window.firstResponder === window else { return }
        window.makeFirstResponder(self)
      }
    }

    // MARK: Images

    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] {
      guard onPasteImages != nil else { return super.readablePasteboardTypes }
      return super.readablePasteboardTypes + Self.imageTypes
    }

    override var acceptableDragTypes: [NSPasteboard.PasteboardType] {
      guard onPasteImages != nil else { return super.acceptableDragTypes }
      return super.acceptableDragTypes + Self.imageTypes
    }

    override func paste(_ sender: Any?) {
      if let onPasteImages, let images = Self.images(on: .general) {
        onPasteImages(images)
        return
      }
      super.paste(sender)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
      acceptsImages(from: sender) ? .copy : super.draggingEntered(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
      acceptsImages(from: sender) ? .copy : super.draggingUpdated(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
      guard acceptsImages(from: sender), let onPasteImages, let images = Self.images(on: sender.draggingPasteboard) else {
        return super.performDragOperation(sender)
      }
      onPasteImages(images)
      return true
    }

    private static let imageTypes: [NSPasteboard.PasteboardType] = [.tiff, .png, .fileURL]
    private static let imageFileOptions: [NSPasteboard.ReadingOptionKey: Any] = [
      .urlReadingFileURLsOnly: true,
      .urlReadingContentsConformToTypes: [UTType.image.identifier],
    ]

    /// Whether a drag carries images the field takes, without decoding them on every move over it. A disabled
    /// field takes none, as it takes no paste.
    private func acceptsImages(from sender: NSDraggingInfo) -> Bool {
      guard isEditable, onPasteImages != nil else { return false }
      let pasteboard = sender.draggingPasteboard
      return pasteboard.canReadObject(forClasses: [NSURL.self], options: Self.imageFileOptions)
        || (pasteboard.availableType(from: [.string]) == nil && pasteboard.canReadObject(forClasses: [NSImage.self]))
    }

    /// Image files, or image data with no text beside it: words copied with a picture of themselves
    /// (a spreadsheet's cells, a page's selection) still paste as words.
    private static func images(on pasteboard: NSPasteboard) -> [NSImage]? {
      let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: imageFileOptions) as? [URL] ?? []
      if urls.isEmpty == false {
        let images = urls.compactMap { NSImage(contentsOf: $0) }
        return images.isEmpty ? nil : images
      }
      guard pasteboard.availableType(from: [.string]) == nil,
            let images = pasteboard.readObjects(forClasses: [NSImage.self]) as? [NSImage],
            images.isEmpty == false
      else { return nil }
      return images
    }
  }
}

private extension NSTextLayoutManager {
  /// The text's height, its last empty line included. Lays out no more than it takes to pass `limit`: a pasted script
  /// can be thousands of lines.
  func height(upTo limit: CGFloat) -> CGFloat {
    var height: CGFloat = 0
    enumerateTextLayoutFragments(from: documentRange.location, options: [.ensuresLayout, .ensuresExtraLineFragment]) {
      height = $0.layoutFragmentFrame.maxY
      return height <= limit
    }
    return ceil(height)
  }
}
#endif
