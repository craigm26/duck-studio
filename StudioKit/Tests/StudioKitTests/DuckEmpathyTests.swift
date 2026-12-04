import XCTest
@testable import StudioKit

private struct StubClassifier: EmpathyClassifier {
    let info: EmpathyModelInfo
    let handler: @Sendable (String, EmpathyHead) async throws -> [DuckEmotion: Double]

    init(
        info: EmpathyModelInfo = EmpathyModelInfo(
            id: "stub.empathy",
            modelVersion: "test-1",
            label: "Stub",
            runsOn: .thisPhone
        ),
        handler: @escaping @Sendable (String, EmpathyHead) async throws -> [DuckEmotion: Double]
    ) {
        self.info = info
        self.handler = handler
    }

    func score(_ text: String, head: EmpathyHead) async throws -> [DuckEmotion: Double] {
        try await handler(text, head)
    }
}

private final class AtomicCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func increment() { lock.lock(); count += 1; lock.unlock() }
    var value: Int { lock.lock(); defer { lock.unlock() }; return count }
}

private final class MutableClock: @unchecked Sendable {
    private let lock = NSLock()
    private var t: Double
    init(_ start: Double = 100.0) { self.t = start }
    func now() -> Double { lock.lock(); defer { lock.unlock() }; return t }
    func advance(by dt: Double) { lock.lock(); t += dt; lock.unlock() }
}

final class DuckEmpathyTests: XCTestCase {

    func testClosedVocabularyAndBenignFillersAreNeverNegative() {
        XCTAssertEqual(DuckEmotion.allCases.count, 14)
        XCTAssertTrue(DuckEmotion.allCases.contains(.yesFast))
        XCTAssertEqual(DuckEmotion.yesFast.rawValue, "yes_fast")
        for filler in DuckEmotion.benignFillers {
            XCTAssertEqual(filler.valence, .neutral)
            XCTAssertNotEqual(filler, .none)
        }
        for level in EmpathyExpressiveness.allCases {
            XCTAssertFalse(level.title.isEmpty)
            XCTAssertFalse(level.detail.isEmpty)
        }
        XCTAssertFalse(EmpathyWords.sectionHeading.isEmpty)
        XCTAssertFalse(EmpathyWords.footer.isEmpty)
    }

    func testLast64TruncationKeepsClsSepAndPunchline() {
        let ids = [101] + Array(1...100) + [102]
        let out = EmpathyTokens.truncateLast(ids, maxTokens: 64)
        XCTAssertEqual(out.count, 64)
        XCTAssertEqual(out.first, 101)
        XCTAssertEqual(out.last, 102)
        XCTAssertEqual(Array(out.dropFirst().dropLast()), Array(39...100))
    }

    func testStopWordsPreemptWithoutCallingClassifierAndBumpGate() async throws {
        let calls = AtomicCounter()
        let gate = EmpathyCancellationGate()
        let classifier = StubClassifier { _, _ in
            calls.increment()
            return [.angry: 0.99, .none: 0.01]
        }
        let router = EmpathyRouter(classifier: classifier, gate: gate)

        for stopText in ["STOP!", "freeze right now", "no", "halt"] {
            let before = gate.generation
            let result = try await router.decide(stopText)
            XCTAssertEqual(result.preemptedBy, .stop, "failed on \(stopText)")
            XCTAssertFalse(result.shouldPlay)
            XCTAssertNil(result.decision)
            XCTAssertEqual(gate.generation, before + 1)
        }
        XCTAssertEqual(calls.value, 0)
    }

    func testExplicitCommandsPreemptWithoutCallingClassifier() async throws {
        let calls = AtomicCounter()
        let classifier = StubClassifier { _, _ in
            calls.increment()
            return [.excited: 0.95, .none: 0.05]
        }
        let router = EmpathyRouter(classifier: classifier)
        let result = try await router.decide("sit down", head: .react)
        XCTAssertEqual(result.preemptedBy, .command)
        XCTAssertFalse(result.shouldPlay)
        XCTAssertEqual(calls.value, 0)
    }

    func testCancellationCounterDropsStaleResultWithoutPoisoningNextTurn() async throws {
        let gate = EmpathyCancellationGate()
        let clock = MutableClock(100.0)
        let classifier = StubClassifier { text, _ in
            if text.contains("stale") {
                gate.cancel()
            }
            return [.impatient: 0.91, .none: 0.09]
        }
        let router = EmpathyRouter(classifier: classifier, gate: gate, now: { clock.now() })

        let stale = try await router.decide("stale hurry up")
        XCTAssertEqual(stale.preemptedBy, .cancelled)
        XCTAssertFalse(stale.shouldPlay)

        let fresh = try await router.decide("fresh hurry up")
        XCTAssertNil(fresh.preemptedBy)
        XCTAssertEqual(fresh.emotion, .impatient)
        XCTAssertEqual(fresh.decision, .skill(name: "impatient"))
    }

    func testExpressivenessThresholdUsesBestNonNoneProbability() {
        let probs: [DuckEmotion: Double] = [.none: 0.85, .curious: 0.12, .sad: 0.03]
        XCTAssertEqual(EmpathyExpressiveness.whenNecessary.select(from: probs).emotion, .none)
        XCTAssertEqual(EmpathyExpressiveness.whenSure.select(from: probs).emotion, .none)
        XCTAssertEqual(EmpathyExpressiveness.evenWhenUnsure.select(from: probs).emotion, .curious)
    }

