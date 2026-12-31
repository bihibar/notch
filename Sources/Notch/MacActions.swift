import AppKit
import CoreLocation
import EventKit
import NotchCore

/// Carries out the assistant's tools.
@MainActor
final class MacActions {
    private unowned let model: AppModel
    private lazy var events = EKEventStore()
    private let apps = AppControl()
    /// Only what find_files returned can be opened.
    private var foundFiles: Set<String> = []

    /// The app the conversation is about.
    private var subject: String?

    init(model: AppModel) {
        self.model = model
        apps.approve = { [unowned self] in try await confirm($0, $1) }
        apps.needs = { [unowned model] in model.assistant.needs($0) }
        apps.releaseKeyboard = { [unowned model] in model.releaseKeyboard() }
    }

    func stop() { apps.stop() }
    func reply(_ text: String, in host: SessionHost) async throws {
        if case .terminal(let bundle, let tty) = host { try await TerminalTab.send(text, bundle, tty) } else { try await apps.reply(text, in: host) }
    }
    func glance() async -> String { await apps.glance() }

    func perform(_ tool: String, _ input: ToolInput) async throws -> ToolReply {
        if tool == "see_screen" {
            model.assistant.readOutsideText()
            do { return ToolReply("The user's screen now:", jpeg: try await Picture.screen().jpeg) } 
            catch let error as MissingPermission {
                model.assistant.needs(error.permission)
                throw ToolError(error.permission.missing)
            } catch { throw ToolError(error.localizedDescription) }
        }
        do { return ToolReply(try await text(tool, input)) } catch let error as MissingPermission {
            model.assistant.needs(error.permission)
            throw ToolError(error.permission.missing)
        }
    }

