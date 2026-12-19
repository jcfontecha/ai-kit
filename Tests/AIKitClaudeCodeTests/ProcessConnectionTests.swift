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

    connection.write(Data("hi\n".utf8))
    let third = try await lines.next()
    XCTAssertEqual(third, "got hi")
    do {
      _ = try await lines.next()
      XCTFail("no exit error")
    } catch {
      XCTAssertEqual(error as? ClaudeCodeError, .processExited(status: 3, message: "broken"))
    }
    // A line the process can no longer take is dropped, not a crash.
    connection.write(Data("late\n".utf8))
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

  func testTerminateEndsWhatTheProcessStartedAndLetsGoOfItsPipes() async throws {
    // The background sleep holds stdout open after its shell is gone.
    let connection = try shell("sleep 30 & echo $!; wait")
    var lines = connection.lines.makeAsyncIterator()
    let first = try await lines.next()
    let pid = try XCTUnwrap(first.flatMap { Int32($0) })
    XCTAssertEqual(kill(pid, 0), 0)
    connection.terminate()
    let end = try await lines.next()
    XCTAssertNil(end)
    let clock = ContinuousClock()
    let deadline = clock.now + .seconds(5)
    while kill(pid, 0) == 0, clock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
    XCTAssertNotEqual(kill(pid, 0), 0, "the process group outlived terminate()")
  }

  func testTheExitArrivesWhileSomethingItStartedHoldsStdout() async throws {
    let clock = ContinuousClock()
    // The background sleep keeps stdout open after its shell has exited.
    let connection = try shell("sleep 30 & echo $!; exit 4")
    var lines = connection.lines.makeAsyncIterator()
    let first = try await lines.next()
    let pid = try XCTUnwrap(first.flatMap { Int32($0) })
    defer { kill(pid, SIGKILL) }
    let start = clock.now
    do {
      _ = try await lines.next()
      XCTFail("no exit error")
    } catch {
      XCTAssertEqual(error as? ClaudeCodeError, .processExited(status: 4, message: ""))
    }
    XCTAssertLessThan(clock.now - start, .seconds(5))
  }

  func testTerminateKillsWhatIgnoresSIGTERMAfterTheLeaderHasGone() async throws {
    // The background process ignores SIGTERM and says its pid only once it does; the leader,
    // waiting, ends on SIGTERM.
    let connection = try shell(#"sh -c "trap '' TERM; echo \$\$; exec sleep 30" & wait"#)
    var lines = connection.lines.makeAsyncIterator()
    let first = try await lines.next()
    let pid = try XCTUnwrap(first.flatMap { Int32($0) })
    defer { kill(pid, SIGKILL) }
    connection.terminate()
    try await Task.sleep(for: .milliseconds(500))
    XCTAssertEqual(kill(pid, 0), 0, "it should still be there after SIGTERM")
    let clock = ContinuousClock()
    let deadline = clock.now + ProcessConnection.killGrace + .seconds(3)
    while kill(pid, 0) == 0, clock.now < deadline { try await Task.sleep(for: .milliseconds(50)) }
    XCTAssertNotEqual(kill(pid, 0), 0, "a group member that ignores SIGTERM outlived terminate()")
  }

  func testLinesSplitAcrossChunks() async {
    let (chunks, chunk) = AsyncStream.makeStream(of: Data.self)
    chunk.yield(Data("one\ntw".utf8))
    chunk.yield(Data("o\n\nthr".utf8))
    chunk.yield(Data("ee".utf8))
    chunk.finish()
    var lines: [String] = []
    for await line in ProcessConnection.lines(chunks) { lines.append(line) }
    XCTAssertEqual(lines, ["one", "two", "", "three"])
  }

  func testACommandEndsWhileSomethingItStartedHoldsItsOutput() async throws {
    let clock = ContinuousClock()
    let start = clock.now
    let output = try await Command(
      executableURL: URL(fileURLWithPath: "/bin/sh"),
      arguments: ["-c", "sleep 30 & echo $!"],
      environment: ["PATH": "/usr/bin:/bin"],
      timeout: .seconds(10),
      drainTimeout: .milliseconds(200)
    ).run()
    let pid = try XCTUnwrap(Int32(output.stdoutText.trimmingCharacters(in: .whitespacesAndNewlines)))
    kill(pid, SIGKILL)
    XCTAssertEqual(output.status, 0)
    XCTAssertLessThan(clock.now - start, .seconds(5))
  }

  func testACommandThatTimesOutEndsEvenWhenItsOutputStaysOpen() async throws {
    let clock = ContinuousClock()
    let start = clock.now
    let output = try await Command(
      executableURL: URL(fileURLWithPath: "/bin/sh"),
      // Job control puts the background sleep in a group of its own, out of reach of the
      // signal to the shell's group, as an interactive shell does.
      arguments: ["-m", "-c", "sleep 30 & echo $!; sleep 30"],
      environment: ["PATH": "/usr/bin:/bin"],
      timeout: .milliseconds(300),
      drainTimeout: .milliseconds(200)
    ).run()
    if let pid = Int32(output.stdoutText.trimmingCharacters(in: .whitespacesAndNewlines)) { kill(pid, SIGKILL) }
    XCTAssertTrue(output.timedOut)
    XCTAssertLessThan(clock.now - start, .seconds(5))
  }
}
#endif
