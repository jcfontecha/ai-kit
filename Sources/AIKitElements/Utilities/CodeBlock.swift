import SwiftUI

#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// Framed, syntax-highlighted code surface with language header, wrap toggle, and copy action.
///
/// Used both for Markdown fenced code blocks and expanded tool call inputs/outputs.
public struct CodeBlock: View {
  public var text: String
  public var language: String?
  public var title: String?
  public var isError: Bool
  public var showsHeader: Bool
  public var showsWrapToggle: Bool
  public var defaultWrapped: Bool
  public var maxHeight: CGFloat?

  @Environment(\.displayScale) private var displayScale
  @Environment(\.chatTheme) private var chatTheme
  @Environment(\.conversationWillResizeRow) private var willResizeRow

  @State private var isWrapped: Bool
  @State private var didCopy: Bool = false
  @State private var copyFeedbackCount: Int = 0
  @State private var copyResetTask: Task<Void, Never>?
  @State private var containerWidth: CGFloat = 0

  public init(
    _ text: String,
    language: String? = nil,
    title: String? = nil,
    isError: Bool = false,
    showsHeader: Bool = true,
    showsWrapToggle: Bool = true,
    defaultWrapped: Bool = false,
    maxHeight: CGFloat? = nil
  ) {
    self.text = text
    self.language = language
    self.title = title
    self.isError = isError
    self.showsHeader = showsHeader
    self.showsWrapToggle = showsWrapToggle
    self.defaultWrapped = defaultWrapped
    self.maxHeight = maxHeight
    self._isWrapped = State(initialValue: defaultWrapped)
  }