    private func text(_ tool: String, _ input: ToolInput) async throws -> String {
        if let app = input.string("app"), !app.isEmpty { subject = app }
        switch tool {
        case "open_app":
            let name = try input.require("name")
            // A name only, so this can't be pointed at an arbitrary file.
            guard !name.contains("/") else { throw ToolError("Use the app's name, not a path.") }
            guard await Command.run("/usr/bin/open", ["-a", name]).ok else { throw ToolError("There's no app called \(name).") }
            subject = name
            return "Opened \(name)."

        case "close_app": return try await closeApp(input.string("name"))

        case "open_url":
            guard let url = URL(string: try input.require("url")), let host = url.host(),
                  ["http", "https"].contains(url.scheme?.lowercased()) else { throw ToolError("That isn't a web address.") }
            // Once text by others is in the conversation, it could be steering private text into an address.
            if model.assistant.hasOutsideText, AppRules.carriesData(url.absoluteString) { try await confirm("Open \(host)?", "Open") }
            // A new tab where the user already is, even if another browser is the default.
            if let browser = AppControl.browser(), let place = browser.bundleURL,
               (try? await NSWorkspace.shared.open([url], withApplicationAt: place, configuration: .init())) != nil {
                return "Opened in a new tab in \(browser.localizedName ?? "the browser")."
            }
            guard NSWorkspace.shared.open(url) else { throw ToolError("The page couldn't be opened.") }
            return "Opened."

        case "read_page":
            guard let url = URL(string: try input.require("url")), let host = url.host(),
                  ["http", "https"].contains(url.scheme?.lowercased()) else { throw ToolError("That isn't a web address.") }
            if model.assistant.hasOutsideText, AppRules.carriesData(url.absoluteString) { try await confirm("Read \(host)?", "Read") }
            model.assistant.readOutsideText()
            return try await WebPage.read(url)

        case "weather":
            let part = Forecast.Part(rawValue: input.string("show") ?? "") ?? .day, day = input.string("day") ?? ""
            guard let place = input.string("place") else { return try await WebPage.weather(at: try await Whereabouts.forecastSpot(), show: part, day: day) }
            return try await WebPage.weather(in: place, show: part, day: day)
        case "where_am_i": return try await Whereabouts.describe()
        case "nearby": return try await Whereabouts.nearby(try input.require("what"), near: input.string("near"))
        case "route": return try await Whereabouts.route(to: try input.require("to"), from: input.string("from"), by: input.string("by") ?? "car")
        case "exchange_rate":
            guard let amount = input.number("amount") else { throw ToolError("That isn't an amount.") }
            return try await WebPage.convert(amount, from: try input.require("from"), to: try input.require("to"))

        case "remember": return try model.memory.remember(try input.require("fact"))
        case "forget": return try model.memory.forget(try input.require("words"))
        case "save_note": return try model.memory.note(try input.require("text"), title: input.string("title"))
        case "find_notes": return model.memory.findNotes(input.string("query"))

        case "set_timer":
            guard let seconds = input.integer("seconds"), (1...86_400).contains(seconds) else {
                throw ToolError("Timers can run from one second to 24 hours.")
            }
            if await ClockApp.added().contains(.timer) {
                try await ClockApp.startTimer(seconds: seconds)
                return "Timer started in Clock."
            }
            model.addTimer(Countdown(label: input.string("label") ?? "Timer", end: Date().addingTimeInterval(Double(seconds))))
            return "Timer started in Notch. For timers in macOS's Clock, add Notch's shortcuts in its settings."

        case "cancel_timers":
            let count = model.cancelTimers(label: input.string("label"))
            return count == 0 ? "No matching timers in Notch. Ones in Clock are cancelled in the menu bar or in Clock." : "Cancelled \(count)."

        case "set_alarm":
            guard let alarm = Alarm(time: try input.require("time"), days: input.string("days")) else { throw ToolError("Give the time as HH:mm, and days such as weekdays.") }
            var from = Date()
            if let date = input.string("date") {
                guard let day = try? Date(date, strategy: Date.ParseStrategy(format: "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits)", timeZone: .current))
                else { throw ToolError("Give the date as yyyy-MM-dd.") }
                // From a second before, so midnight itself counts.
                from = max(from, day.addingTimeInterval(-1))
                guard let next = alarm.next(after: from), Calendar.current.isDate(next, inSameDayAs: day) || !alarm.days.isEmpty else { throw ToolError("That time has passed.") }
            }
            guard let end = alarm.next(after: from) else { throw ToolError("There's no such time.") }
            // Clock knows the time and not the date.
            if alarm.days.isEmpty, end.timeIntervalSinceNow <= 86_400, await ClockApp.added().contains(.alarm) {
                try await ClockApp.addAlarm(hour: alarm.hour, minute: alarm.minute, label: input.string("label") ?? "Alarm")
                return "Alarm set in Clock for \(Alarm.describe(end))."
            }
            model.addAlarm(Countdown(label: input.string("label") ?? "Alarm", end: end, alarm: alarm))
            return "Alarm set for \(Alarm.describe(end))\(alarm.repeats.map { ", \($0)" } ?? "")."

        case "cancel_alarms":
            let time = try input.string("time").map { text in
                guard let alarm = Alarm(time: text) else { throw ToolError("Give the time as HH:mm.") }
                return alarm
            }
            let count = model.cancelAlarms(at: time)
            return count == 0 ? "No matching alarms in Notch. Ones in Clock are turned off there." : "Cancelled \(count)."

        case "create_reminder":
            guard try await SystemPrompt.allowing({ try await events.requestFullAccessToReminders() }) else { throw ToolError(Self.noAccess("Reminders")) }
            let reminder = EKReminder(eventStore: events)
            reminder.title = try input.require("title")
            reminder.calendar = events.defaultCalendarForNewReminders()
            if input.string("due") != nil {
                let due = try input.requireDate("due")
                reminder.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: due)
                reminder.addAlarm(EKAlarm(absoluteDate: due))
            }
            // Reminders carries this to the user's iPhone, which is what notices the place.
            if let place = input.string("place") {
                let found = try await Whereabouts.reminderSpot(place), alarm = EKAlarm(), spot = EKStructuredLocation(title: found.name)
                (spot.geoLocation, spot.radius) = (found.location, 150)
                (alarm.structuredLocation, alarm.proximity) = (spot, input.string("when") == "leave" ? .leave : .enter)
                reminder.addAlarm(alarm)
            }
            try events.save(reminder, commit: true)
            return "Added to \(reminder.calendar?.title ?? "Reminders")."

        case "list_events":
            guard try await SystemPrompt.allowing({ try await events.requestFullAccessToEvents() }) else { throw ToolError(Self.noAccess("Calendars")) }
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
            guard try await SystemPrompt.allowing({ try await events.requestFullAccessToEvents() }) else { throw ToolError(Self.noAccess("Calendars")) }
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
            if input.bool("critical") || AppRules.isCritical(label: name) { try await confirm("Run the shortcut “\(name)”?", "Run") }
            let result = await Command.run("/usr/bin/shortcuts", ["run", name], timeout: 60)
            guard result.ok else { throw ToolError("The shortcut failed. \(result.output.prefix(300))") }
            return result.output.isEmpty ? "Done." : String(result.output.prefix(2000))

        case "app_look":
            model.assistant.readOutsideText()
            return try await apps.look(try input.require("app"))

        case "app_message":
            model.assistant.readOutsideText()
            return try await apps.message(try input.require("text"), to: try input.require("person"), in: try input.require("app"))

        case "app_do":
            model.assistant.readOutsideText()
            return try await apps.perform(try AppStep.parse(try input.require("steps")), in: try input.require("app"), isFlagged: input.bool("critical"))

        case "find_files":
            let query = try input.require("query").trimmingCharacters(in: CharacterSet(charactersIn: "- "))
            guard !query.isEmpty else { throw ToolError("What should it look for?") }
            let arguments = ["-onlyin", NSHomeDirectory()] + (input.bool("names_only") ? ["-name", query] : [query])
            let paths = await Command.run("/usr/bin/mdfind", arguments, timeout: 8).output.split(separator: "\n").map(String.init)
                .filter { path in path.hasPrefix("/") && !["/Library/", "/node_modules/", "/.", "/DerivedData/"].contains(where: path.contains) }
            guard !paths.isEmpty else { return "Nothing found." }
            // Recently changed files are the likelier ones. Checking a few hundred dates is quick.
            let recent = paths.prefix(400).map { ($0, (try? FileManager.default.attributesOfItem(atPath: $0)[.modificationDate] as? Date) ?? .distantPast) }
                .sorted { $0.1 > $1.1 }.prefix(15)
            foundFiles.formUnion(recent.map(\.0))
            return recent.map { "\($0.0) (\($0.1.formatted(date: .abbreviated, time: .omitted)))" }.joined(separator: "\n")
                + (paths.count > 15 ? "\n\(paths.count - 15) more" : "")

        case "open_file":
            let path = try input.require("path")
            guard foundFiles.contains(path) else { throw ToolError("Only files that find_files returned can be opened.") }
            let url = URL(fileURLWithPath: path)
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
            let isRunnable = values?.isPackage == true || (values?.isDirectory != true && FileManager.default.isExecutableFile(atPath: path))
                || ["command", "terminal", "workflow", "scpt", "pkg", "dmg", "jar", "webloc", "inetloc", "fileloc"].contains(url.pathExtension.lowercased())
            // Shown instead of opened when opening it could run something.
            if isRunnable { NSWorkspace.shared.activateFileViewerSelecting([url]); return "Shown in Finder." }
            guard NSWorkspace.shared.open(url) else { throw ToolError("It couldn't be opened.") }
            return "Opened."

        case "conductor_workspaces":
            let all = await model.conductorWorkspaces()
            guard !all.isEmpty else { throw ToolError("Conductor isn't installed or has no workspaces.") }
            let found = Conductor.search(input.string("query") ?? "", in: all)
            guard !found.isEmpty else { return "No match. Repositories: " + Set(all.map(\.repo)).sorted().joined(separator: ", ") }
            return Conductor.grouped(found).map { group in
                "\(group.repo):\n" + group.workspaces.prefix(15).map { item in
                    let state = model.conductor.sessions.first { model.conductor.owners[$0.id] == item.id }?.detail
                    return "- \(item.id) \(item.name)" + (state.map { " [\($0)]" } ?? "")
                }.joined(separator: "\n")
            }.joined(separator: "\n")

        case "conductor_open":
            let id = try input.require("id")
            guard let item = await model.conductorWorkspaces().first(where: { $0.id == id }) else { throw ToolError("No workspace has that id.") }
            model.open(item)
            return "Opened \(item.name)."

        case "conductor_new_task":
            let repo = try input.require("repo"), all = await model.conductorWorkspaces()
            guard let item = all.first(where: { $0.repo.localizedCaseInsensitiveCompare(repo) == .orderedSame }) else {
                throw ToolError("No repository called \(repo). There are: " + Set(all.map(\.repo)).sorted().joined(separator: ", "))
            }
            guard let link = Conductor.link(newTask: try input.require("task"), repoPath: item.repoPath), NSWorkspace.shared.open(link) else {
                throw ToolError("Conductor couldn't be opened.")
            }
            return "Conductor's new workspace form is open and filled in. The user presses Create."

        case "call_notes":
            model.calls.reload()
            guard let name = input.string("name") else {
                return model.calls.notes.isEmpty ? "No calls yet." : model.calls.notes.prefix(30).map(\.name).joined(separator: "\n")
            }
            guard let note = model.calls.notes.first(where: { $0.name == name }), let text = try? String(contentsOf: note.url, encoding: .utf8) else {
                throw ToolError("No call has that name.")
            }
            model.assistant.readOutsideText()
            return String(text.prefix(60_000))

        case "mac_status":
            return model.statusReport()

        default:
            throw ToolError("Unknown tool.")
        }
    }

    private func confirm(_ question: String, _ button: String) async throws {
        guard await model.assistant.confirm(question, button: button) else { throw ToolError(ToolError.declined) }
    }

    /// Asks it to quit, as the menu would. An app with unsaved work asks the user, and then stays.
    private func closeApp(_ name: String?) async throws -> String {
        let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && $0.processIdentifier != getpid() }
        func named(_ name: String) -> NSRunningApplication? {
            running.first { $0.localizedName?.caseInsensitiveCompare(name) == .orderedSame } ?? running.first { $0.localizedName?.range(of: name, options: [.caseInsensitive, .anchored]) != nil }
        }
        let app: NSRunningApplication
        if let name, !name.isEmpty {
            guard let found = named(name) else { throw ToolError("\(name) isn't open.") }
            app = found
        } else {
            guard let found = subject.flatMap(named) ?? AppControl.windowOrder().first else { throw ToolError("No app is open.") }
            app = found
        }
        let title = app.localizedName ?? "The app"
        guard app.bundleIdentifier != "com.apple.finder" else { throw ToolError("Finder can't be closed.") }
        // Its agents would stop halfway.
        let busy = model.everySession.filter { $0.state == .working && $0.place?.path == app.bundleURL?.path && app.bundleURL != nil }.count
        if busy > 0 { try await confirm("Close \(title)? \(busy == 1 ? "An agent is" : "\(busy) agents are") still working in it.", "Close") }
        app.terminate()
        for _ in 0..<20 where !app.isTerminated { try? await Task.sleep(for: .milliseconds(100)) }
        subject = nil
        return app.isTerminated ? "Closed \(title)." : "\(title) is still open. It may be asking you something."
    }

    private func shortcuts() async -> [String] {
        await Command.run("/usr/bin/shortcuts", ["list"]).output.split(separator: "\n").map(String.init)
    }

    /// Whatever plays, in any app.
    private func music(_ action: String) async throws -> String {
        let commands: [String: MediaModel.Command] = ["play": .play, "pause": .pause, "next": .next, "previous": .previous]
        guard commands[action] != nil || action == "now_playing" else { throw ToolError("Unknown action.") }
        let media = model.media
        if let command = commands[action], media.track != nil {
            media.letGo()
            // It plays now, so stop listening.
            if action != "pause" { model.assistant.endSoon() }
            guard media.send(command) else { throw ToolError("The player didn't respond.") }
            if action == "pause" { return "Paused." }
            try? await Task.sleep(for: .seconds(0.5))
        }
        guard let track = media.track else {
            if action == "play" { return try await startPlayer() }
            throw ToolError("Nothing is playing.")
        }
        model.assistant.readOutsideText()
        let app = track.app.map { Audio.name(ofApp: $0) } ?? "Playing"
        return "\(app)\(track.isPlaying || media.isHeld ? "" : ", paused"): \(track.title)\(track.artist.map { " by \($0)" } ?? "")"
    }

    /// Nothing is loaded anywhere, so ask a music app to go on where it left off.
    private func startPlayer() async throws -> String {
        let isSpotify = NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == "com.spotify.client" }
        let player = isSpotify ? "Spotify" : "Music"
        let result = await SystemPrompt.allowing(after: 1) { await Command.run("/usr/bin/osascript", ["-e", "tell application \"\(player)\" to play"]) }
        model.assistant.endSoon()
        guard result.ok else {
            throw ToolError("\(player) didn't respond. Notch may need permission in System Settings > Privacy & Security > Automation.")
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
