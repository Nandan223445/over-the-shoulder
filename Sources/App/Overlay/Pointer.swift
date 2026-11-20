// The click-through layer: spotlight, ring, tooltip and the ghost cursor (ported from guide-overlay).
// It never takes clicks (the human clicks; we only point) and is never captured: our whole app is
// excluded from ScreenCaptureKit, and sharingType = .none covers other screenshot tools.
import AppKit

@MainActor
final class Pointer {
    let window: NSWindow
    let root = CALayer()
    let dim = CAShapeLayer()
    let ring = CALayer()
    let tip = CAShapeLayer()
    let tipText = CATextLayer()
    let ghost = CAShapeLayer()
    private(set) var target: CGRect?   // global top-left
    private(set) var visible = false
    var holes: () -> [CGRect] = { [] } // AppKit rects kept undimmed (the card)

    init() {
        let union = NSScreen.screens.reduce(NSRect.zero) { $0.union($1.frame) }
        window = NSWindow(contentRect: union, styleMask: .borderless, backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.level = .screenSaver
        window.sharingType = .none
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        let v = NSView(frame: NSRect(origin: .zero, size: union.size))
        v.layer = root
        v.wantsLayer = true
        window.contentView = v

        dim.fillRule = .evenOdd
        dim.fillColor = NSColor.black.withAlphaComponent(0.22).cgColor
        dim.opacity = 0
        root.addSublayer(dim)

        ring.cornerRadius = 9
        ring.borderWidth = 2.5
        ring.shadowOpacity = 0.75
        ring.shadowRadius = 8
        ring.shadowOffset = .zero
        ring.opacity = 0
        tint(Palette.accent)
        root.addSublayer(ring)

        tip.fillColor = NSColor(calibratedWhite: 0.11, alpha: 0.94).cgColor
        tip.shadowColor = NSColor.black.cgColor
        tip.shadowOpacity = 0.28
        tip.shadowRadius = 10
        tip.shadowOffset = CGSize(width: 0, height: -3)
        tip.opacity = 0
        tipText.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        tipText.fontSize = 13
        tipText.foregroundColor = NSColor.white.cgColor
        tipText.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
        tipText.truncationMode = .end
        tip.addSublayer(tipText)
        root.addSublayer(tip)

        let g = CGMutablePath()  // a small arrow cursor
        g.move(to: CGPoint(x: 0, y: 0))
        g.addLine(to: CGPoint(x: 0, y: -18))
        g.addLine(to: CGPoint(x: 4.5, y: -13.5))
        g.addLine(to: CGPoint(x: 8, y: -21))
        g.addLine(to: CGPoint(x: 11, y: -19.5))
        g.addLine(to: CGPoint(x: 7.5, y: -12.5))
        g.addLine(to: CGPoint(x: 13, y: -12.5))
        g.closeSubpath()
        ghost.path = g
        ghost.fillColor = Palette.accent.cgColor
        ghost.strokeColor = NSColor.white.cgColor
        ghost.lineWidth = 1.2
        ghost.opacity = 0
        root.addSublayer(ghost)
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.screensChanged() }
        }
    }

    /// A display was added, removed or rearranged: cover the new union and re-place the ring.
    private func screensChanged() {
        let union = NSScreen.screens.reduce(NSRect.zero) { $0.union($1.frame) }
        window.setFrame(union, display: true)
        window.contentView?.frame = NSRect(origin: .zero, size: union.size)
        if visible, let t = target { show(t, text: tipText.string as? String ?? "", first: false) } else { updateSpotlight(on: false) }
    }

    func local(_ rect: CGRect, pad: CGFloat = 5) -> CGRect {
        Screens.toCocoa(rect).offsetBy(dx: -window.frame.minX, dy: -window.frame.minY).insetBy(dx: -pad, dy: -pad)
    }

    private func tx(_ secs: Double, _ timing: CAMediaTimingFunction = Motion.easeOut, _ body: () -> Void) {
        CATransaction.begin()
        CATransaction.setAnimationDuration(Motion.dur(secs))
        CATransaction.setAnimationTimingFunction(timing)
        body()
        CATransaction.commit()
    }

    private func tint(_ c: NSColor) {
        ring.borderColor = c.cgColor
        ring.shadowColor = c.cgColor
        ring.backgroundColor = c.withAlphaComponent(0.08).cgColor
    }

    /// first = a new target for this step (glide in + ghost cursor); otherwise the target moved.
    func show(_ rect: CGRect, text: String, first: Bool) {
        window.orderFrontRegardless()
        let r = local(rect)
        let wasVisible = visible && ring.opacity > 0.5
        target = rect
        if first {
            tint(Palette.accent)
            if !wasVisible {
                tx(0) { ring.frame = r.insetBy(dx: -10, dy: -10); ring.opacity = 0 }
                tx(0.22) { ring.frame = r; ring.opacity = 1 }
            } else {
                tx(0.32, Motion.easeInOut) { ring.frame = r; ring.opacity = 1 }
            }
            breathe()
            ghostTo(r)
        } else {
            CATransaction.begin()
            CATransaction.setAnimationDuration(Motion.reduce() ? 0 : 0.05)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .linear))
            ring.frame = r
            ring.opacity = 1
            CATransaction.commit()
        }
        placeTip(text, near: r, animated: first)
        visible = true
        updateSpotlight(on: true)
    }

    /// A wrong click or a warning: the ring turns amber briefly, with a message.
    func warn(_ text: String) {
        guard let t = target else { return }
        tx(0.12) { tint(Palette.warn) }
        placeTip(text, near: local(t), animated: false)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
            guard let self, self.visible else { return }
            self.tx(0.25) { self.tint(Palette.accent) }
        }
    }

    private func breathe() {
        ring.removeAnimation(forKey: "breathe")
        guard !Motion.reduce() else { return }
        let b = CABasicAnimation(keyPath: "shadowRadius")
        b.fromValue = 5
        b.toValue = 12
        b.duration = 1.1
        b.autoreverses = true
        b.repeatCount = .infinity
        b.timingFunction = Motion.easeInOut
        ring.add(b, forKey: "breathe")
    }

    /// Tooltip with a notch. Tries above, below, right, left of the target; stays on screen.
    func placeTip(_ text: String, near r: CGRect, animated: Bool) {
        guard !text.isEmpty else { tx(0.12) { tip.opacity = 0 }; return }
        let font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        let size = (text as NSString).size(withAttributes: [.font: font])
        let w = min(ceil(size.width) + 24, 320), h: CGFloat = 30, gap: CGFloat = 10, notch: CGFloat = 6
        let bounds = root.bounds.insetBy(dx: 6, dy: 6)
        let candidates: [(CGRect, Character)] = [
            (CGRect(x: r.midX - w / 2, y: r.maxY + gap, width: w, height: h), "b"),
            (CGRect(x: r.midX - w / 2, y: r.minY - gap - h, width: w, height: h), "t"),
            (CGRect(x: r.maxX + gap, y: r.midY - h / 2, width: w, height: h), "l"),
            (CGRect(x: r.minX - gap - w, y: r.midY - h / 2, width: w, height: h), "r"),
        ]
        var (box, side) = candidates.first { bounds.contains($0.0) } ?? candidates[0]
        box.origin.x = min(max(box.minX, bounds.minX), bounds.maxX - w)
        box.origin.y = min(max(box.minY, bounds.minY), bounds.maxY - h)
        let p = CGMutablePath()
        p.addRoundedRect(in: CGRect(origin: .zero, size: box.size), cornerWidth: 8, cornerHeight: 8)
        let nx = min(max(r.midX - box.minX, 14), w - 14), ny = min(max(r.midY - box.minY, 10), h - 10)
        switch side {
        case "b": p.move(to: CGPoint(x: nx - notch, y: 0)); p.addLine(to: CGPoint(x: nx, y: -notch)); p.addLine(to: CGPoint(x: nx + notch, y: 0))
        case "t": p.move(to: CGPoint(x: nx - notch, y: h)); p.addLine(to: CGPoint(x: nx, y: h + notch)); p.addLine(to: CGPoint(x: nx + notch, y: h))
        case "l": p.move(to: CGPoint(x: 0, y: ny - notch)); p.addLine(to: CGPoint(x: -notch, y: ny)); p.addLine(to: CGPoint(x: 0, y: ny + notch))
        default: p.move(to: CGPoint(x: w, y: ny - notch)); p.addLine(to: CGPoint(x: w + notch, y: ny)); p.addLine(to: CGPoint(x: w, y: ny + notch))
        }
        p.closeSubpath()
        tipText.string = text
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        CATransaction.setAnimationDuration(Motion.dur(animated ? 0.2 : 0.05))
        tip.frame = box
        tip.path = p
        tipText.frame = CGRect(x: 12, y: (h - size.height) / 2 - 1, width: w - 24, height: size.height + 2)
        tip.opacity = 1
        CATransaction.commit()
    }

    /// The ghost cursor glides from the real mouse to the target once per step.
    private func ghostTo(_ r: CGRect) {
        guard !Motion.reduce() else { return }
        let m = NSEvent.mouseLocation
        let start = CGPoint(x: m.x - window.frame.minX, y: m.y - window.frame.minY)
        let end = CGPoint(x: r.midX, y: r.midY)
        guard hypot(end.x - start.x, end.y - start.y) > 120 else { return }
        let move = CABasicAnimation(keyPath: "position")
        move.fromValue = NSValue(point: start)
        move.toValue = NSValue(point: end)
        move.duration = 0.55
        move.timingFunction = Motion.easeOut
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [0, 1, 1, 0]
        fade.keyTimes = [0, 0.15, 0.8, 1]
        fade.duration = 0.75
        ghost.position = end
        ghost.add(move, forKey: "move")
        ghost.add(fade, forKey: "fade")
    }

    /// Dim everything except the target and the card, so the eye goes straight to it.
    func updateSpotlight(on: Bool) {
        guard on, visible, let t = target else { tx(0.18) { dim.opacity = 0 }; return }
        let p = CGMutablePath()
        p.addRect(root.bounds)
        p.addRoundedRect(in: local(t, pad: 8), cornerWidth: 10, cornerHeight: 10)
        for h in holes() {
            p.addRoundedRect(in: h.offsetBy(dx: -window.frame.minX, dy: -window.frame.minY).insetBy(dx: -4, dy: -4),
                             cornerWidth: 18, cornerHeight: 18)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dim.frame = root.bounds
        dim.path = p
        CATransaction.commit()
        tx(0.2) { dim.opacity = 1 }
    }

    /// The step is done: green ring, a little pop, a check. Then it fades.
    func confirm() {
        ring.removeAnimation(forKey: "breathe")
        tx(0.12) { tint(Palette.ok) }
        if !Motion.reduce() {
            let pop = CAKeyframeAnimation(keyPath: "transform.scale")
            pop.values = [1, 1.08, 1]
            pop.keyTimes = [0, 0.4, 1]
            pop.duration = 0.28
            ring.add(pop, forKey: "pop")
        }
        if let t = target { placeTip("✓", near: local(t), animated: false) }
        tx(0.18) { dim.opacity = 0 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.clear() }
    }

    func clear() {
        visible = false
        target = nil
        ring.removeAnimation(forKey: "breathe")
        tx(0.2) { for l in [ring, tip, dim, ghost] { l.opacity = 0 } }
    }
}
