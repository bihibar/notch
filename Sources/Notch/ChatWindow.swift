import AppKit
import NotchCore

/// A chat in another app's window, used while that window stays where it is, behind whatever the user is doing.
///
/// The address of the page a chat is on has the chat's own id in it. So it's certain which one is open, whatever it's called.
struct ChatWindow: @unchecked Sendable {
    /// Something in it. macOS allows these on any thread.
    struct Element: @unchecked Sendable {
        let raw: AXUIElement

        /// Some links can't be pressed, only opened with Return.
        func press() {
            var names: CFArray?, pid: pid_t = 0
            AXUIElementCopyActionNames(raw, &names)
            if (names as? [String] ?? []).contains(kAXPressAction) { AXUIElementPerformAction(raw, kAXPressAction as CFString); return }
            focus()
            // Anywhere else, Return could send something the user is still writing.
            for _ in 0..<20 where !isFocused { usleep(20_000) }
            guard isFocused, AXUIElementGetPid(raw, &pid) == .success else { return }
            for isDown in [true, false] {
                let event = CGEvent(keyboardEventSource: nil, virtualKey: 36, keyDown: isDown)
                event?.flags = []
                event?.postToPid(pid)
            }
        }
        func focus() { AXUIElementSetAttributeValue(raw, kAXFocusedAttribute as CFString, kCFBooleanTrue) }
        var isFocused: Bool { ChatWindow.value(raw, kAXFocusedAttribute) as? Bool == true }

        /// What's in this field. An empty one may give the words that stand in for a message.
        var written: String {
            let held = ChatWindow.text(raw, kAXValueAttribute)
            return [kAXDescriptionAttribute, kAXTitleAttribute, kAXPlaceholderValueAttribute].contains { ChatWindow.text(raw, $0) == held } ? "" : held
        }
    }

    let page: AXUIElement
    let address: String

    private static func value(_ element: AXUIElement, _ name: String) -> AnyObject? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    private static func text(_ element: AXUIElement, _ name: String) -> String { (value(element, name) as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }

    private static func address(_ element: AXUIElement) -> String { (value(element, kAXURLAttribute) as? URL)?.absoluteString.lowercased() ?? "" }

    /// Every element below this one until `body` says it has what it needs.
    private static func search(_ element: AXUIElement, until end: Date, _ body: (AXUIElement, String) -> Bool) -> Bool {
        var next = [element], visited = 0
        while !next.isEmpty, visited < 8000, Date() < end {
            let current = next.removeLast()
            visited += 1
            let isDone = autoreleasepool {
                if body(current, value(current, kAXRoleAttribute) as? String ?? "") { return true }
                next.append(contentsOf: (value(current, kAXChildrenAttribute) as? [AXUIElement] ?? []).reversed())
                return false
            }
            if isDone { return true }
        }
        return false
    }

    /// The page with all of these ids in its address, in any of the app's windows.
    static func find(_ ids: [String], in pid: pid_t) -> ChatWindow? { pages(pid).first { page in ids.allSatisfy { page.address.contains($0.lowercased()) } } }

    static func pages(_ pid: pid_t) -> [ChatWindow] {
        let app = AXUIElementCreateApplication(pid), end = Date().addingTimeInterval(1)
        AXUIElementSetMessagingTimeout(app, 0.5)
        var found: [ChatWindow] = []
        // The list of windows leaves out those on other desktops, which the app may still give one by one.
        var windows = value(app, kAXWindowsAttribute) as? [AXUIElement] ?? []
        let others = [value(app, kAXMainWindowAttribute), value(app, kAXFocusedWindowAttribute)].compactMap { $0 as! AXUIElement? } + (value(app, kAXChildrenAttribute) as? [AXUIElement] ?? [])
        for other in others where !windows.contains(where: { CFEqual($0, other) }) && value(other, kAXRoleAttribute) as? String == kAXWindowRole { windows.append(other) }
        for window in windows {
            var next = [window], visited = 0
            // A page is close to the top of its window, and pages inside it don't matter.
            while !next.isEmpty, visited < 400, Date() < end {
                let current = next.removeFirst()
                visited += 1
                let role = value(current, kAXRoleAttribute) as? String
                if role == "AXWebArea" { found.append(ChatWindow(page: current, address: address(current))) }
                else { next.append(contentsOf: value(current, kAXChildrenAttribute) as? [AXUIElement] ?? []) }
            }
        }
        return found
    }

    /// Where the chat may be listed: by its id if links have one, or else by its name.
    static func rows(_ id: String, name: String?, in pid: pid_t) -> [Element] {
        var exact: [AXUIElement] = [], named: [AXUIElement] = []
        let end = Date().addingTimeInterval(1.5)
        for page in pages(pid) {
            _ = search(page.page, until: end) { element, role in
                guard role == "AXLink" || role == "AXButton" || role == "AXRow" else { return false }
                if address(element).contains(id.lowercased()) { exact.append(element); return true }
                if let name, !name.isEmpty, (text(element, kAXTitleAttribute) + text(element, kAXDescriptionAttribute)).contains(name) { named.append(element) }
                return false
            }
        }
        return (exact + named.prefix(3)).map(Element.init)
    }

    /// The row of the chat that's open now, to go back to.
    static func current(in pid: pid_t) -> Element? {
        let end = Date().addingTimeInterval(1)
        for page in pages(pid) {
            var row: AXUIElement?
            _ = search(page.page, until: end) { element, role in
                guard role == "AXLink" || role == "AXButton" else { return false }
                let own = address(element)
                let isOpen = !text(element, "AXARIACurrent").isEmpty && text(element, "AXARIACurrent") != "false"
                    || role == "AXLink" && own.count > 20 && !own.hasPrefix("http") && page.address.hasPrefix(own)
                if isOpen { row = element }
                return isOpen
            }
            if let row { return Element(raw: row) }
        }
        return nil
    }

    /// Where messages are written. Other fields, such as a terminal's or an editor's, have other names.
    func field() -> Element? {
        var fields: [AXUIElement] = []
        _ = Self.search(page, until: Date().addingTimeInterval(1.5)) { element, role in
            if role == "AXTextArea" { fields.append(element) }
            return false
        }
        func name(_ field: AXUIElement) -> String { Self.text(field, kAXDescriptionAttribute) + " " + Self.text(field, kAXTitleAttribute) }
        let own = fields.filter { name($0).hasPrefix("Prompt") || name($0).hasPrefix("What do you want to work on") || ChatFinder.isMessageField(name($0)) }
        return (own.count == 1 ? own[0] : fields.count == 1 ? fields[0] : nil).map(Element.init)
    }
}
