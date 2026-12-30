import AppKit
import ApplicationServices
import NotchCore

/// Notes who a call app shows as talking, from what it tells screen readers. Looks at most once a second, and never spends more than
/// a thirtieth of the time looking.
final class SpeakerWatch: @unchecked Sendable {
    // Both only touched on the queue.
    private var names = SpeakerNames()
    private var isOver = false
    private let queue = DispatchQueue(label: "speaker-watch", qos: .utility)
    private let app: AXUIElement
    private let user = NSFullUserName()
    private let start = ContinuousClock.now
    private let isBrowser: Bool
    private static let attributes = [kAXDescriptionAttribute, kAXTitleAttribute, kAXValueAttribute, kAXChildrenAttribute] as CFArray

    /// Nil when Notch isn't allowed to see the app's windows.
    @MainActor
    init?(bundle: String) {
        guard Permission.accessibility.isGranted, !AppRules.isOffLimits(bundle),
              let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first else { return nil }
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
            let found = SpeakerLabels.read(labels(until: began + .milliseconds(120)), user: user)
            names.add(people: found.people)
            if !found.talking.isEmpty { names.add(.init(time, found.talking)) }
            let cost = (ContinuousClock.now - began) / .seconds(1)
            // An app that shows nobody talking for minutes won't start to.
            let isPointless = names.sightings.isEmpty && time > 180
            look(after: max(isPointless ? 20 : 1, cost * 30))
        }
    }

    private func labels(until deadline: ContinuousClock.Instant) -> [String] {
        var windows: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &windows) == .success, var next = windows as? [AXUIElement] else { return [] }
        var labels: [String] = [], index = 0
        while index < next.count, index < 3000, ContinuousClock.now < deadline {
            var values: CFArray?
            let element = next[index]
            index += 1
            guard AXUIElementCopyMultipleAttributeValues(element, Self.attributes, [], &values) == .success, let values = values as? [Any], values.count == 4 else { continue }
            for value in values.prefix(3) { if let text = value as? String, (4..<160).contains(text.count) { labels.append(text) } }
            if let children = values[3] as? [AXUIElement] { next += children }
        }
        return labels
    }
}
