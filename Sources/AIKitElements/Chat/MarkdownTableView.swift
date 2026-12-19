import SwiftUI
import MarkdownUI

#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// Diagnostics-style horizontal-rule Markdown table container with smooth horizontal scrolling,
/// edge scroll fades, and a compact Markdown copy action.
struct MarkdownTableView: View {
  let configuration: BlockConfiguration
  let showsCopyButton: Bool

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
        tableLabel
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

      if showsCopyButton {
        copyButton
      }
    }
    .onDisappear {
      copyResetTask?.cancel()
    }
  }

  /// On iOS the table is stretched to the container's width. On macOS it keeps its own width and leading edge:
  /// a pane wider than the table proposed that width to MarkdownUI's table, which spread the columns evenly,
  /// wrapped their cells, and outgrew the height the scroll view had measured, cutting off the header row and
  /// the last row.
  @ViewBuilder
  private var tableLabel: some View {
    #if os(macOS)
    configuration.label
      .fixedSize()
    #else
    configuration.label
      .fixedSize(horizontal: false, vertical: true)
      .frame(minWidth: containerWidth > 0 ? containerWidth : nil, alignment: .leading)
    #endif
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

  private var copyButton: some View {
    Button {
      copyTable(configuration.content.renderMarkdown())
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
    .accessibilityLabel(didCopy ? "Copied table" : "Copy table as Markdown")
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
