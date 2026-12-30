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
    }

    /// Asks the user. Throws when they say no.
    var approve: (_ question: String, _ button: String) async throws -> Void = { _, _ in throw ToolError("Not allowed.") }
    /// Gives typing back to the app being used.
    var releaseKeyboard: () -> Void = {}

    private var items: [Int: Item] = [:]
    private var process: pid_t = 0

    func look(_ name: String) async throws -> String {
        let app = try await open(name)
        return try await describe(app)
    }

    func perform(_ steps: [AppStep], in name: String) async throws -> String {
        let app = try await open(name)
        let title = app.localizedName ?? name
        var typed = ""
        for step in steps {
            guard !app.isTerminated else { throw ToolError("\(title) quit.") }
            switch step {
            case .wait(let seconds):
                try await Task.sleep(for: .seconds(seconds))
            case .press(let number):
                guard process == app.processIdentifier, let item = items[number] else {
                    throw ToolError("There's no \(number). Use app_look first; numbers change after every look.")
                }
                if AppRules.needsApproval(pressing: item.label) {
                    try await approve(question("Press “\(item.label.prefix(60))” in \(place(app))?", typed), "Press")
                    try await activate(app)
                }
                try press(item)
                try await Task.sleep(for: .seconds(0.25))
            case .type(let text):
                let focus = focused(app)
                guard focus.subrole != "AXSecureTextField" else { throw ToolError("That's a password field. The user has to fill it in.") }
                await send(text, to: app)
                typed += text
            case .key(let key, let modifiers):
                let focus = focused(app)
                if AppRules.needsApproval(key: key, modifiers: modifiers, role: focus.role, subrole: focus.subrole, label: focus.label) {
                    let shortcut = (modifiers.sorted() + [key]).map(\.capitalized).joined(separator: "-")
                    try await approve(question("Press \(shortcut) in \(place(app))?", typed), key == "return" ? "Send" : "Press")
                    try await activate(app)
                }
                // Whatever was typed has now been used.
                if key == "return" || key == "enter" { typed = "" }
                try press(key, modifiers, in: app)
                try await Task.sleep(for: .seconds(0.3))
            }
        }
        try await Task.sleep(for: .seconds(0.5))
        return try await describe(app)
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
        guard AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary) else {
            throw ToolError("Notch needs permission first. The user can turn on Notch in System Settings > Privacy & Security > Accessibility, then ask again.")
        }
        guard !name.contains("/") else { throw ToolError("Use the app's name, not a path.") }
        if running(name) == nil {
            guard await Command.run("/usr/bin/open", ["-a", name]).ok else { throw ToolError("There's no app called \(name).") }
        }
        for _ in 0..<40 {
            if let app = running(name) {
                guard !AppRules.isOffLimits(app.bundleIdentifier ?? "") else {
                    throw ToolError("Notch doesn't type or click in \(app.localizedName ?? name). The user has to do that part.")
                }
                try await activate(app)
                return app
            }
            try await Task.sleep(for: .seconds(0.25))
        }
        throw ToolError("\(name) didn't open.")
    }

    private func running(_ name: String) -> NSRunningApplication? {
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && !$0.isTerminated }
        return apps.first { $0.localizedName?.localizedCaseInsensitiveCompare(name) == .orderedSame }
            ?? apps.first { $0.localizedName?.localizedCaseInsensitiveContains(name) == true }
    }

    private func activate(_ app: NSRunningApplication) async throws {
        if let url = app.bundleURL {
            // Also brings back a closed window, which activating alone wouldn't.
            _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: .init())
        }
        releaseKeyboard()
        let element = AXUIElementCreateApplication(app.processIdentifier)
        // Electron apps describe their windows only when asked to.
        AXUIElementSetAttributeValue(element, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        for _ in 0..<20 {
            if app.isActive, Self.window(of: element) != nil { return }
            try await Task.sleep(for: .seconds(0.15))
        }
    }

    // MARK: Reading

    private func describe(_ app: NSRunningApplication) async throws -> String {
        let pid = app.processIdentifier
        var found = await Task.detached { Self.read(pid) }.value
        // Web-based apps take a moment to build their description the first time.
        if found.items.count < 4 {
            try await Task.sleep(for: .seconds(1.2))
            found = await Task.detached { Self.read(pid) }.value
        }
        process = pid
        items = Dictionary(uniqueKeysWithValues: found.items.enumerated().map { ($0.offset + 1, $0.element) })
        guard !found.lines.isEmpty else { throw ToolError("\(app.localizedName ?? "The app") shows nothing that can be read. see_screen may help.") }
        return "\(place(app))\n" + found.lines.joined(separator: "\n")
    }

    private nonisolated static let pressable: Set<String> = ["AXButton", "AXLink", "AXTextField", "AXTextArea", "AXComboBox", "AXCheckBox", "AXRadioButton",
                                                 "AXPopUpButton", "AXMenuButton", "AXMenuItem", "AXRow", "AXCell", "AXTab", "AXDisclosureTriangle"]

    private nonisolated static func read(_ pid: pid_t) -> (items: [Item], lines: [String]) {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        guard let window = window(of: app) else { return ([], []) }
        let area = frame(window), deadline = Date().addingTimeInterval(3)
        var items: [Item] = [], lines: [String] = [], size = 0, seen = Set<String>(), visited = 0

        func visit(_ element: AXUIElement, _ depth: Int, inside: String) {
            guard depth < 60, visited < 4000, lines.count < 130, size < 5500, Date() < deadline else { return }
            visited += 1
            let names = [kAXRoleAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute, kAXPlaceholderValueAttribute,
                         kAXPositionAttribute, kAXSizeAttribute, kAXChildrenAttribute, kAXSubroleAttribute, kAXHelpAttribute]
            var raw: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(element, names as CFArray, [], &raw) == .success, let values = raw as? [AnyObject],
                  values.count == names.count else { return }
            let role = values[0] as? String ?? ""
            if let area, let box = box(values[5], values[6]), box.width > 0, box.height > 0, !box.intersects(area) { return }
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
                        lines.append("\(items.count) \(kind) \(label)")
                        size += label.count + 14
                    }
                    inside += label
                }
            } else if role == "AXStaticText" || role == "AXHeading", !label.isEmpty, !inside.contains(label) {
                label = String(label.prefix(240))
                if seen.insert(label).inserted {
                    lines.append(label)
                    size += label.count
                }
            }
            for child in children { visit(child, depth + 1, inside: inside) }
        }
        visit(window, 0, inside: "")
        return (items, lines)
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
                return (value as! AXUIElement)
            }
        }
        return nil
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

    // MARK: Acting

    private func press(_ item: Item) throws {
        if ["AXTextField", "AXTextArea", "AXComboBox"].contains(item.role) {
            if AXUIElementSetAttributeValue(item.element, kAXFocusedAttribute as CFString, kCFBooleanTrue) == .success { return }
        }
        if AXUIElementPerformAction(item.element, kAXPressAction as CFString) == .success { return }
        if AXUIElementSetAttributeValue(item.element, kAXSelectedAttribute as CFString, kCFBooleanTrue) == .success { return }
        throw ToolError("“\(item.label.prefix(60))” can't be pressed. Try a keyboard shortcut.")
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
            try? await Task.sleep(for: .milliseconds(6))
        }
    }
}
