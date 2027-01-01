import AppKit
import NotchCore
import SwiftUI

/// What everything hangs in: the notch, which grows to hold the panel.
///
/// Nothing here moves frame by frame. Each movement is worked out once, when it starts, and handed to macOS, which plays it at the
/// display's full rate even while this app or the whole Mac is busy. The panel's content is laid out once, at its final size, and uncovered.
@MainActor
final class PanelShell: NSView {
    static let flare = NotchShape.flare
    private static let opening = 0.28, closing = 0.3, resizing = 0.28

    private let model: AppModel
    private let shape = CAShapeLayer()
    /// Everything that's cut to the notch's shape.
    private let clip = NSView()
    private let glass: NSView
    private let shade = CAGradientLayer(), shadeView = NSView()
    private let glow: GlowView
    private let stage = NSView()
    private let content: NSView
    private let left: NSView, right: NSView

    private var edges: Edges
    private(set) var isOpen = false
    private var isHearing = false
    private(set) var closings = 0
    private var contentSize: CGSize
    private var tucked = 0.0

    /// `content` is the panel, `left` and `right` go on either side of the notch.
    init(model: AppModel, content: NSView, left: NSView, right: NSView) {
        self.model = model
        self.content = content
        self.left = left
        self.right = right
        contentSize = CGSize(width: PanelContent.width, height: 400)
        glow = GlowView(level: model.assistant.voiceLevel)
        edges = Edges(Outline(left: 0, right: 0, height: 0, radius: NotchShape.closedRadius))
        if #available(macOS 26.0, *) {
            let view = TunedGlassView()
            view.style = .clear
            view.cornerRadius = NotchShape.openRadius
            view.contentView = NSView()
            glass = view
        } else {
            let view = NSVisualEffectView()
            view.material = .hudWindow
            view.blendingMode = .behindWindow
            view.state = .active
            glass = view
        }
        super.init(frame: .zero)
        wantsLayer = true
        for view in [clip, shadeView, stage, glow] { view.wantsLayer = true; view.layerContentsRedrawPolicy = .never }
        clip.layer?.mask = shape
        shade.startPoint = CGPoint(x: 0.5, y: 1)
        shade.endPoint = CGPoint(x: 0.5, y: 0)
        shadeView.layer?.addSublayer(shade)
        for view in [glass, shadeView, glow, stage] { clip.addSubview(view) }
        for view in [clip, left, right] { addSubview(view) }
        glass.isHidden = true
        glow.isHidden = true
        stage.isHidden = true
        shade.colors = colors(isSolid: true)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    /// Rounded no less than the notch's own corners, which are smaller when the display is set to show more.
    private var closedRadius: CGFloat { min(NotchShape.closedRadius, model.notchSize.height * 0.27) }

    /// The notch, with room for status on both sides.
    private var closed: Outline {
        let half = model.notchSize.width / 2 + model.wingWidth * (1 - tucked)
        guard model.hasNotch else { return tab }
        return Outline(left: bounds.midX - half, right: bounds.midX + half, height: model.collapsedSize.height, radius: closedRadius)
    }

    /// Without a notch: what's beside it hangs from the top edge, or nothing at all until the pointer comes near.
    private var tab: Outline {
        let pull = magnet.pull, middle = bounds.midX + 14 * magnet.side * pull, full = model.collapsedSize.height + 8 * pull
        guard model.wingWidth == 0 else {
            let half = model.collapsedSize.width / 2 - model.wingWidth * tucked + 5 * pull
            return Outline(left: middle - half, right: middle + half, height: full, radius: closedRadius + 3 * pull)
        }
        let half = 46 + 24 * pull, height = full * pull
        return Outline(left: middle - half, right: middle + half, height: height, radius: min(closedRadius + 3 * pull, height / 2))
    }

    private var magnet = Magnet()

    /// The pointer moved near it, or away again.
    func attract(_ new: Magnet) {
        guard new != magnet else { return }
        let isLeaving = new.pull < magnet.pull
        magnet = new
        guard !isOpen else { return }
        edges.go(to: closed, over: isLeaving ? 0.42 : 0.3, lean: 0, bounce: isLeaving ? 0 : 0.3)
        play()
    }

