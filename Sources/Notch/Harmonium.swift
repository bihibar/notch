import AppKit
import AVFoundation
import IOKit.hid
import NotchCore
import SwiftUI

/// How far the laptop is open, in degrees. Built into newer MacBooks, and read only while someone plays.
private final class Hinge: @unchecked Sendable {
    private let device: IOHIDDevice
    private let queue = DispatchQueue(label: "hinge", qos: .userInteractive)
    private var timer: DispatchSourceTimer?

    init?() {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, 0)
        IOHIDManagerSetDeviceMatching(manager, [kIOHIDPrimaryUsagePageKey: 0x20, kIOHIDPrimaryUsageKey: 0x8A] as CFDictionary)
        guard let device = (IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>)?.first(where: { Self.read($0) != nil }) else { return nil }
        self.device = device
    }

    private static func read(_ device: IOHIDDevice) -> Double? {
        guard IOHIDDeviceOpen(device, 0) == kIOReturnSuccess else { return nil }
        var report = [UInt8](repeating: 0, count: 8), size = report.count
        guard IOHIDDeviceGetReport(device, kIOHIDReportTypeFeature, 1, &report, &size) == kIOReturnSuccess, size >= 3 else { return nil }
        let angle = Int(report[1]) | Int(report[2]) << 8
        return (0...360).contains(angle) ? Double(angle) : nil
    }

    var angle: Double? { queue.sync { Self.read(device) } }

    func follow(_ body: @escaping @MainActor (Double) -> Void) {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        var last = -1.0
        timer.schedule(deadline: .now(), repeating: .milliseconds(16), leeway: .milliseconds(2))
        timer.setEventHandler { [device] in
            guard let angle = Self.read(device), angle != last else { return }
            last = angle
            DispatchQueue.main.async { MainActor.assumeIsolated { body(angle) } }
        }
        timer.resume()
        self.timer = timer
    }

    func stop() {
        timer?.cancel()
        timer = nil
    }
}

/// Reeds and bellows. Each note is two reeds a little out of tune with each other, over a quiet drone.
private final class Reeds: @unchecked Sendable {
    static let count = 25
    private let engine = AVAudioEngine()
    /// Written by the panel and read while sound is made: which notes are open, one bit for each, and whether air is being pumped or a key held.
    private let open = UnsafeMutablePointer<UInt32>.allocate(capacity: 1), air = UnsafeMutablePointer<Int32>.allocate(capacity: 1), held = UnsafeMutablePointer<Int32>.allocate(capacity: 1)

    init() { (open.pointee, air.pointee, held.pointee) = (0, 0, 0) }

    deinit {
        engine.stop()
        open.deallocate()
        air.deallocate()
        held.deallocate()
    }

    func play(_ notes: Set<Int>) { open.pointee = notes.reduce(0) { $0 | 1 << UInt32($1) } }
    func pump() { air.pointee &+= 1 }
    func hold(_ isHeld: Bool) { held.pointee = isHeld ? 1 : 0 }

    func start() {
        let rate = engine.outputNode.outputFormat(forBus: 0).sampleRate
        guard rate > 0, let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1) else { return }
        // One turn of a reed: many overtones, with the nasal ones a little stronger.
        let size = 2048
        let wave = (0..<size).map { index -> Float in
            let turn = 2 * Double.pi * Double(index) / Double(size)
            return Float((1...14).reduce(0.0) { $0 + sin(turn * Double($1)) * pow(Double($1), -1.15) * ((3...5).contains($1) ? 1.5 : 1) } * 0.36)
        }
        let steps = (0..<Self.count).map { 261.63 * pow(2, Double($0) / 12) / rate * Double(size) }
        var first = [Double](repeating: 0, count: Self.count), second = first, gains = [Float](repeating: 0, count: Self.count)
        var drone = (0.0, 0.0), pressure: Float = 0, seen: Int32 = 0, still = 0.0, soft: Float = 0
        let attack = Float(1 - exp(-1 / (0.018 * rate))), release = Float(1 - exp(-1 / (0.09 * rate)))
        let fill = Float(1 - exp(-1 / (0.05 * rate))), leak = Float(1 - exp(-1 / (0.9 * rate))), smooth = Float(1 - exp(-2 * Double.pi * 3800 / rate))
        let (open, air, held) = (open, air, held), limit = Double(size)
        func sound(_ place: inout Double, _ step: Double) -> Float {
            place += step
            if place >= limit { place -= limit }
            return wave[Int(place) % size]
        }
        let node = AVAudioSourceNode(format: format) { _, _, frames, list in
            guard let out = UnsafeMutableAudioBufferListPointer(list)[0].mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            let notes = open.pointee, isHeld = held.pointee == 1
            if air.pointee != seen { (seen, still) = (air.pointee, 0) }
            for frame in 0..<Int(frames) {
                still += 1 / rate
                // A push lasts a moment. After that the air runs out by itself, but not below what a held key needs.
                let isPumped = still < 0.35 && seen > 0, goal: Float = isPumped ? 1 : isHeld ? 0.6 : 0
                pressure += (goal - pressure) * (goal > pressure ? fill : leak)
                var sum: Float = 0
                for index in 0..<Self.count {
                    let isOpen = notes >> UInt32(index) & 1 == 1
                    guard isOpen || gains[index] > 0.0005 else { continue }
                    gains[index] += ((isOpen ? 1 : 0) - gains[index]) * (isOpen ? attack : release)
                    sum += (sound(&first[index], steps[index]) + sound(&second[index], steps[index] * 1.0025)) * 0.5 * gains[index]
                }
                sum += (sound(&drone.0, steps[0] / 2) + sound(&drone.1, steps[7] / 2) * 0.7) * 0.13
                soft += (sum * pressure * 0.34 - soft) * smooth
                // Chords stay as clean as single notes.
                out[frame] = tanh(soft)
            }
            return noErr
        }
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        try? engine.start()
    }

    func stop() { engine.stop() }
}

