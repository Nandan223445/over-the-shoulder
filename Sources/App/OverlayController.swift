// What the user sees, driven by the step runner: pointer + card, and the end-of-guide message.
import AppKit
import Core

@MainActor
final class OverlayController {
    let pointer = Pointer()
    let card = Card()
    var onAction: ((UserAction) -> Void)? {
        get { card.onAction }
        set { card.onAction = newValue }
    }

    init() {
        pointer.holes = { [weak self] in
            guard let self, self.card.shown else { return [] }
            return [self.card.panel.frame]
        }
        card.avoid = { [weak self] in self?.pointer.target }
        card.onMoved = { [weak self] in self?.pointer.updateSpotlight(on: true) }
    }

    func showStep(id: String, say: String, why: String?, target: CGRect?, label: String?) {
        card.show(CardSpec(key: id, title: say, lines: why.map { [$0] } ?? [], tone: .info, showActions: true))
        if let t = target {
            pointer.show(t, text: label ?? "", first: true)
            card.reposition()
        } else {
            pointer.clear()
        }
    }

    func follow(_ target: CGRect, label: String?) {
        pointer.show(target, text: label ?? "", first: false)
    }

    func wrongClick(_ what: String?, id: String, say: String) {
        let msg = what.map { "That was \($0)" } ?? "That wasn't it"
        pointer.warn(msg)
        card.show(CardSpec(key: id, title: say, lines: [msg + ". Try the highlighted spot."], tone: .warn, showActions: true))
    }

    func done() {
        pointer.confirm()
        card.show(CardSpec(key: "done", title: "✓ Done", lines: [], tone: .ok, showActions: false))
    }

    /// Between steps, while the agent decides what to say next.
    func waitingForAgent(_ line: String) {
        pointer.updateSpotlight(on: false)
        card.show(CardSpec(key: "wait", title: "One moment…", lines: [line], tone: .info, showActions: false))
    }

    /// The session ended: say why for 3 s, then hide everything.
    func ended(_ message: String?) {
        pointer.clear()
        guard let message else { card.hide(); return }
        card.show(CardSpec(key: "end", title: message, lines: [], tone: .info, showActions: false))
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self, self.card.spec.key == "end" else { return }
            self.card.hide()
        }
    }

    func hideAll() {
        pointer.clear()
        card.hide()
    }
}
