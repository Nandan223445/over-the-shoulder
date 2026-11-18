// One guide_step's lifecycle as a table (Q2: no 5-way branching), plus the card buttons (E-N3:
// buttons and result statuses come from one enum so they can't drift).
//
//  resolving ──found──► showing ──postcondition──► done (verified)
//     │ none / tie         │ ── card Done ─────────► done (not verified)
//     ▼                    │ ── wrong-click limit ──► wrong
//  target_not_found /      │ ── stall / cant_find / not_there / target_lost / timeout ─► stuck
//  ambiguous               │ ── Skip ──────────────► skipped
//                          │ ── End guide / session end / client cancel ─► ended
//  Terminal states absorb every event: the first terminal transition wins (one result per step).
import Foundation

public enum StepState: String, Sendable, CaseIterable {
    case resolving, showing
    case done, wrong, stuck, skipped, ended
    case targetNotFound = "target_not_found"
    case ambiguous

    public var isTerminal: Bool { self != .resolving && self != .showing }
}

public enum StepEvent: String, Sendable, CaseIterable {
    case found, none, tie
    case postcondition, cardDone, wrongLimit
    case stall, cantFind, notThere, targetLost, timeout
    case skip, userEnd, sessionEnd, clientCancel
}

/// What the agent gets back for a terminal transition.
public struct StepOutcome: Sendable, Equatable {
    public let status: String
    public let verified: Bool?
    public let userReason: String?

    public init(status: String, verified: Bool?, userReason: String?) {
        self.status = status
        self.verified = verified
        self.userReason = userReason
    }
}

public struct StepMachine: Sendable {
    public private(set) var state: StepState = .resolving
    public private(set) var outcome: StepOutcome?

    static let showingExits: [StepEvent: StepState] = [
        .postcondition: .done, .cardDone: .done, .wrongLimit: .wrong,
        .stall: .stuck, .cantFind: .stuck, .notThere: .stuck, .targetLost: .stuck, .timeout: .stuck,
        .skip: .skipped, .userEnd: .ended, .sessionEnd: .ended, .clientCancel: .ended,
    ]

    /// The whole transition table. Anything not listed is ignored.
    public static let table: [StepState: [StepEvent: StepState]] = [
        .resolving: [.found: .showing, .none: .targetNotFound, .tie: .ambiguous,
                     .userEnd: .ended, .sessionEnd: .ended, .clientCancel: .ended],
        .showing: showingExits,
    ]

    static let reasons: [StepEvent: String] = [
        .stall: "stalled", .cantFind: "cant_find", .notThere: "not_there", .targetLost: "target_lost",
        .timeout: "timeout", .skip: "skipped", .userEnd: "user_ended", .sessionEnd: "session_ended",
        .clientCancel: "ended_by_client", .wrongLimit: "wrong_clicks",
    ]

    public init() {}

    /// Applies an event. Returns true when the state changed.
    @discardableResult
    public mutating func apply(_ e: StepEvent) -> Bool {
        guard let next = StepMachine.table[state]?[e] else { return false }
        state = next
        if next.isTerminal {
            let verified: Bool? = next == .done ? (e == .postcondition) : nil
            outcome = StepOutcome(status: next.rawValue, verified: verified, userReason: StepMachine.reasons[e])
        }
        return true
    }
}

/// The card's buttons. The card renders from this list; each maps to exactly one event.
public enum UserAction: String, Sendable, CaseIterable {
    case done, cantFind = "cant_find", notThere = "not_there", skip, endGuide = "end_guide"

    public var title: String {
        switch self {
        case .done: "Done"
        case .cantFind: "I can't find it"
        case .notThere: "It's not there"
        case .skip: "Skip"
        case .endGuide: "End guide"
        }
    }

    /// Shown directly on the card; the rest sit behind "⋯" (Section 11).
    public var primary: Bool { self == .done || self == .cantFind }

    public var event: StepEvent {
        switch self {
        case .done: .cardDone
        case .cantFind: .cantFind
        case .notThere: .notThere
        case .skip: .skip
        case .endGuide: .userEnd
        }
    }
}
