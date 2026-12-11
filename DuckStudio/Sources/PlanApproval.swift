import SwiftUI

// A place for a signed approval step on the practice duck.
//
// This repository builds and runs without one: `PlanApproval.approver` is nil,
// and a practice step waits for Go or counts down, as before.
//
// A build can add an approver through a build overlay (extra sources and a
// package that are not in this repository, see docs/build-overlay.md). With
// one installed and switched on, a practice step never runs by itself. It
// waits for the approver's card, and runs only when the card hands back a
// receipt. The receipt is written to the household log beside the step.
//
// The practice duck only. Nothing here reaches a real duck.

/// What a step waiting for approval is, in words and with who chose it.
struct PlanApprovalRequest: Equatable {
    /// The line the Go card shows.
    let goal: String
    /// The sentence the person said or typed.
    let said: String
    /// What would run, one line per step.
    let steps: [String]
    /// Who read the sentence: `PlannerInfo.id` and its model version.
    let chosenBy: String
    let modelVersion: String
    /// True when a language model chose the step, false for word-for-word rules.
    let chosenByModel: Bool
    let confidence: Double
}

/// What an approver hands back when the person approved.
struct PlanApprovalReceipt: Equatable {
    /// The hash of the exact plan the person approved.
    let planHash: String
    /// The id of the signed approval.
    let approvalId: String

    /// The words the household log keeps beside the step.
    var logWords: String { "approved plan \(planHash.prefix(12)) approval \(approvalId)" }
}

@MainActor
protocol PlanApprover: AnyObject {
    /// Whether practice steps wait for a signed approval. Off until the person turns it on.
    var isOn: Bool { get set }
    /// The row that turns it on and off, with whatever setup it needs.
    func settingsRow() -> AnyView
    /// The card for one waiting step. Calls `done` once: a receipt when the
    /// person approved, nil when they said no or the card was refused.
    func card(for request: PlanApprovalRequest, done: @escaping (PlanApprovalReceipt?) -> Void) -> AnyView
    /// A stop word or a Stop press. An approver that keeps a hold latches it.
    func stop(reason: String)
}

@MainActor
enum PlanApproval {
    /// Nil in this repository's own build.
    static var approver: PlanApprover?

    /// True when practice steps wait for a signed approval.
    static var isOn: Bool { approver?.isOn ?? false }
}
