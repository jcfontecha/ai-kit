import SwiftUI
import MarkdownUI

#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// Serializes Markdown table markup into CSV or clean plain text for table copy actions.
public enum MarkdownTableSerializer {
  /// Parses a GitHub-Flavored Markdown pipe table into rows of trimmed cell strings.
  public static func parseRows(fromMarkdown markdown: String) -> [[String]] {
    let rawLines = markdown
      .split(whereSeparator: \.isNewline)
      .map { $0.trimmingCharacters(in: .whitespaces) }
      .filter { $0.isEmpty == false }

    var rows: [[String]] = []
    for line in rawLines {
      let cells = splitPipeRow(line)
      guard cells.isEmpty == false else { continue }
      if isSeparatorRow(cells) { continue }
      rows.append(cells)
    }
    return rows
  }

  /// Converts a GFM Markdown table into RFC-4180 CSV text.
  public static func csv(fromMarkdown markdown: String) -> String {
    let rows = parseRows(fromMarkdown: markdown)
    return rows.map { row in
      row.map(escapeCSVField).joined(separator: ",")
    }.joined(separator: "\n")
  }

  private static func splitPipeRow(_ line: String) -> [String] {
    var s = line
    if s.hasPrefix("|") { s.removeFirst() }
    if s.hasSuffix("|"), s.hasSuffix("\\|") == false { s.removeLast() }

    var cells: [String] = []
    var current = ""
    var escaped = false

    for ch in s {
      if escaped {
        current.append(ch)
        escaped = false
        continue
      }
      if ch == "\\" {
        escaped = true
        continue
      }
      if ch == "|" {
        cells.append(current.trimmingCharacters(in: .whitespaces))
        current = ""
        continue
      }
      current.append(ch)
    }
    cells.append(current.trimmingCharacters(in: .whitespaces))
    return cells
  }

  private static func isSeparatorRow(_ cells: [String]) -> Bool {
    cells.allSatisfy { cell in
      let stripped = cell.trimmingCharacters(in: .whitespaces)
      guard stripped.isEmpty == false else { return false }
      return stripped.allSatisfy { $0 == "-" || $0 == ":" } && stripped.contains("-")
    }
  }

  private static func escapeCSVField(_ field: String) -> String {
    let needsQuotes = field.contains(",") || field.contains("\"") || field.contains("\n") || field.contains("\r")
    guard needsQuotes else { return field }
    let escaped = field.replacingOccurrences(of: "\"", with: "\"\"")
    return "\"\(escaped)\""
  }
}

/// Diagnostics-style horizontal-rule Markdown table container with smooth horizontal scrolling,
/// edge scroll fades, and a compact copy menu (Markdown / CSV / Plain Text).
struct MarkdownTableView: View {
  let configuration: BlockConfiguration
  let showsCopyMenu: Bool

  @Environment(\.displayScale) private var displayScale

  @State private var containerWidth: CGFloat = 0
  @State private var showLeadingFade: Bool = false
  @State private var showTrailingFade: Bool = false
  @State private var didCopy: Bool = false
  @State private var copyFeedbackCount: Int = 0
  @State private var copyResetTask: Task<Void, Never>?

  var body: some View {
    let borderWidth = max(1 / max(displayScale, 1), 0.5)

    VStack(alignment: .trailing, spacing: 2) {
      ScrollView(.horizontal, showsIndicators: false) {
        configuration.label
          .fixedSize(horizontal: false, vertical: true)
          .frame(minWidth: containerWidth > 0 ? containerWidth : nil, alignment: .leading)
          .markdownTableBorderStyle(
            TableBorderStyle(.horizontalBorders, color: .aikitTableBorder, width: borderWidth)
          )
          .markdownTableBackgroundStyle(
            TableBackgroundStyle { row, _ in
              row == 0 ? Color.aikitTableHeaderBackground : Color.clear
            }
          )
      }
      .onScrollGeometryChange(for: TableScrollEdgeState.self) { geometry in
        let maxOffset = max(0, geometry.contentSize.width - geometry.containerSize.width)
        return TableScrollEdgeState(
          leading: geometry.contentOffset.x > 2,
          trailing: maxOffset - geometry.contentOffset.x > 2
        )
      } action: { _, edges in
        showLeadingFade = edges.leading
        showTrailingFade = edges.trailing
      }
      .mask {
        horizontalFadeMask
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .onGeometryChange(for: CGFloat.self) { proxy in
        proxy.size.width
      } action: { _, width in
        containerWidth = width
      }

      if showsCopyMenu {
        copyMenu
      }
    }
    .onDisappear {
      copyResetTask?.cancel()
    }
  }

  private var horizontalFadeMask: some View {
    HStack(spacing: 0) {
      if showLeadingFade {
        LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
          .frame(width: 14)
      }
      Rectangle().fill(.black)
      if showTrailingFade {
        LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
          .frame(width: 14)
      }
    }
  }

  private var copyMenu: some View {
    Menu {
      Button {
        copyTable(configuration.content.renderMarkdown())
      } label: {
        Label("Copy as Markdown", systemImage: "doc.plaintext")
      }

      Button {
        let md = configuration.content.renderMarkdown()
        copyTable(MarkdownTableSerializer.csv(fromMarkdown: md))
      } label: {
        Label("Copy as CSV", systemImage: "tablecells")
      }

      Button {
        copyTable(configuration.content.renderPlainText())
      } label: {
        Label("Copy Plain Text", systemImage: "text.alignleft")
      }
    } label: {
      HStack(spacing: 4) {
        Image(systemName: didCopy ? "checkmark" : "doc.on.doc")
          .font(.system(size: 11, weight: .medium))
        if didCopy {
          Text("Copied")
            .font(.caption2.weight(.medium))
        }
      }
      .foregroundStyle(didCopy ? Color.green : Color.secondary)
      .padding(.horizontal, 6)
      .padding(.vertical, 4)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(didCopy ? "Copied table" : "Copy table")
    #if os(iOS)
    .sensoryFeedback(.success, trigger: copyFeedbackCount)
    #endif
  }

  private func copyTable(_ value: String) {
    #if os(iOS)
    UIPasteboard.general.string = value
    #elseif os(macOS)
    let board = NSPasteboard.general
    board.clearContents()
    board.setString(value, forType: .string)
    #endif

    didCopy = true
    copyFeedbackCount += 1
    copyResetTask?.cancel()
    copyResetTask = Task { @MainActor in
      try? await Task.sleep(for: .seconds(1.4))
      guard Task.isCancelled == false else { return }
      didCopy = false
    }
  }
}

private struct TableScrollEdgeState: Equatable {
  let leading: Bool
  let trailing: Bool
}
