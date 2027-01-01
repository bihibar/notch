import AVFoundation
import CoreAudio
import IOKit
import NotchCore

/// The microphone, for everything that listens. It opens that one device and nothing else: AVAudioEngine joins it with whatever is
/// playing, which for Bluetooth headphones means they go quiet, and it can't be trusted while they come and go.
/// Keeps going when devices change, and gives up on one that stays silent.
final class Microphone: @unchecked Sendable {
    /// Every piece is 16,000 samples a second, one channel, and the receiver's to keep.
    typealias Sound = @Sendable (AVAudioPCMBuffer) -> Void
    static let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!

    private let onSound: Sound, onDevice: @Sendable (String) -> Void, onFailure: @MainActor () -> Void
    private let length: Int
    /// Opening and closing. Bluetooth can take seconds for it.
    private let queue = DispatchQueue(label: "microphone", qos: .userInitiated)
    /// The sound itself.
    private let sounds = DispatchQueue(label: "microphone sound", qos: .userInitiated)
    private let lock = NSLock()
    private var isOn = false, heardAt = Date.distantPast

    // Only on `queue`.
    private var device = AudioObjectID(kAudioObjectUnknown), procedure: AudioDeviceIOProcID?
    private var layout: (rate: Double, channels: UInt32) = (0, 0)
    private var openedAt = Date.distantPast, failures = 0
    /// Devices that gave nothing, until something changes.
    private var silent: Set<AudioObjectID> = []
    private var listeners: [(AudioObjectID, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []
    private var timer: DispatchSourceTimer?
    private var pending: DispatchWorkItem?

    /// `seconds` is how much sound comes at a time. `onDevice` tells which microphone the sound that follows is from.
    init(every seconds: Double = 0.032, onDevice: @escaping @Sendable (String) -> Void = { _ in }, onFailure: @escaping @MainActor () -> Void = {}, onSound: @escaping Sound) {
        length = Int(seconds * 16000)
        (self.onSound, self.onDevice, self.onFailure) = (onSound, onDevice, onFailure)
    }

    /// Returns at once.
    func start() {
        lock.withLock { isOn = true }
        queue.async { [self] in
            guard isRunning, timer == nil else { return }
            listen(to: AudioObjectID(kAudioObjectSystemObject), [kAudioHardwarePropertyDefaultInputDevice, kAudioHardwarePropertyDevices])
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + 1.5, repeating: 1.5, leeway: .milliseconds(300))
            timer.setEventHandler { [weak self] in self?.check() }
            timer.resume()
            self.timer = timer
            open()
        }
    }

    /// Nothing more is heard from here on. The device itself is let go in a moment.
    func stop() {
        lock.withLock { isOn = false }
        queue.async { [self] in
            timer?.cancel()
            timer = nil
            pending?.cancel()
            pending = nil
            close()
            ignore(AudioObjectID(kAudioObjectSystemObject))
        }
    }

    private var isRunning: Bool { lock.withLock { isOn } }

    // MARK: Opening

    private func open() {
        pending?.cancel()
        pending = nil
        close()
        guard isRunning else { return }
        let order = Self.order()
        if order.allSatisfy(silent.contains) { silent = [] }
        guard let new = order.first(where: { !silent.contains($0) }) else { retry(); return }
        do { try open(new) } catch {
            close()
            silent.insert(new)
            retry()
        }
    }

    private func open(_ new: AudioObjectID) throws {
        guard let found = Self.layout(of: new), let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: found.rate, channels: 1, interleaved: false) else { throw Listener.Failure.unavailable }
        (device, layout) = (new, found)
        let intake = Intake(mono: mono, length: length)
        var isFirst = true
        let uid = Audio.text(new, kAudioDevicePropertyDeviceUID)
        listen(to: new, [kAudioDevicePropertyNominalSampleRate, kAudioDevicePropertyDeviceIsAlive])
        try Self.check(AudioDeviceCreateIOProcIDWithBlock(&procedure, new, sounds) { [weak self] _, input, _, _, _ in
            guard let self, lock.withLock({ if self.isOn { self.heardAt = Date() }; return self.isOn }) else { return }
            if isFirst { isFirst = false; onDevice(uid) }
            intake.add(input, onSound)
        })
        openedAt = Date()
        try Self.check(AudioDeviceStart(new, procedure))
    }

    private func close() {
        if let procedure {
            AudioDeviceStop(device, procedure)
            AudioDeviceDestroyIOProcID(device, procedure)
        }
        procedure = nil
        if device != kAudioObjectUnknown { ignore(device) }
        device = AudioObjectID(kAudioObjectUnknown)
    }

    private func retry() {
        failures += 1
        if failures == 7 { DispatchQueue.main.async { [onFailure] in MainActor.assumeIsolated { onFailure() } } }
        later(min(4, 0.3 * pow(1.6, Double(failures))))
    }

    private func later(_ seconds: Double) {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.open() }
        pending = work
        queue.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    // MARK: Changes

