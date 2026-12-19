#if os(macOS)
import Foundation
import Synchronization

/// The pipe to one running `claude`: its stdout lines in, stream-json lines out.
protocol Connection: Sendable {
  /// stdout, line by line. It finishes when the process ends: with `ClaudeCodeError.processExited`,
  /// or without an error after `terminate()`.
  var lines: AsyncThrowingStream<String, Error> { get }
  func write(_ line: Data) throws
  func terminate()
}

final class ProcessConnection: Connection {
  let lines: AsyncThrowingStream<String, Error>

  private let continuation: AsyncThrowingStream<String, Error>.Continuation
  private let process: Process
  private let stdin: FileHandle
  private let state = Shared()

  /// Shared with the tasks that read the pipes.
  private final class Shared: Sendable {
    struct State {
      var terminated = false
      var stderr: [String] = []
    }
    let mutex = Mutex(State())

    func withLock<R: Sendable>(_ body: (inout State) -> R) -> R {
      mutex.withLock { body(&$0) }
    }
  }

  init(executableURL: URL, arguments: [String], directory: URL, environment: [String: String]) throws {
    let process = Process()
    process.executableURL = executableURL
    process.arguments = arguments
    process.currentDirectoryURL = directory
    process.environment = environment
    let input = Pipe()
    let output = Pipe()
    let errors = Pipe()
    process.standardInput = input
    process.standardOutput = output
    process.standardError = errors
    // Writing after the process ended fails with EPIPE instead of killing the app with SIGPIPE.
    _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)

    let (ends, ended) = AsyncStream.makeStream(of: Int32.self)
    process.terminationHandler = { finished in
      ended.yield(finished.terminationStatus)
      ended.finish()
    }

    let (lines, continuation) = AsyncThrowingStream.makeStream(of: String.self)
    self.lines = lines
    self.continuation = continuation
    self.process = process
    self.stdin = input.fileHandleForWriting
    try process.run()

    let state = self.state
    let stderrLines = Self.lines(errors.fileHandleForReading)
    Task.detached {
      for await line in stderrLines {
        state.withLock { state in
          state.stderr.append(line)
          if state.stderr.count > 40 { state.stderr.removeFirst() }
        }
      }
    }
    let stdoutLines = Self.lines(output.fileHandleForReading)
    Task.detached {
      for await line in stdoutLines {
        continuation.yield(line)
      }
      var status: Int32 = -1
      for await code in ends { status = code }
      let (terminated, message) = state.withLock { ($0.terminated, $0.stderr.joined(separator: "\n")) }
      if terminated {
        continuation.finish()
      } else {
        continuation.finish(throwing: ClaudeCodeError.processExited(status: status, message: message))
      }
    }
  }

  /// A pipe's lines until it closes. (`FileHandle.bytes.lines` stops delivering on a pipe whose
  /// writer stays open, so the reading goes through `readabilityHandler`.)
  static func lines(_ handle: FileHandle) -> AsyncStream<String> {
    let (chunks, chunk) = AsyncStream.makeStream(of: Data.self)
    handle.readabilityHandler = { handle in
      let data = handle.availableData
      if data.isEmpty {
        handle.readabilityHandler = nil
        chunk.finish()
      } else {
        chunk.yield(data)
      }
    }
    return AsyncStream { continuation in
      let task = Task {
        var buffer = Data()
        for await data in chunks {
          buffer.append(data)
          while let newline = buffer.firstIndex(of: 0x0A) {
            continuation.yield(String(decoding: buffer[buffer.startIndex..<newline], as: UTF8.self))
            buffer.removeSubrange(buffer.startIndex...newline)
          }
        }
        if buffer.isEmpty == false { continuation.yield(String(decoding: buffer, as: UTF8.self)) }
        continuation.finish()
      }
      continuation.onTermination = { _ in task.cancel() }
    }
  }

  func write(_ line: Data) throws {
    do {
      try stdin.write(contentsOf: line)
    } catch {
      let message = state.withLock { $0.stderr.joined(separator: "\n") }
      throw ClaudeCodeError.processExited(
        status: process.isRunning ? -1 : process.terminationStatus,
        message: message.isEmpty ? error.localizedDescription : message
      )
    }
  }

  func terminate() {
    let first = state.withLock { state in
      defer { state.terminated = true }
      return state.terminated == false
    }
    guard first else { return }
    try? stdin.close()
    if process.isRunning { process.terminate() }
    // Something the process started may hold its stdout open; the chat is over now.
    continuation.finish()
  }

  deinit {
    terminate()
  }
}
#endif
