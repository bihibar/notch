import AppKit
import ApplicationServices
import NotchCore

/// Notes who is on a call and who the app marks as talking, from what it tells screen readers. The whole window is looked through at
/// the start and every so often. In between, only everyone's pictures are, about once a second.
final class SpeakerWatch: @unchecked Sendable {
    // Both only touched on the queue.
    private var names = SpeakerNames()
    private var isOver = false
    private let queue = DispatchQueue(label: "speaker-watch", qos: .utility)
    private let app: AXUIElement
    private let user = NSFullUserName()
    private let start = ContinuousClock.now
    private let isBrowser: Bool
    private var tiles: [(element: AXUIElement, name: String)] = []
    private var nextSearch = 0.0
    private static let attributes = [kAXDescriptionAttribute, kAXTitleAttribute, kAXValueAttribute, kAXChildrenAttribute, kAXRoleAttribute, "AXDOMClassList", kAXSizeAttribute] as CFArray

    /// Nil when Notch isn't allowed to see the app's windows.
    @MainActor
    convenience init?(bundle: String) {
        guard Permission.accessibility.isGranted, !AppRules.isOffLimits(bundle),
              let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first else { return nil }
        self.init(running)
    }

    @MainActor
    init(_ running: NSRunningApplication) {
        app = AXUIElementCreateApplication(running.processIdentifier)
        isBrowser = AppControl.isBrowser(running)
        AppControl.wake(running)
        AXUIElementSetMessagingTimeout(app, 0.15)
        look(after: 2)
    }

    /// The times are seconds since it began, which is when the recording did.
    func finish() async -> SpeakerNames {
        await withCheckedContinuation { done in
            queue.async { [self] in
                isOver = true
                // Describing itself all the time is work for a browser.
                if isBrowser { AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanFalse) }
                done.resume(returning: names)
            }
        }
    }

    func soFar() async -> SpeakerNames {
        await withCheckedContinuation { done in queue.async { [self] in done.resume(returning: names) } }
    }

    private func look(after delay: Double) {
        queue.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, !isOver else { return }
            let began = ContinuousClock.now, time = (began - start) / .seconds(1)
            let isSearch = time >= nextSearch
            if isSearch { search(at: time, until: began + .seconds(1.5)) } else { glance(at: time) }
            let cost = (ContinuousClock.now - began) / .seconds(1)
            // A slow search only puts off the next search. The glances between are what tells who talks.
            if isSearch, !tiles.isEmpty { nextSearch = max(nextSearch, time + cost * 40) }
            look(after: tiles.isEmpty ? max(4, min(cost * 20, 20)) : isSearch ? 1 : max(1, min(cost * 12, 5)))
        }
    }

    /// Looks through everything, for people and their pictures.
    private func search(at time: Double, until deadline: ContinuousClock.Instant) {
        var windows: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &windows) == .success, let windows = windows as? [AXUIElement] else { nextSearch = time + 10; return }
        let (pieces, elements, _) = read(windows.filter(isCall), until: deadline)
        let found = SpeakerLabels.read(pieces.flatMap(\.texts), user: user)
        names.add(people: found.people)
        if !found.talking.isEmpty { names.add(.init(time, found.talking)) }
        let shown = CallTiles.find(in: pieces, user: user, known: found.people)
        names.add(people: shown.filter { !$0.isUser }.map(\.name))
        tiles = shown.map { (elements[$0.piece], $0.isUser ? TileMarks.user : $0.name) }
        // People come and go, and the page may still have been loading.
        nextSearch = time + (tiles.isEmpty ? 8 : 30)
    }

    /// A browser's other windows may be full of names, too.
    private func isCall(_ window: AXUIElement) -> Bool {
        guard isBrowser else { return true }
        var title: CFTypeRef?
        AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &title)
        guard let title = title as? String else { return false }
        return CallApp.meeting(inWindow: title) != nil || CallApp.isCapturing(window: title)
    }

    /// Looks only at everyone's pictures.
    private func glance(at time: Double) {
        var marks: [String: Set<String>] = [:], talking: [String] = []
        for tile in tiles {
            let (pieces, _, isWhole) = read([tile.element], until: .now + .milliseconds(150))
            // Half a picture would look like one without the mark.
            guard isWhole else { return }
            guard !pieces.isEmpty else { nextSearch = 0; continue }
            marks[tile.name] = Set(pieces.flatMap(\.classes))
            if !SpeakerLabels.read(pieces.flatMap(\.texts), user: user).talking.isEmpty, tile.name != TileMarks.user { talking.append(tile.name) }
        }
        names.marks.add(time: time, marks: marks)
        if !talking.isEmpty { names.add(.init(time, talking)) }
    }

    private func read(_ roots: [AXUIElement], until deadline: ContinuousClock.Instant) -> ([WindowPiece], [AXUIElement], isWhole: Bool) {
        var pieces: [WindowPiece] = [], elements: [AXUIElement] = [], next = roots.map { ($0, Int?.none) }, index = 0
        while index < next.count, index < 6000, ContinuousClock.now < deadline {
            let (element, parent) = next[index]
            index += 1
            var values: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(element, Self.attributes, [], &values) == .success, let values = values as? [Any], values.count == 7 else { continue }
            var size = CGSize.zero
            if CFGetTypeID(values[6] as CFTypeRef) == AXValueGetTypeID() { AXValueGetValue(values[6] as! AXValue, .cgSize, &size) }
            pieces.append(WindowPiece(parent: parent, texts: values.prefix(3).compactMap { $0 as? String }.filter { (2..<160).contains($0.count) },
                                      isText: values[4] as? String == kAXStaticTextRole, classes: values[5] as? [String] ?? [], size: size))
            elements.append(element)
            if let children = values[3] as? [AXUIElement] { next += children.map { ($0, pieces.count - 1) } }
        }
        return (pieces, elements, index == next.count)
    }
}