/// A small harmonium. Tilting the screen picks the note and moves the air.
@MainActor @Observable
final class Instrument {
    struct Rising: Identifiable {
        let id = UUID()
        let note: Int
        let start = Date()
    }

    private(set) var angle: Double?
    /// Half steps above the lowest C, lowest first.
    private(set) var notes: [Int] = []
    /// Fingers are on the trackpad.
    private(set) var isTouched = false
    private(set) var rising: [Rising] = []
    @ObservationIgnored private let hinge = Hinge()
    @ObservationIgnored private let reeds = Reeds()
    @ObservationIgnored private var keys: HingeKeys?
    @ObservationIgnored private var isHeld = false
    @ObservationIgnored private var quiet: Timer?

    var hasHinge: Bool { hinge != nil }

    init() {
        reeds.start()
        angle = hinge?.angle
        hinge?.follow { [weak self] in self?.tilt(to: $0) }
    }

    func stop() {
        hinge?.stop()
        reeds.stop()
        quiet?.invalidate()
    }

    private func tilt(to new: Double) {
        guard var keys else { keys = HingeKeys(angle: new); angle = new; return }
        angle = new
        keys.move(to: new)
        self.keys = keys
        reeds.pump()
        // With a finger on a key, the screen is only the bellows.
        guard !isHeld else { return }
        sound([HingeKeys.note(ofKey: keys.key)])
        // Out of air.
        quiet?.invalidate()
        quiet = .scheduledTimer(withTimeInterval: 2.6, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.sound([]) } }
    }

    func press(_ notes: Set<Int>, isTouch: Bool = false) {
        isHeld = !notes.isEmpty
        isTouched = isTouch && isHeld
        reeds.hold(isHeld)
        quiet?.invalidate()
        sound(notes)
    }

    private func sound(_ new: Set<Int>) {
        let added = new.subtracting(notes)
        guard Set(notes) != new else { return }
        notes = new.sorted()
        // Without a note the last one fades with the air that's left.
        reeds.play(new)
        rising.removeAll { Date().timeIntervalSince($0.start) > NotesAbove.life }
        guard !added.isEmpty else { return }
        rising = rising.suffix(14) + added.map(Rising.init(note:))
        // Felt under the fingers.
        if isTouched { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
    }
}

struct HarmoniumView: View {
    let instrument: Instrument
    let back: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            PageHeader(title: "Harmonium", back: back) {
                if let angle = instrument.angle { LidPicture(angle: angle) }
            }
            ZStack {
                NotesAbove(notes: instrument.rising)
                VStack(spacing: 2) {
                    NoteName(notes: instrument.notes)
                    Text(instrument.hasHinge ? "Tilt the screen, or play on the trackpad" : "Play on the trackpad, or press the keys").font(.callout).foregroundStyle(.secondary)
                        // Playing makes it plain, and the notes need the room.
                        .opacity(instrument.rising.isEmpty ? 1 : 0).animation(.smooth(duration: 0.3), value: instrument.rising.isEmpty)
                }
            }
            .frame(height: 104)
            Keyboard(notes: Set(instrument.notes))
        }
        // The notes above count as well, or the pointer would have to be right on the keys.
        .overlay(alignment: .bottom) {
            GeometryReader { area in
                let top = area.size.height - Keyboard.height
                Fingers(note: { $0.y < top ? nil : Keyboard.note(at: CGPoint(x: $0.x, y: $0.y - top), width: area.size.width) }, press: instrument.press)
            }
            .frame(height: Keyboard.height + 118)
        }
    }
}

