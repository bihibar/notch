import AppKit
import CoreAudio
import NotchCore

/// Tells when apps start or stop using the microphone and speakers. Core Audio sends a notice on each change, so this costs
/// nothing in between.
final class AudioWatcher: @unchecked Sendable {
    private let queue = DispatchQueue(label: "audio-watcher", qos: .utility)
    private var watched: [AudioObjectID: AudioObjectPropertyListenerBlock] = [:]
    private var listListener: AudioObjectPropertyListenerBlock?
    private var detector = CallDetector()
    private var recheck: DispatchWorkItem?
    /// Called on the main queue.
    private let onChange: @MainActor (CallDetector.Change) -> Void

    init(onChange: @escaping @MainActor (CallDetector.Change) -> Void) {
        self.onChange = onChange
    }

    func start() {
        queue.async { [self] in
            guard listListener == nil else { return }
            let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.processesChanged() }
            listListener = listener
            var address = Audio.address(kAudioHardwarePropertyProcessObjectList)
            AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, queue, listener)
            processesChanged()
        }
    }

    private func processesChanged() {
        let current = Set(Audio.processes())
        for id in current where watched[id] == nil {
            let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.evaluate() }
            watched[id] = listener
            for selector in [kAudioProcessPropertyIsRunningInput, kAudioProcessPropertyIsRunningOutput] {
                var address = Audio.address(selector)
                AudioObjectAddPropertyListenerBlock(id, &address, queue, listener)
            }
        }
        // Listeners on a process that's gone went with it.
        watched = watched.filter { current.contains($0.key) }
        evaluate()
    }

    private func evaluate() {
        recheck?.cancel()
        recheck = nil
        var uses: [String: AudioUse] = [:]
        for id in watched.keys {
            let input = Audio.flag(id, kAudioProcessPropertyIsRunningInput), output = Audio.flag(id, kAudioProcessPropertyIsRunningOutput)
            guard input || output, let app = CallApp.owner(of: Audio.bundle(id)) else { continue }
            let old = uses[app]
            uses[app] = AudioUse(app: app, input: input || old?.input == true, output: output || old?.output == true)
        }
        if let change = detector.update(Array(uses.values), now: Date()) {
            DispatchQueue.main.async { [onChange] in MainActor.assumeIsolated { onChange(change) } }
        }
        guard detector.isWaiting else { return }
        let next = DispatchWorkItem { [weak self] in self?.evaluate() }
        recheck = next
        queue.asyncAfter(deadline: .now() + 2, execute: next)
    }
}

/// Small wrappers around Core Audio's property calls.
enum Audio {
    static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        .init(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    static func processes() -> [AudioObjectID] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var address = address(kAudioHardwarePropertyProcessObjectList), size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.stride)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return Array(ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.stride))
    }

    static func value<T>(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector, _ initial: T) -> T? {
        var address = address(selector), value = initial, size = UInt32(MemoryLayout<T>.size)
        let status = withUnsafeMutablePointer(to: &value) { AudioObjectGetPropertyData(id, &address, 0, nil, &size, $0) }
        return status == noErr ? value : nil
    }

    static func flag(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> Bool { value(id, selector, UInt32(0)) == 1 }

    static func text(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String {
        (value(id, selector, nil as Unmanaged<CFString>?) ?? nil)?.takeRetainedValue() as String? ?? ""
    }

    static func bundle(_ id: AudioObjectID) -> String { text(id, kAudioProcessPropertyBundleID) }

    static func name(ofApp bundle: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else { return "Call" }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }
}
