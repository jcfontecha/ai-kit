import SwiftUI

/// What a message's selected words can do, beyond the system's own menu items. A `nil` action is left
/// out of the menu.
struct MessageTextActions {
  /// Copies the selected words. `nil` copies them to the pasteboard.
  var copy: ((String) -> Void)?
  /// Hands the selected words to the composer as a quote.
  var cite: ((String) -> Void)?
  var regenerate: (() -> Void)?
  var edit: (() -> Void)?
}

#if os(iOS)
import UIKit

extension MessageTextStyle {
  /// The look `AssistantMarkdown` draws in, for one Dynamic Type size, Bold Text setting and color
  /// scheme.
  @MainActor
  static func resolved(
    markdown: AssistantMarkdownStyle,
    isSecondary: Bool,
    dynamicTypeSize: DynamicTypeSize,
    legibilityWeight: LegibilityWeight?,
    colorScheme: ColorScheme
  ) -> MessageTextStyle {
    let traits = UITraitCollection { traits in
      traits.preferredContentSizeCategory = UIContentSizeCategory(dynamicTypeSize)
      traits.userInterfaceStyle = colorScheme == .dark ? .dark : .light
    }
    let bodySize = UIFontMetrics(forTextStyle: .body).scaledValue(for: 17, compatibleWith: traits).rounded()
    let primary = UIColor.label.resolvedColor(with: traits)
    let secondary = UIColor.secondaryLabel.resolvedColor(with: traits)
    return MessageTextStyle(
      bodySize: bodySize,
      textColor: isSecondary ? secondary : primary,
      secondaryTextColor: secondary,
      inlineCodeBackground: colorScheme == .dark
        ? UIColor.white.withAlphaComponent(0.12)
        : UIColor.black.withAlphaComponent(0.065),
      markdown: markdown,
      boldText: legibilityWeight == .bold
    )
  }

  /// What a laid-out text depends on besides its source: sizes, colours and every spacing the theme sets.
  var layoutKey: String {
    let scale = markdown.headingScale
    return [
      "\(bodySize)", "\(boldText)", "\(textColor.hashValue)", "\(secondaryTextColor.hashValue)",
      "\(inlineCodeBackground.hashValue)", "\(markdown.lineSpacingEm)", "\(markdown.paragraphSpacingEm)",
      "\(markdown.listItemSpacingEm)", "\(scale.h1),\(scale.h2),\(scale.h3),\(scale.h4),\(scale.h5),\(scale.h6)",
    ].joined(separator: "|")
  }

  /// What a laid-out text depends on outside its own lines too: the links its references resolve to, whose
  /// definitions can sit anywhere in the message.
  static func linkKey(_ text: NSAttributedString) -> String {
    var links: [String] = []
    text.enumerateAttribute(.link, in: NSRange(location: 0, length: text.length)) { value, _, _ in
      if let value { links.append("\(value)") }
    }
    return links.joined(separator: " ")
  }
}

/// A message's Markdown as selectable text: paragraphs, headings, lists and quotes in text views
/// people can select, the rest (code, tables, rules, images) drawn by `AssistantMarkdown` as before,
/// at the same sizes and spacing.
struct SelectableMessageMarkdown: View {
  let markdown: String
  var isSecondary = false
  var style: AssistantMarkdownStyle
  var actions: MessageTextActions

  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @Environment(\.legibilityWeight) private var legibilityWeight
  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    let textStyle = MessageTextStyle.resolved(
      markdown: style,
      isSecondary: isSecondary,
      dynamicTypeSize: dynamicTypeSize,
      legibilityWeight: legibilityWeight,
      colorScheme: colorScheme
    )
    let segments = MessageTextLayout.segments(markdown: markdown, style: textStyle)
    var segmentStyle = style
    segmentStyle.contentPadding = 0

