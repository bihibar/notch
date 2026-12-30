import AppKit
import Combine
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
    private var subscriptions: Set<AnyCancellable> = []
    private var monitors: [Any?] = []
    private var pointerTimer: Timer?
    private let screenshots = ScreenshotWatch()
    private var squeeze: Squeeze!
    private var opening = 0

    func applicationDidFinishLaunching(_ notification: Notification) {
        panel = NotchPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                           backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 2)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        let view = FirstClickHostingView(rootView: NotchView(model: model, assistant: model.assistant, calls: model.calls))
        view.sizingOptions = []
        view.safeAreaRegions = []
        panel.contentView = view

        squeeze = Squeeze(window: panel)
        squeeze.sizes = { [model] in (model.panelSize, model.collapsedSize) }
        placePanel()
        NotificationCenter.default.addObserver(self, selector: #selector(placePanel),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        panel.orderFrontRegardless()
        model.start()

        let moves: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
        monitors = [
            NSEvent.addGlobalMonitorForEvents(matching: moves) { [weak self] _ in self?.trackPointer() },
            NSEvent.addLocalMonitorForEvents(matching: moves) { [weak self] in self?.trackPointer(); return $0 },
            NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] _ in self?.screenshots.modifiersChanged() },
            NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] in self?.screenshots.modifiersChanged(); return $0 },
        ]
        startPointerTimer()
        startAssistant()
        warmUp()
    }

    /// Lays the open panel out once, unseen. The first time takes a tenth of a second, which would show.
    private func warmUp() {
        panel.alphaValue = 0
        model.bends = true
        model.isDrawn = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [self] in
            if !model.isExpanded { model.isDrawn = false }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [self] in panel.alphaValue = 1 }
        }
    }

    private func startAssistant() {
        NSApp.mainMenu = Self.editMenu()
        let assistant = model.assistant
        hotKey = HotKey { MainActor.assumeIsolated { assistant.shortcutPressed() } }

        // Collapse in the same update that closes the assistant, or the details would flash in between.
        assistant.$isOpen.dropFirst().removeDuplicates().sink { [weak self] isOpen in
            if !isOpen, let self { trackPointer(isPinned: !model.ringing.isEmpty || model.calls.isPinned) }
        }.store(in: &subscriptions)
        // Published values arrive just before they change, so look again on the next pass.
        assistant.$isOpen.removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] isOpen in
            guard let self else { return }
            // On a call, typing stays with the app in use.
            panel.acceptsKeyboard = isOpen && !assistant.isInCall
            trackPointer()
            if isOpen, !assistant.isInCall {
                panel.makeKey()
            } else {
                releaseKeyboard()
            }
        }.store(in: &subscriptions)
        SystemPrompt.panel = panel
        assistant.collapse = { [weak self] in self?.collapse() }
        model.releaseKeyboard = { [weak self] in self?.releaseKeyboard() }
        model.calls.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.trackPointer() }.store(in: &subscriptions)
        // Clicking into the message field takes the keyboard; just opening a chat leaves it with that chat.
        model.$chat.map { $0 != nil }.removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] isOpen in
            guard let self, !assistant.isOpen else { return }
            panel.acceptsKeyboard = isOpen
            if !isOpen { releaseKeyboard() }
            trackPointer()
        }.store(in: &subscriptions)
        model.$ringing.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.trackPointer() }.store(in: &subscriptions)

        monitors += [
            NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                if !assistant.isOpen, event.keyCode == 53, let self, model.chat != nil { model.closeChat(); return nil }
                guard assistant.isOpen else { return event }
                if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers == "v" {
                    let pictures = Picture.pasted()
                    guard !pictures.isEmpty else { return event }
                    assistant.attach(pictures)
                    return nil
                }
                guard event.keyCode == 53 else { return event } // Esc
                assistant.close()
                return nil
            },
            NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
                // While it works in other apps, clicking there isn't a reason to stop.
                if case .busy = assistant.phase { return }
                if assistant.isInCall || self?.screenshots.isUnderway == true { return }
                assistant.close()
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
        opening += 1
        let current = opening
        model.bends = squeeze.isAvailable && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        model.setExpanded(isOpen)
        guard model.bends else {
            model.isSolid = false
            model.isDrawn = isOpen
            return
        }
        if isOpen {
            let isNew = !model.isDrawn
            // Out of sight before the open panel is put there.
            if isNew || squeeze.isMoving { model.isSolid = true; squeeze.move(toOpen: true, at: origin) { [weak self] in self?.settle() } }
            if isNew { model.isDrawn = true } else if !squeeze.isMoving { settle() }
        } else {
            // Turns dark first: glass goes black at once when it bends, and that would be a flash.
            let wasMoving = squeeze.isMoving
            withAnimation(.easeOut(duration: 0.07)) { model.isSolid = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + (wasMoving ? 0 : 0.075)) { [weak self] in
                guard let self, current == opening else { return }
                squeeze.move(toOpen: false, at: origin) { [weak self] in
                    guard let self else { return }
                    model.isDrawn = false
                    // On screen before the bend is taken away.
                    panel.contentView?.layoutSubtreeIfNeeded()
                    CATransaction.flush()
                }
            }
        }
    }

    private func settle() { withAnimation(.easeOut(duration: 0.3)) { model.isSolid = false } }

    /// Closes even with the pointer still over the panel.
    private func collapse() {
        setOpen(false, at: 0)
        panel.ignoresMouseEvents = true
        startPointerTimer()
    }

    private func releaseKeyboard() {
        guard panel.isKeyWindow else { return }
        // Leaving the screen for a moment is what hands typing back to the app in use.
        panel.orderOut(nil)
        panel.orderFrontRegardless()
    }

    func applicationWillTerminate(_ notification: Notification) { model.assistant.endConversation() }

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
        guard let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.screens.first
        else { return }
        if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            model.notchSize = CGSize(width: right.minX - left.maxX, height: screen.safeAreaInsets.top)
        } else {
            let menuBar = screen.frame.maxY - screen.visibleFrame.maxY
            model.notchSize = CGSize(width: 140, height: menuBar > 0 ? menuBar : 24)
        }
        let size = CGSize(width: 480, height: min(640, screen.frame.height))
        panel.setFrame(NSRect(x: (screen.frame.midX - size.width / 2).rounded(), y: screen.frame.maxY - size.height,
                              width: size.width, height: size.height), display: true)
    }

    /// The window is larger than what's drawn, so it only takes clicks while the pointer is over the panel.
    private func trackPointer(isPinned: Bool? = nil) {
        let pointer = NSEvent.mouseLocation, frame = panel.frame
        let closed = model.collapsedSize
        let width = model.isExpanded ? max(model.panelSize.width, closed.width) : closed.width
        let height = model.isExpanded ? max(model.panelSize.height, closed.height) : closed.height
        // Reaches past the top edge, where the pointer rests when pushed against it.
        let area = NSRect(x: frame.midX - width / 2, y: frame.maxY - height, width: width, height: height + 10)
        let inside = area.contains(pointer)
        if panel.ignoresMouseEvents == inside { panel.ignoresMouseEvents = !inside }
        let expanded = inside || (isPinned ?? model.isPinned)
        guard expanded != model.isExpanded else { return }
        // `isPinned` is only given when the assistant was closed on purpose.
        if !expanded, isPinned == nil, screenshots.isUnderway { return }
        if expanded { screenshots.begin() }
        // Opened or closed some other way, the pointer may be anywhere, and then it's the middle.
        let isNear = area.insetBy(dx: -80, dy: -80).contains(pointer)
        setOpen(expanded, at: isNear ? pointer.x - frame.midX : 0)
        startPointerTimer()
    }

    /// Move events can be missed, for example when another app takes over; this catches up.
    private func startPointerTimer() {
        pointerTimer?.invalidate()
        let timer = Timer(timeInterval: model.isExpanded ? 0.15 : 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.trackPointer() }
        }
        timer.tolerance = model.isExpanded ? 0.05 : 1
        RunLoop.main.add(timer, forMode: .common)
        pointerTimer = timer
    }
}
