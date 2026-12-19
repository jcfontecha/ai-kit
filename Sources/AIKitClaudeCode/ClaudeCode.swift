#if os(macOS)
import Foundation
import AIKit

/// The user's own installed Claude Code: where its `claude` command is and the environment it
/// runs in.
///
/// AIKitClaudeCode runs that command as the user installed it. It never reads, stores or sends
/// Claude Code's credentials: sign-in state comes from `claude auth status`, and sign-in runs
/// `claude auth login`, which opens Anthropic's page in the browser itself.
public struct ClaudeCode: Sendable, Equatable {
  /// The `claude` command.
  public var executableURL: URL

  /// The environment `claude` runs in. When `locate` asked the login shell, its `PATH` replaces
  /// the given one, so the tools Claude Code calls resolve as they do in the user's terminal.
  public var environment: [String: String]

  public init(executableURL: URL, environment: [String: String]) {
    self.executableURL = executableURL
    self.environment = environment
  }

  /// Finds `claude`: the given executable, or else the one the user's login shell finds
  /// (`$SHELL -l -i -c 'command -v claude'`).
  ///
  /// - Throws: `ClaudeCodeError.notInstalled` when there's no `claude` to run,
  ///   `ClaudeCodeError.shellTimedOut` when the login shell doesn't answer within `timeout`.
  public static func locate(
    executableURL: URL? = nil,
    environment: [String: String] = ProcessInfo.processInfo.environment,
    timeout: Duration = .seconds(15)
  ) async throws -> ClaudeCode {
    if let executableURL {
      guard FileManager.default.isExecutableFile(atPath: executableURL.path) else {
        throw ClaudeCodeError.notInstalled
      }
      return ClaudeCode(executableURL: executableURL, environment: environment)
    }

    let shell = URL(fileURLWithPath: environment["SHELL"] ?? "/bin/zsh")
    // Markers keep what an interactive shell prints on start out of the answer.
    let script = #"printf '\n%s\n%s\n' "\#(claudeMarker)$(command -v claude)" "\#(pathMarker)$PATH""#
    let output = try await Command(
      executableURL: shell,
      arguments: ["-l", "-i", "-c", script],
      environment: environment,
      timeout: timeout
    ).run()
    if output.timedOut { throw ClaudeCodeError.shellTimedOut }
    return try located(fromShellOutput: output.stdoutText, environment: environment)
  }

  static let claudeMarker = "@@claude="
  static let pathMarker = "@@path="

  static func located(fromShellOutput text: String, environment: [String: String]) throws -> ClaudeCode {
    var executable: String?
    var path: String?
    for line in text.split(whereSeparator: \.isNewline) {
      if line.hasPrefix(claudeMarker) { executable = String(line.dropFirst(claudeMarker.count)) }
      if line.hasPrefix(pathMarker) { path = String(line.dropFirst(pathMarker.count)) }
    }
    guard let executable, executable.hasPrefix("/"), FileManager.default.isExecutableFile(atPath: executable) else {
      throw ClaudeCodeError.notInstalled
    }
    var environment = environment
    if let path, path.isEmpty == false { environment["PATH"] = path }
    return ClaudeCode(executableURL: URL(fileURLWithPath: executable), environment: environment)
  }

  // MARK: - Sign-in

  /// Claude Code's sign-in, from `claude auth status --json`.
  public struct Status: Sendable, Equatable {
    public var isSignedIn: Bool
    /// How Claude Code signed in, as it names it: `claude.ai` for a Claude plan, `api_key`, …;
    /// `none` when signed out.
    public var method: String
    /// The Claude plan (`pro`, `max`, …) when signed in with one.
    public var plan: String?
    /// Where the API key comes from (`ANTHROPIC_API_KEY`, …) when Claude Code uses one.
    public var apiKeySource: String?
    public var email: String?
    public var organization: String?

    public init(
      isSignedIn: Bool,
      method: String,
      plan: String? = nil,
      apiKeySource: String? = nil,
      email: String? = nil,
      organization: String? = nil
    ) {
      self.isSignedIn = isSignedIn
      self.method = method
      self.plan = plan
      self.apiKeySource = apiKeySource
      self.email = email
      self.organization = organization
    }

    init(json: JSONValue) throws {
      guard let signedIn = json["loggedIn"]?.bool else {
        throw ClaudeCodeError.unreadableStatus("no loggedIn field")
      }
      self.init(
        isSignedIn: signedIn,
        method: json["authMethod"]?.string ?? (signedIn ? "unknown" : "none"),
        plan: json["subscriptionType"]?.string,
        apiKeySource: json["apiKeySource"]?.string,
        email: json["email"]?.string,
        organization: json["orgName"]?.string
      )
    }
  }

  /// Claude Code's sign-in status.
  public func status() async throws -> Status {
    try Status(json: await authStatus())
  }

  private func authStatus() async throws -> JSONValue {
    let output = try await command(["auth", "status", "--json"], timeout: .seconds(30)).run()
    // Signed out, it prints the same JSON and ends with status 1.
    guard let json = try? JSONValue.decode(output.stdout) else {
      throw ClaudeCodeError.unreadableStatus(output.stderrText.isEmpty ? output.stdoutText : output.stderrText)
    }
    return json
  }

  /// Signs Claude Code in to the user's Claude account with `claude auth login --claudeai`.
  ///
  /// The command opens Anthropic's sign-in page in the browser and returns once the user has
  /// signed in there; the app never sees a code or a token. Cancel the task to give up.
  public func signIn() async throws {
    try await succeed(["auth", "login", "--claudeai"])
  }

  /// Signs Claude Code out with `claude auth logout`.
  public func signOut() async throws {
    try await succeed(["auth", "logout"])
  }

  private func succeed(_ arguments: [String]) async throws {
    let output = try await command(arguments, timeout: nil).run()
    try Task.checkCancellation()
    guard output.status == 0 else {
      throw ClaudeCodeError.commandFailed(
        command: (["claude"] + arguments).joined(separator: " "),
        status: output.status,
        message: output.stderrText.isEmpty ? output.stdoutText.trimmingCharacters(in: .whitespacesAndNewlines) : output.stderrText
      )
    }
  }

  func command(_ arguments: [String], timeout: Duration?) -> Command {
    Command(executableURL: executableURL, arguments: arguments, environment: environment, timeout: timeout)
  }

  // MARK: - History

  /// A past session's conversation, read from Claude Code's own session file, for
  /// `ChatStore`'s initial messages when a chat opens again with `--resume`.
  ///
  /// - Throws: `ClaudeCodeError.sessionNotFound` when Claude Code has no file for `sessionID`.
  public func messages(sessionID: String) async throws -> [ChatMessage] {
    // Claude Code says where it keeps its projects (it follows CLAUDE_CONFIG_DIR).
    guard let projects = try await authStatus()["projectsDirectory"]?.string else {
      throw ClaudeCodeError.unreadableStatus("no projectsDirectory field")
    }
    guard let file = SessionFile.find(sessionID: sessionID, in: URL(fileURLWithPath: projects, isDirectory: true)) else {
      throw ClaudeCodeError.sessionNotFound(sessionID)
    }
    return try SessionFile.messages(from: Data(contentsOf: file))
  }
}
#endif