    return VStack(alignment: .leading, spacing: 0) {
      ForEach(segments.indices, id: \.self) { index in
        let segment = segments[index]
        Group {
          switch segment.content {
          case .text(let text, let insets):
            MessageTextView(
              text: text,
              contentKey: segment.source + "|" + textStyle.layoutKey + "|" + MessageTextStyle.linkKey(text),
              insets: insets,
              actions: actions
            )
          case .markdown(let source):
            AssistantMarkdown(text: source, isSecondary: isSecondary, style: segmentStyle)
              .contextMenu { blockMenu(for: segment.source) }
          }
        }
        .padding(.top, segment.spacingBefore)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(style.contentPadding)
  }

  /// Code, tables and pictures have no words to select, so a long press on one offers the message's actions for
  /// that block: an answer that is only a code block keeps Copy, Cite and Regenerate.
  @ViewBuilder
  private func blockMenu(for source: String) -> some View {
    Button("Copy") {
      if let copy = actions.copy { copy(source) } else { UIPasteboard.general.string = source }
    }
    if let cite = actions.cite {
      Button("Cite") { cite(source) }
    }
    if let regenerate = actions.regenerate {
      Button("Regenerate") { regenerate() }
    }
  }
}

/// A user's words as selectable text, sized to them like `Text`.
struct SelectableMessagePlainText: View {
  let text: String
  var actions: MessageTextActions

  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @Environment(\.legibilityWeight) private var legibilityWeight
  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    let style = MessageTextStyle.resolved(
      markdown: .init(),
      isSecondary: false,
      dynamicTypeSize: dynamicTypeSize,
      legibilityWeight: legibilityWeight,
      colorScheme: colorScheme
    )
    MessageTextView(
      text: MessageTextLayout.plainText(text, style: style),
      contentKey: text + "|" + style.layoutKey,
      hugsText: true,
      actions: actions
    )
  }
}

/// A non-editable, non-scrolling TextKit 2 text view: a long press selects words, with Copy, the
/// message's own actions and the system's items in the edit menu; a link opens on a tap through
/// SwiftUI's `openURL`; a plain tap does nothing; scrolling passes through to the conversation.
struct MessageTextView: UIViewRepresentable {
  let text: NSAttributedString
  /// Changes when `text` would lay out differently. The view keeps its text, and the reader's
  /// selection, while it stays the same.
  let contentKey: String
  var insets = MessageTextInsets()
  /// Sizes the view to its longest line rather than to the width offered, as a bubble's text.
  var hugsText = false
  var actions: MessageTextActions

  func makeCoordinator() -> Coordinator { Coordinator() }

  func makeUIView(context: Context) -> SelectableMessageTextView {
    // The designated initializer, TextKit 2 by default (nothing here reads `layoutManager`, which
    // would switch it to TextKit 1). `init(usingTextLayoutManager:)` is a class factory that, on a
    // Swift subclass, skips the subclass's stored properties: `quoteBars` was garbage and the first
    // update crashed.
    let view = SelectableMessageTextView(frame: .zero)
    view.delegate = context.coordinator
    view.isEditable = false
    view.isSelectable = true
    view.isScrollEnabled = false
    view.backgroundColor = .clear
    view.textContainerInset = .zero
    view.textContainer.lineFragmentPadding = 0
    view.textContainer.widthTracksTextView = true
    view.dataDetectorTypes = []
    view.adjustsFontForContentSizeCategory = false
    view.textDragInteraction?.isEnabled = false
    view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    view.setContentHuggingPriority(.defaultLow, for: .horizontal)
    return view
  }

  func updateUIView(_ view: SelectableMessageTextView, context: Context) {
    let coordinator = context.coordinator
    coordinator.actions = actions
    coordinator.openURL = context.environment.openURL
    view.copyHandler = actions.copy

    let colorScheme = context.environment.colorScheme
    view.overrideUserInterfaceStyle = colorScheme == .dark ? .dark : .light
    let link = UIColor(Color(Color.accentColor.resolve(in: context.environment)))
    view.linkTextAttributes = [.foregroundColor: link]
    view.quoteBarColor = colorScheme == .dark
      ? UIColor.white.withAlphaComponent(0.26)
      : UIColor.black.withAlphaComponent(0.22)

    let containerInset = UIEdgeInsets(top: insets.top, left: 0, bottom: insets.bottom, right: 0)
    if view.textContainerInset != containerInset {
      view.textContainerInset = containerInset
    }
    if coordinator.contentKey != contentKey {
      coordinator.contentKey = contentKey
      view.replaceText(text)
    }
    view.accessibilityCustomActions = coordinator.accessibilityActions(for: view)
  }

