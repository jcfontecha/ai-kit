#if os(macOS)
import Foundation
import AIKit

/// Reads Claude Code's own session file (`<projects>/<project>/<session id>.jsonl`), the way the
/// Agent SDK's `getSessionMessages` does: entries link to their parent by `parentUuid`, and the
/// conversation is the chain that ends at the newest message. A compaction starts a new chain
/// whose boundary names the old one's end as `logicalParentUuid`; the chain continues there, so
/// the conversation before `/compact` stays.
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

  static func messages(from data: Data) throws -> [ChatMessage] {
    var entries: [String: JSONValue] = [:]
    var leaf: String?
    for line in data.split(separator: 0x0A) {
      guard let entry = try? JSONValue.decode(Data(line)), let uuid = entry["uuid"]?.string else { continue }
      entries[uuid] = entry
      let type = entry["type"]?.string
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
    return conversation(chain.reversed())
  }

  private static func conversation(_ chain: [JSONValue]) -> [ChatMessage] {
    var messages: [ChatMessage] = []
    var assistant: ChatMessage?
    var step: String?

    func flush() {
      if var message = assistant {
        // A tool call with no result was cut off: the turn was stopped or the process ended.
        for index in message.parts.indices {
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
          case "tool_result":
            guard let id = block["tool_use_id"]?.string else { continue }
            let text = ToolResult.text(block["content"])
            let failed = block["is_error"]?.bool == true
            assistant?.updateTool(id) { tool in
              if failed {
                tool.state = .outputError(errorText: text)
              } else {
                tool.output = .string(text)
                tool.state = .outputAvailable(preliminary: false)
              }
            }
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
            assistant?.parts.append(.tool(.init(
              toolCallID: id,
              toolName: name,
              providerExecuted: true,
              dynamic: true,
              input: block["input"],
              state: .inputAvailable
            )))
          default:
            continue
          }
        }

      default:
        continue
      }
    }
    flush()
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

extension ChatMessage {
  mutating func updateTool(_ toolCallID: String, _ update: (inout ChatToolPart) -> Void) {
    guard let index = parts.lastIndex(where: { part in
      guard case .tool(let tool) = part else { return false }
      return tool.toolCallID == toolCallID
    }), case .tool(var tool) = parts[index] else { return }
    update(&tool)
    parts[index] = .tool(tool)
  }
}
#endif
