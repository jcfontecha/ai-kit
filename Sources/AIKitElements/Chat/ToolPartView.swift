import SwiftUI
import AIKit

public struct ToolPartContentContext {
  public var tool: ChatToolPart
  public var sendApproval: ((_ approved: Bool, _ reason: String?) -> Void)?
  public var statusStrings: ToolStatusStrings

  public init(
    tool: ChatToolPart,
    sendApproval: ((_ approved: Bool, _ reason: String?) -> Void)?,
    statusStrings: ToolStatusStrings
  ) {
    self.tool = tool
    self.sendApproval = sendApproval
    self.statusStrings = statusStrings
  }
}

public typealias ToolPartContentRenderer = (_ context: ToolPartContentContext) -> AnyView

public struct ToolPartView: View {
  public var tool: ChatToolPart
  public var icon: Image?
  public var sendApproval: ((_ approved: Bool, _ reason: String?) -> Void)?
  public var statusStrings: ToolStatusStrings?
  public var contentRenderer: ToolPartContentRenderer?
  public var open: Binding<Bool>?
  public var defaultOpen: Bool
  public var onOpenChange: ((_ open: Bool) -> Void)?
  public var collapsible: Bool

  @Environment(\.chatTheme) private var chatTheme
  @Environment(\.assistantMessageToolSummaryProvider) private var summaryProvider

  @State private var isOpenState: Bool

  public init(
    tool: ChatToolPart,
    icon: Image? = nil,
    sendApproval: ((_ approved: Bool, _ reason: String?) -> Void)? = nil,
    statusStrings: ToolStatusStrings? = nil,
    contentRenderer: ToolPartContentRenderer? = nil,
    open: Binding<Bool>? = nil,
    defaultOpen: Bool = false,
    onOpenChange: ((_ open: Bool) -> Void)? = nil,
    collapsible: Bool = true
  ) {
    self.tool = tool
    self.icon = icon
    self.sendApproval = sendApproval
    self.statusStrings = statusStrings
    self.contentRenderer = contentRenderer
    self.open = open
    self.defaultOpen = defaultOpen
    self.onOpenChange = onOpenChange
    self.collapsible = collapsible
    self._isOpenState = State(initialValue: open?.wrappedValue ?? defaultOpen)
  }

  public init<Content: View>(
    tool: ChatToolPart,
    icon: Image? = nil,
    sendApproval: ((_ approved: Bool, _ reason: String?) -> Void)? = nil,
    statusStrings: ToolStatusStrings? = nil,
    open: Binding<Bool>? = nil,
    defaultOpen: Bool = false,
    onOpenChange: ((_ open: Bool) -> Void)? = nil,
    collapsible: Bool = true,
    @ViewBuilder content: @escaping (_ context: ToolPartContentContext) -> Content
  ) {
    self.init(
      tool: tool,
      icon: icon,
      sendApproval: sendApproval,
      statusStrings: statusStrings,
      contentRenderer: { context in AnyView(content(context)) },
      open: open,
      defaultOpen: defaultOpen,
      onOpenChange: onOpenChange,
      collapsible: collapsible
    )
  }

  public var body: some View {
    switch chatTheme.tool.style {
    case .compact:
      compactBody
    case .card:
      cardBody
    }
  }

  // MARK: - Compact Work-Log Style (Default)

  private var compactBody: some View {
    let resolvedStatusStrings = statusStrings ?? chatTheme.tool.defaultStatusStrings
    let summary = ToolWorkPresentation.summarize(
      tool: tool,
      statusStrings: statusStrings,
      provider: summaryProvider
    )
    let isLoading = ToolWorkPresentation.isLoading(tool.state)
    let isError = ToolWorkPresentation.isError(tool.state)
    let awaitingApproval = ToolWorkPresentation.isAwaitingApproval(tool.state)
    let hasDetails = contentRenderer != nil || ToolWorkPresentation.hasInspectablePayload(tool)
    let canToggle = collapsible && hasDetails
    let showDetails = collapsible ? resolvedIsOpen : true

    return VStack(alignment: .leading, spacing: 6) {
      WorkLogRow(
        iconName: summary.iconName,
        action: summary.action,
        detail: summary.detail,
        usesMonospaceDetail: summary.usesMonospaceDetail,
        prefersMiddleTruncation: summary.prefersMiddleTruncation,
        isLoading: isLoading,
        isError: isError,
        isExpandable: canToggle,
        isExpanded: showDetails,
        onToggle: { setOpen(!resolvedIsOpen) }
      ) {
        compactDetailContent(resolvedStatusStrings: resolvedStatusStrings, suppressApprovalBanner: awaitingApproval)
      }

      if awaitingApproval {
        ApprovalBanner(
          state: .requested,
          message: "Approve running “\(tool.title ?? tool.toolName)”?",
          onApprove: { sendApproval?(true, nil) },
          onReject: { sendApproval?(false, nil) }
        )
        .padding(.leading, 24)
      }
    }
  }