  func sizeThatFits(_ proposal: ProposedViewSize, uiView view: SelectableMessageTextView, context: Context) -> CGSize? {
    let offered = proposal.width ?? .greatestFiniteMagnitude
    guard offered.isFinite, offered > 0 else {
      let natural = view.attributedText.boundingRect(
        with: CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude),
        options: [.usesLineFragmentOrigin, .usesFontLeading],
        context: nil
      )
      let width = ceil(natural.width) + 1
      return CGSize(width: width, height: view.fittingHeight(width: width))
    }
    var width = offered
    if hugsText {
      let used = view.attributedText.boundingRect(
        with: CGSize(width: offered, height: .greatestFiniteMagnitude),
        options: [.usesLineFragmentOrigin, .usesFontLeading],
        context: nil
      )
      width = min(offered, ceil(used.width) + 1)
    }
    return CGSize(width: width, height: view.fittingHeight(width: width))
  }

  @MainActor
  final class Coordinator: NSObject, UITextViewDelegate {
    var contentKey: String?
    var actions = MessageTextActions()
    var openURL: OpenURLAction?

    func textView(
      _ textView: UITextView,
      editMenuForTextIn range: NSRange,
      suggestedActions: [UIMenuElement]
    ) -> UIMenu? {
      let selected = MessageTextLayout.readableText(textView.attributedText, range: range)
      var extra: [UIMenuElement] = []
      if let cite = actions.cite, selected.isEmpty == false {
        extra.append(UIAction(title: String(localized: "Cite")) { [weak textView] _ in
          cite(selected)
          (textView as? SelectableMessageTextView)?.clearSelection()
        })
      }
      if let regenerate = actions.regenerate {
        extra.append(UIAction(title: String(localized: "Regenerate")) { [weak textView] _ in
          (textView as? SelectableMessageTextView)?.clearSelection()
          regenerate()
        })
      }
      if let edit = actions.edit {
        extra.append(UIAction(title: String(localized: "Edit")) { [weak textView] _ in
          (textView as? SelectableMessageTextView)?.clearSelection()
          edit()
        })
      }
      guard extra.isEmpty == false else { return nil }

      var elements = suggestedActions
      let own = UIMenu(options: .displayInline, children: extra)
      if let index = elements.firstIndex(where: { ($0 as? UIMenu)?.identifier == .standardEdit }) {
        elements.insert(own, at: index + 1)
      } else {
        elements.insert(own, at: 0)
      }
      return UIMenu(children: elements)
    }

    func textView(
      _ textView: UITextView,
      primaryActionFor textItem: UITextItem,
      defaultAction: UIAction
    ) -> UIAction? {
      guard case .link(let url) = textItem.content, let openURL else { return defaultAction }
      return UIAction { _ in openURL(url) }
    }

    /// VoiceOver can't select words: the same actions, on the whole text.
    func accessibilityActions(for view: SelectableMessageTextView) -> [UIAccessibilityCustomAction] {
      var result: [UIAccessibilityCustomAction] = []
      result.append(UIAccessibilityCustomAction(name: String(localized: "Copy")) { [weak view] _ in
        guard let view else { return false }
        view.copyAll()
        return true
      })
      if let cite = actions.cite {
        result.append(UIAccessibilityCustomAction(name: String(localized: "Cite")) { [weak view] _ in
          guard let view else { return false }
          cite(view.readableText)
          return true
        })
      }
      if let regenerate = actions.regenerate {
        result.append(UIAccessibilityCustomAction(name: String(localized: "Regenerate")) { _ in
          regenerate()
          return true
        })
      }
      if let edit = actions.edit {
        result.append(UIAccessibilityCustomAction(name: String(localized: "Edit")) { _ in
          edit()
          return true
        })
      }
      return result
    }
  }
}

/// The text view behind `MessageTextView`: copies readable words (list markers as `• `, no tabs),
/// keeps one selection on screen at a time, and draws block quote bars.
final class SelectableMessageTextView: UITextView {
  var copyHandler: ((String) -> Void)?
  var quoteBarColor: UIColor = .separator {
    didSet { quoteBars.forEach { $0.backgroundColor = quoteBarColor.cgColor } }
  }

  private var quoteBars: [CALayer] = []
  private var laidOutQuoteBarsWidth: CGFloat = -1

