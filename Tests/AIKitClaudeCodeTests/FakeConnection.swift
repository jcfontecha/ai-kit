#if os(macOS)
import Foundation
import Synchronization
import AIKitProviders
@testable import AIKitClaudeCode

/// Replays recorded `claude` transcripts. Each write the transport makes stands for the next
/// recorded `in` line; the `out` lines recorded after it are then printed, up to the next `in`.
final class FakeConnection: Connection {
  struct Record: Sendable {
    var isInput: Bool
    var line: String
  }

  let lines: AsyncThrowingStream<String, Error>
  private let continuation: AsyncThrowingStream<String, Error>.Continuation
  private let state: Mutex<State>

  private struct State {
    var records: [Record]
    var written: [JSONValue] = []
    var terminated = false
  }

  init(fixtures: [String]) throws {
    var records: [Record] = []
    for name in fixtures {
      records += try Self.records(name)
    }
    state = Mutex(State(records: records))
    (lines, continuation) = AsyncThrowingStream.makeStream(of: String.self)
  }

  static func records(_ name: String) throws -> [Record] {
    let url = try XCTUnwrapURL(Bundle.module.url(forResource: name, withExtension: "jsonl", subdirectory: "Fixtures"))
    let data = try Data(contentsOf: url)
    return try data.split(separator: 0x0A).map { line in
      let record = try JSONValue.decode(Data(line))
      let encoded = try JSONEncoder().encode(record["line"] ?? .null)
      return Record(isInput: record["dir"]?.string == "in", line: String(decoding: encoded, as: UTF8.self))
    }
  }

  var written: [JSONValue] { state.withLock { $0.written } }

  func write(_ line: Data) {
    guard let json = try? JSONValue.decode(line) else { return }
    let output: [String] = state.withLock { state in
      state.written.append(json)
      guard let input = state.records.firstIndex(where: \.isInput) else { return [] }
      state.records.removeFirst(input + 1)
      let end = state.records.firstIndex(where: \.isInput) ?? state.records.count
      defer { state.records.removeFirst(end) }
      return state.records.prefix(end).map(\.line)
    }
    for line in output { continuation.yield(line) }
  }

  /// Prints a line no recording has.
  func print(_ line: String) {
    continuation.yield(line)
  }

  func exit(status: Int32, message: String) {
    continuation.finish(throwing: ClaudeCodeError.processExited(status: status, message: message))
  }

  func terminate() {
    state.withLock { $0.terminated = true }
    continuation.finish()
  }

  var isTerminated: Bool { state.withLock { $0.terminated } }
}

struct MissingFixture: Error {}

func XCTUnwrapURL(_ url: URL?) throws -> URL {
  guard let url else { throw MissingFixture() }
  return url
}
#endif
