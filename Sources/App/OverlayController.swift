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

    private var stepNumber = 0
    private var stepKey = ""

    /// Step numbers count steps the user actually saw in this guide.
    func showStep(id: String, say: String, why: String?, target: CGRect?, label: String?) {
        if id != stepKey { stepNumber += 1; stepKey = id }
        card.show(CardSpec(key: id, header: "STEP \(stepNumber)", title: say, lines: why.map { [$0] } ?? [], tone: .info, showActions: true))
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
        card.show(CardSpec(key: id, header: "STEP \(stepNumber)", title: say, lines: [msg + ". Try the highlighted spot."], tone: .warn, showActions: true))
    }

    /// One step finished (not the guide): a check on the ring, and the card says the next one is coming.
    /// "All done" only appears when the guide ends.
    func stepComplete() {
        pointer.confirm()
        card.show(CardSpec(key: "between", header: "STEP \(stepNumber) ✓", title: "Got it",
                           lines: ["Next step coming…", "If your AI is asking for permission, approve it there."],
                           tone: .ok, showActions: false))
    }

    /// Between steps, while the agent decides what to say next.
    func waitingForAgent(_ line: String) {
        pointer.updateSpotlight(on: false)
        card.show(CardSpec(key: "wait", header: "STEP \(stepNumber)", title: "One moment…",
                           lines: [line, "If your AI is asking for permission, approve it there."], tone: .info, showActions: false))
    }

    /// The session ended: say how for 3 s, then hide everything. `finished` = the agent completed the guide.
    func ended(_ message: String?, finished: Bool = false) {
        pointer.clear()
        stepNumber = 0
        stepKey = ""
        guard let message else { card.hide(); return }
        card.show(CardSpec(key: "end", header: finished ? "ALL DONE" : "GUIDE", title: message, lines: [],
                           tone: finished ? .ok : .info, showActions: false))
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self, self.card.spec.key == "end" else { return }
            self.card.hide()
        }
    }

}
