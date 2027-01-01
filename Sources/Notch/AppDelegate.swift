import AppKit
import NotchCore
import SwiftUI

/// Sits above the menu bar without ever taking focus from the app in use.
private final class NotchPanel: NSPanel {
    /// Only while there's something to type into.
    var acceptsKeyboard = false
    override var canBecomeKey: Bool { acceptsKeyboard }
    override var canBecomeMain: Bool { false }
    // The panel is never the active window, but its switches should still show in color. Ignored if macOS stops asking.
    @objc(_hasActiveAppearance) func hasActiveAppearance() -> Bool { true }
    @objc(_hasActiveControls) func hasActiveControls() -> Bool { true }
    @objc(_hasKeyAppearance) func looksKey() -> Bool { true }
    @objc(hasKeyAppearance) func looksKeyPublic() -> Bool { true }
    @objc(_hasMainAppearance) func looksMain() -> Bool { true }
    @objc(hasMainAppearance) func looksMainPublic() -> Bool { true }
    // AppKit would otherwise push the window down below the menu bar.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

private final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let model = AppModel()
    private var panel: NotchPanel!
    private var hotKey: HotKey?
    private var monitors: [Any?] = []
    private var pointerTimer: Timer?
    private var approaching: [Any?] = []
    private var shell: PanelShell!
    private var sensor: HoverSensor!
    private var swipe: DesktopSwipe?
    private let overlay = OverlaySpace()
    private let video = FullScreenVideo()
    private var tucked = 0.0
    /// Following the pointer, only while the panel is open.
    private var tracking: [Any?] = []
    private var looks = 0
    /// macOS slows down apps that seem idle, and the notch has to be there the moment it's needed.
    private let awake = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Answers to the pointer")
    private let screenshots = ScreenshotWatch()

    func applicationDidFinishLaunching(_ notification: Notification) {
        panel = NotchPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                           backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 2)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        // Or macOS pops it in each time the keyboard is handed back, which moves the whole notch.
        panel.animationBehavior = .none
        panel.ignoresMouseEvents = true
        panel.appearance = NSAppearance(named: .darkAqua)
        func host(_ view: some View) -> NSView {
            let host = FirstClickHostingView(rootView: view)
            host.sizingOptions = []
            host.safeAreaRegions = []
            return host
        }
        let content = PanelContent(model: model, assistant: model.assistant, calls: model.calls, onPage: { [weak self] in self?.shell.pageChanged() }) { [weak self] size in
            guard let self else { return }
            let wasInside = model.isExpanded && panelArea.contains(NSEvent.mouseLocation)
            model.panelSize = CGSize(width: size.width, height: size.height + model.notchSize.height)
            // It got smaller under the pointer. That isn't the pointer leaving.
            if wasInside, !panelArea.contains(NSEvent.mouseLocation) { leftBehind = NSEvent.mouseLocation }
            shell.resize(to: size)
        }
        shell = PanelShell(model: model, content: host(content), left: host(WingView(model: model, side: .left)), right: host(WingView(model: model, side: .right)))
        panel.contentView = shell
        sensor = HoverSensor(level: NSWindow.Level(rawValue: panel.level.rawValue + 1), behavior: panel.collectionBehavior) { [weak self] in
            guard let self else { return }
            // From below it's meant, and opens at once. From the side, the pointer often only crosses the notch on its way along the menu bar.
            let pointer = NSEvent.mouseLocation, frame = sensor.window.frame
            guard pointer.x < frame.minX + 24 || pointer.x > frame.maxX - 24 else { trackPointer(); return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) { self.trackPointer() }
        }
        model.onBar = { [weak self] in
            guard let self else { return }
            shell.barChanged()
            placeSensor()
        }

        swipe = DesktopSwipe { [weak self] tucked, duration in
            guard let self else { return }
            self.tucked = tucked
            shell.tuck(video.isShown ? 1 : tucked, over: duration)
            // Enough to be meant.
            let isAway = tucked > 0.3
            guard model.isAway != isAway else { return }
            model.isAway = isAway
            trackPointer()
        }
        swipe?.start()
        // Pointing at the notch still opens it.
        video.playing = { [weak self] in self?.model.media.isPlaying == true ? self?.model.media.track?.app : nil }
        video.isOnCall = { [weak self] in self?.model.calls.phase != CallsModel.Phase.none }
        video.onChange = { [weak self] isShown in
            guard let self else { return }
            shell.tuck(isShown ? 1 : self.tucked, over: 0.3)
        }
        placePanel()
        NotificationCenter.default.addObserver(self, selector: #selector(placePanel),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        panel.orderFrontRegardless()
        overlay?.hold(panel)
        sensor.onShow = { [weak self] in self?.overlay?.hold($0) }
        model.start()
        model.onMedia = { [weak self] in self?.video.check() }
        video.start()

        sensor.isOn = true
        startAssistant()
        shell.warmUp()
        greet()
    }

