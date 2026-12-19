#if os(macOS)
import XCTest
@testable import AIKitClaudeCode

final class ProcessConnectionTests: XCTestCase {
  private func shell(_ script: String) throws -> ProcessConnection {
    try ProcessConnection(
      executableURL: URL(fileURLWithPath: "/bin/sh"),
      arguments: ["-c", script],
      directory: FileManager.default.temporaryDirectory,
      environment: ["PATH": "/usr/bin:/bin"]
    )
  }

  func testLinesInAndOutWhileTheProcessRuns() async throws {
    let connection = try shell(#"printf 'one\ntwo\n'; read answer; echo "got $answer"; echo broken >&2; exit 3"#)
    var lines = connection.lines.makeAsyncIterator()
    let first = try await lines.next()
    let second = try await lines.next()
    XCTAssertEqual([first, second], ["one", "two"])

    try connection.write(Data("hi\n".utf8))
    let third = try await lines.next()
    XCTAssertEqual(third, "got hi")
    do {
      _ = try await lines.next()
      XCTFail("no exit error")
    } catch {
      XCTAssertEqual(error as? ClaudeCodeError, .processExited(status: 3, message: "broken"))
    }
    XCTAssertThrowsError(try connection.write(Data("late\n".utf8)))
  }

  func testTerminateEndsTheLinesWithoutAnError() async throws {
    let connection = try shell("echo ready; exec sleep 30")
    var lines = connection.lines.makeAsyncIterator()
    let ready = try await lines.next()
    XCTAssertEqual(ready, "ready")
    connection.terminate()
    let end = try await lines.next()
    XCTAssertNil(end)
  }
}
#endif
