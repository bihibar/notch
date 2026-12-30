import AppKit
import EventKit
import NotchCore

/// Carries out the assistant's tools.
@MainActor
final class MacActions {
    private unowned let model: AppModel
    private let events = EKEventStore()

    init(model: AppModel) { self.model = model }

    func perform(_ tool: String, _ input: ToolInput) async throws -> String {
        switch tool {
        case "open_app":
            let name = try input.require("name")
            // A name only, so this can't be pointed at an arbitrary file.
            guard !name.contains("/") else { throw ToolError("Use the app's name, not a path.") }
            guard await Command.run("/usr/bin/open", ["-a", name]).ok else { throw ToolError("There's no app called \(name).") }
            return "Opened \(name)."

        case "open_url":
            guard let url = URL(string: try input.require("url")), let host = url.host(),
                  ["http", "https"].contains(url.scheme?.lowercased()) else { throw ToolError("That isn't a web address.") }
            // Once web results are in the conversation, a page could be steering where this goes.
            if model.assistant.hasSearchedWeb { try await confirm("Open \(host)?", "Open") }
            guard NSWorkspace.shared.open(url) else { throw ToolError("The page couldn't be opened.") }
            return "Opened."

        case "set_timer":
            guard let seconds = input.integer("seconds"), (1...86_400).contains(seconds) else {
                throw ToolError("Timers can run from one second to 24 hours.")
            }
            model.addTimer(Countdown(label: input.string("label") ?? "Timer", end: Date().addingTimeInterval(Double(seconds))))
            return "Timer started."

        case "cancel_timers":
            let count = model.cancelTimers(label: input.string("label"))
            return count == 0 ? "No matching timers." : "Cancelled \(count)."

        case "create_reminder":
            guard try await events.requestFullAccessToReminders() else { throw ToolError(Self.noAccess("Reminders")) }
            let reminder = EKReminder(eventStore: events)
            reminder.title = try input.require("title")
            reminder.calendar = events.defaultCalendarForNewReminders()
            if input.string("due") != nil {
                let due = try input.requireDate("due")
                reminder.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: due)
                reminder.addAlarm(EKAlarm(absoluteDate: due))
            }
            try events.save(reminder, commit: true)
            return "Added to \(reminder.calendar?.title ?? "Reminders")."

        case "list_events":
            guard try await events.requestFullAccessToEvents() else { throw ToolError(Self.noAccess("Calendars")) }
            let start = try input.requireDate("start"), end = try input.requireDate("end")
            guard start < end else { throw ToolError("The end must be after the start.") }
            let found = events.events(matching: events.predicateForEvents(withStart: start, end: end, calendars: nil))
                .sorted { $0.startDate < $1.startDate }.prefix(40)
            if found.isEmpty { return "Nothing scheduled." }
            return found.map { event in
                let when = event.isAllDay
                    ? event.startDate.formatted(date: .abbreviated, time: .omitted) + " all day"
                    : "\(event.startDate.formatted(date: .abbreviated, time: .shortened)) to \(event.endDate.formatted(date: .omitted, time: .shortened))"
                let place = event.location.flatMap { $0.isEmpty ? nil : ", at \($0)" } ?? ""
                return "\(when): \(event.title ?? "Untitled")\(place)"
            }.joined(separator: "\n")

        case "create_event":
            guard try await events.requestFullAccessToEvents() else { throw ToolError(Self.noAccess("Calendars")) }
            let event = EKEvent(eventStore: events)
            event.title = try input.require("title")
            event.startDate = try input.requireDate("start")
            event.endDate = input.string("end") == nil ? event.startDate.addingTimeInterval(3600) : try input.requireDate("end")
            guard event.startDate <= event.endDate else { throw ToolError("The end must be after the start.") }
            event.location = input.string("location")
            event.calendar = events.defaultCalendarForNewEvents
            try events.save(event, span: .thisEvent, commit: true)
            return "Added to \(event.calendar?.title ?? "Calendar")."

        case "control_music":
            return try await music(try input.require("action"))

        case "set_volume":
            guard let percent = input.integer("percent") else { throw ToolError("Which volume, from 0 to 100?") }
            let value = min(100, max(0, percent))
            let result = await Command.run("/usr/bin/osascript", ["-e", "set volume output volume \(value)"])
            guard result.ok else { throw ToolError("The volume couldn't be changed.") }
            return "Volume is \(value)%."

        case "list_shortcuts":
            let names = await shortcuts()
            return names.isEmpty ? "The user has no shortcuts." : names.joined(separator: "\n")

        case "run_shortcut":
            let name = try input.require("name")
            guard await shortcuts().contains(name) else { throw ToolError("There's no shortcut called \(name).") }
            try await confirm("Run the shortcut “\(name)”?", "Run")
            let result = await Command.run("/usr/bin/shortcuts", ["run", name], timeout: 60)
            guard result.ok else { throw ToolError("The shortcut failed. \(result.output.prefix(300))") }
            return result.output.isEmpty ? "Done." : String(result.output.prefix(2000))

        case "mac_status":
            return model.statusReport()

        default:
            throw ToolError("Unknown tool.")
        }
    }

    private func confirm(_ question: String, _ button: String) async throws {
        guard await model.assistant.confirm(question, button: button) else { throw ToolError("The user said no.") }
    }

    private func shortcuts() async -> [String] {
        await Command.run("/usr/bin/shortcuts", ["list"]).output.split(separator: "\n").map(String.init)
    }

    private func music(_ action: String) async throws -> String {
        let commands = ["play": "play", "pause": "pause", "next": "next track", "previous": "previous track", "now_playing": ""]
        guard let command = commands[action] else { throw ToolError("Unknown action.") }
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        let player: String
        if running.contains("com.spotify.client") { player = "Spotify" }
        else if running.contains("com.apple.Music") || action == "play" { player = "Music" }
        else { throw ToolError("Neither Spotify nor Music is open.") }

        // Built only from the fixed words above.
        if !command.isEmpty {
            let result = await Command.run("/usr/bin/osascript", ["-e", "tell application \"\(player)\" to \(command)"])
            guard result.ok else {
                throw ToolError("\(player) didn't respond. Notch may need permission in System Settings > Privacy & Security > Automation.")
            }
            if action == "pause" { return "Paused." }
        }
        let track = await Command.run("/usr/bin/osascript",
                                      ["-e", "tell application \"\(player)\" to (name of current track) & \" by \" & (artist of current track)"])
        return track.ok ? "\(player): \(track.output)" : "Done, but nothing is loaded in \(player)."
    }

    private static func noAccess(_ app: String) -> String {
        "Notch isn't allowed to use \(app). The user can change this in System Settings > Privacy & Security > \(app)."
    }
}

private extension ToolInput {
    func require(_ key: String) throws -> String {
        guard let value = string(key) else { throw ToolError("Missing \(key).") }
        return value
    }

    func requireDate(_ key: String) throws -> Date {
        guard let value = date(key) else { throw ToolError("\(key) must look like 2026-01-31T09:00.") }
        return value
    }
}
