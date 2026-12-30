import AVFoundation
import CoreAudio
import NotchCore

/// Listens to both sides of a call and passes on the words. Audio is never stored or sent anywhere.
@available(macOS 26.0, *)
@MainActor
final class CallRecorder {
    private let app: String
    private let locale: Locale
    private let onLine: (CallTranscript.Line) -> Void
    private let engine = AVAudioEngine()
    private let mine: SpeechStream
    private let theirs: SpeechStream
    private var readers: [Task<Void, Never>] = []
    private var tap: SystemAudioTap?
    private var observer: NSObjectProtocol?
    private var deviceListener: AudioObjectPropertyListenerBlock?
    private var restart: Task<Void, Never>?

    init(app: String, locale: Locale, words: [String], onLine: @escaping (CallTranscript.Line) -> Void) {
        self.app = app
        self.locale = locale
        self.onLine = onLine
        mine = SpeechStream(locale: locale, isLive: false, words: words)
        theirs = SpeechStream(locale: locale, isLive: false, words: words)
    }

    func start() throws {
        try startTap()
        try startMicrophone()
        readers = [read(mine, isUser: true), read(theirs, isUser: false)]
        // Headphones going in or out change the devices underneath both.
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.devicesChanged() }
        }
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in MainActor.assumeIsolated { self?.devicesChanged() } }
        deviceListener = listener
        var address = Audio.address(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, listener)
    }

    /// Stops listening, then waits for the last words.
    func finish() async {
        stopAudio()
        mine.finish()
        theirs.finish()
        let readers = readers
        let limit = Task { [mine, theirs] in
            try await Task.sleep(for: .seconds(20))
            mine.cancel()
            theirs.cancel()
        }
        for reader in readers { await reader.value }
        limit.cancel()
    }

    private func stopAudio() {
        restart?.cancel()
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        if let deviceListener {
            var address = Audio.address(kAudioHardwarePropertyDefaultOutputDevice)
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, deviceListener)
        }
        deviceListener = nil
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        tap = nil
    }

    private func read(_ stream: SpeechStream, isUser: Bool) -> Task<Void, Never> {
        let start = Date()
        return Task { [onLine] in
            do {
                for try await piece in stream.pieces where piece.isFinal {
                    onLine(.init(isUser: isUser, text: piece.text, start: start.addingTimeInterval(piece.start), end: start.addingTimeInterval(piece.end)))
                }
            } catch {}
        }
    }

    private func startMicrophone() throws {
        let format = engine.inputNode.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else { throw Listener.Failure.unavailable }
        engine.inputNode.installTap(onBus: 0, bufferSize: 8192, format: format) { [mine] buffer, _ in mine.add(buffer) }
        engine.prepare()
        try engine.start()
    }

    private func startTap() throws {
        let processes = Audio.processes().filter { CallApp.owner(of: Audio.bundle($0)) == app }
        guard !processes.isEmpty else { throw Listener.Failure.unavailable }
        tap = try SystemAudioTap(processes: processes) { [theirs] in theirs.add($0) }
    }

    private func devicesChanged() {
        // Several notices arrive for one change.
        restart?.cancel()
        restart = Task {
            try? await Task.sleep(for: .seconds(0.7))
            guard !Task.isCancelled else { return }
            tap = nil
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            try? startTap()
            try? startMicrophone()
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
