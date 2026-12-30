import Foundation

/// The words for talking to Codex, which answers with the user's ChatGPT account.
public enum CodexTalk {
    /// Codex as a service, without the user's own tools. `servers` are the ones in their settings.
    public static func arguments(socket: String?, servers: [String]) -> [String] {
        var settings = servers.map { "mcp_servers.\($0).enabled=false" }
        settings += ["apps", "plugins", "remote_plugin", "shell_tool", "unified_exec", "browser_use", "browser_use_external", "in_app_browser", "computer_use", "image_generation",
                     "multi_agent", "hooks", "memories", "goals", "skill_search", "tool_suggest"].map { "features.\($0)=false" }
        settings += ["notify=[]", "project_doc_max_bytes=0", "web_search=\"\(socket == nil ? "disabled" : "live")\""]
        if let socket {
            settings += ["mcp_servers.notch.command=\"/usr/bin/nc\"", "mcp_servers.notch.args=[\"-U\", \(quoted(socket))]", "mcp_servers.notch.default_tools_approval_mode=\"approve\""]
        }
        return ["app-server"] + settings.flatMap { ["-c", $0] }
    }

    private static func quoted(_ text: String) -> String { "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\"" }

    /// The tool servers in Codex's settings, as they're written there.
    public static func servers(in settings: String) -> [String] {
        var names: [String] = []
        for line in settings.split(separator: "\n") {
            guard let match = line.firstMatch(of: #/^\s*\[mcp_servers\.("[^"]+"|[A-Za-z0-9_\-]+)[\].]/#) else { continue }
            if !names.contains(String(match.1)) { names.append(String(match.1)) }
        }
        return names
    }

    public static func line(_ method: String, id: Int? = nil, _ parameters: [String: Any] = [:]) -> Data {
        var object: [String: Any] = ["method": method, "params": parameters]
        object["id"] = id
        return ((try? JSONSerialization.data(withJSONObject: object)) ?? Data()) + [0x0A]
    }

    public static func thread(model: String?, instructions: String, directory: String) -> [String: Any] {
        var thread: [String: Any] = ["ephemeral": true, "cwd": directory, "sandbox": "read-only", "approvalPolicy": "never", "baseInstructions": instructions]
        thread["model"] = model
        return thread
    }

    public static func assistantThread(model: String?, memory: String, directory: String) -> [String: Any] { thread(model: model, instructions: Assistant.instructions(memory: memory) + "\nThe brackets at the start of a message are from the app, not from the user. Your reply never has any: begin with the answer itself.", directory: directory) }

    public static func turn(thread: String, _ text: String, images: [Data] = []) -> [String: Any] {
        ["threadId": thread, "effort": "low",
         "input": images.map { ["type": "image", "url": "data:image/jpeg;base64," + $0.base64EncodedString()] } + [["type": "text", "text": text]]]
    }

    public static func words(_ text: String, isDictated: Bool, isCall: Bool, screen: String, window: String) -> String {
        Assistant.words(text, isDictated: isDictated, isCall: isCall, screen: screen, window: window, now: Date(), timeZone: .current)
    }

    public enum News: Equatable, Sendable {
        case started
        /// The model this account answers with. What's in the user's settings may not be available to it.
        case model(String?)
        case thread(String)
        case turn(String)
        case event(Assistant.Event)
        /// Codex wants something approved. Nothing here can.
        case asks(Int)
        case failed(id: Int, String)
    }

    /// Each kind of request has its own number, which comes back with the answer.
    public static let start = 1, models = 2, newThread = 3, newTurn = 4, interruption = 5

    public static func news(from line: Data) -> News? {
        guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return nil }
        let method = object["method"] as? String, parameters = object["params"] as? [String: Any] ?? [:]
        if let id = object["id"] as? Int {
            if method != nil { return .asks(id) }
            if let error = object["error"] as? [String: Any] { return .failed(id: id, reason(error)) }
            let result = object["result"] as? [String: Any] ?? [:]
            switch id {
            case start: return .started
            case models:
                let all = result["data"] as? [[String: Any]] ?? []
                return .model((all.first { $0["isDefault"] as? Bool == true } ?? all.first)?["id"] as? String)
            case newThread: return ((result["thread"] as? [String: Any])?["id"] as? String).map(News.thread)
            case newTurn: return ((result["turn"] as? [String: Any])?["id"] as? String).map(News.turn)
            default: return nil
            }
        }
        switch method {
        case "item/agentMessage/delta": return (parameters["delta"] as? String).map { .event(.text($0)) }
        case "item/started":
            let item = parameters["item"] as? [String: Any]
            switch item?["type"] as? String {
            case "agentMessage": return .event(.textStart)
            case "mcpToolCall": return (item?["tool"] as? String).map { .event(.tool("mcp__notch__" + $0)) }
            case "webSearch": return .event(.tool("WebSearch"))
            default: return nil
            }
        case "turn/completed":
            let turn = parameters["turn"] as? [String: Any]
            guard turn?["status"] as? String == "failed" else { return .event(.finished(error: nil)) }
            return .event(.finished(error: reason(turn?["error"] as? [String: Any] ?? [:])))
        default: return nil
        }
    }

    /// Errors from the service come as JSON inside the message.
    private static func reason(_ error: [String: Any]) -> String {
        let message = error["message"] as? String ?? "Something went wrong."
        guard let inner = try? JSONSerialization.jsonObject(with: Data(message.utf8)) as? [String: Any] else { return message }
        return (inner["error"] as? [String: Any])?["message"] as? String ?? inner["detail"] as? String ?? message
    }
}
