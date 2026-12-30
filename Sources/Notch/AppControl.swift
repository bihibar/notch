import AppKit
import ApplicationServices
import NotchCore

/// Reads and uses other apps through macOS's accessibility interface. An app's window comes back as a short numbered list,
/// which takes a small fraction of the tokens a screenshot would.
@MainActor
final class AppControl {
    private struct Item: @unchecked Sendable {
        var element: AXUIElement
        var role: String
        var label: String
        var actions: Bool
        var frame = CGRect.zero
    }

    /// Asks the user. Throws when they say no.
    var approve: (_ question: String, _ button: String) async throws -> Void = { _, _ in throw ToolError("Not allowed.") }
    /// Gives typing back to the app being used.
    var releaseKeyboard: () -> Void = {}
    var needs: (Permission) -> Void = { _ in }

    /// Bumped to stop whatever is being done.
    private var run = 0
    private var refusedBrowser = ""
    private var items: [Int: Item] = [:]
    private var process: pid_t = 0
    /// Written but not sent yet, and in which app. Writing and sending may be separate requests.
    private var draft = (app: pid_t(0), text: "")

    func stop() { run += 1 }

    /// The window in front as text, when it can be read quickly.
    func glance() async -> String {
        guard Permission.accessibility.isGranted, let app = Self.windowOrder().first, !AppRules.isOffLimits(app.bundleIdentifier ?? "") else { return "" }
        Self.wake(app)
        return (try? await describe(app, patience: 1, limit: 0.4)) ?? ""
    }

    static func isBrowser(_ app: NSRunningApplication) -> Bool { browserNames.contains(app.localizedName?.lowercased() ?? "") && app.bundleIdentifier != "com.apple.Safari" }

