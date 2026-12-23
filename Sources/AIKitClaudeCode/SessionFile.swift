#if os(macOS)
import Foundation
import AIKit

/// Reads Claude Code's own session file (`<projects>/<project>/<session id>.jsonl`), the way the
/// Agent SDK's `getSessionMessages` does: entries link to their parent by `parentUuid`, and the
/// conversation is the chain that ends at the newest message. A compaction starts a new chain
/// whose boundary names the old one's end as `logicalParentUuid`; the chain continues there, so
/// the conversation before `/compact` stays.
///
/// Tool calls made together branch: each result hangs off its own call, and the chain goes on from
/// one of them. So results are taken from the whole file, by the id of the call they answer.
enum SessionFile {
  static func find(sessionID: String, in projects: URL) -> URL? {
    // Session ids are UUIDs; anything else never names a file.
    guard UUID(uuidString: sessionID) != nil else { return nil }
    let manager = FileManager.default
    guard let projectDirectories = try? manager.contentsOfDirectory(
      at: projects,
      includingPropertiesForKeys: nil,
      options: [.skipsHiddenFiles]
    ) else { return nil }
    for directory in projectDirectories {
      let file = directory.appendingPathComponent("\(sessionID).jsonl")
      if manager.fileExists(atPath: file.path) { return file }
    }
    return nil
  }

  /// - Parameter stillRunning: Claude Code is still writing the session, so a call with no result yet
  ///   is running, not cut off.
  static func messages(from data: Data, stillRunning: Bool = false) throws -> [ChatMessage] {
    var entries: [String: JSONValue] = [:]
    var results: [String: JSONValue] = [:]
    var leaf: String?
    for line in data.split(separator: 0x0A) {
      guard let entry = try? JSONValue.decode(Data(line)), let uuid = entry["uuid"]?.string else { continue }
      entries[uuid] = entry
      let type = entry["type"]?.string
      if type == "user" {
        for block in entry["message"]?["content"]?.array ?? [] where block["type"]?.string == "tool_result" {
          if let id = block["tool_use_id"]?.string { results[id] = block }
        }
      }
      if type == "user" || type == "assistant", entry["isSidechain"]?.bool != true {
        leaf = uuid
      }
    }

    var chain: [JSONValue] = []
    var seen: Set<String> = []
    var next = leaf
    while let uuid = next, seen.insert(uuid).inserted, let entry = entries[uuid] {
      chain.append(entry)
      next = entry["parentUuid"]?.string ?? entry["logicalParentUuid"]?.string
    }
    return conversation(chain.reversed(), results: results, stillRunning: stillRunning)
  }

  private static func conversation(
    _ chain: [JSONValue],
    results: [String: JSONValue],
    stillRunning: Bool
  ) -> [ChatMessage] {
    var messages: [ChatMessage] = []
    var assistant: ChatMessage?
    var step: String?

    func flush(last: Bool = false) {
      if var message = assistant {
        // A tool call with no result was cut off: the turn was stopped or the process ended.
        for index in message.parts.indices where (last && stillRunning) == false {
          guard case .tool(var tool) = message.parts[index], tool.state == .inputAvailable else { continue }
          tool.state = .outputError(errorText: interruptedToolText)
          message.parts[index] = .tool(tool)
        }
        messages.append(message)
      }
      assistant = nil
      step = nil
    }

    for entry in chain {
      guard entry["isSidechain"]?.bool != true,
            entry["isMeta"]?.bool != true,
            entry["isCompactSummary"]?.bool != true,
            let uuid = entry["uuid"]?.string,
            let message = entry["message"] else { continue }

      switch entry["type"]?.string {
      case "user":
        let blocks: [JSONValue]
        if let text = message["content"]?.string {
          blocks = [.object(["type": .string("text"), "text": .string(text)])]
        } else {
          blocks = message["content"]?.array ?? []
        }
        var parts: [ChatMessagePart] = []
        for block in blocks {
          switch block["type"]?.string {
          case "text":
            guard let text = block["text"]?.string, text.hasPrefix(interruptionMarker) == false else { continue }
            parts.append(.text(.init(id: "\(uuid)-\(parts.count)", text: text, state: .done)))
          case "image":
            guard let source = block["source"], source["type"]?.string == "base64",
                  let data = source["data"]?.string else { continue }
            parts.append(.file(.init(data: .base64(data), mediaType: source["media_type"]?.string)))
          default:
            continue
          }
        }
        if parts.isEmpty == false {
          flush()
          messages.append(ChatMessage(id: uuid, role: .user, parts: parts))
        }

      case "assistant":
        if assistant == nil { assistant = ChatMessage(id: uuid, role: .assistant, parts: []) }
        let messageID = message["id"]?.string ?? uuid
        if messageID != step {
          assistant?.parts.append(.stepStart)
          step = messageID
        }
        for block in message["content"]?.array ?? [] {
          let partID = "\(uuid)-\(assistant?.parts.count ?? 0)"
          switch block["type"]?.string {
          case "text":
            guard let text = block["text"]?.string, text.isEmpty == false else { continue }
            assistant?.parts.append(.text(.init(id: partID, text: text, state: .done)))
          case "thinking":
            guard let text = block["thinking"]?.string, text.isEmpty == false else { continue }
            assistant?.parts.append(.reasoning(.init(id: partID, text: text, state: .done)))
          case "tool_use":
            guard let id = block["id"]?.string, let name = block["name"]?.string else { continue }
            var tool = ChatToolPart(
              toolCallID: id,
              toolName: name,
              providerExecuted: true,
              dynamic: true,
              input: block["input"],
              state: .inputAvailable
            )
            if let result = results[id] {
              let text = ToolResult.text(result["content"])
              if result["is_error"]?.bool == true {
                tool.state = .outputError(errorText: text)
              } else {
                tool.output = .string(text)
                tool.state = .outputAvailable(preliminary: false)
              }
            }
            assistant?.parts.append(.tool(tool))
          default:
            continue
          }
        }

      default:
        continue
      }
    }
    flush(last: true)
    return messages
  }

  /// A reloaded tool call's error when it never got a result.
  static let interruptedToolText = "Interrupted before it finished."

  /// The text Claude Code records in place of a turn the user stopped.
  static let interruptionMarker = "[Request interrupted by user"
}

enum ToolResult {
  /// A `tool_result` block's content as text: a string, or its text blocks joined.
  static func text(_ content: JSONValue?) -> String {
    if let text = content?.string { return text }
    return (content?.array ?? []).compactMap { $0["text"]?.string }.joined(separator: "\n")
  }
}
#endif
