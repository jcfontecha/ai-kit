#if os(macOS)
import Foundation
import Synchronization

/// Runs a command to its end: stdin from /dev/null, stdout and stderr read side by side, the end
/// told by the termination handler (`waitUntilExit` on a dispatch thread can miss it and wait
/// forever), and the process terminated on timeout or task cancellation.
///
/// Once the process has ended, its output is read for at most `drainTimeout` more: something it
/// left running in the background (a login shell's startup files can) may hold the pipes open.
struct Command {
  struct Output {
    var status: Int32
    var stdout: Data
    var stderr: Data
    var timedOut: Bool

    var stdoutText: String { String(decoding: stdout, as: UTF8.self) }
    var stderrText: String { String(decoding: stderr, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) }
  }

  var executableURL: URL
  var arguments: [String]
  var environment: [String: String]
  var timeout: Duration?
  var drainTimeout: Duration = .seconds(1)

  func run() async throws -> Output {
    let process = Process()
    process.executableURL = executableURL
    process.arguments = arguments
    process.environment = environment
    process.standardInput = FileHandle.nullDevice
    let stdout = Pipe()
    let stderr = Pipe()
    process.standardOutput = stdout
    process.standardError = stderr

    let (ends, ended) = AsyncStream.makeStream(of: Int32.self)
    process.terminationHandler = { finished in
      ended.yield(finished.terminationStatus)
      ended.finish()
    }
    try process.run()
    let out = PipeReader(stdout.fileHandleForReading)
    let err = PipeReader(stderr.fileHandleForReading)

    let timedOut = Flag()
    let late = timeout.map { timeout in
      Task {
        try await Task.sleep(for: timeout)
        timedOut.raise()
        Self.end(process)
      }
    }

    return await withTaskCancellationHandler {
      async let outData = Self.collect(out.chunks)
      async let errData = Self.collect(err.chunks)
      var status: Int32 = -1
      for await code in ends { status = code }
      late?.cancel()
      let drain = drainTimeout
      let stop = Task {
        try await Task.sleep(for: drain)
        out.stop()
        err.stop()
      }
      let output = Output(status: status, stdout: await outData, stderr: await errData, timedOut: timedOut.isRaised)
      stop.cancel()
      out.stop()
      err.stop()
      return output
    } onCancel: {
      Self.end(process)
    }
  }

  /// Set once, read from another task. A class, so the timeout task can hold it.
  private final class Flag: Sendable {
    private let value = Mutex(false)
    func raise() { value.withLock { $0 = true } }
    var isRaised: Bool { value.withLock { $0 } }
  }

  /// SIGTERM to the process's group (Foundation starts it as the leader of its own).
  private static func end(_ process: Process) {
    guard process.isRunning else { return }
    kill(-process.processIdentifier, SIGTERM)
  }

  private static func collect(_ chunks: AsyncStream<Data>) async -> Data {
    var data = Data()
    for await chunk in chunks { data.append(chunk) }
    return data
  }
}
#endif