    /// Several notices arrive for one change. Only a real one interrupts what's being heard.
    private func changed() {
        silent = []
        guard isRunning, pending == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            pending = nil
            guard isRunning else { return }
            let now = Self.layout(of: device)
            if procedure == nil || Self.order().first != device || now == nil || now! != layout { open() }
        }
        pending = work
        queue.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    /// Now and then, whether there's still sound, and whether the lid was closed or opened.
    private func check() {
        guard isRunning, pending == nil, procedure != nil else { return }
        let last = max(lock.withLock { heardAt }, openedAt)
        // A headset may need a few seconds to begin.
        if Date().timeIntervalSince(last) > (Self.isBluetooth(device) && last == openedAt ? 5 : 1.4) {
            silent.insert(device)
            close()
            retry()
            return
        }
        failures = 0
        if let best = Self.order().first(where: { !silent.contains($0) }), best != device { open() }
    }

    private func listen(to id: AudioObjectID, _ selectors: [AudioObjectPropertySelector]) {
        for selector in selectors {
            var address = Audio.address(selector)
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.changed() }
            if AudioObjectAddPropertyListenerBlock(id, &address, queue, block) == noErr { listeners.append((id, address, block)) }
        }
    }

    private func ignore(_ id: AudioObjectID) {
        for (owner, address, block) in listeners where owner == id {
            var address = address
            AudioObjectRemovePropertyListenerBlock(owner, &address, queue, block)
        }
        listeners.removeAll { $0.0 == id }
    }

    // MARK: Devices

    private static func order() -> [AudioObjectID] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        let standard = Audio.value(system, kAudioHardwarePropertyDefaultInputDevice, AudioObjectID(0)).flatMap { $0 == 0 ? nil : $0 }
        // Only looked for when it could matter.
        let builtIn = standard.map { transport($0) == kAudioDeviceTransportTypeBuiltIn } == true ? standard
            : Audio.list(kAudioHardwarePropertyDevices).first { transport($0) == kAudioDeviceTransportTypeBuiltIn && layout(of: $0) != nil }
        return MicrophoneChoice.order(standard: standard.map { .init(id: $0, isBluetooth: isBluetooth($0)) }, builtIn: builtIn, isLidOpen: isLidOpen)
    }

    private static func transport(_ id: AudioObjectID) -> UInt32 { Audio.value(id, kAudioDevicePropertyTransportType, UInt32(0)) ?? 0 }
    private static func isBluetooth(_ id: AudioObjectID) -> Bool { [kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE].contains(transport(id)) }

    private static func layout(of id: AudioObjectID) -> (rate: Double, channels: UInt32)? {
        var address = Audio.address(kAudioDevicePropertyStreamFormat), found = AudioStreamBasicDescription(), size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        address.mScope = kAudioObjectPropertyScopeInput
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &found) == noErr, found.mSampleRate > 0, found.mChannelsPerFrame > 0,
              found.mFormatID == kAudioFormatLinearPCM, found.mFormatFlags & kAudioFormatFlagIsFloat != 0, found.mBitsPerChannel == 32 else { return nil }
        return (found.mSampleRate, found.mChannelsPerFrame)
    }

    private static var isLidOpen: Bool {
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard root != 0 else { return true }
        defer { IOObjectRelease(root) }
        return IORegistryEntryCreateCFProperty(root, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Bool != true
    }

    private static func check(_ status: OSStatus) throws {
        if status != noErr { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }
}

/// Makes even pieces out of what one device delivers. Only used on its queue.
private final class Intake {
    private let mono: AVAudioFormat, length: Int
    private let converter = Converter(to: Microphone.format)
    private var piece: AVAudioPCMBuffer?

    init(mono: AVAudioFormat, length: Int) { (self.mono, self.length) = (mono, length) }

    func add(_ input: UnsafePointer<AudioBufferList>, _ give: (AVAudioPCMBuffer) -> Void) {
        let buffer = input.pointee.mBuffers, channels = Int(max(1, buffer.mNumberChannels)), frames = Int(buffer.mDataByteSize) / 4 / channels
        guard frames > 0, let data = buffer.mData?.assumingMemoryBound(to: Float.self),
              let copy = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: AVAudioFrameCount(frames)), let out = copy.floatChannelData?[0] else { return }
        copy.frameLength = AVAudioFrameCount(frames)
        // Both sides of a stereo microphone. An audio interface's other inputs are usually empty.
        if channels == 1 { out.update(from: data, count: frames) } else { for i in 0..<frames { out[i] = (data[i * channels] + data[i * channels + 1]) / 2 } }
        guard let sound = converter.convert(copy), let samples = sound.floatChannelData?[0] else { return }
        var used = 0, count = Int(sound.frameLength)
        while count > 0 {
            guard let piece = piece ?? AVAudioPCMBuffer(pcmFormat: Microphone.format, frameCapacity: AVAudioFrameCount(length)) else { return }
            self.piece = piece
            let have = Int(piece.frameLength), take = min(count, length - have)
            (piece.floatChannelData![0] + have).update(from: samples + used, count: take)
            piece.frameLength = AVAudioFrameCount(have + take)
            (used, count) = (used + take, count - take)
            if have + take == length { self.piece = nil; give(piece) }
        }
    }
}
