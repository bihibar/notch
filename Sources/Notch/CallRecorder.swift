import AVFoundation
import CoreAudio
import NotchCore

/// Keeps both sides of a call as two small files, 8 KB a second together, until its notes are written, and passes the sound on to be
/// transcribed.
@available(macOS 26.0, *)
@MainActor
final class CallRecorder {
    let mine: URL
    let theirs: URL
    private let app: String
    private let folder: URL
    private let engine = AVAudioEngine()
    private let myTrack: CallTrack
    private let theirTrack: CallTrack
    private var tap: SystemAudioTap?
    private var observer: NSObjectProtocol?
    private var deviceListener: AudioObjectPropertyListenerBlock?
    private var processListener: AudioObjectPropertyListenerBlock?
    private var tapped: Set<AudioObjectID> = []
    private var restart: Task<Void, Never>?

    /// Everything recorded goes in here, and nothing stays.
    static func folder(in directory: URL) -> URL { directory.appendingPathComponent(".recording", isDirectory: true) }

    init(app: String, directory: URL, onMine: @escaping CallTrack.Sound, onTheirs: @escaping CallTrack.Sound) throws {
        self.app = app
        folder = Self.folder(in: directory).appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        mine = folder.appendingPathComponent("mine.caf")
        theirs = folder.appendingPathComponent("theirs.caf")
        let start = ContinuousClock.now
        myTrack = try CallTrack(mine, start: start, onSound: onMine)
        theirTrack = try CallTrack(theirs, start: start, onSound: onTheirs)
    }

    func start() throws {
        try startTap()
        try startMicrophone()
        // Headphones going in or out change the devices underneath both.
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.devicesChanged() }
        }
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in MainActor.assumeIsolated { self?.devicesChanged() } }
        deviceListener = listener
        var address = Audio.address(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, listener)
        // With nobody else there yet, the part of the app that plays them may not be running.
        let processListener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let current = Set(self.processes)
                if !current.isEmpty, current != self.tapped { self.devicesChanged() }
            }
        }
        self.processListener = processListener
        var list = Audio.address(kAudioHardwarePropertyProcessObjectList)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &list, .main, processListener)
    }

    private var processes: [AudioObjectID] { Audio.processes().filter { CallApp.owner(of: Audio.bundle($0)) == app } }

    /// Stops listening. The files are complete afterwards.
    func finish() async {
        restart?.cancel()
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        if let deviceListener {
            var address = Audio.address(kAudioHardwarePropertyDefaultOutputDevice)
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, deviceListener)
        }
        deviceListener = nil
        if let processListener {
            var address = Audio.address(kAudioHardwarePropertyProcessObjectList)
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, processListener)
        }
        processListener = nil
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        tap = nil
        await myTrack.close()
        await theirTrack.close()
    }

    func discard() { try? FileManager.default.removeItem(at: folder) }

    private func startMicrophone() throws {
        let format = engine.inputNode.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else { throw Listener.Failure.unavailable }
        engine.inputNode.installTap(onBus: 0, bufferSize: 8192, format: format) { [myTrack] buffer, _ in myTrack.add(buffer) }
        engine.prepare()
        try engine.start()
    }

    private func startTap() throws {
        let processes = processes
        guard !processes.isEmpty else { throw Listener.Failure.unavailable }
        tap = try SystemAudioTap(processes: processes) { [theirTrack] in theirTrack.add($0) }
        tapped = Set(processes)
    }

    private func devicesChanged() {
        // Several notices arrive for one change.
        restart?.cancel()
        restart = Task {
            try? await Task.sleep(for: .seconds(0.7))
            // Headphones can take a few seconds until they're really there, and one side of the call would be missing from then on.
            var hasTap = false, hasMicrophone = false
            while !Task.isCancelled, !(hasTap && hasMicrophone) {
                if !hasTap { tap = nil; hasTap = (try? startTap()) != nil }
                if !hasMicrophone {
                    engine.inputNode.removeTap(onBus: 0)
                    engine.stop()
                    hasMicrophone = (try? startMicrophone()) != nil
                }
                if !(hasTap && hasMicrophone) { try? await Task.sleep(for: .seconds(1)) }
            }
        }
    }
}

