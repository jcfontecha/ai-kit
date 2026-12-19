import SwiftUI

public enum ApprovalBannerState: Hashable, Sendable {
  case requested
  case approved
  case rejected
}

public struct ApprovalBanner: View {
  public var state: ApprovalBannerState
  public var title: String
  public var message: String?
  public var onApprove: (() -> Void)?
  public var onReject: (() -> Void)?

  @Environment(\.chatTheme) private var chatTheme

  public init(
    state: ApprovalBannerState,
    title: String = "Approval required",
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
      HStack(spacing: 8) {
        Image(systemName: "exclamationmark.triangle")
          .font(.subheadline.weight(.medium))
          .foregroundStyle(iconTint)
        Text(title)
          .font(.subheadline.weight(.semibold))
        Spacer()
      }

      switch state {
      case .requested:
        if let message {
          Text(message)
            .font(.footnote)
            .foregroundStyle(.secondary)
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
    .padding(10)
    .glassSurface(cornerRadius: 12, interactive: false, tint: tint)
  }

  /// A rejection is red unless the theme draws tool failures in their usual colors.
  private var tintsRejection: Bool {
    chatTheme.tool.failureStyle == .destructive
  }

  private var iconTint: Color {
    switch state {
    case .requested: .orange
    case .approved: .green
    case .rejected: tintsRejection ? .red : .secondary
    }
  }

  private var tint: Color? {
    switch state {
    case .requested:
      return Color.yellow.opacity(0.10)
    case .approved:
      return Color.green.opacity(0.10)
    case .rejected:
      return tintsRejection ? Color.red.opacity(0.10) : nil
    }
  }
}

