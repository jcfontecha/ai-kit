#if os(macOS)
import AppKit
import SwiftUI
import XCTest

@testable import AIKitElements

/// The Mac composer's field on its real window: what's typed stays in view, on a Mac whose scroll bars always show.
@MainActor
final class PromptInputMacTextViewTests: XCTestCase {
  @Observable
  final class Draft {
    var text = ""
  }

  /// A chat in a side column.
  private struct Chat: View {
    @Bindable var draft: Draft

    var body: some View {
      Conversation(messages: [], status: .ready)
        .chatComposer(text: $draft.text, status: .ready, onSend: { _ in }, onStop: {}) { Text("Claude Code") }
    }
  }

  private struct Field {
    let window: NSWindow
    let host: NSHostingController<Chat>
    let scrollView: NSScrollView
    let textView: NSTextView

    /// Types as the keyboard does, a character at a time, laying the window out after each.
    @MainActor
    func type(_ string: String) {
      for character in string {
        textView.insertText(String(character), replacementRange: textView.selectedRange())
        settle(for: 0.002)
      }
      settle(for: 0.6)
    }

    /// Lets the composer's height animation go on for `seconds`, then lays the window out.
    @MainActor
    func settle(for seconds: TimeInterval = 0.6) {
      RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds))
      window.contentView?.layoutSubtreeIfNeeded()
    }

    /// How far the last character's right edge and the text's bottom reach past what the field shows.
    @MainActor
    var hidden: CGSize {
      guard let layout = textView.textLayoutManager else { return CGSize(width: -1, height: -1) }
      layout.ensureLayout(for: layout.documentRange)
      var right: CGFloat = 0
      var bottom: CGFloat = 0
      layout.enumerateTextLayoutFragments(from: layout.documentRange.location, options: [.ensuresLayout]) { fragment in
        for line in fragment.textLineFragments {
          right = max(right, fragment.layoutFragmentFrame.minX + line.typographicBounds.maxX)
        }
        bottom = max(bottom, fragment.layoutFragmentFrame.maxY)
        return true
      }
      let shown = scrollView.contentView.bounds
      return CGSize(width: max(0, right - shown.width), height: max(0, bottom - shown.height))
    }
  }

  private func field(width: CGFloat = 320) throws -> Field {
    let window = NSWindow(contentRect: .init(x: 0, y: 0, width: width, height: 480), styleMask: [.titled],
                          backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let host = NSHostingController(rootView: Chat(draft: Draft()))
    host.sizingOptions = []
    window.contentViewController = host
    window.setContentSize(.init(width: width, height: 480))
    host.view.layoutSubtreeIfNeeded()
    let textView = try XCTUnwrap(Self.textView(in: host.view))
    let scrollView = try XCTUnwrap(textView.enclosingScrollView)
    // Scroll bars that always show, as with a mouse plugged in.
    scrollView.scrollerStyle = .legacy
    let field = Field(window: window, host: host, scrollView: scrollView, textView: textView)
    field.settle()
    return field
  }

  private static func textView(in view: NSView) -> NSTextView? {
    if let textView = view as? NSTextView { return textView }
    return view.subviews.lazy.compactMap { Self.textView(in: $0) }.first
  }

  func testAnEmptyFieldHasNothingToScroll() throws {
    let field = try field()
    XCTAssertEqual(field.textView.frame.height, field.scrollView.contentView.bounds.height)
    XCTAssertEqual(field.scrollView.verticalScroller?.isHidden, true)
  }

  func testTheFieldGrowsWithTheTextAndShowsWholeLines() throws {
    let field = try field()
    let oneLine = field.scrollView.frame.height
    field.type("Cut the intro down to fifteen seconds and then put the product shot over the second sentence, then keep going")
    XCTAssertGreaterThanOrEqual(field.scrollView.frame.height, oneLine * 2)
    XCTAssertEqual(field.hidden, .zero)
    XCTAssertEqual(field.textView.frame.size, field.scrollView.contentView.bounds.size)
    XCTAssertEqual(field.scrollView.verticalScroller?.isHidden, true)

    // A line begun is a line shown.
    let height = field.scrollView.frame.height
    field.textView.insertNewlineIgnoringFieldEditor(nil)
    field.settle(for: 0.6)
    XCTAssertEqual(field.scrollView.frame.height, height + oneLine)
  }

  /// SwiftUI asks how tall the text is at widths it doesn't give the field, which stays laid out at its own.
  func testAskingAboutAnotherWidthLeavesTheFieldAsItIs() throws {
    let field = try field()
    field.type("Cut the intro down to fifteen seconds and then put the product shot")
    let shown = field.textView.frame
    _ = field.host.sizeThatFits(in: .init(width: 420, height: 480))
    XCTAssertEqual(field.textView.frame, shown)
    XCTAssertEqual(field.hidden, .zero)
  }

  /// A pasted script scrolls, and deleting it brings the field back to one line.
  func testAPastedScriptScrollsAndGoesAgain() throws {
    let field = try field()
    let oneLine = field.scrollView.frame.height
    let script = String(repeating: "Cut the intro down to fifteen seconds and then put the product shot over it.\n", count: 400)
    field.textView.insertText(script, replacementRange: field.textView.selectedRange())
    field.settle()
    XCTAssertEqual(field.scrollView.frame.height, oneLine * 10)
    XCTAssertGreaterThan(field.textView.frame.height, oneLine * 400)
    field.textView.selectAll(nil)
    field.textView.deleteBackward(nil)
    field.settle()
    XCTAssertEqual(field.scrollView.frame.height, oneLine)
    XCTAssertEqual(field.textView.frame.height, oneLine)
    XCTAssertEqual(field.scrollView.verticalScroller?.isHidden, true)
  }

  func testPastTenLinesTheScrollBarTakesNoWidth() throws {
    let field = try field()
    field.type(String(repeating: "and then keep going for longer than it shows ", count: 14))
    let layout = try XCTUnwrap(field.textView.textLayoutManager)
    layout.ensureLayout(for: layout.documentRange)
    XCTAssertGreaterThan(field.textView.frame.height, field.scrollView.contentView.bounds.height)
    XCTAssertEqual(field.textView.frame.height, layout.usageBoundsForTextContainer.height, accuracy: 1)
    XCTAssertEqual(field.scrollView.contentView.bounds.width, field.scrollView.bounds.width)
    XCTAssertEqual(field.hidden.width, 0)
  }

  /// Kept in one row, the field takes words where it stands, grows with their lines, and opens for what goes with them.
  func testStaysInOneRowUntilSomethingGoesWithTheMessage() {
    func height(of text: String = "", isOneRow: Bool = true, hasHeader: Bool = false) -> CGFloat {
      let field = PromptInputField(text: .constant(text), status: .ready, onSend: { _ in }, onStop: {})
        .promptInputHeader(isPresent: hasHeader) { Color.clear.frame(height: 40) }
        .chatTheme(ChatTheme(composer: .init(addButton: .init(unavailableVisibility: .hidden), staysInOneRow: isOneRow)))
        .frame(width: 400)
      return NSHostingController(rootView: field).sizeThatFits(in: CGSize(width: 400, height: 1000)).height
    }
    let row = ChatTheme.ComposerTheme().metrics.collapsedHeight
    XCTAssertEqual(height(), row)
    XCTAssertEqual(height(of: "Four slides about the bus"), row)
    XCTAssertGreaterThan(height(of: String(repeating: "Four slides about the bus. ", count: 12)), row)
    XCTAssertGreaterThan(height(hasHeader: true), row + 40)
    XCTAssertGreaterThan(height(isOneRow: false), row)
  }

  /// Beside several lines, `+` and send stand at the last one.
  func testControlsStandAtTheLastLineOfOneRow() {
    let metrics = ChatTheme.ComposerTheme().metrics
    func place(fieldHeight: CGFloat) -> (height: CGFloat, add: CGRect, send: CGRect, field: CGRect) {
      var frames: [String: CGRect] = [:]
      func part(_ slot: PromptInputSlot, _ name: String, height: CGFloat) -> some View {
        Color.clear.frame(height: height)
          .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("composer")) } action: { frames[name] = $0 }
          .layoutValue(key: PromptInputSlotKey.self, value: slot)
      }
      let host = NSHostingView(rootView: PromptInputLayout(isExpanded: false, fillsHeight: false, metrics: metrics) {
        part(.field, "field", height: fieldHeight)
        part(.add, "add", height: metrics.controlSize)
        part(.trailing, "send", height: metrics.controlSize)
      }.coordinateSpace(.named("composer")).frame(width: 400))
      host.frame.size = host.fittingSize
      host.layoutSubtreeIfNeeded()
      RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
      return (host.frame.height, frames["add"] ?? .zero, frames["send"] ?? .zero, frames["field"] ?? .zero)
    }
    let one = place(fieldHeight: 17), many = place(fieldHeight: 120)
    XCTAssertEqual(one.add.midY, one.height / 2, accuracy: 0.5)
    XCTAssertEqual(many.height, 144)
    XCTAssertEqual(many.field.midY, 72, accuracy: 0.5)
    XCTAssertEqual(many.height - many.add.midY, one.height - one.add.midY, accuracy: 0.5)
    XCTAssertEqual(many.send.midY, many.add.midY, accuracy: 0.5)
  }

  func testTheCursorTakesTheThemesColor() throws {
    let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 400, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.close() }
    let field = PromptInputField(text: .constant(""), status: .ready, onSend: { _ in }, onStop: {})
      .chatTheme(ChatTheme(composer: .init(cursorColor: .red)))
    window.contentView = NSHostingView(rootView: field)
    window.contentView?.layoutSubtreeIfNeeded()
    func text(in view: NSView) -> NSTextView? { view as? NSTextView ?? view.subviews.lazy.compactMap(text).first }
    XCTAssertEqual(try XCTUnwrap(window.contentView.flatMap(text)).insertionPointColor, NSColor(Color.red))
  }
}
#endif