    /// The status moves down with the tab, to stay in its middle, and is back at the top once the panel is open.
    private func drop(in outline: Outline) -> CGFloat {
        guard !model.hasNotch else { return 0 }
        let more = outline.height - model.notchSize.height, way = max(0, min(1, (more - 8) / 90))
        return more <= 0 ? more / 2 : min(8, more) / 2 * (1 - way * way * (3 - 2 * way))
    }

    private var open: Outline {
        let half = max(contentSize.width, model.collapsedSize.width) / 2
        return Outline(left: bounds.midX - half, right: bounds.midX + half, height: contentSize.height + model.notchSize.height, radius: NotchShape.openRadius)
    }

    /// As large as it looks right now, halfway open or closed.
    var visible: CGSize { let now = edges.now; return CGSize(width: now.right - now.left, height: now.height) }

    private var isStill: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// Everything in its place, at once. On another screen, it comes out of the notch or the top edge there.
    func place(isArriving: Bool = false) {
        guard bounds.width > 0 else { return }
        still {
            clip.frame = bounds
            shape.frame = bounds
            stage.frame = bounds
            content.frame = NSRect(x: bounds.midX - PanelContent.readingWidth / 2, y: 0, width: PanelContent.readingWidth, height: bounds.height - model.notchSize.height)
            fit(open)
        }
        magnet = Magnet()
        edges = Edges(isOpen ? open : closed)
        if isArriving, !isOpen, !isStill, model.wingWidth > 0 {
            var start = closed
            let half = model.notchSize.width / 2
            if model.hasNotch { (start.left, start.right) = (bounds.midX - half, bounds.midX + half) } else { start.height = 0 }
            edges = Edges(start)
            edges.go(to: closed, over: 0.35, lean: 0)
            for view in [left, right] { fade(view.layer, to: tucked > 0.5 ? 0 : 1, over: 0.3, from: 0) }
        }
        placeWings()
        play()
    }

    // MARK: Opening and closing

