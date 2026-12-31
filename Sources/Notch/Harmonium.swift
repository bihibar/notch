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
    private(set) var angle: Double?
    /// Half steps above the lowest C, lowest first.
    private(set) var notes: [Int] = []
    /// Fingers are on the trackpad.
    private(set) var isTouched = false
    /// Says how to play until someone does, and again after a while.
    private(set) var showsHint = true
    @ObservationIgnored private let hinge = Hinge()
    @ObservationIgnored private let reeds = Reeds()
    @ObservationIgnored private var keys: HingeKeys?
    @ObservationIgnored private var isHeld = false
    @ObservationIgnored private var quiet: Timer?
    @ObservationIgnored private var hint: Timer?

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
        hint?.invalidate()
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
        hint?.invalidate()
        if new.isEmpty {
            hint = .scheduledTimer(withTimeInterval: 2, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.showsHint = true } }
        } else if showsHint { showsHint = false }
        guard !added.isEmpty else { return }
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
            ZStack(alignment: .top) {
                Keyboard(notes: Set(instrument.notes), press: instrument.press)
                    .frame(height: Keyboard.height + 118)
                    .accessibilityElement()
                    .accessibilityLabel("Keyboard")
                VStack(spacing: 2) {
                    NoteName(notes: instrument.notes).frame(height: 48)
                    Text(instrument.hasHinge ? "Tilt the screen, or play on the trackpad" : "Play on the trackpad, or press the keys").font(.callout).foregroundStyle(.secondary)
                        // Playing makes it plain, and the notes need the room.
                        .opacity(instrument.showsHint ? 1 : 0).animation(.smooth(duration: 0.3), value: instrument.showsHint)
                }
                .frame(height: 104)
                .allowsHitTesting(false)
            }
        }
    }
}

/// What's sounding. A higher note rolls in from below, a lower one from above.
///
/// Looks like SwiftUI's own rolling numbers, which keep a blurred copy of each step: a few megabytes more for every few notes.
private struct NoteName: NSViewRepresentable {
    let notes: [Int]

    func makeNSView(context: Context) -> Roll { Roll() }
    func updateNSView(_ view: Roll, context: Context) { view.show(notes) }

    final class Roll: NSView {
        private var notes: [Int] = []
        private var name: CALayer?
        private static let font: NSFont = {
            let font = NSFont.systemFont(ofSize: 40, weight: .semibold)
            return font.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: 40) } ?? font
        }()

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.opacity = 0.35
            setAccessibilityElement(true)
            setAccessibilityRole(.staticText)
            turn(to: "♪", isUp: nil)
        }

        required init?(coder: NSCoder) { nil }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            name?.position = CGPoint(x: bounds.midX, y: bounds.midY)
            CATransaction.commit()
        }

        func show(_ new: [Int]) {
            // The last one stays, dimmed, while the sound fades.
            CATransaction.begin()
            CATransaction.setAnimationDuration(new.isEmpty ? 0.5 : 0.1)
            layer?.opacity = new.isEmpty ? 0.35 : 1
            CATransaction.commit()
            guard !new.isEmpty, new != notes else { return }
            let isUp = (new.last ?? 0) >= (notes.last ?? 0)
            notes = new
            turn(to: new.map(HingeKeys.name(ofNote:)).joined(separator: " "), isUp: isUp)
        }

        /// `isUp` is nil when there's nothing to come from.
        private func turn(to text: String, isUp: Bool?) {
            setAccessibilityValue(text)
            let string = NSAttributedString(string: text, attributes: [.font: Self.font, .foregroundColor: NSColor.white]), size = string.size()
            let layer = CALayer()
            layer.bounds = CGRect(x: 0, y: 0, width: ceil(size.width), height: ceil(size.height))
            layer.contentsScale = 2
            layer.contents = NSImage(size: layer.bounds.size, flipped: false) { string.draw(in: $0); return true }.layerContents(forContentsScale: 2)
            layer.position = CGPoint(x: bounds.midX, y: bounds.midY)
            let old = name
            name = layer
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            CATransaction.setCompletionBlock { old?.removeFromSuperlayer(); layer.filters = nil }
            self.layer?.addSublayer(layer)
            if let isUp {
                let isStill = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, way: CGFloat = isStill ? 0 : isUp ? 22 : -22
                Self.roll(layer, from: -way, isComing: true, isStill: isStill)
                if let old { Self.roll(old, from: way, isComing: false, isStill: isStill) }
            }
            CATransaction.commit()
        }

        private static func roll(_ layer: CALayer, from way: CGFloat, isComing: Bool, isStill: Bool) {
            // Interrupted halfway, it goes on from there.
            let now = layer.presentation() ?? layer
            func move(_ key: String, _ from: Any, _ to: Any) -> CABasicAnimation {
                let animation = CABasicAnimation(keyPath: key)
                (animation.fromValue, animation.toValue) = (from, to)
                return animation
            }
            let group = CAAnimationGroup()
            let shift = isComing ? way : now.value(forKeyPath: "transform.translation.y") as? CGFloat ?? 0
            group.animations = [move("opacity", isComing ? 0 : now.opacity, isComing ? 1 : 0), move("transform.translation.y", shift, isComing ? 0 : way)]
            if !isStill, let type = NSClassFromString("CAFilter") as? NSObject.Type,
               let blur = type.perform(NSSelectorFromString("filterWithType:"), with: "gaussianBlur")?.takeUnretainedValue() as? NSObject {
                blur.setValue("melt", forKey: "name")
                blur.setValue(0, forKey: "inputRadius")
                layer.filters = [blur]
                group.animations?.append(move("filters.melt.inputRadius", isComing ? 7 : 0, isComing ? 0 : 7))
            }
            group.duration = isComing ? 0.28 : 0.2
            group.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.2, 1)
            layer.opacity = isComing ? 1 : 0
            layer.add(group, forKey: "roll")
        }
    }
}