  var readableText: String {
    MessageTextLayout.readableText(attributedText, range: NSRange(location: 0, length: attributedText.length))
  }

  /// Replaces the text, keeping the reader's selection when it still fits: a streaming answer grows
  /// under it.
  func replaceText(_ text: NSAttributedString) {
    let selection = selectedRange
    let wasSelecting = isFirstResponder && selection.length > 0
    attributedText = text
    if wasSelecting, NSMaxRange(selection) <= text.length {
      selectedRange = selection
    }
    laidOutQuoteBarsWidth = -1
    invalidateIntrinsicContentSize()
    setNeedsLayout()
  }

  func fittingHeight(width: CGFloat) -> CGFloat {
    ceil(sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height)
  }

  func clearSelection() {
    selectedRange = NSRange(location: 0, length: 0)
    _ = resignFirstResponder()
  }

  func copyAll() {
    write(readableText)
  }

  override func copy(_ sender: Any?) {
    let text = MessageTextLayout.readableText(attributedText, range: selectedRange)
    guard text.isEmpty == false else { return }
    write(text)
  }

  private func write(_ text: String) {
    if let copyHandler {
      copyHandler(text)
    } else {
      UIPasteboard.general.string = text
    }
  }

  override func resignFirstResponder() -> Bool {
    let resigned = super.resignFirstResponder()
    if resigned, selectedRange.length > 0 {
      // Another message's selection, or the composer, took over: this one's highlight goes.
      selectedRange = NSRange(location: 0, length: 0)
    }
    return resigned
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    if bounds.width != laidOutQuoteBarsWidth {
      laidOutQuoteBarsWidth = bounds.width
      layoutQuoteBars()
    }
  }

  /// One bar per block quote, from its first line's top to its last line's bottom, 1 pt beyond each
  /// as `AssistantMarkdown` pads them.
  private func layoutQuoteBars() {
    var frames: [CGRect] = []
    if let layoutManager = textLayoutManager, let content = layoutManager.textContentManager {
      layoutManager.ensureLayout(for: layoutManager.documentRange)
      let full = NSRange(location: 0, length: attributedText.length)
      var open: [CGFloat: (minY: CGFloat, maxY: CGFloat)] = [:]

      func close(keeping kept: Set<CGFloat>) {
        for (x, span) in open where kept.contains(x) == false {
          frames.append(CGRect(
            x: x,
            y: span.minY - 1,
            width: MessageTextStyle.quoteBarWidth,
            height: span.maxY - span.minY + 2
          ))
          open[x] = nil
        }
      }

      attributedText.enumerateAttribute(.aikitQuoteBars, in: full) { value, range, _ in
        let bars = Set((value as? [CGFloat]) ?? [])
        close(keeping: bars)
        guard bars.isEmpty == false,
              let start = content.location(content.documentRange.location, offsetBy: range.location),
              let end = content.location(start, offsetBy: range.length),
              let textRange = NSTextRange(location: start, end: end)
        else { return }
        var minY = CGFloat.greatestFiniteMagnitude
        var maxY = -CGFloat.greatestFiniteMagnitude
        layoutManager.enumerateTextSegments(in: textRange, type: .standard, options: []) { _, frame, _, _ in
          minY = min(minY, frame.minY)
          maxY = max(maxY, frame.maxY)
          return true
        }
        guard minY <= maxY else { return }
        for x in bars {
          let span = open[x] ?? (minY, maxY)
          open[x] = (min(span.minY, minY), max(span.maxY, maxY))
        }
      }
      close(keeping: [])
    }

    while quoteBars.count < frames.count {
      let bar = CALayer()
      bar.cornerRadius = MessageTextStyle.quoteBarWidth / 2
      bar.cornerCurve = .continuous
      bar.backgroundColor = quoteBarColor.cgColor
      layer.addSublayer(bar)
      quoteBars.append(bar)
    }
    while quoteBars.count > frames.count {
      quoteBars.removeLast().removeFromSuperlayer()
    }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    for (bar, frame) in zip(quoteBars, frames) {
      bar.frame = frame.offsetBy(dx: textContainerInset.left, dy: textContainerInset.top)
    }
    CATransaction.commit()
  }
}
#endif