/// One side of the call as compressed speech. Its clock is the call's: whatever is missing while devices change is silence.
@available(macOS 26.0, *)
final class CallTrack: @unchecked Sendable {
    typealias Sound = @Sendable (AVAudioPCMBuffer) -> Void
    /// Everything that goes into the file, silence included, so its clock is the same.
    private let onSound: Sound
    // Only touched on the queue.
    private var file: AVAudioFile?
    private let converter: Converter
    private var written: Double = 0
    private let start: ContinuousClock.Instant
    private let queue = DispatchQueue(label: "call-track", qos: .utility)

    init(_ url: URL, start: ContinuousClock.Instant, onSound: @escaping Sound) throws {
        self.start = start
        self.onSound = onSound
        let file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 16000, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 32000,
        ], commonFormat: .pcmFormatFloat32, interleaved: false)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        self.file = file
        converter = Converter(to: file.processingFormat)
    }

    /// The buffer must not be reused by the caller.
    func add(_ buffer: AVAudioPCMBuffer) {
        let end = (ContinuousClock.now - start) / .seconds(1)
        queue.async { [self] in
            guard let file, let sound = converter.convert(buffer) else { return }
            let length = Double(sound.frameLength) / 16000
            fill(until: end - length, in: file)
            try? file.write(from: sound)
            onSound(sound)
            written += length
        }
    }

    private func fill(until time: Double, in file: AVAudioFile) {
        // Buffers arrive a little unevenly.
        guard time - written > 0.4 else { return }
        while time - written > 0.01 {
            let frames = AVAudioFrameCount(min(time - written, 1) * 16000)
            guard let silence = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames), let samples = silence.floatChannelData else { return }
            silence.frameLength = frames
            samples[0].update(repeating: 0, count: Int(frames))
            do { try file.write(from: silence) } catch { return }
            onSound(silence)
            written += Double(frames) / 16000
        }
    }

    /// The file is only readable once it's closed.
    func close() async {
        await withCheckedContinuation { done in
            queue.async { [self] in
                file = nil
                done.resume()
            }
        }
    }
}

/// The sound certain processes are playing. They keep playing as usual.
@available(macOS 14.4, *)
final class SystemAudioTap {
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var procedure: AudioDeviceIOProcID?

    init(processes: [AudioObjectID], onAudio: @escaping (AVAudioPCMBuffer) -> Void) throws {
        let description = CATapDescription(monoMixdownOfProcesses: processes)
        description.isPrivate = true
        description.muteBehavior = .unmuted
        do {
            try check(AudioHardwareCreateProcessTap(description, &tap))
            guard var layout = Audio.value(tap, kAudioTapPropertyFormat, AudioStreamBasicDescription()),
                  let format = AVAudioFormat(streamDescription: &layout) else { throw Listener.Failure.unavailable }
            let output = Audio.value(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice, AudioObjectID(0)) ?? 0
            let outputID = Audio.text(output, kAudioDevicePropertyDeviceUID)
            let settings: [String: Any] = [
                kAudioAggregateDeviceNameKey: "Notch call",
                kAudioAggregateDeviceUIDKey: UUID().uuidString,
                kAudioAggregateDeviceMainSubDeviceKey: outputID,
                kAudioAggregateDeviceIsPrivateKey: true,
                kAudioAggregateDeviceTapAutoStartKey: true,
                kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputID]],
                kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString, kAudioSubTapDriftCompensationKey: true]],
            ]
            try check(AudioHardwareCreateAggregateDevice(settings as CFDictionary, &device))
            let queue = DispatchQueue(label: "call-audio", qos: .userInitiated)
            try check(AudioDeviceCreateIOProcIDWithBlock(&procedure, device, queue) { _, input, _, _, _ in
                // Core Audio reuses its buffer, so the samples are copied.
                guard let shared = AVAudioPCMBuffer(pcmFormat: format, bufferListNoCopy: input), shared.frameLength > 0,
                      let copy = shared.copy() as? AVAudioPCMBuffer else { return }
                onAudio(copy)
            })
            try check(AudioDeviceStart(device, procedure))
        } catch {
            close()
            throw error
        }
    }

    deinit { close() }

    private func close() {
        if let procedure {
            AudioDeviceStop(device, procedure)
            AudioDeviceDestroyIOProcID(device, procedure)
        }
        if device != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(device) }
        if tap != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tap) }
        procedure = nil
        device = AudioObjectID(kAudioObjectUnknown)
        tap = AudioObjectID(kAudioObjectUnknown)
    }

    private func check(_ status: OSStatus) throws {
        if status != noErr { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }
}