  @ViewBuilder
  private func compactDetailContent(
    resolvedStatusStrings: ToolStatusStrings,
    suppressApprovalBanner: Bool
  ) -> some View {
    if let contentRenderer {
      contentRenderer(.init(tool: tool, sendApproval: sendApproval, statusStrings: resolvedStatusStrings))
        .frame(maxWidth: .infinity, alignment: .leading)
    } else {
      ToolPartDefaultContent(
        tool: tool,
        sendApproval: sendApproval,
        includeApprovalBanner: suppressApprovalBanner == false,
        topPadding: 0
      )
    }
  }

  // MARK: - Legacy Card Style

  private var cardBody: some View {
    let resolvedStatusStrings = statusStrings ?? chatTheme.tool.defaultStatusStrings
    let (_, statusLabel, tint) = toolStatus(tool.state, statusStrings: resolvedStatusStrings)

    return Group {
      if collapsible {
        DisclosureGroup(isExpanded: isExpandedBinding) {
          cardContent(resolvedStatusStrings: resolvedStatusStrings)
        } label: {
          cardHeader(statusLabel: statusLabel)
        }
      } else {
        VStack(alignment: .leading, spacing: 0) {
          cardHeader(statusLabel: statusLabel)
          cardContent(resolvedStatusStrings: resolvedStatusStrings)
        }
      }
    }
    .padding(12)
    .glassSurface(cornerRadius: 16, interactive: false, tint: tint)
  }

  @ViewBuilder
  private func cardHeader(statusLabel: String) -> some View {
    HStack(spacing: 10) {
      (icon ?? Image(systemName: "wrench.and.screwdriver"))
      Text(statusLabel)
        .font(.subheadline.weight(.medium))
      Spacer()
    }
  }

  @ViewBuilder
  private func cardContent(resolvedStatusStrings: ToolStatusStrings) -> some View {
    if let contentRenderer {
      contentRenderer(.init(tool: tool, sendApproval: sendApproval, statusStrings: resolvedStatusStrings))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 10)
    } else {
      ToolPartDefaultContent(tool: tool, sendApproval: sendApproval)
    }
  }

  private var resolvedIsOpen: Bool { open?.wrappedValue ?? isOpenState }
  private var isExpandedBinding: Binding<Bool> {
    Binding(
      get: { resolvedIsOpen },
      set: { setOpen($0) }
    )
  }

  private func setOpen(_ open: Bool) {
    self.open?.wrappedValue = open
    isOpenState = open
    onOpenChange?(open)
  }
}

struct ToolPartDefaultContent: View {
  let tool: ChatToolPart
  let sendApproval: ((_ approved: Bool, _ reason: String?) -> Void)?
  var includeApprovalBanner: Bool = true
  var topPadding: CGFloat = 10

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      if let inputPayload = ToolWorkPresentation.formattedInputPayload(tool) {
        CodeBlock(
          inputPayload.text,
          language: inputPayload.language,
          title: inputPayload.title,
          showsHeader: true,
          showsWrapToggle: true,
          defaultWrapped: inputPayload.language == "bash",
          maxHeight: 220
        )
      }

      if let outputPayload = ToolWorkPresentation.formattedOutputPayload(tool) {
        CodeBlock(
          outputPayload.text,
          language: outputPayload.language,
          title: outputPayload.title,
          isError: outputPayload.isError,
          showsHeader: true,
          showsWrapToggle: true,
          defaultWrapped: outputPayload.isError,
          maxHeight: 260
        )
      }

      if includeApprovalBanner, case .approvalRequested = tool.state {
        ApprovalBanner(
          state: .requested,
          message: "Approve running “\(tool.title ?? tool.toolName)”?",
          onApprove: { sendApproval?(true, nil) },
          onReject: { sendApproval?(false, nil) }
        )
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.top, topPadding)
  }
}

private func toolStatus(
  _ state: ChatToolPart.State,
  statusStrings: ToolStatusStrings
) -> (isLoading: Bool, label: String, tint: Color?) {
  switch state {
  case .inputStreaming, .inputAvailable:
    return (true, statusStrings.loading, nil)
  case .approvalRequested:
    return (false, "Awaiting approval", nil)
  case .approvalResponded(_, let approved, _):
    return (false, approved ? "Approved" : "Rejected", approved ? nil : Color.red.opacity(0.10))
  case .outputDenied:
    return (false, statusStrings.error, Color.red.opacity(0.10))
  case .outputAvailable:
    return (false, statusStrings.success, nil)
  case .outputError:
    return (false, statusStrings.error, Color.red.opacity(0.10))
  }
}
