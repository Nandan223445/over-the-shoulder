// The floating step card (ported from guide-overlay): never steals focus, crossfades between steps,
// moves to another corner when it would cover the target. Its buttons render from UserAction.
import AppKit
import Core

final class FirstMouseButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

struct CardSpec: Equatable {
    var key = ""           // step id: a new key reopens a collapsed card
    var header = "GUIDE"   // "STEP 2", "ALL DONE"…
    var title = ""
    var lines: [String] = []
    var tone: Tone = .info
    var showActions = true

    enum Tone { case info, ok, warn }
}

@MainActor
final class Card: NSObject {
    let panel: NSPanel
    let effect = NSVisualEffectView()
    private(set) var spec = CardSpec()
    private(set) var shown = false
    private var collapsed = false
    private var corner = 0  // 0 bottom-right, 1 bottom-left, 2 top-right
    var onAction: ((UserAction) -> Void)?
    var avoid: () -> CGRect? = { nil }  // the target, global top-left
    var onMoved: (() -> Void)?

    override init() {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 340, height: 120),
                        styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        super.init()
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar
        panel.sharingType = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.becomesKeyOnlyIfNeeded = true
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 14
        effect.layer?.masksToBounds = true
        panel.contentView = effect
    }

    private func color(_ t: CardSpec.Tone) -> NSColor {
        switch t {
        case .info: Palette.accent
        case .ok: Palette.ok
        case .warn: Palette.warn
        }
    }

    private func label(_ s: String, size: CGFloat, weight: NSFont.Weight, color: NSColor = .labelColor) -> NSTextField {
        let f = NSTextField(wrappingLabelWithString: s)
        f.font = NSFont.systemFont(ofSize: size, weight: weight)
        f.textColor = color
        f.preferredMaxLayoutWidth = 290
        f.isSelectable = false
        return f
    }

    private func button(_ id: String, _ title: String, primary: Bool) -> NSButton {
        let b = FirstMouseButton(title: title, target: self, action: #selector(pressed(_:)))
        b.identifier = NSUserInterfaceItemIdentifier(id)
        b.bezelStyle = .rounded
        b.setAccessibilityLabel(title)
        if primary { b.bezelColor = color(spec.tone) }
        return b
    }

    @objc private func pressed(_ sender: NSButton) {
        let id = sender.identifier?.rawValue ?? ""
        switch id {
        case "_collapse": collapsed = true; render()
        case "_expand": collapsed = false; render()
        case "_more": showMore(sender)
        default: if let a = UserAction(rawValue: id) { onAction?(a) }
        }
    }

    @objc private func menuPicked(_ item: NSMenuItem) {
        if let id = item.representedObject as? String, let a = UserAction(rawValue: id) { onAction?(a) }
    }

    /// The secondary actions sit behind "⋯" to keep the card small (Section 11).
    private func showMore(_ sender: NSButton) {
        let m = NSMenu()
        for a in UserAction.allCases where !a.primary {
            let item = NSMenuItem(title: a.title, action: #selector(menuPicked(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = a.rawValue
            m.addItem(item)
        }
        m.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }

    func show(_ s: CardSpec) {
        if s.key != spec.key { collapsed = false }
        spec = s
        render()
    }

    private func render() {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 16, bottom: 12, right: 12)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let tone = color(spec.tone)

        if collapsed {
            stack.addArrangedSubview(button("_expand", "Guide  ▴", primary: false))
        } else {
            let head = NSStackView()
            head.orientation = .horizontal
            head.spacing = 8
            head.addArrangedSubview(label(spec.header, size: 10.5, weight: .bold, color: tone))
            let spacer = NSView()
            spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
            head.addArrangedSubview(spacer)
            let hide = FirstMouseButton(title: "–", target: self, action: #selector(pressed(_:)))
            hide.identifier = NSUserInterfaceItemIdentifier("_collapse")
            hide.isBordered = false
            hide.toolTip = "Hide the card (the guide keeps running)"
            hide.setAccessibilityLabel("Hide card")
            head.addArrangedSubview(hide)
            stack.addArrangedSubview(head)
            head.widthAnchor.constraint(equalToConstant: 300).isActive = true
            if !spec.title.isEmpty { stack.addArrangedSubview(label(spec.title, size: 16, weight: .semibold)) }
            for l in spec.lines { stack.addArrangedSubview(label(l, size: 12.5, weight: .regular, color: .secondaryLabelColor)) }
            if spec.showActions {
                let row = NSStackView()
                row.orientation = .horizontal
                row.spacing = 6
                for a in UserAction.allCases where a.primary { row.addArrangedSubview(button(a.rawValue, a.title, primary: a == .done)) }
                let more = button("_more", "⋯", primary: false)
                more.setAccessibilityLabel("More options")
                row.addArrangedSubview(more)
                stack.addArrangedSubview(row)
            }
        }
        let stripe = NSView()
        stripe.wantsLayer = true
        stripe.layer?.backgroundColor = tone.cgColor
        stripe.translatesAutoresizingMaskIntoConstraints = false

        let content = NSView()
        content.addSubview(stripe)
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stripe.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stripe.topAnchor.constraint(equalTo: content.topAnchor),
            stripe.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            stripe.widthAnchor.constraint(equalToConstant: collapsed ? 0 : 4),
        ])
        stack.layoutSubtreeIfNeeded()
        let size = stack.fittingSize
        content.frame = NSRect(origin: .zero, size: size)

        let old = effect.subviews
        content.alphaValue = shown && !Motion.reduce() ? 0 : 1
        effect.addSubview(content)
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = Motion.dur(0.14)
            content.animator().alphaValue = 1
            old.forEach { $0.animator().alphaValue = 0 }
        }, completionHandler: { old.forEach { $0.removeFromSuperview() } })
        place(size)
    }

    private func frameFor(_ size: NSSize, corner c: Int) -> NSRect {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main ?? NSScreen.screens[0]
        let vf = screen.visibleFrame
        switch c {
        case 1: return NSRect(x: vf.minX + 20, y: vf.minY + 20, width: size.width, height: size.height)
        case 2: return NSRect(x: vf.maxX - size.width - 20, y: vf.maxY - size.height - 20, width: size.width, height: size.height)
        default: return NSRect(x: vf.maxX - size.width - 20, y: vf.minY + 20, width: size.width, height: size.height)
        }
    }

    /// Bottom-right, unless that would cover the target: then another corner.
    private func place(_ size: NSSize) {
        let keepClear = avoid().map { Screens.toCocoa($0).insetBy(dx: -24, dy: -24) }
        let pick = [corner, 0, 1, 2].first { c in !(keepClear?.intersects(frameFor(size, corner: c)) ?? false) } ?? corner
        let moved = pick != corner
        corner = pick
        let f = frameFor(size, corner: corner)
        if !shown {
            panel.setFrame(f.offsetBy(dx: 0, dy: -10), display: true)
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            shown = true
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = Motion.dur(0.2)
                panel.animator().alphaValue = 1
                panel.animator().setFrame(f, display: true)
            }
        } else {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = Motion.dur(moved ? 0.3 : 0.16)
                panel.animator().setFrame(f, display: true)
            }
        }
        onMoved?()
    }

    func reposition() { if shown, let v = effect.subviews.last { place(v.frame.size) } }

    func hide() {
        guard shown else { return }
        shown = false
        spec = CardSpec()
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = Motion.dur(0.16)
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.shown else { return }
                self.panel.orderOut(nil)
            }
        })
    }
}
