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

  /// Finds `claude`: the given executable, or else the first `claude` on the user's login-shell
  /// `PATH` (from `$SHELL -l -i -c`), or else one where Claude Code's installers put it
  /// (`~/.local/bin`, `~/.claude/local`, Homebrew's and `/usr/local/bin`).
  ///
  /// The search is for an executable file, so a shell alias or function named `claude` doesn't
  /// stand in for one.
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
    // A marker keeps what an interactive shell prints on start out of the answer.
    let script = #"printf '\n%s\n' "\#(pathMarker)$PATH""#
    let output = try await Command(
      executableURL: shell,
      arguments: ["-l", "-i", "-c", script],
      environment: environment,
      timeout: timeout
    ).run()
    if output.timedOut { throw ClaudeCodeError.shellTimedOut }
    return try located(fromShellOutput: output.stdoutText, environment: environment)
  }

  static let pathMarker = "@@path="

  static func located(
    fromShellOutput text: String,
    environment: [String: String],
    installLocations: [String]? = nil
  ) throws -> ClaudeCode {
    var path: String?
    for line in text.split(whereSeparator: \.isNewline) where line.hasPrefix(pathMarker) {
      path = String(line.dropFirst(pathMarker.count))
    }
    var environment = environment
    if let path, path.isEmpty == false { environment["PATH"] = path }
    let installLocations = installLocations ?? Self.installLocations(home: environment["HOME"] ?? NSHomeDirectory())
    guard let executable = find(in: (environment["PATH"] ?? "").split(separator: ":").map(String.init) + installLocations) else {
      throw ClaudeCodeError.notInstalled
    }
    return ClaudeCode(executableURL: executable, environment: environment)
  }

  /// Where Claude Code's installers put `claude`: the native installer, the old local installer
  /// (which added a shell alias rather than a `PATH` entry), Homebrew and npm.
  static func installLocations(home: String) -> [String] {
    ["\(home)/.local/bin", "\(home)/.claude/local", "/opt/homebrew/bin", "/usr/local/bin"]
  }

  /// The first executable file named `claude` in `directories`.
  static func find(in directories: [String]) -> URL? {
    for directory in directories where directory.hasPrefix("/") {
      let candidate = URL(fileURLWithPath: directory, isDirectory: true).appendingPathComponent("claude")
      var isDirectory: ObjCBool = false
      if FileManager.default.fileExists(atPath: candidate.path, isDirectory: &isDirectory),
         isDirectory.boolValue == false,
         FileManager.default.isExecutableFile(atPath: candidate.path) {
        return candidate
      }
    }
    return nil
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
    try await Self.messages(in: sessionFile(sessionID: sessionID))
  }

  /// Where Claude Code keeps the session. It writes the file as it works, so an app that finds a
  /// `claude` still at work on a session can watch the file and read it again as it changes.
  ///
  /// - Throws: `ClaudeCodeError.sessionNotFound` when Claude Code has no file for `sessionID`.
  public func sessionFile(sessionID: String) async throws -> URL {
    // Claude Code says where it keeps its projects (it follows CLAUDE_CONFIG_DIR).
    guard let projects = try await authStatus()["projectsDirectory"]?.string else {
      throw ClaudeCodeError.unreadableStatus("no projectsDirectory field")
    }
    guard let file = SessionFile.find(sessionID: sessionID, in: URL(fileURLWithPath: projects, isDirectory: true)) else {
      throw ClaudeCodeError.sessionNotFound(sessionID)
    }
    return file
  }

  /// The conversation in a session file.
  ///
  /// - Parameter stillRunning: A `claude` is still working on the session, so a tool call with no
  ///   result yet is shown running rather than interrupted.
  @concurrent
  public static func messages(in sessionFile: URL, stillRunning: Bool = false) async throws -> [ChatMessage] {
    try SessionFile.messages(from: Data(contentsOf: sessionFile), stillRunning: stillRunning)
  }
}
#endif
