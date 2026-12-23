import Foundation

/// The only things Recall reads from an agent's output. Everything else is ignored.
enum AgentEvent: Equatable, Sendable {
    case text(String)
    case turnStarted(id: String)
    case turnEnded
    case turnFailed(String)
    case response(id: Int, threadID: String?, error: String?)
    /// The agent asked for permission to do something. Recall always refuses.
    case permissionRequest(id: String, isNumeric: Bool)
}

enum ClaudeEventParser {
    static func parse(_ line: Data, interrupted: Bool = false) -> AgentEvent? {
        guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let type = object["type"] as? String else { return nil }
        switch type {
        case "stream_event":
            guard object["parent_tool_use_id"] as? String == nil,
                  let event = object["event"] as? [String: Any],
                  event["type"] as? String == "content_block_delta",
                  let delta = event["delta"] as? [String: Any],
                  delta["type"] as? String == "text_delta",
                  let text = delta["text"] as? String else { return nil }
            return .text(text)
        case "result":
            if interrupted || object["is_error"] as? Bool != true { return .turnEnded }
            return .turnFailed(object["result"] as? String ?? "Claude couldn’t finish this answer.")
        default:
            return nil
        }
    }
}

enum CodexEventParser {
    static func parse(_ line: Data) -> AgentEvent? {
        guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return nil }
        let params = object["params"] as? [String: Any] ?? [:]
        guard let method = object["method"] as? String else {
            guard let id = object["id"] as? Int else { return nil }
            let thread = (object["result"] as? [String: Any])?["thread"] as? [String: Any]
            let error = (object["error"] as? [String: Any])?["message"] as? String
            return .response(id: id, threadID: thread?["id"] as? String, error: error)
        }
        // A request from the server carries both an id and a method.
        if let id = object["id"] {
            return .permissionRequest(id: "\(id)", isNumeric: id is NSNumber)
        }
        switch method {
        case "item/agentMessage/delta":
            return (params["delta"] as? String).map(AgentEvent.text)
        case "turn/started":
            return ((params["turn"] as? [String: Any])?["id"] as? String).map(AgentEvent.turnStarted)
        case "turn/completed":
            let turn = params["turn"] as? [String: Any]
            if turn?["status"] as? String == "failed" {
                let message = (turn?["error"] as? [String: Any])?["message"] as? String
                return .turnFailed(message ?? "Codex couldn’t finish this answer.")
            }
            return .turnEnded
        default:
            return nil
        }
    }
}
