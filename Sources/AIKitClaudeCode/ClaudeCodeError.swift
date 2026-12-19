#if os(macOS)
import Foundation

public enum ClaudeCodeError: Error, Equatable, LocalizedError {
  /// `claude` isn't installed: the login shell doesn't find it, or the given file isn't executable.
  case notInstalled
  /// The login shell didn't answer in time while looking for `claude`.
  case shellTimedOut
  /// Claude Code isn't signed in to any account.
  case signedOut
  /// A `claude` command ended with a failure.
  case commandFailed(command: String, status: Int32, message: String)
  /// `claude auth status --json` printed something that isn't its status.
  case unreadableStatus(String)
  /// The chat's `claude` process ended.
  case processExited(status: Int32, message: String)
  /// The transport was closed.
  case closed
  /// Claude Code has no session file with this id.
  case sessionNotFound(String)
  /// Something Claude Code can't do in this chat, such as editing an earlier message.
  case unsupported(String)

  public var errorDescription: String? {
    switch self {
    case .notInstalled:
      "Claude Code isn't installed."
    case .shellTimedOut:
      "The login shell took too long to say where Claude Code is installed."
    case .signedOut:
      "Claude Code isn't signed in."
    case .commandFailed(let command, let status, let message):
      message.isEmpty ? "`\(command)` failed with status \(status)." : message
    case .unreadableStatus(let output):
      "Claude Code's sign-in status couldn't be read: \(output)"
    case .processExited(let status, let message):
      message.isEmpty ? "Claude Code stopped with status \(status)." : "Claude Code stopped: \(message)"
    case .closed:
      "This Claude Code chat is closed."
    case .sessionNotFound(let id):
      "Claude Code has no session \(id)."
    case .unsupported(let what):
      what
    }
  }
}
#endif