    /// `lean` is where the pointer came in, from -1 at the left to 1 at the right. That side comes out first and goes in last.
    func open(lean: Double) {
        guard !isOpen else { return }
        isOpen = true
        closings += 1
        tucks += 1
        appear()
        let wasGone = stage.isHidden, current = closings
        isFresh = wasGone
        if model.hasNotch {
            still { glass.isHidden = false; fit(open) }
            edges.go(to: open, over: Self.opening, lean: lean)
            play()
        } else {
            // It springs out a little too far, and the glass has to be there too.
            still { glass.isHidden = false; fit(edges.now) }
            edges.go(to: open, over: 0.36, lean: 0, bounce: 0.24)
            play()
            fit(open, from: contentSize)
        }
        shade(isSolid: false, over: 0.12)
        // On its way before anything else is done.
        CATransaction.flush()
        DispatchQueue.main.async { [self] in
            guard current == closings else { return }
            if wasGone {
                still { stage.isHidden = false; if content.superview == nil { stage.addSubview(content) } }
                content.layoutSubtreeIfNeeded()
            }
            reveal(true, over: 0.17)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in if let self, current == closings { isFresh = false } }
        }
    }

    /// Only just coming out, so nobody has seen the page it had before.
    private var isFresh = false

    func close(lean: Double, then done: @escaping () -> Void) {
        guard isOpen else { return }
        isOpen = false
        closings += 1
        let current = closings
        // On the way to Mission Control everything behind it is moving, and glass and blur would have to be worked out anew for every frame.
        let isAway = model.isAway || tucked > 0.5
        if isAway {
            fade(stage.layer, to: 0, over: 0.08)
            shade(isSolid: true, over: 0.08)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) { [weak self] in
                guard let self, current == closings else { return }
                still { self.glass.isHidden = true }
            }
        } else {
            reveal(false, over: 0.16)
            shade(isSolid: true, over: 0.2)
        }
        edges.go(to: closed, over: isAway ? 0.24 : Self.closing, lean: isAway ? 0 : -lean)
        play()
        vanish()
        DispatchQueue.main.asyncAfter(deadline: .now() + edges.remaining + 0.02) { [weak self] in
            guard let self, current == closings else { return }
            still {
                self.glass.isHidden = true
                self.stage.isHidden = true
                // Out of the window, so nothing in it is kept up to date.
                self.content.removeFromSuperview()
            }
            done()
        }
    }

    /// Lays the content out once, unseen, so the first time is as quick as the others.
    func warmUp() {
        still { stage.addSubview(content); stage.layer?.opacity = 0; stage.isHidden = false }
        content.layoutSubtreeIfNeeded()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [self] in
            guard !isOpen else { return }
            still { stage.isHidden = true; content.removeFromSuperview() }
        }
    }

    /// One page turns into the other while the panel changes its size. Gone at once, the last one would leave the panel empty for a blink.
    func pageChanged() {
        if isOpen, shade.colors as? [CGColor] != colors(isSolid: false) { shade(isSolid: false, over: 0.2) }
        guard isOpen, !isFresh, !isStill, let layer = content.layer else { return }
        let fade = CATransition()
        fade.type = .fade
        fade.duration = 0.24
        fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(fade, forKey: "page")
        // Both are out of focus while they trade places. Unless the panel is still coming into focus itself.
        if stage.layer?.animation(forKey: "blur") == nil { blur([0, 6, 0], over: 0.24) }
    }

    /// The panel's content became taller or shorter.
    func resize(to size: CGSize) {
        guard size != contentSize, size.width > 0, size.height > 0 else { return }
        let before = contentSize
        contentSize = size
        guard isOpen, !isResizing else { return }
        isResizing = true
        // This arrives from the middle of a layout. Moving the glass there would lay out the whole window a second time.
        DispatchQueue.main.async { [self] in
            isResizing = false
            guard isOpen else { return }
            edges.go(to: open, over: Self.resizing, lean: 0)
            play()
            fit(open, from: before)
        }
    }

    private var isResizing = false

    /// There's more or less to show beside the notch.
    func barChanged() {
        if !isOpen { edges.go(to: closed, over: 0.3, lean: 0) }
        placeWings()
        // Even halfway through a movement, which was worked out for wings of another width.
        play()
    }

    /// The status beside the notch slips behind it, and out again.
    func tuck(_ amount: Double, over duration: Double) {
        guard amount != tucked else { return }
        tucked = amount
        tucks += 1
        // The status goes quickly and comes back once there's room for it.
        for view in [left, right] { fade(view.layer, to: amount > 0.5 ? 0 : 1, over: amount > 0.5 ? duration * 0.35 : duration) }
        guard !isOpen else { return }
        if amount <= 0.5 { appear() }
        edges.go(to: closed, over: duration, lean: 0)
        play()
        vanish()
    }

    private var tucks = 0

    /// Solid until it's behind the notch, and gone from there. Black that fades while it moves leaves a smear on the desktops, which are
    /// moving too. Without a notch to go behind, it has to fade.
    private func vanish() {
        guard tucked > 0.5 else { return }
        guard model.hasNotch else { fade(clip.layer, to: 0, over: 0.2); return }
        let current = tucks
        DispatchQueue.main.asyncAfter(deadline: .now() + edges.remaining) { [weak self] in
            guard let self, current == tucks, !isOpen else { return }
            // Recordings of the screen would still show it.
            still { self.clip.layer?.removeAnimation(forKey: "opacity"); self.clip.layer?.opacity = 0 }
        }
    }

    private func appear() {
        guard clip.layer?.opacity != 1 else { return }
        guard model.hasNotch else { fade(clip.layer, to: 1, over: 0.15); return }
        still { clip.layer?.removeAnimation(forKey: "opacity"); clip.layer?.opacity = 1 }
    }

    // MARK: The voice

    func voice(isHearing: Bool, mood: VoiceGlow.Mood) {
        glow.isStill = isStill
        glow.mood = mood
        guard isHearing != self.isHearing else { return }
        self.isHearing = isHearing
        if isHearing { still { glow.isHidden = false } }
        fade(glow.layer, to: isHearing ? 1 : 0, over: 0.35)
        if isOpen { shade(isSolid: false, over: 0.35) }
        guard !isHearing else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in if let self, !self.isHearing { self.glow.isHidden = true } }
    }

    // MARK: Drawing

    private func still(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }

    /// Hands the way from here to there to macOS.
    private func play() {
        let steps = isStill ? [edges.target] : edges.steps(), duration = Double(steps.count - 1) / Edges.rate, top = bounds.maxY
        func animate(_ layer: CALayer?, _ key: String, _ values: [Any]) {
            guard let layer else { return }
            guard steps.count > 1 else { layer.removeAnimation(forKey: key); return }
            let animation = CAKeyframeAnimation(keyPath: key)
            animation.values = values
            animation.duration = duration
            animation.calculationMode = .linear
            animation.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
            layer.add(animation, forKey: key)
        }
        still {
            let paths = steps.map { $0.path(top: top) }
            shape.path = paths.last
            animate(shape, "path", paths)
            for (view, x) in [(left, { (s: Outline) in self.wing(.left, in: s) }), (right, { (s: Outline) in self.wing(.right, in: s) })] {
                view.setFrameOrigin(NSPoint(x: x(steps.last!), y: top - model.notchSize.height - drop(in: steps.last!)))
                guard let layer = view.layer else { continue }
                let anchor = layer.anchorPoint.x * layer.bounds.width
                animate(layer, "position.x", steps.map { x($0) + anchor })
                if !model.hasNotch { animate(layer, "position.y", steps.map { top - model.notchSize.height - drop(in: $0) + layer.anchorPoint.y * layer.bounds.height }) }
            }
            glow.frame = glowFrame
            if let layer = glow.layer { animate(layer, "position.y", steps.map { top - $0.height + layer.anchorPoint.y * layer.bounds.height }) }
        }
    }

    private var glowFrame: NSRect {
        let open = open
        return NSRect(x: open.left - Self.flare, y: bounds.maxY - edges.target.height, width: open.right - open.left + Self.flare * 2, height: VoiceGlow.height)
    }

    /// Where one side is while the notch has this outline. Opening, what's in it slides from the middle of its place beside the notch into the
    /// panel's columns: icons on the left, and the microphone on the right.
    private func wing(_ side: WingView.Side, in outline: Outline) -> CGFloat {
        let width = model.wingWidth, middle = PanelContent.margin + PanelColumns.symbol
        let way = max(0, min(1, (outline.height - model.notchSize.height) / 100)), progress = way * way * (3 - 2 * way)
        var shift = middle - width / 2
        switch (model.bar, side) {
        // More than one thing, or something wider: it starts where the icons do.
        case (.agents, .left): shift = 18.5
        case (.media, .left): shift = 20
        case (.timer, .right), (.callNotes, .right), (.callReady, .right): shift = 17
        default: break
        }
        return side == .left ? outline.left + shift * progress : outline.right - width - shift * progress
    }

    private func placeWings() {
        let wing = model.wingWidth, height = model.notchSize.height, x = edges.target
        still {
            for view in [left, right] { view.isHidden = wing == 0 }
            guard wing > 0 else { return }
            left.frame = NSRect(x: self.wing(.left, in: x), y: bounds.maxY - height - drop(in: x), width: wing, height: height)
            right.frame = NSRect(x: self.wing(.right, in: x), y: bounds.maxY - height - drop(in: x), width: wing, height: height)
        }
    }

    /// Glass and shade as large as the open panel. They stay that way while it opens and closes; the shape uncovers them.
    private func fit(_ size: Outline, from before: CGSize? = nil) {
        // Reaches above the screen, so only the bottom corners show.
        let above: CGFloat = 60
        let frame = NSRect(x: size.left, y: bounds.maxY - size.height, width: size.right - size.left, height: size.height + above)
        let area = NSRect(x: size.left - Self.flare, y: bounds.maxY - size.height, width: size.right - size.left + Self.flare * 2, height: size.height)
        guard glass.frame != frame || shade.frame != area else { return }
        let layers = before == nil || isStill ? [] : (glass.layer.map(Self.all) ?? []) + [shadeView.layer!, shade]
        let old = layers.map { ($0.presentation() ?? $0).bounds }, places = layers.map { ($0.presentation() ?? $0).position }
        still {
            glass.frame = frame
            shadeView.frame = area
            shade.frame = shadeView.bounds
            // Solid beside the notch, then see-through.
            let start = Double(model.notchSize.height / max(1, area.height))
            shade.locations = [0, NSNumber(value: start), NSNumber(value: start + (1 - start) * 0.35), 1]
            if #available(macOS 26.0, *) { (glass as? TunedGlassView)?.settle() }
        }
        // The glass is a stack of layers that only fit together when all of them move alike.
        // And exactly like the shape, which may already be on its way: content can arrive piece by piece.
        let steps = edges.steps(), now = steps[0], count = steps.count - 1
        guard count > 0 else { return }
        let far = abs(size.height - now.height) > 0.5 ? (size.height - now.height, \Outline.height) : (size.right - now.right, \Outline.right)
        let progress = steps.map { far.0 == 0 ? 1 : ($0[keyPath: far.1] - now[keyPath: far.1]) / far.0 }
        for (index, layer) in layers.enumerated() where layer.superlayer != nil {
            let from = old[index], to = layer.bounds, at = places[index], place = layer.position
            func add(_ key: String, _ values: [Any]) {
                let animation = CAKeyframeAnimation(keyPath: key)
                animation.values = values
                animation.duration = Double(count) / Edges.rate
                layer.add(animation, forKey: "size." + key)
            }
            if from != to {
                add("bounds", progress.map { NSValue(rect: NSRect(x: from.minX + (to.minX - from.minX) * $0, y: from.minY + (to.minY - from.minY) * $0,
                                                                  width: from.width + (to.width - from.width) * $0, height: from.height + (to.height - from.height) * $0)) })
            }
            if at != place { add("position", progress.map { NSValue(point: NSPoint(x: at.x + (place.x - at.x) * $0, y: at.y + (place.y - at.y) * $0)) }) }
        }
    }

    private static func all(_ layer: CALayer) -> [CALayer] { [layer] + (layer.sublayers ?? []).flatMap(all) }

    /// Black like the notch as it leaves and arrives there. Clear enough otherwise for the glass to bend what's behind it, and clearest
    /// while talking, where there's little to read and the light is seen through it.
    private func colors(isSolid: Bool) -> [CGColor] {
        let (middle, end): (CGFloat, CGFloat) = isSolid ? (1, 1) : isHearing ? (0.66, 0.4) : model.isReading ? (0.86, 0.72) : (0.8, 0.62)
        let alphas: [CGFloat] = [1, 1, middle, end]
        return alphas.map { CGColor(gray: 0, alpha: $0) }
    }

    private func shade(isSolid: Bool, over duration: Double) {
        let from = (shade.presentation() ?? shade).colors
        still { shade.colors = colors(isSolid: isSolid) }
        guard !isStill else { return }
        let animation = CABasicAnimation(keyPath: "colors")
        animation.fromValue = from
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        shade.add(animation, forKey: "colors")
    }

    private func fade(_ layer: CALayer?, to value: Float, over duration: Double, from start: Float? = nil) {
        guard let layer else { return }
        let from = start ?? (layer.presentation() ?? layer).opacity
        still { layer.opacity = value }
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = from
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(animation, forKey: "opacity")
    }

    /// The content melts into the panel, and out of it.
    private func reveal(_ isShown: Bool, over duration: Double) {
        guard let layer = stage.layer else { return }
        fade(layer, to: isShown ? 1 : 0, over: duration)
        guard !isStill else { return }
        func scaled(_ scale: CGFloat) -> CATransform3D {
            // From the top middle, whatever the layer's own anchor is.
            let x = (0.5 - layer.anchorPoint.x) * bounds.width, y = (1 - layer.anchorPoint.y) * bounds.height - model.notchSize.height
            return CATransform3DConcat(CATransform3DConcat(CATransform3DMakeTranslation(-x, -y, 0), CATransform3DMakeScale(scale, scale, 1)), CATransform3DMakeTranslation(x, y, 0))
        }
        let from = layer.animation(forKey: "scale") == nil ? scaled(isShown ? 0.94 : 1) : (layer.presentation() ?? layer).transform
        let zoom = CABasicAnimation(keyPath: "transform")
        zoom.fromValue = from
        zoom.toValue = scaled(isShown ? 1 : 0.94)
        zoom.duration = duration * 1.3
        zoom.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.2, 1)
        layer.add(zoom, forKey: "scale")
        let start = layer.animation(forKey: "blur") == nil ? (isShown ? 10 : 0) : (layer.presentation() ?? layer).value(forKeyPath: "filters.melt.inputRadius") as? Double ?? 0
        blur([start, isShown ? 0 : 10], over: duration)
    }

    private var blurs = 0

    /// Takes the content through these amounts of blur.
    private func blur(_ amounts: [Double], over duration: Double) {
        guard let layer = stage.layer, let type = NSClassFromString("CAFilter") as? NSObject.Type,
              let filter = type.perform(NSSelectorFromString("filterWithType:"), with: "gaussianBlur")?.takeUnretainedValue() as? NSObject else { return }
        filter.setValue("melt", forKey: "name")
        filter.setValue(0, forKey: "inputRadius")
        still { layer.filters = [filter] }
        let melt = CAKeyframeAnimation(keyPath: "filters.melt.inputRadius")
        melt.values = amounts
        melt.duration = duration
        melt.timingFunctions = (1..<amounts.count).map { _ in CAMediaTimingFunction(name: .easeOut) }
        layer.add(melt, forKey: "blur")
        // Blurring by nothing still costs something on every frame.
        blurs += 1
        let current = blurs
        DispatchQueue.main.asyncAfter(deadline: .now() + duration + 0.05) { [weak self] in
            guard let self, current == blurs else { return }
            still { layer.filters = nil }
        }
    }
}