    func testEveryTurnFillerNeverPicksNegativeEmotion() {
        let probs: [DuckEmotion: Double] = [.none: 0.98, .angry: 0.015, .devastated: 0.005]
        for idx in 0..<6 {
            let pick = EmpathyExpressiveness.everyTurn.select(from: probs, allowFiller: true, fillerIndex: idx)
            XCTAssertTrue(pick.usedFiller)
            XCTAssertEqual(pick.emotion.valence, .neutral)
            XCTAssertTrue(DuckEmotion.benignFillers.contains(pick.emotion))
        }
    }

    func testCooldownAndUnavailableSkillsAreEnforced() async throws {
        let clock = MutableClock(50.0)
        let classifier = StubClassifier { _, _ in [.excited: 0.95, .none: 0.05] }
        let router = EmpathyRouter(classifier: classifier, cooldownSeconds: 2.5, now: { clock.now() })

        // Missing from robot.skills -> refused cleanly without arming cooldown.
        let missing = try await router.decide("Great job!", availableSkills: ["sit", "stand"])
        XCTAssertEqual(missing.preemptedBy, .unavailableSkill)
        XCTAssertNil(missing.decision)

        // Present in robot.skills -> plays and starts cooldown.
        let played = try await router.decide("Great job!", availableSkills: ["sit", "excited"])
        XCTAssertTrue(played.shouldPlay)
        XCTAssertEqual(played.decision, .skill(name: "excited"))

        // Inside 2.5 s window -> cooldown preemption.
        clock.advance(by: 1.0)
        let tooSoon = try await router.decide("Amazing!", availableSkills: ["sit", "excited"])
        XCTAssertEqual(tooSoon.preemptedBy, .cooldown)

        // After 2.5 s window -> plays again.
        clock.advance(by: 2.0)
        let ready = try await router.decide("Amazing!", availableSkills: ["sit", "excited"])
        XCTAssertTrue(ready.shouldPlay)
    }

    func testOfferRuleAdmitsE001AndE003AndRefusesCPUOnlyE002() {
        let localTerms = TermsRow(
            providerId: "local.empathy",
            checked: "2026-12-04",
            source: "Apache-2.0 (HuggingFaceM4/reachy-gestures, sentence-transformers/all-MiniLM-L6-v2)",
            physicalControl: .allowed,
            byokInThirdPartyApp: .notApplicable,
            imageRetention: "none — text only, stays on device",
            trainsOnImages: false,
            minimumAge: nil,
            localModelLicence: "Apache-2.0"
        )

        let e001 = EmpathyModelInfo(
            id: EmpathyEvidenceRow.e001ReachyMapped.id,
            modelVersion: EmpathyEvidenceRow.e001ReachyMapped.modelVersion,
            label: "Reachy-mapped (e001)",
            runsOn: .thisPhone,
            evidence: .e001ReachyMapped,
            terms: localTerms
        )
        let e002 = EmpathyModelInfo(
            id: EmpathyEvidenceRow.e002MiniLML6CPU.id,
            modelVersion: EmpathyEvidenceRow.e002MiniLML6CPU.modelVersion,
            label: "MiniLM-L6 CPU student (e002)",
            runsOn: .thisPhone,
            evidence: .e002MiniLML6CPU,
            terms: localTerms
        )
        let e003 = EmpathyModelInfo(
            id: EmpathyEvidenceRow.e003NativeHead.id,
            modelVersion: EmpathyEvidenceRow.e003NativeHead.modelVersion,
            label: "Microduck native 14-class head (e003)",
            runsOn: .thisPhone,
            evidence: .e003NativeHead,
            terms: localTerms
        )

        XCTAssertTrue(EmpathyOfferRule.evaluate(e001).offered)
        XCTAssertTrue(EmpathyOfferRule.evaluate(e003).offered)

        let v2 = EmpathyOfferRule.evaluate(e002)
        XCTAssertFalse(v2.offered)
        XCTAssertGreaterThanOrEqual(v2.reasons.count, 2)
    }

    /// Structural boundary test mirroring `MCPBoundaryTests`: StopPath and core control files
    /// must never import or name `Empathy`, and `DuckEmpathy.swift` must stay CoreML/UI-free.
    func testEmpathyBoundaryAndStopPathIsolation() throws {
        let kit = MCPBoundaryTests.kit
        let empathySrc = try String(contentsOf: kit.appendingPathComponent("DuckEmpathy.swift"), encoding: .utf8)
        let empathyImports = Set(MCPBoundaryTests.imports(empathySrc))
        XCTAssertEqual(empathyImports, ["Foundation", "DuckKit"])

        for name in ["StopPath", "StopWords", "LinePeer", "DuckPeer", "ControlArbiter", "DuckEnvelopeGate"] {
            let text = MCPBoundaryTests.code(
                try String(contentsOf: kit.appendingPathComponent(name + ".swift"), encoding: .utf8)
            )
            XCTAssertFalse(text.contains("Empathy"), "\(name).swift must not reference Empathy")
        }
    }
}