    /// The one it's on. With several, it goes where the pointer is, since that's where it would be needed.
    private var screen: CGDirectDisplayID = 0

    private static func number(of screen: NSScreen) -> CGDirectDisplayID {
        screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? 0
    }

    private static func screen(under pointer: NSPoint) -> NSScreen? { NSScreen.screens.first { NSMouseInRect(pointer, $0.frame, false) } }

    /// Without a notch there may be nothing to see. Comes out for a moment, to show where it is. The first time ever, it opens.
    private func greet() {
        // A newcomer gets the whole panel instead, with the first steps.
        if model.greets { DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in self?.model.greet() }; return }
        guard !model.hasNotch else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            guard let self, !model.isExpanded else { return }
            shell.attract(Magnet(x: 0, y: 0, width: 1, height: 1))
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { self.approach() }
        }
    }

    /// Only without a notch, where the place to point at comes out to meet the pointer, and with several screens. A MacBook on its own
    /// isn't woken by every movement of the mouse.
    private func followFromAfar() {
        let follows = !model.hasNotch || NSScreen.screens.count > 1
        guard follows == approaching.isEmpty else { return }
        guard follows else {
            approaching.compactMap { $0 }.forEach(NSEvent.removeMonitor)
            approaching = []
            shell.attract(Magnet())
            return
        }
        let moves: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
        approaching = [
            NSEvent.addGlobalMonitorForEvents(matching: moves) { [weak self] _ in self?.approach() },
            NSEvent.addLocalMonitorForEvents(matching: moves) { [weak self] in self?.approach(); return $0 },
        ]
    }

    private func approach() {
        guard !model.isExpanded else { return }
        let pointer = NSEvent.mouseLocation
        // Not while it's still closing on the other one.
        if tracking.isEmpty, let under = Self.screen(under: pointer), Self.number(of: under) != screen { move(to: under, isArriving: true) }
        guard !model.hasNotch else { return }
        // It has come a little further out than the sensor reaches.
        if NSEvent.pressedMouseButtons == 0, panelArea.contains(pointer) { trackPointer() }
        guard !model.isExpanded else { return }
        let frame = panel.frame, size = model.collapsedSize
        shell.attract(model.isAway || !NSMouseInRect(pointer, NSRect(x: frame.minX, y: frame.minY, width: frame.width, height: frame.height + 10), false)
            ? Magnet() : Magnet(x: pointer.x - frame.midX, y: frame.maxY - pointer.y, width: size.width, height: size.height))
    }

    private func startAssistant() {
        NSApp.mainMenu = Self.editMenu()
        let assistant = model.assistant
        hotKey = HotKey { MainActor.assumeIsolated { assistant.shortcutPressed() } }

        assistant.onOpen = { [weak self] isOpen in
            guard let self else { return }
            if isOpen { cameFromPanel = model.isExpanded }
            // Collapse in the same update that closes the assistant, or the details would flash in between.
            if !isOpen { trackPointer(isPinned: !model.ringing.isEmpty || model.lingers) }
            // The rest once everything about it has changed.
            DispatchQueue.main.async {
                // On a call, typing stays with the app in use.
                self.panel.acceptsKeyboard = assistant.isOpen && !assistant.isInCall
                self.trackPointer()
                if assistant.isOpen, !assistant.isInCall { self.panel.makeKey() } else { self.releaseKeyboard() }
            }
        }
        assistant.onCall = { [weak self] isInCall in
            // The microphone would take the lyrics for requests.
            if isInCall { self?.model.media.hold() } else { self?.model.media.release() }
            DispatchQueue.main.async {
                guard let self, assistant.isOpen else { return }
                // A call that ends in the chat can be continued by typing, and talking gives typing back to the app in use.
                self.panel.acceptsKeyboard = !assistant.isInCall
                if assistant.isInCall { self.releaseKeyboard() } else { self.panel.makeKey() }
            }
        }
        // Selecting an area is also a click outside the panel, and has the same effect once it's over.
        screenshots.onEnd = { [weak self] in
            guard let self else { return }
            model.stopLingering()
            if case .busy = assistant.phase { return }
            if assistant.isOpen, !assistant.isInCall, assistant.draft.isEmpty, assistant.attachments.isEmpty, !panelArea.contains(NSEvent.mouseLocation) { assistant.close() }
        }
        SystemPrompt.panel = panel
        assistant.onBack = { [weak self] in self?.model.linger() }
        assistant.collapse = { [weak self] in self?.collapse() }
        model.releaseKeyboard = { [weak self] in self?.releaseKeyboard() }
        model.onPinned = { [weak self] in self?.trackPointer() }
        // Clicking into the message field takes the keyboard; just opening a chat leaves it with that chat.
        model.onChat = { [weak self] isOpen in
            guard let self, !assistant.isOpen else { return }
            panel.acceptsKeyboard = isOpen
            if !isOpen { releaseKeyboard() }
            trackPointer()
        }
        // The light and the mood of the voice.
        assistant.onVoice = { [weak self] in
            DispatchQueue.main.async {
                var mood = VoiceGlow.Mood.listening
                if assistant.isTalking { mood = .talking } else if case .busy = assistant.phase { mood = .thinking }
                self?.shell.voice(isHearing: assistant.isHearing, mood: mood)
            }
        }

        monitors = [
            NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                if !assistant.isOpen, event.keyCode == 53, let self, model.chat != nil { model.closeChat(); return nil }
                guard assistant.isOpen else { return event }
                // Typing takes over from talking, and Return sends what was heard so far.
                if assistant.isHearing, !assistant.isInCall, event.modifierFlags.isDisjoint(with: [.command, .control]), let typed = event.characters, event.keyCode != 53 {
                    if event.keyCode == 36 || event.keyCode == 76 { assistant.send(spoken: true) }
                    else if event.keyCode == 51 { assistant.typed(String(assistant.draft.dropLast())) }
                    else if typed.unicodeScalars.allSatisfy({ $0.value >= 32 && $0.value < 0xF700 && $0.value != 127 }) { assistant.typed(assistant.draft + typed) }
                    return nil
                }
                if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers == "v" {
                    let pictures = Picture.pasted()
                    guard !pictures.isEmpty else { return event }
                    assistant.attach(pictures)
                    return nil
                }
                guard event.keyCode == 53 else { return event } // Esc
                if assistant.isHearing { assistant.showChat() } else if self?.cameFromPanel == true { assistant.goBack() } else { assistant.close() }
                return nil
            },
            NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
                self?.model.stopLingering()
                // While it works in other apps, clicking there isn't a reason to stop.
                if case .busy = assistant.phase { return }
                // Nor is it one when nothing is open, or when it's the start of a screenshot.
                if !assistant.isOpen || assistant.isInCall { return }
                if self?.screenshots.isUnderway == false { assistant.close() }
            },
        ]

        // `Notch --ask "question"`, for trying the assistant from a script.
        let arguments = CommandLine.arguments
        if let flag = arguments.firstIndex(of: "--ask"), flag + 1 < arguments.count {
            assistant.open()
            assistant.draft = arguments[flag + 1]
            assistant.send()
        }
    }

    /// `origin` is where the pointer came in or went out, from the middle of the notch.
    private func setOpen(_ isOpen: Bool, at origin: CGFloat) {
        guard isOpen != model.isExpanded else { return }
        let lean = min(1, max(-1, origin / (model.collapsedSize.width / 2)))
        if isOpen {
            shell.open(lean: lean)
            sensor.isOn = false
            model.setExpanded(true)
            swipe?.start()
            follow()
        } else {
            model.setExpanded(false)
            leftBehind = nil
            approach()
            // The pointer is followed until it has closed: coming back halfway opens it again from there.
            shell.close(lean: lean) { [weak self] in
                guard let self else { return }
                stopFollowing()
                panel.ignoresMouseEvents = true
                model.didClose()
                sensor.isOn = true
                let current = shell.closings
                // Hands back what the panel needed, once it's clear it isn't opening again right away.
                DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
                    if let self, current == shell.closings, !model.assistant.isOpen { DispatchQueue.global(qos: .utility).async { malloc_zone_pressure_relief(nil, 0) } }
                }
            }
        }
    }

    private func follow() {
        guard tracking.isEmpty else { return }
        let moves: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
        tracking = [
            NSEvent.addGlobalMonitorForEvents(matching: moves) { [weak self] _ in self?.trackPointer() },
            NSEvent.addLocalMonitorForEvents(matching: moves) { [weak self] in self?.trackPointer(); return $0 },
            NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] _ in self?.screenshots.modifiersChanged() },
            NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] in self?.screenshots.modifiersChanged(); return $0 },
        ]
        // Moves can be missed, for example when another app takes over; this catches up.
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in MainActor.assumeIsolated {
            guard let self else { return }
            self.trackPointer()
            self.looks += 1
            if self.looks % 2 == 0, self.model.isExpanded { self.screenshots.refresh() }
        } }
        timer.tolerance = 0.05
        RunLoop.main.add(timer, forMode: .common)
        pointerTimer = timer
    }

    private func stopFollowing() {
        tracking.compactMap { $0 }.forEach(NSEvent.removeMonitor)
        tracking = []
        pointerTimer?.invalidate()
        pointerTimer = nil
    }

    /// Closes even with the pointer still over the panel.
    private func collapse() {
        model.stopLingering()
        setOpen(false, at: 0)
        stopFollowing()
        panel.ignoresMouseEvents = true
    }

    private func releaseKeyboard() {
        guard panel.isKeyWindow else { return }
        // Leaving the screen for a moment is what hands typing back to the app in use.
        panel.orderOut(nil)
        panel.orderFrontRegardless()
        overlay?.hold(panel)
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.calls.keep()
        model.assistant.endConversation()
    }

    /// Never visible, but without it the text field has no Copy, Paste or Undo.
    private static func editMenu() -> NSMenu {
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let main = NSMenu(), app = NSMenuItem(), item = NSMenuItem()
        app.submenu = NSMenu()
        item.submenu = edit
        main.items = [app, item]
        return main
    }

    @objc private func placePanel() {
        let screens = NSScreen.screens, old = screen
        // Open, it stays where it is.
        guard let new = (model.isExpanded ? screens.first { Self.number(of: $0) == old } : nil) ?? Self.screen(under: NSEvent.mouseLocation)
            ?? screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? screens.first else { return }
        move(to: new, isArriving: false)
        if old != 0, old != screen { greet() }
    }

    private func move(to screen: NSScreen, isArriving: Bool) {
        self.screen = Self.number(of: screen)
        video.screen = self.screen
        if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            model.hasNotch = true
            model.notchSize = CGSize(width: right.minX - left.maxX, height: screen.safeAreaInsets.top)
        } else {
            model.hasNotch = false
            let menuBar = screen.frame.maxY - screen.visibleFrame.maxY
            model.notchSize = CGSize(width: 140, height: menuBar > 0 ? menuBar : 24)
        }
        let size = CGSize(width: min(680, screen.frame.width), height: min(800, screen.frame.height))
        panel.setFrame(NSRect(x: (screen.frame.midX - size.width / 2).rounded(), y: screen.frame.maxY - size.height,
                              width: size.width, height: size.height), display: true)
        shell.place(isArriving: isArriving)
        placeSensor()
        followFromAfar()
        swipe?.place(at: CGPoint(x: panel.frame.midX, y: panel.frame.maxY - 8))
    }

    private func placeSensor() {
        let size = model.collapsedSize
        sensor.place(NSRect(x: panel.frame.midX - size.width / 2, y: panel.frame.maxY - size.height, width: size.width, height: size.height))
    }

    /// Where the pointer was when the panel shrank away from it, until it moves.
    private var leftBehind: NSPoint?
    /// The assistant was opened from the front page, so that's where Escape leads.
    private var cameFromPanel = false

    /// What the panel covers, or what's left of it while it closes. Reaches past the top edge, where the pointer rests when pushed against it.
    private var panelArea: NSRect {
        let frame = panel.frame, closed = model.collapsedSize
        let size = model.isExpanded ? model.panelSize : tracking.isEmpty ? closed : shell.visible
        let width = max(size.width, closed.width), height = max(size.height, closed.height)
        return NSRect(x: frame.midX - width / 2, y: frame.maxY - height, width: width, height: height + 10)
    }

    /// The window is larger than what's drawn, so it only takes clicks while the pointer is over the panel.
    private func trackPointer(isPinned: Bool? = nil) {
        let pointer = NSEvent.mouseLocation, frame = panel.frame, area = panelArea
        // Once open, slipping just past its edge doesn't close it.
        var inside = (model.isExpanded ? area.insetBy(dx: -12, dy: -12) : area).contains(pointer)
        if let start = leftBehind {
            // Time to notice, and to come back.
            if !inside, model.isExpanded, isPinned == nil, hypot(pointer.x - start.x, pointer.y - start.y) < 30 { inside = true } else { leftBehind = nil }
        }
        let takesClicks = area.contains(pointer)
        // Found. From here on it's the pointer that keeps it open.
        if takesClicks, model.isExpanded { model.stopGreeting() }
        if panel.ignoresMouseEvents == takesClicks { panel.ignoresMouseEvents = !takesClicks }
        let expanded = !model.isAway && (inside || (isPinned ?? model.isPinned))
        guard expanded != model.isExpanded else { return }
        // `isPinned` is only given when the assistant was closed on purpose.
        if !expanded, isPinned == nil, !model.isAway, screenshots.isUnderway { return }
        if expanded { screenshots.begin() }
        // Opened or closed some other way, the pointer may be anywhere, and then it's the middle.
        let isNear = area.insetBy(dx: -80, dy: -80).contains(pointer)
        setOpen(expanded, at: isNear ? pointer.x - frame.midX : 0)
    }
}