/// What's sounding. A higher note rolls in from below, a lower one from above.
private struct NoteName: View {
    let notes: [Int]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Stays while the sound fades.
    @State private var last: [Int] = []

    var body: some View {
        let shown = notes.isEmpty ? last : notes
        Text(shown.isEmpty ? "♪" : shown.map(HingeKeys.name(ofNote:)).joined(separator: " "))
            .font(.system(size: 40, weight: .semibold, design: .rounded)).lineLimit(1).minimumScaleFactor(0.5)
            .foregroundStyle(.white.opacity(notes.isEmpty ? 0.35 : 1))
            .contentTransition(reduceMotion ? .opacity : .numericText(value: Double(shown.last ?? 0)))
            .animation(.snappy(duration: 0.28), value: shown)
            .animation(.smooth(duration: 0.5), value: notes.isEmpty)
            .onChange(of: notes) { if !notes.isEmpty { last = notes } }
    }
}

/// A laptop from the side, as open as the real one.
private struct LidPicture: View {
    let angle: Double

    var body: some View {
        // The number grows away from the laptop, so a third digit moves nothing.
        HStack(spacing: 3) {
            Text("\(Int(angle))°").font(.callout).monospacedDigit().foregroundStyle(.secondary).contentTransition(.numericText(value: angle)).animation(.snappy(duration: 0.2), value: angle)
                .fixedSize().frame(width: 40, alignment: .trailing)
            Canvas { context, size in
                let hinge = CGPoint(x: 14, y: size.height - 5), turn = angle * .pi / 180
                var line = Path()
                line.move(to: CGPoint(x: hinge.x + 15, y: hinge.y))
                line.addLine(to: hinge)
                line.addLine(to: CGPoint(x: hinge.x + cos(turn) * 15, y: hinge.y - sin(turn) * 15))
                context.stroke(line, with: .color(.white), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
            }
            .frame(width: 31, height: 24)
        }
        .padding(.trailing, 7)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("The screen is open \(Int(angle)) degrees")
    }
}

/// Notes rising from the keys that made them.
private struct NotesAbove: View {
    static let life = 1.8
    let notes: [Instrument.Rising]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isOver = true

    var body: some View {
        TimelineView(.animation(paused: isOver)) { time in
            Canvas { context, size in
                for note in notes {
                    let age = time.date.timeIntervalSince(note.start) / Self.life
                    guard (0..<1).contains(age) else { continue }
                    let seed = Double(note.id.hashValue & 0xFF) / 255, rise = reduceMotion ? 0.3 : 1 - pow(1 - age, 2)
                    let x = Keyboard.middle(of: note.note, width: size.width) + (reduceMotion ? 0 : sin(age * 5 + seed * 6) * 7 * age)
                    var layer = context
                    layer.opacity = min(1, age * 10) * pow(1 - age, 1.2)
                    layer.translateBy(x: x, y: size.height + 2 - rise * (size.height - 14))
                    layer.rotate(by: .degrees(reduceMotion ? 0 : (seed - 0.5) * 36 * age))
                    layer.draw(Text(Image(systemName: seed > 0.5 ? "music.note" : "music.quarternote.3")).font(.system(size: 13 + seed * 5, weight: .semibold)).foregroundStyle(Keyboard.light), at: .zero)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        // Nothing is drawn again once they're gone.
        .task(id: notes.last?.id) {
            guard !notes.isEmpty else { return }
            isOver = false
            try? await Task.sleep(for: .seconds(Self.life + 0.1))
            if !Task.isCancelled { isOver = true }
        }
    }
}

private struct Keyboard: View {
    static let light = Color(red: 0.56, green: 0.74, blue: 1)
    static let height: CGFloat = 92
    private static let gap: CGFloat = 2, blackHeight: CGFloat = 56
    private static let white = (0..<HingeKeys.count).map(HingeKeys.note(ofKey:))
    private static let black = (0..<25).filter { !white.contains($0) }

    let notes: Set<Int>

    private static func step(_ width: CGFloat) -> CGFloat { (width + gap) / CGFloat(HingeKeys.count) }

    static func middle(of note: Int, width: CGFloat) -> CGFloat {
        let step = step(width)
        if let key = white.firstIndex(of: note) { return (CGFloat(key) + 0.5) * step - gap / 2 }
        return CGFloat(white.firstIndex(of: note + 1) ?? 0) * step - gap / 2
    }

    static func note(at point: CGPoint, width: CGFloat) -> Int {
        let step = step(width)
        if point.y < blackHeight, let note = black.first(where: { abs(middle(of: $0, width: width) - point.x) < step * 0.32 }) { return note }
        return white[min(white.count - 1, max(0, Int(point.x / step)))]
    }

    var body: some View {
        GeometryReader { area in
            let width = area.size.width, step = Self.step(width)
            ZStack(alignment: .topLeading) {
                ForEach(Self.white, id: \.self) { key in
                    self.key(key, isOn: notes.contains(key), base: Color(white: 0.93), radius: 5)
                        .frame(width: step - Self.gap, height: Self.height)
                        .offset(x: Self.middle(of: key, width: width) - (step - Self.gap) / 2)
                }
                ForEach(Self.black, id: \.self) { key in
                    self.key(key, isOn: notes.contains(key), base: Color(white: 0.09), radius: 3.5)
                        .frame(width: step * 0.62, height: Self.blackHeight)
                        .offset(x: Self.middle(of: key, width: width) - step * 0.31)
                }
            }
        }
        .frame(height: Self.height)
        // Follows the panel's own corners.
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 3, bottomLeadingRadius: 13, bottomTrailingRadius: 13, topTrailingRadius: 3, style: .continuous))
        .accessibilityElement()
        .accessibilityLabel("Keyboard")
    }

    private func key(_ key: Int, isOn: Bool, base: Color, radius: CGFloat) -> some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: 2, bottomLeadingRadius: radius, bottomTrailingRadius: radius, topTrailingRadius: 2, style: .continuous)
        return shape.fill(base)
            .overlay { shape.fill(LinearGradient(colors: [Self.light.opacity(0.55), Self.light], startPoint: .top, endPoint: .bottom)).opacity(isOn ? 1 : 0) }
            .shadow(color: Self.light.opacity(isOn ? 0.7 : 0), radius: 9)
            // At once when pressed, and slower to let go, like the sound.
            .animation(isOn ? .easeOut(duration: 0.04) : .easeOut(duration: 0.35), value: isOn)
    }
}