    /// Browsers and Electron apps describe their windows only when asked to.
    static func wake(_ app: NSRunningApplication) {
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetAttributeValue(element, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        if isBrowser(app) {
            AXUIElementSetAttributeValue(element, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        }
    }

    func look(_ name: String) async throws -> String {
        let app = try await open(name)
        return try await describe(app)
    }

    func perform(_ steps: [AppStep], in name: String, isFlagged: Bool) async throws -> String {
        let app = try await open(name)
        let title = app.localizedName ?? name
        if draft.app != app.processIdentifier { draft = (app.processIdentifier, "") }
        let current = run
        for step in steps {
            guard current == run else { throw ToolError("The user stopped this.") }
            guard !app.isTerminated else { throw ToolError("\(title) quit.") }
            switch step {
            case .wait(let seconds):
                try await settle(app, for: seconds)
            case .press(let number):
                guard process == app.processIdentifier, let item = items[number] else {
                    throw ToolError("There's no \(number). Use app_look first; numbers change after every look.")
                }
                let written = written(app)
                if AppRules.needsApproval(pressing: item.label, draft: written, isFlagged: isFlagged) {
                    try await approve(question("Press “\(item.label.prefix(60))” in \(place(app))?", written), "Press")
                    try await activate(app)
                }
                let before = signature(app)
                try await press(item, in: app)
                try await settle(app, for: 0.4, after: before)
            case .type(let text):
                guard focused(app).subrole != "AXSecureTextField" else { throw ToolError("That's a password field. The user has to fill it in.") }
                // Letters typed outside a field are shortcuts. On X, for example, N starts a new post.
                guard await MessageFlow.wait(0.6, { Self.isWritable(Self.focus(of: app)) }) else {
                    throw ToolError("Nothing was typed: no text field has the focus. Press the field's number first, then type.")
                }
                await send(text, to: app)
                draft.text += text
                guard await MessageFlow.wait(0.8, { MessageFlow.holds(self.written(app, typedToo: false), text) }) else {
                    throw ToolError("Stopped before sending anything: “\(text.prefix(40))” didn't show up in the field. Look at the window before trying again.")
                }
            case .key(let key, let modifiers):
                let focus = focused(app), written = written(app)
                let isField = ["AXTextField", "AXTextArea", "AXComboBox"].contains(focus.role)
                let label = isField ? focus.label : focus.label + " " + defaultButton(app)
                if AppRules.needsApproval(key: key, modifiers: modifiers, role: focus.role, subrole: focus.subrole, label: label,
                                          draft: written, isFlagged: isFlagged) {
                    let shortcut = (modifiers.sorted() + [key]).map(\.capitalized).joined(separator: "-")
                    try await approve(question("Press \(shortcut) in \(place(app))?", written), key == "return" ? "Send" : "Press")
                    try await activate(app)
                }
                // Whatever was typed has now been used.
                if key == "return" || key == "enter" { draft.text = "" }
                let before = signature(app)
                try press(key, modifiers, in: app)
                try await settle(app, for: 0.4, after: before)
            }
        }
        try await settle(app, for: 0.5)
        return try await describe(app)
    }

    /// Sends one message without going back and forth with Claude.
    func message(_ text: String, to person: String, in name: String) async throws -> String {
        let app = try await open(name)
        guard QuickCommand.messagingApps.contains(app.localizedName?.lowercased() ?? "") else { return try await messageOnScreen(text, to: person, in: app) }
        do { return try await MessageFlow.send(text, to: person, in: Chat(control: self, app: app, run: run)) } catch let error as MessageFlow.NotSent {
            throw ToolError("Nothing was sent. \(error.reason)")
        }
    }

    /// Sends in a chat that's open or listed in the app's window, such as X or WhatsApp in a browser.
    private func messageOnScreen(_ text: String, to person: String, in app: NSRunningApplication) async throws -> String {
        let pid = app.processIdentifier, place = app.localizedName ?? "the app", current = run
        var size = 0, isLoading = false
        func look() async -> ChatFinder.Result {
            let found = await Task.detached { Self.read(pid, limit: 1) }.value
            process = pid
            items = Dictionary(uniqueKeysWithValues: found.items.enumerated().map { ($0.offset + 1, $0.element) })
            // Still filling up counts as loading too.
            isLoading = found.isLoading || found.spots.count != size
            size = found.spots.count
            return ChatFinder.find(person, in: found.spots)
        }
        func failed(_ reason: String) async -> ToolError {
            ToolError("Nothing was sent. \(reason)\n" + ((try? await describe(app)) ?? ""))
        }
        Self.wake(app)
        var result = await look()
        let start = Date()
        var steady = 0
        while result == .none, steady < 3, Date().timeIntervalSince(start) < 3 {
            try await Task.sleep(for: .seconds(0.12))
            result = await look()
            steady = isLoading ? 0 : steady + 1
        }
        if case .listed(let number, _) = result, let item = items[number] {
            try await press(item, in: app)
            let pressed = Date()
            var hasClicked = false
            while Date().timeIntervalSince(pressed) < 3 {
                try await Task.sleep(for: .seconds(0.08))
                result = await look()
                if case .open = result { break }
                // Pages can say they were pressed and do nothing. A real click settles it.
                if !hasClicked, Date().timeIntervalSince(pressed) > 0.5, case .listed(let number, _) = result, let row = items[number].flatMap({ Self.frame($0.element) }) {
                    guard current == run else { throw ToolError("The user stopped this. Nothing was sent.") }
                    // Tried again next time round when another app is in front right now.
                    guard app.isActive else { continue }
                    hasClicked = true
                    click(CGPoint(x: row.midX, y: row.midY))
                }
            }
        }
        switch result {
        case .open(let number, let name):
            guard let field = items[number] else { throw await failed("The field went away.") }
            let old = (Self.text(field.element, kAXValueAttribute) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard old.isEmpty || ChatFinder.isPlaceholder(old) else { throw await failed("An unfinished message is already in that chat: “\(old.prefix(60))”.") }
            try await press(field, in: app)
            await send(text, to: app)
            guard await MessageFlow.wait(1, { MessageFlow.holds(self.written(app, typedToo: false), text) }) else {
                throw await failed("The text didn't show up in the field.")
            }
            guard current == run else { throw ToolError("The user stopped this. The text is typed but not sent.") }
            if AppRules.isCritical(text: text) {
                try await approve("Send this to \(name) in \(place)?\n“\(text.prefix(400))”", "Send")
                try await activate(app)
            }
            // Still the same field, in case the user moved on.
            guard MessageFlow.holds(written(app, typedToo: false), text) else { throw await failed("The window changed. The text may still be typed there.") }
            try press("return", [], in: app)
            func isGone() -> Bool { !MessageFlow.holds(Self.text(field.element, kAXValueAttribute) ?? "", text) }
            if await MessageFlow.wait(0.8, isGone) { return "Sent to \(name)." }
            // Return only starts a new line here, so it takes the button.
            if let area = Self.frame(field.element) {
                let buttons = await Task.detached { Self.buttons(beside: area, in: pid) }.value
                if let index = ChatFinder.sendButton(in: buttons.map { ($0.label, $0.frame) }, beside: area), !isGone() {
                    AXUIElementPerformAction(buttons[index].element, kAXPressAction as CFString)
                    if await MessageFlow.wait(0.6, isGone) { return "Sent to \(name)." }
                    // Pages can say they were pressed and do nothing. A real click settles it.
                    if app.isActive, current == run { click(CGPoint(x: buttons[index].frame.midX, y: buttons[index].frame.midY)) }
                    if await MessageFlow.wait(1, isGone) { return "Sent to \(name)." }
                }
            }
            return "Not sent: the text is in the field for \(name), but neither Return nor a Send button worked." + (app.isActive ? "" : " The user is in another app now.")
        case .listed(_, let name): throw await failed("\(name)'s chat was pressed but didn't open in time." + (app.isActive ? "" : " The user is in another app now."))
        case .several(let names): throw await failed("Several chats could be meant: \(names.joined(separator: "; ")).")
        case .none: throw await failed("No chat with \(person) is open or listed in this window.")
        }
    }

    private static func minimizedWindows(of app: NSRunningApplication) -> [AXUIElement] {
        var windows: CFTypeRef?
        AXUIElementCopyAttributeValue(AXUIElementCreateApplication(app.processIdentifier), kAXWindowsAttribute as CFString, &windows)
        return (windows as? [AXUIElement] ?? []).filter {
            var value: CFTypeRef?
            return AXUIElementCopyAttributeValue($0, kAXMinimizedAttribute as CFString, &value) == .success && value as? Bool == true
        }
    }

    /// Puts what the user wrote into a session's own message field and sends it. Only for the user's own typing: the assistant has no way
    /// to call this, and stays out of these apps.
    func reply(_ text: String, in host: SessionHost) async throws {
        guard Permission.accessibility.isGranted else {
            Permission.accessibility.openSettings()
            throw ToolError(Permission.accessibility.reason)
        }
        // Its app is only needed for the moment it takes to type, and goes back to where it was.
        let before = NSWorkspace.shared.frontmostApplication, wasHidden = host.app?.isHidden == true, minimized = host.app.map(Self.minimizedWindows) ?? []
        defer {
            if let app = host.app, app != before {
                minimized.forEach { AXUIElementSetAttributeValue($0, kAXMinimizedAttribute as CFString, kCFBooleanTrue) }
                before?.activate()
                if wasHidden { app.hide() }
            }
        }
        await host.show()
        var found: NSRunningApplication?
        guard await MessageFlow.wait(4, { found = host.app; return found?.isActive == true }), let app = found else {
            throw ToolError("\(host.name) didn't come to the front, so nothing was sent.")
        }
        Self.wake(app)
        let pid = app.processIdentifier
        var hasPicked = false
        /// The message field, once the right chat is showing.
        func field() async -> AXUIElement? {
            if case .thread(_, let title) = host {
                let items = await Task.detached { Self.read(pid, limit: 1.5, linesLimit: 4000).items }.value
                // Its name in the list, pressed once. It's open when the name is there a second time, over the chat.
                let same = items.filter { $0.label.contains(title) }
                if !hasPicked, let row = same.first(where: { $0.role != "AXTextArea" }) {
                    hasPicked = true
                    AXUIElementPerformAction(row.element, kAXPressAction as CFString)
                    return nil
                }
                let shown = Self.window(of: AXUIElementCreateApplication(pid)).flatMap { Self.text($0, kAXTitleAttribute) } ?? ""
                let lines = await Task.detached { Self.read(pid, limit: 1.5, linesLimit: 4000).lines.filter { $0.contains(title) }.count }.value
                guard hasPicked, shown.contains(title) || lines > 1 else { return nil }
                let fields = items.filter { $0.role == "AXTextArea" }
                return fields.count == 1 ? fields[0].element : nil
            }
            if case .claude(_, let title) = host {
                let shown = Self.window(of: AXUIElementCreateApplication(pid)).flatMap { Self.text($0, kAXTitleAttribute) } ?? ""
                guard shown.contains(title) else { return nil }
            }
            let fields = await Task.detached { Self.read(pid, limit: 1.5, linesLimit: 4000).items.filter { $0.role == "AXTextArea" } }.value
            let own = fields.filter { item in
                let name = Self.text(item.element, kAXDescriptionAttribute) ?? ""
                if case .conductor = host { return name.hasPrefix("What do you want to work on") || ChatFinder.isMessageField(name) || fields.count == 1 }
                return name == "Prompt"
            }
            // With several chats side by side, the one just opened has the focus.
            if own.count > 1, let focus = Self.focus(of: app) { return own.first { CFEqual($0.element, focus) }?.element }
            return own.first?.element
        }
        var target: AXUIElement?
        let start = Date()
        while target == nil, Date().timeIntervalSince(start) < 4 {
            target = await field()
            if target == nil { try await Task.sleep(for: .seconds(0.1)) }
        }
        guard let target else { throw ToolError("The chat's message field wasn't found, so nothing was sent.") }
        let old = (Self.text(target, kAXValueAttribute) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard old.isEmpty else { throw ToolError("There's unfinished text in that chat, so nothing was sent.") }
        releaseKeyboard()
        try await press(Item(element: target, role: "AXTextArea", label: "message", actions: true), in: app)
        await send(text, to: app)
        guard await MessageFlow.wait(1.5, { MessageFlow.holds(self.written(app, typedToo: false), text) }) else {
            throw ToolError("The text didn't arrive in the chat's field, so nothing was sent.")
        }
        try press("return", [], in: app)
        guard await MessageFlow.wait(2, { !MessageFlow.holds(self.written(app, typedToo: false), text) }) else {
            throw ToolError("The text is in the chat's field, but it didn't send.")
        }
    }

    private struct Chat: ChatApp {
        let control: AppControl
        let app: NSRunningApplication
        let run: Int

        func title() -> String {
            AppControl.window(of: AXUIElementCreateApplication(app.processIdentifier)).flatMap { AppControl.text($0, kAXTitleAttribute) } ?? ""
        }

        func focus() -> (id: Int, isField: Bool, value: String) {
            guard let focus = AppControl.focus(of: app) else { return (0, false, "") }
            let isField = ["AXTextField", "AXTextArea", "AXComboBox"].contains(AppControl.text(focus, kAXRoleAttribute) ?? "")
            return (Int(bitPattern: CFHash(focus)), isField, AppControl.text(focus, kAXValueAttribute) ?? "")
        }

        func texts() async -> [String] {
            let pid = app.processIdentifier
            return await Task.detached { AppControl.read(pid).lines }.value
        }

        func key(_ name: String, _ modifiers: Set<String>) throws { try control.press(name, modifiers, in: app) }
        func type(_ text: String) async { await control.send(text, to: app) }

        func approve(_ text: String, to conversation: String) async throws {
            guard run == control.run else { throw ToolError("The user stopped this. The text is typed but not sent.") }
            guard AppRules.isCritical(text: text) else { return }
            try await control.approve("Send this to \(conversation.prefix(70))?\n“\(text.prefix(400))”", "Send")
            try await control.activate(app)
        }
    }

    /// What tells one state of a window from another, cheaply.
    private func signature(_ app: NSRunningApplication) -> String {
        let window = Self.window(of: AXUIElementCreateApplication(app.processIdentifier)), focus = Self.focus(of: app)
        return [window.map { "\(CFHash($0))" }, window.flatMap { Self.text($0, kAXTitleAttribute) }, focus.map { "\(CFHash($0))" },
                focus.flatMap { Self.text($0, kAXValueAttribute) }].map { $0 ?? "" }.joined(separator: "|")
    }

    /// Waits until the app has reacted and gone quiet, at most `seconds`. Usually a small part of that.
    private func settle(_ app: NSRunningApplication, for seconds: Double, after before: String? = nil) async throws {
        let start = Date()
        var last = signature(app), quiet = Date(), hasChanged = before != nil && before != last
        while Date().timeIntervalSince(start) < seconds {
            try await Task.sleep(for: .milliseconds(20))
            let now = signature(app)
            if now != last { (last, quiet, hasChanged) = (now, Date(), true) }
            // Without a visible change it may still be busy, or loading results, so give it longer.
            if Date().timeIntervalSince(quiet) > (hasChanged ? 0.08 : 0.3) { return }
        }
    }

    private nonisolated static func focus(of app: NSRunningApplication) -> AXUIElement? {
        var value: CFTypeRef?
        let element = AXUIElementCreateApplication(app.processIdentifier)
        guard AXUIElementCopyAttributeValue(element, kAXFocusedUIElementAttribute as CFString, &value) == .success, let value,
              CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private func question(_ text: String, _ typed: String) -> String { typed.isEmpty ? text : "\(text)\n“\(typed.prefix(400))”" }

    /// The app and its window, which for a chat app names the conversation.
    private func place(_ app: NSRunningApplication) -> String {
        let name = app.localizedName ?? "the app"
        let window = Self.window(of: AXUIElementCreateApplication(app.processIdentifier)).flatMap { Self.text($0, kAXTitleAttribute) } ?? ""
        return window.isEmpty || window == name ? name : "\(name) (\(window.prefix(70)))"
    }

    // MARK: Opening

    private func open(_ name: String) async throws -> NSRunningApplication {
        guard Permission.accessibility.isGranted else {
            needs(.accessibility)
            throw ToolError(Permission.accessibility.missing)
        }
        guard !name.contains("/") else { throw ToolError("Use the app's name, not a path.") }
        var name = name
        let sites: Set = ["twitter", "x", "whatsapp", "instagram", "linkedin", "telegram"]
        if name.lowercased() == "imessage" { name = "Messages" }
        if ["browser", "the browser", "web browser"].contains(name.lowercased()) || sites.contains(name.lowercased()) && !isOpen(name), let browser = Self.browser() { name = browser.localizedName ?? name }
        if running(name) == nil {
            // A browser that isn't open is almost never the one meant. Asking twice gets it anyway.
            if let other = Self.browser(), Self.browserNames.contains(name.lowercased()), refusedBrowser != name {
                refusedBrowser = name
                throw ToolError("\(name) isn't open. The user is using \(other.localizedName ?? "another browser"). Use that, unless they named \(name).")
            }
            guard await Command.run("/usr/bin/open", ["-a", name]).ok else { throw ToolError("There's no app called \(name).") }
        }
        for _ in 0..<100 {
            if let app = running(name) {
                guard !AppRules.isOffLimits(app.bundleIdentifier ?? "") else {
                    throw ToolError("Notch doesn't type or click in \(app.localizedName ?? name). The user has to do that part.")
                }
                try await activate(app)
                return app
            }
            try await Task.sleep(for: .seconds(0.1))
        }
        throw ToolError("\(name) didn't open.")
    }

    private nonisolated static let browserNames: Set = ["safari", "google chrome", "chrome", "firefox", "arc", "brave browser", "brave", "microsoft edge", "edge",
                                            "helium", "zen", "zen browser", "dia", "comet", "orion", "vivaldi", "opera", "chromium"]

    /// The browser in use: the frontmost one that's open, or else the default if it's open.
    static func browser() -> NSRunningApplication? {
        guard let site = URL(string: "https://example.com") else { return nil }
        let main = NSWorkspace.shared.urlForApplication(toOpen: site).flatMap { Bundle(url: $0)?.bundleIdentifier }
        let open = windowOrder().filter { $0.bundleIdentifier == main || browserNames.contains($0.localizedName?.lowercased() ?? "") }
        return open.first ?? NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier == main }
    }

    /// Apps with a window on screen, front to back.
    private static func windowOrder() -> [NSRunningApplication] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        var seen: Set<pid_t> = [getpid()], apps: [NSRunningApplication] = []
        for window in list where window[kCGWindowLayer as String] as? Int == 0 {
            guard let pid = window[kCGWindowOwnerPID as String] as? pid_t, seen.insert(pid).inserted,
                  let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy == .regular else { continue }
            apps.append(app)
        }
        return apps
    }

    /// One line on what the user is looking at, so requests don't have to spell it out.
    static func onScreen() -> String {
        let apps = windowOrder()
        guard let front = apps.first, let name = front.localizedName else { return "" }
        var title = ""
        if AXIsProcessTrusted(), !AppRules.isOffLimits(front.bundleIdentifier ?? "") {
            let element = AXUIElementCreateApplication(front.processIdentifier)
            AXUIElementSetMessagingTimeout(element, 0.15)
            // Brackets would end the part this goes in.
            title = (window(of: element).flatMap { text($0, kAXTitleAttribute) } ?? "").filter { !"[]\n\"".contains($0) }
        }
        var parts = ["in front: \(name)" + (title.isEmpty || title == name ? "" : " \"\(title.prefix(80))\"")]
        let others = apps.dropFirst().prefix(6).compactMap(\.localizedName)
        if !others.isEmpty { parts.append("also open: " + others.joined(separator: ", ")) }
        if let browser = browser()?.localizedName { parts.append("browser: \(browser)") }
        return parts.joined(separator: "; ")
    }

    private func isOpen(_ name: String) -> Bool {
        NSWorkspace.shared.runningApplications.contains { $0.activationPolicy == .regular && $0.localizedName?.localizedCaseInsensitiveCompare(name) == .orderedSame }
    }

    private func running(_ name: String) -> NSRunningApplication? {
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && !$0.isTerminated }
        return apps.first { $0.localizedName?.localizedCaseInsensitiveCompare(name) == .orderedSame }
            ?? apps.first { $0.localizedName?.localizedCaseInsensitiveContains(name) == true }
    }

    private func activate(_ app: NSRunningApplication) async throws {
        releaseKeyboard()
        let element = AXUIElementCreateApplication(app.processIdentifier)
        Self.wake(app)
        if app.isActive, Self.window(of: element) != nil { return }
        // The window in use comes forward. Opening the app again could make a new one.
        if Self.window(of: element) != nil {
            AXUIElementSetAttributeValue(element, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
            if await MessageFlow.wait(0.6, { app.isActive }) { releaseKeyboard(); return }
        }
        if let url = app.bundleURL {
            // Also brings back a closed window, which activating alone wouldn't.
            _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: .init())
        }
        releaseKeyboard()
        for _ in 0..<100 {
            if app.isActive, Self.window(of: element) != nil { return }
            try await Task.sleep(for: .milliseconds(30))
        }
    }

    // MARK: Reading

    private func describe(_ app: NSRunningApplication, patience: Int = 8, limit: Double = 3) async throws -> String {
        let pid = app.processIdentifier
        var found = await Task.detached { Self.read(pid, limit: limit) }.value
        // Web-based apps take a moment to build their description the first time.
        for _ in 0..<patience where found.items.count < 4 || found.isLoading {
            try await Task.sleep(for: .seconds(0.15))
            found = await Task.detached { Self.read(pid, limit: limit) }.value
        }
        process = pid
        items = Dictionary(uniqueKeysWithValues: found.items.enumerated().map { ($0.offset + 1, $0.element) })
        guard !found.lines.isEmpty else { throw ToolError("\(app.localizedName ?? "The app") shows nothing that can be read. see_screen may help.") }
        return "\(place(app))\n" + found.lines.joined(separator: "\n")
    }

    private nonisolated static let pressable: Set<String> = ["AXButton", "AXLink", "AXTextField", "AXTextArea", "AXComboBox", "AXCheckBox", "AXRadioButton",
                                                 "AXPopUpButton", "AXMenuButton", "AXMenuItem", "AXRow", "AXCell", "AXTab", "AXDisclosureTriangle"]

    private nonisolated static func read(_ pid: pid_t, limit: Double = 3, linesLimit: Int = 130) -> (items: [Item], lines: [String], spots: [ChatFinder.Spot], isLoading: Bool) {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        guard let window = window(of: app) else { return ([], [], [], false) }
        let area = frame(window), deadline = Date().addingTimeInterval(limit)
        var items: [Item] = [], spots: [ChatFinder.Spot] = [], lines: [String] = [], size = 0, seen = Set<String>(), visited = 0
        // Browsers describe a page only once something asks, and hand over the empty page first.
        var pages = 0, inPage = 0
        // Tabs, toolbars and banners would otherwise count as the top of the page.
        var pageSpots: [ChatFinder.Spot] = [], isInPage = false
        func note(_ spot: ChatFinder.Spot) { if isInPage { pageSpots.append(spot) } else { spots.append(spot) } }

        // Only what's passed on to Claude is cut short. In a full chat, the message field comes after everything else.
        var hasRoom: Bool { lines.count < linesLimit && size < linesLimit * 42 }

        func visit(_ element: AXUIElement, _ depth: Int, inside: String) {
            guard depth < 60, visited < 12000, Date() < deadline else { return }
            visited += 1
            let names = [kAXRoleAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute, kAXPlaceholderValueAttribute,
                         kAXPositionAttribute, kAXSizeAttribute, kAXChildrenAttribute, kAXSubroleAttribute, kAXHelpAttribute]
            var raw: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(element, names as CFArray, [], &raw) == .success, let values = raw as? [AnyObject],
                  values.count == names.count else { return }
            let role = values[0] as? String ?? ""
            if let area, let box = box(values[5], values[6]), box.width > 0, box.height > 0, !box.intersects(area) { return }
            let wasInPage = isInPage
            defer { isInPage = wasInPage }
            if role == "AXWebArea" { pages += 1; isInPage = true } else if isInPage { inPage += 1 }
            let isSecret = values[8] as? String == "AXSecureTextField"
            var label = [values[1], values[2], isSecret ? "password" as NSString : values[3], values[4], values[9]]
                .compactMap { ($0 as? String)?.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
                .first { !$0.isEmpty } ?? ""
            let children = values[7] as? [AXUIElement] ?? []
            var inside = inside
            if pressable.contains(role) {
                if label.isEmpty { label = texts(in: children, 0).joined(separator: " ") }
                let isField = ["AXTextField", "AXTextArea", "AXComboBox"].contains(role)
                if !label.isEmpty || isField {
                    label = String(label.prefix(isField ? 160 : 90))
                    let kind = role.dropFirst(2).lowercased()
                    if seen.insert("\(role)\(label)").inserted || isField {
                        items.append(Item(element: element, role: role, label: label, actions: true))
                        if hasRoom || isField { lines.append("\(items.count) \(kind) \(label)") }
                        if let place = box(values[5], values[6]) {
                            // A field's own name, not what's written in it.
                            let name = isField ? [values[1], values[2], values[4], values[9]].compactMap { $0 as? String }.joined(separator: " ") : label
                            note(.init(name.isEmpty ? label : name, place, isField: isField, number: items.count))
                        }
                        size += label.count + 14
                    }
                    inside += label
                }
            } else if role == "AXStaticText" || role == "AXHeading", !label.isEmpty, !inside.contains(label) {
                label = String(label.prefix(240))
                if let place = box(values[5], values[6]) { note(.init(label, place)) }
                if hasRoom, seen.insert(label).inserted {
                    lines.append(label)
                    size += label.count
                }
            }
            // Each answer from the app is a pile of temporary objects. On a full page they add up to tens of megabytes if they wait.
            for child in children { autoreleasepool { visit(child, depth + 1, inside: inside) } }
        }
        visit(window, 0, inside: "")
        let isBrowser = browserNames.contains(NSRunningApplication(processIdentifier: pid)?.localizedName?.lowercased() ?? "")
        return (items, lines, pages > 0 ? pageSpots : spots, inPage < 3 && (pages > 0 || isBrowser))
    }

    /// Everything that can be clicked in the row of a field, named or not.
    private nonisolated static func buttons(beside area: CGRect, in pid: pid_t) -> [Item] {
        let app = AXUIElementCreateApplication(pid), row = area.insetBy(dx: -140, dy: -50), deadline = Date().addingTimeInterval(1)
        AXUIElementSetMessagingTimeout(app, 0.5)
        var found: [Item] = []
        func visit(_ element: AXUIElement, _ depth: Int) {
            guard depth < 60, Date() < deadline else { return }
            let names = [kAXRoleAttribute, kAXPositionAttribute, kAXSizeAttribute, kAXChildrenAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute, kAXEnabledAttribute]
            var raw: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(element, names as CFArray, [], &raw) == .success, let values = raw as? [AnyObject], values.count == names.count else { return }
            let box = box(values[1], values[2])
            if let box, box.width > 0, box.height > 0, !box.intersects(row) { return }
            if let box, values[0] as? String == "AXButton", values[7] as? Bool != false {
                let label = [values[4], values[5], values[6]].compactMap { $0 as? String }.joined(separator: " ").trimmingCharacters(in: .whitespaces)
                found.append(Item(element: element, role: "AXButton", label: label, actions: true, frame: box))
            }
            for child in values[3] as? [AXUIElement] ?? [] { autoreleasepool { visit(child, depth + 1) } }
        }
        if let window = window(of: app) { visit(window, 0) }
        return found
    }

    private nonisolated static func texts(in elements: [AXUIElement], _ depth: Int) -> [String] {
        guard depth < 5 else { return [] }
        var result: [String] = []
        for element in elements.prefix(8) where result.count < 4 {
            if let text = [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute].lazy.compactMap({ text(element, $0) }).first(where: { !$0.isEmpty }) {
                result.append(text)
            } else {
                var children: CFTypeRef?
                AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &children)
                result += texts(in: children as? [AXUIElement] ?? [], depth + 1)
            }
        }
        return result
    }

    private nonisolated static func window(of app: AXUIElement) -> AXUIElement? {
        for name in [kAXFocusedWindowAttribute, kAXMainWindowAttribute] {
            var value: CFTypeRef?
            if AXUIElementCopyAttributeValue(app, name as CFString, &value) == .success, let value, CFGetTypeID(value) == AXUIElementGetTypeID() {
                let window = value as! AXUIElement
                // A bubble, such as a browser offering to save a password, isn't the window being used.
                return page(besides: window, in: app) ?? window
            }
        }
        return nil
    }

    /// The much larger window beside a small extra one of a browser.
    private nonisolated static func page(besides window: AXUIElement, in app: AXUIElement) -> AXUIElement? {
        var pid: pid_t = 0, value: CFTypeRef?
        guard text(window, kAXSubroleAttribute) != kAXStandardWindowSubrole as String, let small = frame(window), AXUIElementGetPid(app, &pid) == .success,
              browserNames.contains(NSRunningApplication(processIdentifier: pid)?.localizedName?.lowercased() ?? ""),
              AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success else { return nil }
        // Front to back, so the first one is the one in use.
        return (value as? [AXUIElement] ?? []).first {
            guard text($0, kAXSubroleAttribute) == kAXStandardWindowSubrole as String, let large = frame($0) else { return false }
            return small.width * small.height < large.width * large.height * 0.5
        }
    }

    private nonisolated static func text(_ element: AXUIElement, _ name: String) -> String? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value as? String : nil
    }

    private nonisolated static func frame(_ element: AXUIElement) -> CGRect? {
        var position: CFTypeRef?, size: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &position)
        AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &size)
        return box(position, size)
    }

    private nonisolated static func box(_ position: AnyObject?, _ size: AnyObject?) -> CGRect? {
        guard let position, let size, CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero, extent = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &origin), AXValueGetValue(size as! AXValue, .cgSize, &extent) else { return nil }
        return CGRect(origin: origin, size: extent)
    }

    private func focused(_ app: NSRunningApplication) -> (role: String, subrole: String, label: String) {
        var value: CFTypeRef?
        let element = AXUIElementCreateApplication(app.processIdentifier)
        guard AXUIElementCopyAttributeValue(element, kAXFocusedUIElementAttribute as CFString, &value) == .success, let value,
              CFGetTypeID(value) == AXUIElementGetTypeID() else { return ("", "", "") }
        let focus = value as! AXUIElement
        // Not its contents: what's typed must not decide whether it counts as a search box.
        let label = [kAXTitleAttribute, kAXDescriptionAttribute, kAXPlaceholderValueAttribute].compactMap { Self.text(focus, $0) }.joined(separator: " ")
        return (Self.text(focus, kAXRoleAttribute) ?? "", Self.text(focus, kAXSubroleAttribute) ?? "", label)
    }

    /// What's about to be sent: what was typed, and what the field holds, which may have been pasted or there before.
    private func written(_ app: NSRunningApplication, typedToo: Bool = true) -> String {
        var value: CFTypeRef?
        let element = AXUIElementCreateApplication(app.processIdentifier)
        guard AXUIElementCopyAttributeValue(element, kAXFocusedUIElementAttribute as CFString, &value) == .success, let value,
              CFGetTypeID(value) == AXUIElementGetTypeID() else { return typedToo ? draft.text : "" }
        let focus = value as! AXUIElement
        guard Self.isWritable(focus) else { return typedToo ? draft.text : "" }
        let held = Self.text(focus, kAXValueAttribute) ?? ""
        return !typedToo || held.contains(draft.text) ? held : draft.text + " " + held
    }

    /// The button Return presses in a dialog.
    private func defaultButton(_ app: NSRunningApplication) -> String {
        guard let window = Self.window(of: AXUIElementCreateApplication(app.processIdentifier)) else { return "" }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXDefaultButtonAttribute as CFString, &value) == .success, let value,
              CFGetTypeID(value) == AXUIElementGetTypeID() else { return "" }
        return Self.text(value as! AXUIElement, kAXTitleAttribute) ?? ""
    }

    // MARK: Acting

    /// Whether typing would go into text rather than set off shortcuts.
    private nonisolated static func isWritable(_ element: AXUIElement?) -> Bool {
        guard let element else { return false }
        if ["AXTextField", "AXTextArea", "AXComboBox"].contains(text(element, kAXRoleAttribute) ?? "") { return true }
        // Editors in web pages may call themselves something else.
        var canSet: DarwinBoolean = false
        return AXUIElementIsAttributeSettable(element, kAXSelectedTextRangeAttribute as CFString, &canSet) == .success && canSet.boolValue
            && text(element, kAXRoleAttribute) != "AXWebArea"
    }

    private func press(_ item: Item, in app: NSRunningApplication) async throws {
        if ["AXTextField", "AXTextArea", "AXComboBox"].contains(item.role) {
            // Pages often accept this and then don't do it, so check, and click like a person would if it didn't work.
            let area = Self.frame(item.element)
            func isThere() -> Bool {
                guard let focus = Self.focus(of: app), Self.isWritable(focus) else { return false }
                guard let area, let now = Self.frame(focus) else { return CFEqual(focus, item.element) }
                return CFEqual(focus, item.element) || area.insetBy(dx: -8, dy: -8).contains(CGPoint(x: now.midX, y: now.midY))
            }
            if isThere() { return }
            AXUIElementSetAttributeValue(item.element, kAXFocusedAttribute as CFString, kCFBooleanTrue)
            if await MessageFlow.wait(0.25, isThere) { return }
            if let area, app.isActive { click(CGPoint(x: area.midX, y: area.midY)) }
            if await MessageFlow.wait(0.5, isThere) { return }
            throw ToolError("The field “\(item.label.prefix(40))” didn't take the focus, so nothing can be typed there yet.")
        }
        if AXUIElementPerformAction(item.element, kAXPressAction as CFString) == .success { return }
        if AXUIElementSetAttributeValue(item.element, kAXSelectedAttribute as CFString, kCFBooleanTrue) == .success { return }
        throw ToolError("“\(item.label.prefix(60))” can't be pressed. Try a keyboard shortcut.")
    }

    /// A real click, with the pointer put back afterwards.
    private func click(_ point: CGPoint) {
        guard let old = CGEvent(source: nil)?.location else { return }
        // Notch's own panel would get the click.
        let height = NSScreen.screens.first?.frame.height ?? 0
        guard let panel = SystemPrompt.panel, panel.ignoresMouseEvents || !panel.frame.contains(CGPoint(x: point.x, y: height - point.y)) else { return }
        for type in [CGEventType.leftMouseDown, .leftMouseUp] {
            CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
        }
        CGWarpMouseCursorPosition(old)
    }

    private func press(_ key: String, _ modifiers: Set<String>, in app: NSRunningApplication) throws {
        guard let code = AppStep.keys[key] else { throw ToolError("Unknown key.") }
        var flags: CGEventFlags = []
        if modifiers.contains("command") { flags.insert(.maskCommand) }
        if modifiers.contains("option") { flags.insert(.maskAlternate) }
        if modifiers.contains("control") { flags.insert(.maskControl) }
        if modifiers.contains("shift") { flags.insert(.maskShift) }
        for isDown in [true, false] {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: isDown)
            event?.flags = flags
            event?.postToPid(app.processIdentifier)
        }
    }

    /// Straight to that app, so it can't end up in another one if the user switches.
    private func send(_ text: String, to app: NSRunningApplication) async {
        for character in text {
            let units = Array(String(character).utf16)
            for isDown in [true, false] {
                let event = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: isDown)
                event?.flags = []
                event?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                event?.postToPid(app.processIdentifier)
            }
            try? await Task.sleep(for: .milliseconds(2))
        }
    }
}
