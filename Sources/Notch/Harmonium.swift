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
    /// Written by the panel and read while sound is made: which note is open, and whether air is being pumped or a key is held.
    private let open = UnsafeMutablePointer<Int32>.allocate(capacity: 1), air = UnsafeMutablePointer<Int32>.allocate(capacity: 1), held = UnsafeMutablePointer<Int32>.allocate(capacity: 1)

    init() { (open.pointee, air.pointee, held.pointee) = (-1, 0, 0) }

    deinit {
        engine.stop()
        open.deallocate()
        air.deallocate()
        held.deallocate()
    }

    func play(_ note: Int?) { open.pointee = Int32(note ?? -1) }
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
            let note = Int(open.pointee)
            if air.pointee != seen { (seen, still) = (air.pointee, 0) }
            for frame in 0..<Int(frames) {
                still += 1 / rate
                // A push lasts a moment. After that the air runs out by itself.
                let isPumped = held.pointee == 1 || still < 0.35 && seen > 0
                pressure += ((isPumped ? 1 : 0) - pressure) * (isPumped ? fill : leak)
                var sum: Float = 0
                for index in 0..<Self.count where index == note || gains[index] > 0.0005 {
                    gains[index] += ((index == note ? 1 : 0) - gains[index]) * (index == note ? attack : release)
                    sum += (sound(&first[index], steps[index]) + sound(&second[index], steps[index] * 1.0025)) * 0.5 * gains[index]
                }
                sum += (sound(&drone.0, steps[0] / 2) + sound(&drone.1, steps[7] / 2) * 0.7) * 0.13
                soft += (sum * pressure * 0.34 - soft) * smooth
                out[frame] = soft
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
    /// Half steps above the lowest C.
    private(set) var note: Int?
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
        guard !isHeld else { return }
        reeds.pump()
        sound(HingeKeys.note(ofKey: keys.key))
        // Out of air.
        quiet?.invalidate()
        quiet = .scheduledTimer(withTimeInterval: 2.6, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.sound(nil) } }
    }

    func press(_ note: Int?) {
        isHeld = note != nil
        reeds.hold(isHeld)
        quiet?.invalidate()
        sound(note)
    }

    private func sound(_ new: Int?) {
        guard new != note else { return }
        note = new
        // Without a note the last one fades with the air that's left.
        reeds.play(new)
        rising.removeAll { Date().timeIntervalSince($0.start) > NotesAbove.life }
        if let new { rising = rising.suffix(14) + [Rising(note: new)] }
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
                    Text(instrument.note.map { HingeKeys.name(ofNote: $0) } ?? "♪").font(.system(size: 40, weight: .semibold, design: .rounded))
                        .foregroundStyle(instrument.note == nil ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.white)).contentTransition(.identity)
                    Text(instrument.hasHinge ? "Tilt the screen to play" : "Press the keys to play").font(.callout).foregroundStyle(.secondary)
                        // Playing makes it plain, and the notes need the room.
                        .opacity(instrument.rising.isEmpty ? 1 : 0).animation(.smooth(duration: 0.3), value: instrument.rising.isEmpty)
                }
            }
            .frame(height: 104)
            Keyboard(note: instrument.note, press: instrument.press)
        }
    }
}

/// A laptop from the side, as open as the real one.
private struct LidPicture: View {
    let angle: Double

    var body: some View {
        HStack(spacing: 8) {
            Canvas { context, size in
                let hinge = CGPoint(x: 9, y: size.height - 5), turn = angle * .pi / 180
                var line = Path()
                line.move(to: CGPoint(x: hinge.x + 15, y: hinge.y))
                line.addLine(to: hinge)
                line.addLine(to: CGPoint(x: hinge.x + cos(turn) * 15, y: hinge.y - sin(turn) * 15))
                context.stroke(line, with: .color(.white), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
            }
            .frame(width: 26, height: 24)
            Text("\(Int(angle))°").font(.callout).monospacedDigit().foregroundStyle(.secondary)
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
    private static let height: CGFloat = 92, gap: CGFloat = 2, blackHeight: CGFloat = 56
    private static let white = (0..<HingeKeys.count).map(HingeKeys.note(ofKey:))
    private static let black = (0..<25).filter { !white.contains($0) }

    let note: Int?
    let press: (Int?) -> Void

    private static func step(_ width: CGFloat) -> CGFloat { (width + gap) / CGFloat(HingeKeys.count) }

    static func middle(of note: Int, width: CGFloat) -> CGFloat {
        let step = step(width)
        if let key = white.firstIndex(of: note) { return (CGFloat(key) + 0.5) * step - gap / 2 }
        return CGFloat(white.firstIndex(of: note + 1) ?? 0) * step - gap / 2
    }

    private static func note(at point: CGPoint, width: CGFloat) -> Int {
        let step = step(width)
        if point.y < blackHeight, let note = black.first(where: { abs(middle(of: $0, width: width) - point.x) < step * 0.32 }) { return note }
        return white[min(white.count - 1, max(0, Int(point.x / step)))]
    }

    var body: some View {
        GeometryReader { area in
            let width = area.size.width, step = Self.step(width)
            ZStack(alignment: .topLeading) {
                ForEach(Self.white, id: \.self) { key in
                    self.key(key, isOn: note == key, base: Color(white: 0.93), radius: 5)
                        .frame(width: step - Self.gap, height: Self.height)
                        .offset(x: Self.middle(of: key, width: width) - (step - Self.gap) / 2)
                }
                ForEach(Self.black, id: \.self) { key in
                    self.key(key, isOn: note == key, base: Color(white: 0.09), radius: 3.5)
                        .frame(width: step * 0.62, height: Self.blackHeight)
                        .offset(x: Self.middle(of: key, width: width) - step * 0.31)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { press(Self.note(at: $0.location, width: width)) }.onEnded { _ in press(nil) })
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
