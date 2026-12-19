#if os(macOS)
import Foundation
import Synchronization

/// The pipe to one running `claude`: its stdout lines in, stream-json lines out.
protocol Connection: Sendable {
  /// stdout, line by line. It finishes when the process ends: with `ClaudeCodeError.processExited`,
  /// or without an error after `terminate()`.
  var lines: AsyncThrowingStream<String, Error> { get }
  /// Queues a line for stdin and returns at once. A line the process can no longer take is
  /// dropped: its end arrives on `lines`.
  func write(_ line: Data)
  func terminate()
}

final class ProcessConnection: Connection {
  let lines: AsyncThrowingStream<String, Error>

  private let continuation: AsyncThrowingStream<String, Error>.Continuation
  private let process: Process
  private let stdin: FileHandle
  private let stdout: PipeReader
  private let stderr: PipeReader
  private let writes = DispatchQueue(label: "AIKitClaudeCode.stdin")
  private let state = Shared()

  /// How long the process has to end after SIGTERM before its process group gets SIGKILL.
  static let killGrace: Duration = .seconds(3)
  /// How long stdout is still read after the process ends. Something it started may hold the pipe
  /// open; its exit must still arrive.
  static let drainAfterExit: Duration = .seconds(1)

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
    let (exits, exited) = AsyncStream.makeStream(of: Void.self)
    process.terminationHandler = { finished in
      ended.yield(finished.terminationStatus)
      ended.finish()
      exited.finish()
    }

    let (lines, continuation) = AsyncThrowingStream.makeStream(of: String.self)
    self.lines = lines
    self.continuation = continuation
    self.process = process
    self.stdin = input.fileHandleForWriting
    try process.run()
    // The reading ends are this side's own copies, closed when reading stops.
    self.stdout = PipeReader(output.fileHandleForReading)
    self.stderr = PipeReader(errors.fileHandleForReading)

    let stdoutReader = self.stdout
    let stderrReader = self.stderr
    Task.detached {
      for await _ in exits {}
      try? await Task.sleep(for: Self.drainAfterExit)
      stdoutReader.stop()
      stderrReader.stop()
    }

    let state = self.state
    let stderrLines = Self.lines(stderr.chunks)
    let stderrRead = Task.detached {
      for await line in stderrLines {
        state.withLock { state in
          state.stderr.append(line)
          if state.stderr.count > 40 { state.stderr.removeFirst() }
        }
      }
    }
    let stdoutLines = Self.lines(stdout.chunks)
    Task.detached {
      for await line in stdoutLines {
        continuation.yield(line)
      }
      var status: Int32 = -1
      for await code in ends { status = code }
      // The exit's message is the last of stderr: wait for it to be read (both readers stop at
      // most `drainAfterExit` after the exit).
      await stderrRead.value
      let (terminated, message) = state.withLock { ($0.terminated, $0.stderr.joined(separator: "\n")) }
      if terminated {
        continuation.finish()
      } else {
        continuation.finish(throwing: ClaudeCodeError.processExited(status: status, message: message))
      }
    }
  }

  /// Chunks as lines, split as they arrive.
  static func lines(_ chunks: AsyncStream<Data>) -> AsyncStream<String> {
    AsyncStream { continuation in
      let task = Task {
        var pending = Data()
        for await chunk in chunks {
          var start = chunk.startIndex
          while let newline = chunk[start...].firstIndex(of: 0x0A) {
            pending.append(chunk[start..<newline])
            continuation.yield(String(decoding: pending, as: UTF8.self))
            pending.removeAll(keepingCapacity: true)
            start = chunk.index(after: newline)
          }
          pending.append(chunk[start...])
        }
        if pending.isEmpty == false { continuation.yield(String(decoding: pending, as: UTF8.self)) }
        continuation.finish()
      }
      continuation.onTermination = { _ in task.cancel() }
    }
  }

  func write(_ line: Data) {
    let stdin = self.stdin
    writes.async {
      // A failed write means the process is gone; its exit arrives on `lines`.
      try? stdin.write(contentsOf: line)
    }
  }

  func terminate() {
    let first = state.withLock { state in
      defer { state.terminated = true }
      return state.terminated == false
    }
    guard first else { return }
    let stdin = self.stdin
    writes.async { try? stdin.close() }
    // The process leads its own process group (Foundation starts it so): signal the group, so
    // what it started ends with it. The group can outlive its leader (a tool that ignores
    // SIGTERM), so it gets SIGKILL after the grace period whether or not the leader is still there.
    let group = process.processIdentifier
    if group > 0 {
      kill(-group, SIGTERM)
      Task.detached {
        try? await Task.sleep(for: Self.killGrace)
        if kill(-group, 0) == 0 { kill(-group, SIGKILL) }
      }
    }
    // Something that left the group may still hold stdout open; the chat is over now.
    stdout.stop()
    stderr.stop()
    continuation.finish()
  }

  deinit {
    terminate()
  }
}

/// Reads a pipe with a dispatch source until it closes or `stop()`, then closes it.
/// (`FileHandle.bytes.lines` stops delivering on a pipe whose writer stays open, and closing a
/// `FileHandle` under its `readabilityHandler` can raise.)
final class PipeReader: Sendable {
  let chunks: AsyncStream<Data>
  private let source: any DispatchSourceRead

  init(_ handle: FileHandle) {
    let descriptor = dup(handle.fileDescriptor)
    try? handle.close()
    _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK)
    let (chunks, chunk) = AsyncStream.makeStream(of: Data.self)
    self.chunks = chunks
    let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: DispatchQueue(label: "AIKitClaudeCode.pipe"))
    self.source = source
    source.setEventHandler { [source] in
      var buffer = [UInt8](repeating: 0, count: 65_536)
      while true {
        let count = read(descriptor, &buffer, buffer.count)
        if count > 0 {
          chunk.yield(Data(buffer[0..<count]))
        } else if count < 0, errno == EINTR {
          continue
        } else {
          // 0 is the end; EAGAIN means nothing more for now.
          if count == 0 || errno != EAGAIN { source.cancel() }
          return
        }
      }
    }
    source.setCancelHandler {
      close(descriptor)
      chunk.finish()
    }
    source.activate()
  }

  func stop() {
    source.cancel()
  }
}
#endif