/// A laptop from the side, as open as the real one.
private struct LidPicture: View {
    let angle: Double

    var body: some View {
        // The number grows away from the laptop, so a third digit moves nothing.
        HStack(spacing: 3) {
            Text("\(Int(angle))°").font(.callout).monospacedDigit().foregroundStyle(.secondary)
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

/// The keys, and the notes that rise from them. macOS moves them by itself; drawn anew for every frame, they'd take more memory the longer
/// someone plays.
///
/// The whole trackpad is the keyboard while the pointer is over it: each finger holds a key. A finger that slides up or down moves the
/// pointer again. A mouse presses the keys one at a time.
private struct Keyboard: NSViewRepresentable {
    static let height: CGFloat = 92
    let notes: Set<Int>
    let press: (Set<Int>, _ isTouch: Bool) -> Void

    func makeNSView(context: Context) -> Pad { Pad() }
    func updateNSView(_ view: Pad, context: Context) { view.press = press; view.show(notes) }
    static func dismantleNSView(_ view: Pad, coordinator: ()) { view.letGo() }

    final class Pad: NSView {
        private static let light = NSColor(red: 0.56, green: 0.74, blue: 1, alpha: 1).cgColor
        private static let gap: CGFloat = 2, blackHeight: CGFloat = 56, life = 1.8
        private static let white = (0..<HingeKeys.count).map(HingeKeys.note(ofKey:)), black = (0..<25).filter { !white.contains($0) }

        var press: (Set<Int>, _ isTouch: Bool) -> Void = { _, _ in }
        private var shown: Set<Int> = []
        private let keys = (0..<25).map { _ in CAShapeLayer() }
        private lazy var symbols = ["music.note", "music.quarternote.3"].compactMap(Self.symbol)

        /// A finger, the key it's on, and how high on the trackpad it came down.
        private struct Finger {
            let identity: NSObjectProtocol, start: CGFloat
            var key: Int, isLeaving = false
        }
        private var fingers: [Finger] = []
        private var touched: Set<Int> { Set(fingers.filter { !$0.isLeaving }.map { HingeKeys.note(ofKey: $0.key) }) }
        private var isPointerHeld = false

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            allowedTouchTypes = .indirect
            wantsRestingTouches = false
            for (note, key) in keys.enumerated() {
                key.fillColor = Self.color(of: note)
                key.zPosition = Self.black.contains(note) ? 3 : 1
                (key.shadowColor, key.shadowRadius, key.shadowOffset) = (Self.light, 8, .zero)
                layer?.addSublayer(key)
            }
        }

        required init?(coder: NSCoder) { nil }

        private static func color(of note: Int) -> CGColor { CGColor(gray: black.contains(note) ? 0.09 : 0.93, alpha: 1) }

        /// In the color of the lit keys, twice as large as it's shown.
        private static func symbol(_ name: String) -> CGImage? {
            let shape = NSImage.SymbolConfiguration(pointSize: 32, weight: .semibold).applying(.init(paletteColors: [NSColor(cgColor: light) ?? .white]))
            return NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(shape)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        }

        // MARK: Drawing

        private var step: CGFloat { (bounds.width + Self.gap) / CGFloat(HingeKeys.count) }

        private func middle(of note: Int) -> CGFloat {
            if let key = Self.white.firstIndex(of: note) { return (CGFloat(key) + 0.5) * step - Self.gap / 2 }
            return CGFloat(Self.white.firstIndex(of: note + 1) ?? 0) * step - Self.gap / 2
        }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for (note, key) in keys.enumerated() {
                let isBlack = Self.black.contains(note), width = isBlack ? step * 0.62 : step - Self.gap, height = isBlack ? Self.blackHeight : Keyboard.height
                key.frame = NSRect(x: middle(of: note) - width / 2, y: Keyboard.height - height, width: width, height: height)
                // The outer ones follow the panel's own corners. Up is up here, so what the shape calls its top is the bottom.
                let radius: CGFloat = isBlack ? 3.5 : 5
                key.path = UnevenRoundedRectangle(topLeadingRadius: note == 0 ? 13 : radius, bottomLeadingRadius: 2, bottomTrailingRadius: 2, topTrailingRadius: note == 24 ? 13 : radius,
                                                  style: .continuous).path(in: key.bounds).cgPath
                key.shadowPath = key.path
            }
            CATransaction.commit()
        }

        func show(_ notes: Set<Int>) {
            let changed = notes.symmetricDifference(shown), new = notes.subtracting(shown)
            shown = notes
            for note in changed {
                let isOn = notes.contains(note)
                CATransaction.begin()
                // At once when pressed, and slower to let go, like the sound.
                CATransaction.setAnimationDuration(isOn ? 0.04 : 0.35)
                keys[note].fillColor = isOn ? Self.light : Self.color(of: note)
                keys[note].shadowOpacity = isOn ? 0.6 : 0
                CATransaction.commit()
            }
            new.forEach(rise)
        }

        private func rise(from note: Int) {
            guard bounds.width > 0, let image = symbols.randomElement() else { return }
            let isStill = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, size = CGFloat.random(in: 0.42...0.56), turn = Double.random(in: -0.3...0.3), phase = Double.random(in: 0...6)
            let start = CGPoint(x: middle(of: note), y: Keyboard.height + 12), times = (0...18).map { Double($0) / 18 }
            let layer = CALayer()
            layer.contents = image
            layer.bounds = CGRect(x: 0, y: 0, width: CGFloat(image.width) * size / 2, height: CGFloat(image.height) * size / 2)
            layer.position = start
            layer.opacity = 0
            func way(_ key: String, _ value: (Double) -> Any) -> CAKeyframeAnimation {
                let animation = CAKeyframeAnimation(keyPath: key)
                animation.values = times.map(value)
                return animation
            }
            let group = CAAnimationGroup()
            group.animations = [
                way("position") { t in NSValue(point: CGPoint(x: start.x + (isStill ? 0 : sin(t * 5 + phase) * 7 * t), y: start.y + (isStill ? 26 : (1 - pow(1 - t, 2)) * 90))) },
                way("opacity") { t in min(1, t * 10) * pow(1 - t, 1.2) },
                way("transform.rotation.z") { t in isStill ? 0 : turn * t },
            ]
            group.duration = Self.life
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            CATransaction.setCompletionBlock { layer.removeFromSuperlayer() }
            self.layer?.addSublayer(layer)
            layer.add(group, forKey: "rise")
            CATransaction.commit()
        }

        // MARK: Playing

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
            let notes = touched
            // Otherwise the pointer would wander off with the fingers.
            hold(!notes.isEmpty)
            press(notes, true)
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
        override func mouseUp(with event: NSEvent) { if touched.isEmpty { press([], false) } }

        private func click(_ event: NSEvent) {
            guard touched.isEmpty else { return }
            press(Set([note(at: convert(event.locationInWindow, from: nil))].compactMap { $0 }), false)
        }

        private func note(at point: CGPoint) -> Int? {
            guard point.y <= Keyboard.height else { return nil }
            if point.y > Keyboard.height - Self.blackHeight, let note = Self.black.first(where: { abs(middle(of: $0) - point.x) < step * 0.32 }) { return note }
            return Self.white[min(Self.white.count - 1, max(0, Int(point.x / step)))]
        }
    }
}