/// Where the shape is at one moment, from the top of the screen down.
struct Outline: Equatable {
    var left: CGFloat, right: CGFloat, height: CGFloat, radius: CGFloat

    /// Always the same number of points, so that one can turn into another.
    func path(top: CGFloat) -> CGPath {
        let flare = NotchShape.flare
        let rect = CGRect(x: left - flare, y: 0, width: right - left + flare * 2, height: height)
        var flip = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: top)
        let path = NotchShape(bottomRadius: radius).path(in: rect).cgPath
        return path.copy(using: &flip) ?? path
    }
}

/// Four springs. A new target takes over from wherever they are, at the speed they have.
@MainActor
struct Edges {
    static let rate = 60.0
    private struct One {
        var from: Double, target: Double, speed = 0.0, spring = Spring(duration: 0.3, bounce: 0)

        func value(_ time: Double) -> Double { from + spring.value(target: target - from, initialVelocity: speed, time: time) }
        func velocity(_ time: Double) -> Double { spring.velocity(target: target - from, initialVelocity: speed, time: time) }
        mutating func go(to new: Double, over duration: Double, bounce: Double, after time: Double) {
            (from, speed) = (value(time), velocity(time))
            target = new
            spring = Spring(duration: duration, bounce: bounce)
        }
    }

