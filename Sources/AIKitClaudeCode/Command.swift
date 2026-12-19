#if os(macOS)
import Foundation
import Synchronization

/// Runs a command to its end: stdin from /dev/null, stdout and stderr read side by side, the end
/// told by the termination handler (`waitUntilExit` on a dispatch thread can miss it and wait
/// forever), and the process terminated on timeout or task cancellation.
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

    let timedOut = Mutex(false)
    let late = timeout.map { timeout in
      Task {
        try await Task.sleep(for: timeout)
        timedOut.withLock { $0 = true }
        process.terminate()
      }
    }

    return await withTaskCancellationHandler {
      async let out = Self.readToEnd(stdout.fileHandleForReading)
      async let err = Self.readToEnd(stderr.fileHandleForReading)
      var status: Int32 = -1
      for await code in ends { status = code }
      late?.cancel()
      return Output(status: status, stdout: await out, stderr: await err, timedOut: timedOut.withLock { $0 })
    } onCancel: {
      process.terminate()
    }
  }

  private static func readToEnd(_ handle: FileHandle) async -> Data {
    await withCheckedContinuation { continuation in
      DispatchQueue.global(qos: .utility).async {
        continuation.resume(returning: handle.readDataToEndOfFile())
      }
    }
  }
}
#endif
