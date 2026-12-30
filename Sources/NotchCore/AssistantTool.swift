import Foundation

/// Something the assistant can do on this Mac.
public struct AssistantTool: Sendable {
    public var name: String
    public var summary: String
    /// Shown in the panel while it runs.
    public var status: String
    var parameters: [Parameter] = []

    struct Parameter: Sendable {
        var name: String
        var type: String
        var summary: String
        var isRequired = true
        var choices: [String]?
    }

    private static let time = "Local time as yyyy-MM-ddTHH:mm"

    public static let all: [AssistantTool] = [
        .init(name: "open_app", summary: "Open or switch to an app by name.", status: "Opening the app", parameters: [
            .init(name: "name", type: "string", summary: "App name, such as Safari"),
        ]),
        .init(name: "open_url", summary: "Open a web page in the default browser, including search pages on specific sites.",
              status: "Opening the page", parameters: [
            .init(name: "url", type: "string", summary: "A full http or https address"),
        ]),
        .init(name: "set_timer", summary: "Start a countdown in the notch.", status: "Setting a timer", parameters: [
            .init(name: "seconds", type: "integer", summary: "Length in seconds"),
            .init(name: "label", type: "string", summary: "What it's for, such as Pasta", isRequired: false),
        ]),
        .init(name: "cancel_timers", summary: "Cancel timers.", status: "Cancelling", parameters: [
            .init(name: "label", type: "string", summary: "Only timers with this label. Leave out for all.", isRequired: false),
        ]),
        .init(name: "create_reminder", summary: "Add a reminder to the Reminders app.", status: "Adding a reminder", parameters: [
            .init(name: "title", type: "string", summary: "What to be reminded of"),
            .init(name: "due", type: "string", summary: time, isRequired: false),
        ]),
        .init(name: "list_events", summary: "Calendar events between two times.", status: "Checking your calendar", parameters: [
            .init(name: "start", type: "string", summary: time),
            .init(name: "end", type: "string", summary: time),
        ]),
        .init(name: "create_event", summary: "Add an event to the default calendar.", status: "Adding to your calendar", parameters: [
            .init(name: "title", type: "string", summary: "Event title"),
            .init(name: "start", type: "string", summary: time),
            .init(name: "end", type: "string", summary: time + ". Defaults to an hour after start.", isRequired: false),
            .init(name: "location", type: "string", summary: "Where it is", isRequired: false),
        ]),
        .init(name: "control_music", summary: "Control Spotify or Apple Music, or ask what's playing.", status: "Checking the music", parameters: [
            .init(name: "action", type: "string", summary: "What to do", choices: ["play", "pause", "next", "previous", "now_playing"]),
        ]),
        .init(name: "set_volume", summary: "Set the Mac's output volume.", status: "Changing the volume", parameters: [
            .init(name: "percent", type: "integer", summary: "0 to 100"),
        ]),
        .init(name: "list_shortcuts", summary: "Names of the user's shortcuts from the Shortcuts app.", status: "Checking your shortcuts"),
        .init(name: "run_shortcut", summary: "Run one of the user's shortcuts. The user is asked to confirm.", status: "Running a shortcut", parameters: [
            .init(name: "name", type: "string", summary: "Exact name from list_shortcuts"),
        ]),
        .init(name: "mac_status", summary: "Memory, CPU, disk, network, battery, running timers, and what the user's Claude Code sessions are doing.",
              status: "Checking your Mac"),
    ]

    var definition: [String: Any] {
        var properties: [String: Any] = [:]
        for item in parameters {
            var schema: [String: Any] = ["type": item.type, "description": item.summary]
            if let choices = item.choices { schema["enum"] = choices }
            properties[item.name] = schema
        }
        return [
            "name": name, "description": summary,
            "inputSchema": ["type": "object", "properties": properties,
                            "required": parameters.filter(\.isRequired).map(\.name)] as [String: Any],
        ]
    }
}

/// A tool's input, straight from JSON.
public struct ToolInput: @unchecked Sendable {
    let values: [String: Any]
    public init(_ values: [String: Any]) { self.values = values }

    public func string(_ key: String) -> String? {
        let text = (values[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return text?.isEmpty == false ? text : nil
    }

    public func integer(_ key: String) -> Int? {
        if let number = values[key] as? Double { return Int(exactly: number.rounded()) }
        return (values[key] as? Int) ?? string(key).flatMap(Int.init)
    }

    public func date(_ key: String, timeZone: TimeZone = .current) -> Date? {
        guard let text = string(key) else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm"
        return formatter.date(from: String(text.prefix(16)))
    }
}

public struct ToolError: Error {
    public var message: String
    public init(_ message: String) { self.message = message }
}

/// The part of the Model Context Protocol needed to offer tools over a line-based connection.
public struct ToolServer: Sendable {
    public typealias Handler = @Sendable (_ tool: String, _ input: ToolInput) async throws -> String
    let handler: Handler
    public init(handler: @escaping Handler) { self.handler = handler }

    /// The reply to one line, or nil when none is due.
    public func reply(to line: Data) async -> Data? {
        guard let request = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let method = request["method"] as? String,
              let id = request["id"], !(id is NSNull) else { return nil }
        let params = request["params"] as? [String: Any] ?? [:]
        var response: [String: Any] = ["jsonrpc": "2.0", "id": id]

        switch method {
        case "initialize":
            response["result"] = [
                "protocolVersion": params["protocolVersion"] as? String ?? "2025-06-18",
                "capabilities": ["tools": [String: Any]()],
                "serverInfo": ["name": "notch", "version": "1"],
            ] as [String: Any]
        case "ping":
            response["result"] = [String: Any]()
        case "tools/list":
            response["result"] = ["tools": AssistantTool.all.map(\.definition)]
        case "tools/call":
            let name = params["name"] as? String ?? ""
            let input = ToolInput(params["arguments"] as? [String: Any] ?? [:])
            var text: String, failed = false
            do {
                guard AssistantTool.all.contains(where: { $0.name == name }) else { throw ToolError("Unknown tool.") }
                text = try await handler(name, input)
            } catch {
                text = (error as? ToolError)?.message ?? error.localizedDescription
                failed = true
            }
            response["result"] = ["content": [["type": "text", "text": text]], "isError": failed] as [String: Any]
        default:
            response["error"] = ["code": -32601, "message": "Method not found"] as [String: Any]
        }
        guard var data = try? JSONSerialization.data(withJSONObject: response) else { return nil }
        data.append(0x0A)
        return data
    }
}
