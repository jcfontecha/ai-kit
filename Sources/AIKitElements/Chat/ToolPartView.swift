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
    let resolvedStatusStrings = statusStrings ?? chatTheme.tool.defaultStatusStrings
    let summary = ToolWorkPresentation.summarize(
      tool: tool,
      statusStrings: resolvedStatusStrings,
      provider: summaryProvider
    )
    let isLoading = ToolWorkPresentation.isLoading(tool.state)
    let isError = ToolWorkPresentation.isError(tool.state)
    let awaitingApproval = ToolWorkPresentation.isAwaitingApproval(tool.state)
    let hasDetails = contentRenderer != nil || ToolWorkPresentation.hasInspectablePayload(tool)
    let canToggle = collapsible && hasDetails
    let showDetails = collapsible ? resolvedIsOpen : true

    VStack(alignment: .leading, spacing: 6) {
      WorkLogRow(
        iconName: summary.iconName,
        customIcon: isError ? nil : icon,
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
        detailContent(resolvedStatusStrings: resolvedStatusStrings, suppressApprovalBanner: awaitingApproval)
      }

      if awaitingApproval {
        ApprovalBanner(
          state: .requested,
          title: nil,
          message: ToolWorkPresentation.approvalMessage(
            for: tool,
            statusStrings: resolvedStatusStrings,
            provider: summaryProvider
          ),
          onApprove: { sendApproval?(true, nil) },
          onReject: { sendApproval?(false, nil) }
        )
      }
    }
  }

  @ViewBuilder
  private func detailContent(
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
        statusStrings: resolvedStatusStrings,
        includeApprovalBanner: suppressApprovalBanner == false,
        topPadding: 0
      )
    }
  }

  private var resolvedIsOpen: Bool { open?.wrappedValue ?? isOpenState }

  private func setOpen(_ open: Bool) {
    self.open?.wrappedValue = open
    isOpenState = open
    onOpenChange?(open)
  }
}

struct ToolPartDefaultContent: View {
  let tool: ChatToolPart
  let sendApproval: ((_ approved: Bool, _ reason: String?) -> Void)?
  var statusStrings: ToolStatusStrings?
  var includeApprovalBanner: Bool = true
  var topPadding: CGFloat = 10

  @Environment(\.chatTheme) private var chatTheme
  @Environment(\.assistantMessageToolSummaryProvider) private var summaryProvider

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
          title: nil,
          message: ToolWorkPresentation.approvalMessage(
            for: tool,
            statusStrings: statusStrings ?? chatTheme.tool.defaultStatusStrings,
            provider: summaryProvider
          ),
          onApprove: { sendApproval?(true, nil) },
          onReject: { sendApproval?(false, nil) }
        )
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.top, topPadding)
  }
}