  public var body: some View {
    let trimmed = stripSingleTrailingNewline(text)
    let normalizedLanguage = DefaultCodeSyntaxHighlighter.normalizeLanguage(language)
    let isDiff = isError == false && normalizedLanguage == "diff"

    VStack(alignment: .leading, spacing: 0) {
      if showsHeader {
        headerBar(normalizedLanguage: normalizedLanguage)
        Rectangle()
          .fill(borderColor)
          .frame(height: 1 / max(displayScale, 1))
      }

      codeContent(trimmed: trimmed, isDiff: isDiff)
    }
    .background(surfaceColor, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    .overlay {
      RoundedRectangle(cornerRadius: 10, style: .continuous)
        .strokeBorder(borderColor, lineWidth: max(1 / max(displayScale, 1), 0.5))
    }
    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    .onGeometryChange(for: CGFloat.self) { proxy in
      proxy.size.width
    } action: { _, width in
      containerWidth = width
    }
    .onDisappear {
      copyResetTask?.cancel()
    }
  }

  // MARK: - Header

  private func headerBar(normalizedLanguage: String) -> some View {
    HStack(spacing: 6) {
      HStack(spacing: 5) {
        Image(systemName: headerIconName)
          .font(.system(size: 11, weight: .medium))
          .foregroundStyle(tintsError ? Color.red : Color.secondary)

        Text(headerLabel(normalizedLanguage: normalizedLanguage))
          .font(.system(.caption2, design: .monospaced).weight(.medium))
          .foregroundStyle(tintsError ? Color.red : Color.secondary)
          .lineLimit(1)
          .truncationMode(.middle)
      }

      Spacer(minLength: 8)

      HStack(spacing: 2) {
        if showsWrapToggle {
          Button {
            willResizeRow()
            isWrapped.toggle()
          } label: {
            Image(systemName: "text.word.spacing")
              .font(.system(size: 11, weight: .medium))
              .foregroundStyle(isWrapped ? Color.primary : Color.secondary)
              .frame(width: 24, height: 22)
              .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                  .fill(isWrapped ? Color.primary.opacity(0.08) : Color.clear)
              )
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .accessibilityLabel(isWrapped ? "Disable line wrapping" : "Wrap lines")
        }

        Button {
          copyToPasteboard(text)
          didCopy = true
          copyFeedbackCount += 1
          copyResetTask?.cancel()
          copyResetTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.4))
            guard Task.isCancelled == false else { return }
            didCopy = false
          }
        } label: {
          Image(systemName: didCopy ? "checkmark" : "doc.on.doc")
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(didCopy ? Color.green : Color.secondary)
            .frame(width: 24, height: 22)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(didCopy ? "Copied code" : "Copy code")
        #if os(iOS)
        .sensoryFeedback(.success, trigger: copyFeedbackCount)
        #endif
      }
    }
    .padding(.leading, 10)
    .padding(.trailing, 6)
    .padding(.vertical, 5)
    .background(headerBackgroundColor)
  }

  // MARK: - Body

  @ViewBuilder
  private func codeContent(trimmed: String, isDiff: Bool) -> some View {
    if let maxHeight {
      ScrollView(.vertical) {
        codeAxisView(trimmed: trimmed, isDiff: isDiff)
      }
      .frame(maxHeight: maxHeight)
    } else {
      codeAxisView(trimmed: trimmed, isDiff: isDiff)
    }
  }

  @ViewBuilder
  private func codeAxisView(trimmed: String, isDiff: Bool) -> some View {
    if isWrapped {
      renderedCode(trimmed: trimmed, isDiff: isDiff)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    } else {
      ScrollView(.horizontal, showsIndicators: false) {
        renderedCode(trimmed: trimmed, isDiff: isDiff)
          .fixedSize(horizontal: true, vertical: true)
          .frame(minWidth: containerWidth > 0 ? containerWidth : nil, alignment: .leading)
      }
    }
  }

  @ViewBuilder
  private func renderedCode(trimmed: String, isDiff: Bool) -> some View {
    if isDiff {
      diffBody(trimmed)
    } else if isError {
      Text(trimmed)
        .font(.system(.footnote, design: .monospaced))
        .lineSpacing(3.5)
        .foregroundStyle(tintsError ? Color.red : Color.primary)
        .textSelection(.enabled)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    } else {
      DefaultCodeSyntaxHighlighter()
        .highlightCode(trimmed, language: language)
        .font(.system(.footnote, design: .monospaced))
        .lineSpacing(3.5)
        .textSelection(.enabled)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }
  }

  private func diffBody(_ content: String) -> some View {
    let lines = DefaultCodeSyntaxHighlighter.classifyDiffLines(content)
    return VStack(alignment: .leading, spacing: 0) {
      ForEach(Array(lines.enumerated()), id: \.offset) { _, entry in
        let style = diffLineStyle(entry.kind)
        HStack(spacing: 0) {
          Text(entry.line.isEmpty ? " " : entry.line)
            .font(.system(.footnote, design: .monospaced))
            .foregroundStyle(style.foreground)
          Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 2)
        .background(style.background, in: Rectangle())
      }
    }
    .frame(minWidth: containerWidth > 0 ? containerWidth : nil, alignment: .leading)
    .textSelection(.enabled)
    .padding(.vertical, 7)
  }

  private func diffLineStyle(_ kind: DiffLineKind) -> (foreground: Color, background: Color) {
    switch kind {
    case .header:
      return (.secondary, .clear)
    case .hunk:
      return (.aikitDiffHunkForeground, Color.aikitDiffHunkForeground.opacity(0.08))
    case .added:
      return (.aikitDiffAddedForeground, .aikitDiffAddedBackground)
    case .removed:
      return (.aikitDiffRemovedForeground, .aikitDiffRemovedBackground)
    case .context:
      return (DefaultCodeSyntaxHighlighter.Palette.standard.plain, .clear)
    }
  }

  // MARK: - Helpers

  private func stripSingleTrailingNewline(_ value: String) -> String {
    if value.hasSuffix("\r\n") {
      return String(value.dropLast())
    }
    if value.hasSuffix("\n") || value.hasSuffix("\r") {
      return String(value.dropLast())
    }
    return value
  }

  private var headerIconName: String {
    if isError { return "exclamationmark.triangle" }
    return DefaultCodeSyntaxHighlighter.iconName(forLanguage: language)
  }

  private func headerLabel(normalizedLanguage: String) -> String {
    if let title, title.isEmpty == false {
      return title
    }
    if isError, normalizedLanguage.isEmpty {
      return "error"
    }
    return DefaultCodeSyntaxHighlighter.displayLanguageName(language)
  }

  /// An error is red unless the theme draws tool failures in their usual colors; its warning header stays.
  private var tintsError: Bool {
    isError && chatTheme.tool.failureStyle == .destructive
  }

  private var surfaceColor: Color {
    tintsError ? .aikitCodeErrorSurface : .aikitCodeSurface
  }

  private var headerBackgroundColor: Color {
    tintsError ? .aikitCodeErrorSurface : .aikitCodeHeaderSurface
  }

  private var borderColor: Color {
    tintsError ? .aikitCodeErrorBorder : .aikitCodeBorder
  }
}

private func copyToPasteboard(_ text: String) {
  #if os(iOS)
  UIPasteboard.general.string = text
  #elseif os(macOS)
  let board = NSPasteboard.general
  board.clearContents()
  board.setString(text, forType: .string)
  #endif
}