    private var left: One, right: One, height: One, radius: One
    private var start = 0.0, length = 0.0
    private(set) var target: Outline

    init(_ outline: Outline) {
        target = outline
        left = One(from: outline.left, target: outline.left)
        right = One(from: outline.right, target: outline.right)
        height = One(from: outline.height, target: outline.height)
        radius = One(from: outline.radius, target: outline.radius)
    }

    /// Positive `lean` has the right side go ahead of the left.
    mutating func go(to outline: Outline, over duration: Double, lean: Double, bounce: Double = 0) {
        let now = CACurrentMediaTime(), time = min(now - start, 10)
        left.go(to: outline.left, over: duration * (1 + 0.3 * lean), bounce: bounce, after: time)
        right.go(to: outline.right, over: duration * (1 - 0.3 * lean), bounce: bounce, after: time)
        height.go(to: outline.height, over: duration, bounce: bounce, after: time)
        radius.go(to: outline.radius, over: duration, bounce: 0, after: time)
        target = outline
        start = now
        // Within a fraction of a point by then.
        length = duration * (1 + 0.3 * abs(lean)) * (bounce > 0 ? 2.3 : 1.7)
    }

    var remaining: Double { max(0, start + length - CACurrentMediaTime()) }

    var now: Outline { at(CACurrentMediaTime() - start) }

    private func at(_ time: Double) -> Outline {
        time >= length ? target : Outline(left: left.value(time), right: right.value(time), height: max(0, height.value(time)), radius: max(0, radius.value(time)))
    }

    /// The rest of the way, evenly spaced.
    func steps() -> [Outline] {
        let gone = CACurrentMediaTime() - start, count = Int((remaining * Self.rate).rounded(.up))
        guard count > 0 else { return [target] }
        return (0..<count).map { at(gone + Double($0) / Self.rate) } + [target]
    }
}
