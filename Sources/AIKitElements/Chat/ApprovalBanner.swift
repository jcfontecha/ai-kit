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
          Button("Approve") { onApprove?() }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }

      case .approved:
        Label("Approved", systemImage: "checkmark.circle.fill")
          .font(.footnote.weight(.medium))
          .foregroundStyle(.green)

      case .rejected:
        Label("Rejected", systemImage: "xmark.octagon.fill")
          .font(.footnote.weight(.medium))
          .foregroundStyle(.red)
      }
    }
    .padding(10)
    .glassSurface(cornerRadius: 12, interactive: false, tint: tint)
  }

  private var iconTint: Color {
    switch state {
    case .requested: .orange
    case .approved: .green
    case .rejected: .red
    }
  }

  private var tint: Color? {
    switch state {
    case .requested:
      return Color.yellow.opacity(0.10)
    case .approved:
      return Color.green.opacity(0.10)
    case .rejected:
      return Color.red.opacity(0.10)
    }
  }
}

