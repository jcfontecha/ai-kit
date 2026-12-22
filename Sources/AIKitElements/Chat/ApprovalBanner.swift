import SwiftUI

public enum ApprovalBannerState: Hashable, Sendable {
  case requested
  case approved
  case rejected
}

/// A tool call waiting on the user, and what they answered. It is part of the transcript, so it's drawn flat like the
/// messages around it, the same in a window in front or behind.
public struct ApprovalBanner: View {
  public var state: ApprovalBannerState
  /// The line above `message`; `nil` when the message says it all.
  public var title: String?
  public var message: String?
  public var onApprove: (() -> Void)?
  public var onReject: (() -> Void)?

  @Environment(\.chatTheme) private var chatTheme

  public init(
    state: ApprovalBannerState,
    title: String? = "Approval required",
    message: String? = nil,
    onApprove: (() -> Void)? = nil,
    onReject: (() -> Void)? = nil
  ) {
    self.state = state
    self.title = title
    self.message = message
    self.onApprove = onApprove
    self.onReject = onReject
  }

  public var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      if let title {
        Text(title)
          .font(.subheadline.weight(.semibold))
      }

      switch state {
      case .requested:
        if let message {
          Text(message)
            .font(title == nil ? .subheadline : .footnote)
            .foregroundStyle(title == nil ? .primary : .secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        HStack(spacing: 8) {
          Button("Reject") { onReject?() }
            .buttonStyle(.bordered)
            .controlSize(.small)
            #if os(macOS)
            // Answerable without leaving the composer: Command-Period rejects, Command-Return approves.
            .keyboardShortcut(".", modifiers: .command)
            .help("Reject (⌘.)")
            #endif
          Button("Approve") { onApprove?() }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            #if os(macOS)
            .keyboardShortcut(.return, modifiers: .command)
            .help("Approve (⌘↩)")
            #endif
        }

      case .approved:
        Label("Approved", systemImage: "checkmark.circle.fill")
          .font(.footnote.weight(.medium))
          .foregroundStyle(.green)

      case .rejected:
        Label("Rejected", systemImage: "xmark.octagon.fill")
          .font(.footnote.weight(.medium))
          .foregroundStyle(tintsRejection ? Color.red : Color.secondary)
      }
    }
    .padding(12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 12))
  }

  /// A rejection is red unless the theme draws tool failures in their usual colors.
  private var tintsRejection: Bool {
    chatTheme.tool.failureStyle == .destructive
  }
}
