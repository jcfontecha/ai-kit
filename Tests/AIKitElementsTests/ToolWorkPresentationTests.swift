import XCTest
import AIKit
import AIKitProviders
@testable import AIKitElements

final class ToolWorkPresentationTests: XCTestCase {
  func testClassifyCodingTools() {
    XCTAssertEqual(ToolWorkPresentation.classify(toolName: "read_file"), .read)
    XCTAssertEqual(ToolWorkPresentation.classify(toolName: "view_file"), .read)
    XCTAssertEqual(ToolWorkPresentation.classify(toolName: "grep_search"), .search)
    XCTAssertEqual(ToolWorkPresentation.classify(toolName: "glob"), .search)
    XCTAssertEqual(ToolWorkPresentation.classify(toolName: "edit_file"), .edit)
    XCTAssertEqual(ToolWorkPresentation.classify(toolName: "apply_patch"), .edit)
    XCTAssertEqual(ToolWorkPresentation.classify(toolName: "bash"), .command)
    XCTAssertEqual(ToolWorkPresentation.classify(toolName: "run_command"), .command)
    XCTAssertEqual(ToolWorkPresentation.classify(toolName: "web_search"), .web)
    XCTAssertEqual(ToolWorkPresentation.classify(toolName: "fetch_weather"), .generic)
  }

  func testCompactPathShortensDeepPaths() {
    XCTAssertEqual(
      ToolWorkPresentation.compactPath("/Users/juan/repo/Sources/AIKitElements/Chat/AssistantMarkdown.swift"),
      "Chat/AssistantMarkdown.swift"
    )
    XCTAssertEqual(
      ToolWorkPresentation.compactPath("Package.swift"),
      "Package.swift"
    )
  }

  func testSummarizeSingleCodingToolExtractsDetail() {
    let readTool = ChatToolPart(
      toolCallID: "1",
      toolName: "read_file",
      input: .object(["file_path": .string("/repo/Sources/AIKitElements/Chat/Conversation.swift")]),
      state: .outputAvailable(preliminary: false)
    )
    let summary = ToolWorkPresentation.summarize(tool: readTool)
    XCTAssertEqual(summary.category, .read)
    XCTAssertEqual(summary.action, "Read")
    XCTAssertEqual(summary.detail, "Chat/Conversation.swift")
    XCTAssertTrue(summary.usesMonospaceDetail)
    XCTAssertTrue(summary.prefersMiddleTruncation)
  }

  func testSummarizeHeterogeneousGroupCapsToTwoClausesPlusRemainder() {
    let items: [WorkLogItem] = [
      .reasoning(id: "r-1", text: "Checking files", isStreaming: false),
      .tool(.init(toolCallID: "1", toolName: "read_file", state: .outputAvailable(preliminary: false))),
      .tool(.init(toolCallID: "2", toolName: "read_file", state: .outputAvailable(preliminary: false))),
      .tool(.init(toolCallID: "3", toolName: "grep_search", state: .outputAvailable(preliminary: false))),
      .tool(.init(toolCallID: "4", toolName: "edit_file", state: .outputAvailable(preliminary: false))),
      .tool(.init(toolCallID: "5", toolName: "bash", state: .outputAvailable(preliminary: false))),
    ]

    let summary = ToolWorkPresentation.summarizeGroup(items: items)
    XCTAssertEqual(summary.label, "Edited 1 file, ran 1 command, +3 more")
    XCTAssertEqual(summary.toolCount, 5)
    XCTAssertEqual(summary.reasoningCount, 1)
    XCTAssertFalse(summary.isLoading)
    XCTAssertFalse(summary.hasFailure)
  }

  func testSummarizeGroupPreservesCustomStatusStringsForHomogeneousTools() {
    let items: [WorkLogItem] = [
      .tool(.init(toolCallID: "1", toolName: "search_exercises", state: .outputAvailable(preliminary: false))),
      .tool(.init(toolCallID: "2", toolName: "search_exercises", state: .outputAvailable(preliminary: false))),
      .tool(.init(toolCallID: "3", toolName: "search_exercises", state: .outputAvailable(preliminary: false))),
    ]
    let strings = [
      "search_exercises": ToolStatusStrings(loading: "Searching…", success: "Found exercises", error: "Search failed"),
    ]

    let summary = ToolWorkPresentation.summarizeGroup(items: items, toolStatusStrings: strings)
    XCTAssertEqual(summary.label, "Found exercises · 3")
  }

  func testWorkLogGrouperFoldsAcrossStepStartAndInterleavedReasoningWhilePreservingTextAndApprovals() {
    let parts: [ChatMessagePart] = [
      .reasoning(.init(id: "r1", text: "Plan", state: .done)),
      .tool(.init(toolCallID: "t1", toolName: "read_file", state: .outputAvailable(preliminary: false))),
      .stepStart,
      .tool(.init(toolCallID: "t2", toolName: "grep_search", state: .outputAvailable(preliminary: false))),
      .text(.init(id: "txt1", text: "Mid-turn explanation stays visible.", state: .done)),
      .tool(.init(toolCallID: "t3", toolName: "edit_file", state: .outputAvailable(preliminary: false))),
      .tool(.init(toolCallID: "t4", toolName: "bash", state: .outputAvailable(preliminary: false))),
      .tool(.init(toolCallID: "t5", toolName: "bash", approval: .init(id: "ap1"), state: .approvalRequested(approvalID: "ap1"))),
    ]

    let grouped = AssistantPartGrouper.group(parts, grouping: .workLog, showsReasoning: true)
    XCTAssertEqual(grouped.count, 4)

    guard case .workGroup(let firstItems) = grouped[0].kind else {
      return XCTFail("Expected first group to be .workGroup")
    }
    XCTAssertEqual(firstItems.count, 3)

    guard case .text(let midText) = grouped[1].kind else {
      return XCTFail("Expected mid-turn text to remain standalone")
    }
    XCTAssertEqual(midText, "Mid-turn explanation stays visible.")

    guard case .workGroup(let secondItems) = grouped[2].kind else {
      return XCTFail("Expected third item to be .workGroup")
    }
    XCTAssertEqual(secondItems.count, 2)

    guard case .tool(let approvalTool) = grouped[3].kind else {
      return XCTFail("Expected approval-requested tool to stay uncollapsed")
    }
    XCTAssertEqual(approvalTool.toolCallID, "t5")
  }

  func testExplicitNilGroupingLeavesEveryToolStandalone() {
    let parts: [ChatMessagePart] = [
      .tool(.init(toolCallID: "t1", toolName: "read_file", state: .outputAvailable(preliminary: false))),
      .tool(.init(toolCallID: "t2", toolName: "read_file", state: .outputAvailable(preliminary: false))),
    ]

    let grouped = AssistantPartGrouper.group(parts, grouping: nil, showsReasoning: true)
    XCTAssertEqual(grouped.count, 2)
    if case .tool = grouped[0].kind, case .tool = grouped[1].kind {
      // ok
    } else {
      XCTFail("Expected both tools to render individually when grouping is nil")
    }
  }
}
