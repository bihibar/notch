import Carbon.HIToolbox

/// A system-wide shortcut, for as long as this exists. Uses the one API that needs no Accessibility permission.
final class HotKey {
    static let label = "⇧⌥Space"
    private static var count: UInt32 = 0

    private let action: () -> Void
    private let id: UInt32
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?

    init(key: Int = kVK_Space, modifiers: Int = shiftKey | optionKey, action: @escaping () -> Void) {
        self.action = action
        Self.count += 1
        id = Self.count
        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            let shortcut = Unmanaged<HotKey>.fromOpaque(context!).takeUnretainedValue()
            // Every handler hears about every shortcut.
            var pressed = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &pressed)
            guard pressed.id == shortcut.id else { return OSStatus(eventNotHandledErr) }
            shortcut.action()
            return noErr
        }, 1, &event, Unmanaged.passUnretained(self).toOpaque(), &handler)
        RegisterEventHotKey(UInt32(key), UInt32(modifiers), EventHotKeyID(signature: 0x4E54_4348, id: id), GetApplicationEventTarget(), 0, &hotKey)
    }

    deinit {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let handler { RemoveEventHandler(handler) }
    }
}
