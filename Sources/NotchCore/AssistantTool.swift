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
        .init(name: "close_app", summary: "Quit an app. It asks the user itself about anything unsaved.", status: "Closing the app", parameters: [
            .init(name: "name", type: "string", summary: "App name. Leave out for the one that was last talked about, or else the one in front.", isRequired: false),
        ]),
        .init(name: "open_url", summary: "Open a web page in the default browser, including search pages on specific sites.",
              status: "Opening the page", parameters: [
            .init(name: "url", type: "string", summary: "A full http or https address"),
        ]),
        .init(name: "set_timer", summary: "Start a timer.", status: "Setting a timer", parameters: [
            .init(name: "seconds", type: "integer", summary: "Length in seconds"),
            .init(name: "label", type: "string", summary: "What it's for, such as Pasta", isRequired: false),
        ]),
        .init(name: "cancel_timers", summary: "Cancel timers.", status: "Cancelling", parameters: [
            .init(name: "label", type: "string", summary: "Only timers with this label. Leave out for all.", isRequired: false),
        ]),
        .init(name: "set_alarm", summary: "Ring at a time of day. For a length of time use set_timer.", status: "Setting an alarm", parameters: [
            .init(name: "time", type: "string", summary: "24-hour HH:mm. Rings the next time it's that late"),
            .init(name: "date", type: "string", summary: "yyyy-MM-dd, only for a day other than the next time", isRequired: false),
            .init(name: "days", type: "string", summary: "To repeat: every day, weekdays, weekends, or names such as monday, friday", isRequired: false),
            .init(name: "label", type: "string", summary: "What it's for", isRequired: false),
        ]),
        .init(name: "cancel_alarms", summary: "Cancel alarms. mac_status lists them.", status: "Cancelling", parameters: [
            .init(name: "time", type: "string", summary: "Only the one at this time, 24-hour HH:mm. Leave out for all.", isRequired: false),
        ]),
        .init(name: "create_reminder", summary: "Add a reminder to the Reminders app.", status: "Adding a reminder", parameters: [
            .init(name: "title", type: "string", summary: "What to be reminded of"),
            .init(name: "due", type: "string", summary: time, isRequired: false),
            .init(name: "place", type: "string", summary: "To be reminded at a place instead: its name or address, or here", isRequired: false),
            .init(name: "when", type: "string", summary: "On getting to the place, or on leaving it", isRequired: false, choices: ["arrive", "leave"]),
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
        .init(name: "control_music", summary: "Control the song or video playing in any app, browsers included, or ask what it is.", status: "Checking the music", parameters: [
            .init(name: "action", type: "string", summary: "What to do", choices: ["play", "pause", "next", "previous", "now_playing"]),
        ]),
        .init(name: "set_volume", summary: "Set the Mac's output volume.", status: "Changing the volume", parameters: [
            .init(name: "percent", type: "integer", summary: "0 to 100"),
        ]),
        .init(name: "list_shortcuts", summary: "Names of the user's shortcuts from the Shortcuts app.", status: "Checking your shortcuts"),
        .init(name: "run_shortcut", summary: "Run one of the user's shortcuts.", status: "Running a shortcut", parameters: [
            .init(name: "name", type: "string", summary: "Exact name from list_shortcuts"),
            .init(name: "critical", type: "boolean", summary: "True only if this is hard to undo or could seriously harm the user: resigning, deleting, paying, signing. The user is then asked.", isRequired: false),
        ]),
        .init(name: "mac_status", summary: "Memory, CPU, disk, network, battery, running timers, alarms, and what the user's Claude Code sessions are doing.",
              status: "Checking your Mac"),
        .init(name: "app_look", summary: "Open or switch to any app and read its window as text. Things that can be pressed or typed in are numbered.",
              status: "Looking at the app", parameters: [
            .init(name: "app", type: "string", summary: "App name, such as Slack"),
        ]),
        .init(name: "app_message", summary: """
            Send one direct message, start to finish: opens the person's chat, types, sends. Much faster and safer than app_do, so always use it \
            first, with the browser as the app for X/Twitter, WhatsApp, Instagram or LinkedIn on the web. If nothing was sent, it says why and \
            shows the window: get to the chat with app_do, then use this again.
            """, status: "Sending the message", parameters: [
            .init(name: "app", type: "string", summary: "App the chat is in: Slack, Discord, WhatsApp, Messages, or the browser's name"),
            .init(name: "person", type: "string", summary: "Their name as the user said it, or as shown on screen"),
            .init(name: "text", type: "string", summary: "The message, on one line"),
        ]),
        .init(name: "app_do", summary: """
            Use an app: several steps at once, then its window as text again. One step per line: press N (number from the last look), \
            type TEXT (into the focused field), key NAME (such as cmd+k, return, down), wait SECONDS.
            """, status: "Using the app", parameters: [
            .init(name: "app", type: "string", summary: "App name"),
            .init(name: "steps", type: "string", summary: "Up to 12 lines, such as: key cmd+k\\ntype Sam\\nwait 1"),
            .init(name: "critical", type: "boolean", summary: "True only if this is hard to undo or could seriously harm the user: resigning, deleting, paying, signing. The user is then asked.", isRequired: false),
        ]),
        .init(name: "remember", summary: "Keep one lasting fact or preference about the user for future conversations.", status: "Remembering", parameters: [
            .init(name: "fact", type: "string", summary: "One short sentence, such as: Rowan is the designer on wallet"),
        ]),
        .init(name: "forget", summary: "Forget something remembered.", status: "Forgetting", parameters: [
            .init(name: "words", type: "string", summary: "Words that are in it"),
        ]),
        .init(name: "save_note", summary: "Write down a note for the user, or add to one.", status: "Writing it down", parameters: [
            .init(name: "text", type: "string", summary: "What to write"),
            .init(name: "title", type: "string", summary: "Title of a new or existing note. Leave out for today's notes.", isRequired: false),
        ]),
        .init(name: "find_notes", summary: "Read the user's notes. Lists them without a query.", status: "Checking your notes", parameters: [
            .init(name: "query", type: "string", summary: "Words in the note", isRequired: false),
        ]),
        .init(name: "read_page", summary: "Read a web page in the background, without opening anything on screen.", status: "Reading the page", parameters: [
            .init(name: "url", type: "string", summary: "A full http or https address"),
        ]),
        .init(name: "weather", summary: "The weather or the sun's times, as finished lines.", status: "Looking at the sky", parameters: [
            .init(name: "place", type: "string", summary: "City, and its region or country if needed. Leave out for where the user is.", isRequired: false),
            .init(name: "show", type: "string", summary: "Today and its hours, the week, or sunrise and sunset", isRequired: false, choices: ["day", "week", "sun"]),
            .init(name: "day", type: "string", summary: "yyyy-MM-dd, if it isn't today", isRequired: false),
        ]),
        .init(name: "where_am_i", summary: "Where the user is now, as a finished line.", status: "Finding you"),
        .init(name: "nearby", summary: "Places around the user or around somewhere else, nearest first, as finished lines with a map.", status: "Looking around", parameters: [
            .init(name: "what", type: "string", summary: "Such as coffee, pharmacy, parking, or a shop's name"),
            .init(name: "near", type: "string", summary: "Somewhere else to look around. Leave out for where the user is.", isRequired: false),
        ]),
        .init(name: "route", summary: "How long and how far it is to a place now, as a finished line with a map and a button for directions.", status: "Finding the way", parameters: [
            .init(name: "to", type: "string", summary: "Name or address"),
            .init(name: "from", type: "string", summary: "Leave out for where the user is.", isRequired: false),
            .init(name: "by", type: "string", summary: "Car unless the user says", isRequired: false, choices: ["car", "walk", "transit"]),
        ]),
        .init(name: "exchange_rate", summary: "Convert money at today's rate, as a finished line.", status: "Checking the rate", parameters: [
            .init(name: "amount", type: "number", summary: "How much"),
            .init(name: "from", type: "string", summary: "Currency code, such as USD"),
            .init(name: "to", type: "string", summary: "Currency code, such as NPR"),
        ]),
        .init(name: "see_screen", summary: "Take a screenshot of what the user sees. For questions about the screen, or when app_look isn't enough.",
              status: "Looking at your screen"),
        .init(name: "find_files", summary: "Find files and folders on this Mac by name or by what's in them.", status: "Looking for files", parameters: [
            .init(name: "query", type: "string", summary: "Words from the name or the contents"),
            .init(name: "names_only", type: "boolean", summary: "Match names only. Try this first when the user knows the name.", isRequired: false),
        ]),
        .init(name: "open_file", summary: "Open a file or folder that find_files returned.", status: "Opening it", parameters: [
            .init(name: "path", type: "string", summary: "Exact path from find_files"),
        ]),
        .init(name: "conductor_workspaces", summary: "The user's workspaces in Conductor, the app where their coding agents work, with repository, branch and status.",
              status: "Checking Conductor", parameters: [
            .init(name: "query", type: "string", summary: "Words from the workspace, repository or branch name. Leave out for all.", isRequired: false),
        ]),
        .init(name: "conductor_open", summary: "Switch Conductor to a workspace.", status: "Opening Conductor", parameters: [
            .init(name: "id", type: "string", summary: "Workspace id from conductor_workspaces"),
        ]),
        .init(name: "conductor_new_task", summary: "Open Conductor's new workspace form with a task filled in. The user presses Create.",
              status: "Opening Conductor", parameters: [
            .init(name: "repo", type: "string", summary: "Repository name from conductor_workspaces"),
            .init(name: "task", type: "string", summary: "Clear instructions for the coding agent, in the user's words where possible"),
        ]),
        .init(name: "call_notes", summary: "Notes and transcripts of the user's past calls. Lists them, or reads one.", status: "Checking your calls", parameters: [
            .init(name: "name", type: "string", summary: "Exact name from the list, to read that call. Leave out to list them.", isRequired: false),
        ]),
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

    public func bool(_ key: String) -> Bool { values[key] as? Bool ?? (string(key)?.lowercased() == "true") }

    public func number(_ key: String) -> Double? {
        values[key] as? Double ?? (values[key] as? Int).map(Double.init) ?? string(key).flatMap { Double($0.filter { $0 != "," }) }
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
    public static let declined = "The user said no."
    public var message: String
    public init(_ message: String) { self.message = message }
}

/// What a tool gives back: text, and sometimes a picture.
public struct ToolReply: Sendable {
    public var text: String
    public var jpeg: Data?
    public init(_ text: String, jpeg: Data? = nil) {
        self.text = text
        self.jpeg = jpeg
    }
}

/// The part of the Model Context Protocol needed to offer tools over a line-based connection.
public struct ToolServer: Sendable {
    public typealias Handler = @Sendable (_ tool: String, _ input: ToolInput) async throws -> ToolReply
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
            var content: [[String: Any]], failed = false
            do {
                guard AssistantTool.all.contains(where: { $0.name == name }) else { throw ToolError("Unknown tool.") }
                let reply = try await handler(name, input)
                content = [["type": "text", "text": reply.text]]
                if let jpeg = reply.jpeg { content.append(["type": "image", "data": jpeg.base64EncodedString(), "mimeType": "image/jpeg"]) }
            } catch {
                content = [["type": "text", "text": (error as? ToolError)?.message ?? error.localizedDescription]]
                failed = true
            }
            response["result"] = ["content": content, "isError": failed] as [String: Any]
        default:
            response["error"] = ["code": -32601, "message": "Method not found"] as [String: Any]
        }
        guard var data = try? JSONSerialization.data(withJSONObject: response) else { return nil }
        data.append(0x0A)
        return data
    }
}