/// The whole trackpad is the keyboard while the pointer is over it: each finger holds a key. A finger that slides up or down
/// moves the pointer again. A mouse presses the keys one at a time.
private struct Fingers: NSViewRepresentable {
    let note: (CGPoint) -> Int?
    let press: (Set<Int>, _ isTouch: Bool) -> Void

    func makeNSView(context: Context) -> Pad { Pad() }
    func updateNSView(_ view: Pad, context: Context) { (view.note, view.press) = (note, press) }
    static func dismantleNSView(_ view: Pad, coordinator: ()) { view.letGo() }

    final class Pad: NSView {
        var note: (CGPoint) -> Int? = { _ in nil }
        var press: (Set<Int>, _ isTouch: Bool) -> Void = { _, _ in }
        /// A finger, the key it's on, and how high on the trackpad it came down.
        private struct Finger {
            let identity: NSObjectProtocol, start: CGFloat
            var key: Int, isLeaving = false
        }
        private var fingers: [Finger] = []
        private var keys: Set<Int> { Set(fingers.filter { !$0.isLeaving }.map { HingeKeys.note(ofKey: $0.key) }) }
        private var isPointerHeld = false

        override init(frame: NSRect) {
            super.init(frame: frame)
            allowedTouchTypes = .indirect
            wantsRestingTouches = false
        }

        required init?(coder: NSCoder) { nil }

        override var isFlipped: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func touchesBegan(with event: NSEvent) { follow(event) }
        override func touchesMoved(with event: NSEvent) { follow(event) }
        override func touchesEnded(with event: NSEvent) { follow(event) }
        override func touchesCancelled(with event: NSEvent) { letGo() }

        private func follow(_ event: NSEvent) {
            fingers = event.touches(matching: .touching, in: self).map { touch in
                let place = touch.normalizedPosition, old = fingers.first { $0.identity.isEqual(touch.identity) }
                var finger = old ?? Finger(identity: touch.identity, start: place.y, key: HingeKeys.key(at: place.x))
                finger.key = HingeKeys.key(at: place.x, from: finger.key)
                if abs(place.y - finger.start) > 0.18 { finger.isLeaving = true }
                return finger
            }
            let keys = keys
            // Otherwise the pointer would wander off with the fingers.
            hold(!keys.isEmpty)
            press(keys, true)
        }

        private func hold(_ isHeld: Bool) {
            guard isHeld != isPointerHeld else { return }
            isPointerHeld = isHeld
            CGAssociateMouseAndMouseCursorPosition(isHeld ? 0 : 1)
        }

        func letGo() {
            hold(false)
            guard !fingers.isEmpty else { return }
            fingers = []
            press([], true)
        }

        override func viewWillMove(toWindow window: NSWindow?) { if window == nil { letGo() } }

        override func mouseDown(with event: NSEvent) { click(event) }
        override func mouseDragged(with event: NSEvent) { click(event) }
        override func mouseUp(with event: NSEvent) { if keys.isEmpty { press([], false) } }
        private func click(_ event: NSEvent) { if keys.isEmpty { press(Set([note(convert(event.locationInWindow, from: nil))].compactMap { $0 }), false) } }
    }
}
