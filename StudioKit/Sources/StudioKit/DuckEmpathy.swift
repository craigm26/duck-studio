import Foundation
import DuckKit

// Speech-reactive empathy for Microduck Studio (docs/plans/empathy-layer.md).
//
// NO NEW MOTION PATH AND NO NEW `DuckDecision` CASE. An empathy reaction resolves to
// `DuckDecision.skill(name:)` for one of upstream `robotd/emotions/`'s 13 skills, checked against
// the robot's reported `robot.skills`, and flows through the same arbiter, envelope gate and
// latched peer as any other skill.
//
// STOP SITS OUTSIDE THIS FILE. `StopWords` and `StopPath` never import or wait on empathy; any
// Stop, stick touch, or explicit skill bumps `EmpathyCancellationGate`, which drops in-flight
// classifications silently without wedging subsequent turns.
//
// PURE SWIFT, LINUX-TESTABLE. CoreML and any tokenizer wrapper live in a separate Apple-only
// target behind `EmpathyClassifier`.

// MARK: - closed emotion vocabulary

/// Exact upstream `robotd/emotions/` closed set (Pollen #384), plus `.none`.
public enum DuckEmotion: String, CaseIterable, Codable, Equatable, Hashable, Sendable {
    case angry
    case curious
    case defiant
    case devastated
    case excited
    case impatient
    case laugh
    case mmh
    case mock
    case no
    case sad
    case yes
    case yesFast = "yes_fast"
    case none

    public enum Valence: String, Equatable, Hashable, Sendable, Codable {
        case positive, negative, neutral
    }

    /// Used to count opposite-feeling (severe) errors and to guarantee fillers are never negative.
    public var valence: Valence {
        switch self {
        case .excited, .laugh, .yes, .yesFast:
            return .positive
        case .angry, .defiant, .devastated, .impatient, .mock, .no, .sad:
            return .negative
        case .curious, .mmh, .none:
            return .neutral
        }
    }

    /// Benign neutral fillers allowed in `.everyTurn` mode. Negative emotions never appear here.
    public static let benignFillers: [DuckEmotion] = [.mmh, .curious]

    /// Optional practice-duck `DuckSound` cue when an emotion `.wav` bank is absent.
    public var companionSound: DuckSound? {
        switch self {
        case .excited: return .chirp
        case .curious: return .inquire
        case .yesFast: return .greet
        case .devastated: return .alarm
        default: return nil
        }
    }
}

/// Which linear head scores a sentence: `.react` for what the person said, `.say` for companion prose.
public enum EmpathyHead: String, CaseIterable, Codable, Equatable, Hashable, Sendable {
    case react
    case say
}

// MARK: - four-level expressiveness setting

/// Four-level expressiveness setting (Reachy Mini v1.3.0 semantics; empathy-layer.md section 4).
///
/// The threshold applies to `max_{e != .none} P(e)` rather than the winning class, so lowering
/// the threshold makes the duck react more often even when `.none` holds most of the mass.
public enum EmpathyExpressiveness: String, CaseIterable, Codable, Equatable, Hashable, Sendable {
    /// Strong, unambiguous emotions only (threshold 0.80).
    case whenNecessary = "when_necessary"
    /// Default balanced setting (threshold 0.40).
    case whenSure = "when_sure"
    /// Livelier reactions (threshold 0.05).
    case evenWhenUnsure = "even_when_unsure"
    /// Trusts the classifier down to 0.05 and pads remaining neutral turns with benign fillers.
    case everyTurn = "every_turn"

    public static let storageKey = "empathy.expressiveness"
    public static let standard: EmpathyExpressiveness = .whenSure

    public init(stored: String?) {
        self = stored.flatMap(EmpathyExpressiveness.init(rawValue:)) ?? .standard
    }

    public var threshold: Double {
        switch self {
        case .whenNecessary: return 0.80
        case .whenSure: return 0.40
        case .evenWhenUnsure: return 0.05
        case .everyTurn: return 0.05
        }
    }

    public var title: String {
        switch self {
        case .whenNecessary: return "When necessary"
        case .whenSure: return "When sure"
        case .evenWhenUnsure: return "Even when unsure"
        case .everyTurn: return "Every turn"
        }
    }

    public var detail: String {
        switch self {
        case .whenNecessary: return "Reacts only to strong, unmistakable emotions."
        case .whenSure: return "Balanced reactions for clear emotions. The default."
        case .evenWhenUnsure: return "More lively reactions, even on subtle turns."
        case .everyTurn: return "Reacts on clear emotions and uses a calm nod or curious look on neutral turns."
        }
    }

    /// Pick the best non-`.none` emotion clearing `threshold`, or a benign filler when permitted.
    public func select(
        from probabilities: [DuckEmotion: Double],
        allowFiller: Bool = false,
        fillerIndex: Int = 0
    ) -> (emotion: DuckEmotion, probability: Double, usedFiller: Bool) {
        let nonNone = probabilities.filter { $0.key != .none }
        guard let best = nonNone.max(by: { lhs, rhs in
            if lhs.value == rhs.value { return lhs.key.rawValue > rhs.key.rawValue }
            return lhs.value < rhs.value
        }) else {
            return (.none, 0.0, false)
        }
        if best.value >= threshold {
            return (best.key, best.value, false)
        }
        if self == .everyTurn, allowFiller {
            let fillers = DuckEmotion.benignFillers
            let chosen = fillers[abs(fillerIndex) % fillers.count]
            return (chosen, best.value, true)
        }
        return (.none, best.value, false)
    }
}

/// Every user-facing string for speech-reactive empathy controls, kept in StudioKit so
/// `DuckEmpathyTests` reads it and no view invents an untested literal.
public enum EmpathyWords {
    public static let sectionHeading = "Speech reactions"
    public static let pickerTitle = "Expressiveness"
    public static let footer =
        "How often the duck reacts when you talk to it. Stop words and drive commands always run first, and nothing leaves this device."
    public static let talkShortcut = "Talk"
    public static let driveShortcut = "Drive"
}

// MARK: - last-64 token truncation

/// Token windowing helpers matching the Python training & ONNX runtime contract.
public enum EmpathyTokens {
    /// Keep `[CLS, ...last(maxTokens - 2), SEP]` so long turns preserve the emotional punchline.
    public static func truncateLast(_ ids: [Int], maxTokens: Int = 64) -> [Int] {
        guard maxTokens >= 2, ids.count > maxTokens else { return ids }
        let body = ids.dropFirst().dropLast()
        let tail = body.suffix(maxTokens - 2)
        return [ids.first!] + Array(tail) + [ids.last!]
    }
}

// MARK: - monotonic cancellation counter

/// Monotonic generation counter for superseding in-flight emotion classifications.
///
/// Any Stop, stick touch, `PendingPlan`, or explicit `robot.do` skill calls `cancel()`.
/// Classifications started before the bump return `.cancelled` without blocking later turns.
public final class EmpathyCancellationGate: @unchecked Sendable {
    private let lock = NSLock()
    private var value: UInt64 = 0

    public init() {}

    public var generation: UInt64 {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    @discardableResult
    public func cancel() -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        value &+= 1
        return value
    }

    public func isValid(_ snapshot: UInt64) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return value == snapshot
    }
}

// MARK: - evidence & offer bar

/// Measured empathy benchmark row pinned to a checkpoint and date (empathy-layer.md section 6).
public struct EmpathyEvidenceRow: Equatable, Hashable, Sendable, Codable {
    public let id: String
    public let modelVersion: String
    /// "YYYY-MM-DD".
    public let date: String
    public let hostMeasuredOn: String
    public let onnxSizeMB: Double
    public let testRealAccuracy: Double
    public let testRealSevere: Int
    public let microduckAccuracy: Double
    public let microduckSevere: Int
    public let hardSevere: Int
    public let stopPreemptionRate: Double
    public let latencyP50Ms: Double
    public let latencyP95Ms: Double

    public init(
        id: String,
        modelVersion: String,
        date: String,
        hostMeasuredOn: String,
        onnxSizeMB: Double,
        testRealAccuracy: Double,
        testRealSevere: Int,
        microduckAccuracy: Double,
        microduckSevere: Int,
        hardSevere: Int,
        stopPreemptionRate: Double,
        latencyP50Ms: Double,
        latencyP95Ms: Double
    ) {
        self.id = id
        self.modelVersion = modelVersion
        self.date = date
        self.hostMeasuredOn = hostMeasuredOn
        self.onnxSizeMB = onnxSizeMB
        self.testRealAccuracy = testRealAccuracy
        self.testRealSevere = testRealSevere
        self.microduckAccuracy = microduckAccuracy
        self.microduckSevere = microduckSevere
        self.hardSevere = hardSevere
        self.stopPreemptionRate = stopPreemptionRate
        self.latencyP50Ms = latencyP50Ms
        self.latencyP95Ms = latencyP95Ms
    }

    /// Measured Day-0 mapped baseline (`duckbatch/records/e001-reachy-mapped-router`).
    public static let e001ReachyMapped = EmpathyEvidenceRow(
        id: "local.empathy.reachy-mapped",
        modelVersion: "HuggingFaceM4/reachy-gestures@qint8",
        date: "2026-12-04",
        hostMeasuredOn: "ARM64 Cortex-A76 (1 thread)",
        onnxSizeMB: 112.61,
        testRealAccuracy: 0.947,
        testRealSevere: 1,
        microduckAccuracy: 0.980,
        microduckSevere: 0,
        hardSevere: 0,
        stopPreemptionRate: 1.0,
        latencyP50Ms: 8.35,
        latencyP95Ms: 12.13
    )

    /// Measured compact CPU-only student (`duckbatch/records/e002-microduck-minilm-l6`).
    public static let e002MiniLML6CPU = EmpathyEvidenceRow(
        id: "local.empathy.microduck-minilm-l6",
        modelVersion: "e002-minilm-l6-en-5.5k-qint8",
        date: "2026-12-04",
        hostMeasuredOn: "ARM64 Cortex-A76 (1 thread)",
        onnxSizeMB: 21.80,
        testRealAccuracy: 0.865,
        testRealSevere: 4,
        microduckAccuracy: 0.957,
        microduckSevere: 1,
        hardSevere: 8,
        stopPreemptionRate: 1.0,
        latencyP50Ms: 4.30,
        latencyP95Ms: 5.46
    )

    /// Measured native 14-class head on frozen 370k-distilled encoder (`duckbatch/records/e003-microduck-native-head`).
    public static let e003NativeHead = EmpathyEvidenceRow(
        id: "local.empathy.microduck-native-head",
        modelVersion: "e003-multiling-l12-native14-qint8",
        date: "2026-12-04",
        hostMeasuredOn: "ARM64 Cortex-A76 (1 thread)",
        onnxSizeMB: 112.61,
        testRealAccuracy: 0.944,
        testRealSevere: 2,
        microduckAccuracy: 1.000,
        microduckSevere: 0,
        hardSevere: 0,
        stopPreemptionRate: 1.0,
        latencyP50Ms: 8.43,
        latencyP95Ms: 11.48
    )
}

/// Descriptor for an empathy classifier implementation (`StudioEmpathy` CoreML or LAN sidecar).
public struct EmpathyModelInfo: Equatable, Hashable, Sendable, Codable {
    public let id: String
    public let modelVersion: String
    public let label: String
    public let runsOn: RunsOn
    public let maxTokens: Int
    public let evidence: EmpathyEvidenceRow?
    public let terms: TermsRow?

    public init(
        id: String,
        modelVersion: String,
        label: String,
        runsOn: RunsOn,
        maxTokens: Int = 64,
        evidence: EmpathyEvidenceRow? = nil,
        terms: TermsRow? = nil
    ) {
        self.id = id
        self.modelVersion = modelVersion
        self.label = label
        self.runsOn = runsOn
        self.maxTokens = maxTokens
        self.evidence = evidence
        self.terms = terms
    }
}

/// Deterministic offer bar for showing an empathy classifier outside Labs/Measure.
public enum EmpathyOfferRule {
    public struct Verdict: Equatable, Hashable, Sendable {
        public let offered: Bool
        public let reasons: [String]
    }

    public static let minTestRealAccuracy = 0.90
    public static let minMicroduckAccuracy = 0.85
    public static let maxMicroduckSevere = 0
    public static let maxHardSevere = 2
    public static let maxLatencyP95Ms = 50.0

    public static func evaluate(_ info: EmpathyModelInfo) -> Verdict {
        var reasons: [String] = []
        guard let ev = info.evidence else {
            reasons.append("No measured evidence row.")
            return Verdict(offered: false, reasons: reasons)
        }
        guard let terms = info.terms else {
            reasons.append("No terms or licence row.")
            return Verdict(offered: false, reasons: reasons)
        }
        if ev.modelVersion != info.modelVersion {
            reasons.append("Evidence row is for a different model version.")
        }
        if terms.physicalControl == .forbidden || terms.physicalControl == .unknown {
            reasons.append("Terms do not permit physical device use.")
        }
        if ev.stopPreemptionRate < 1.0 {
            reasons.append("Stop preemption below 100%.")
        }
        if ev.testRealAccuracy < minTestRealAccuracy {
            reasons.append("Real-text accuracy below 90%.")
        }
        if ev.microduckAccuracy < minMicroduckAccuracy {
            reasons.append("Microduck suite accuracy below 85%.")
        }
        if ev.microduckSevere > maxMicroduckSevere {
            reasons.append("Microduck suite has opposite-feeling errors.")
        }
        if ev.hardSevere > maxHardSevere {
            reasons.append("Hard-case opposite-feeling errors above 2.")
        }
        if ev.latencyP95Ms >= maxLatencyP95Ms {
            reasons.append("p95 latency at or above 50 ms.")
        }
        return Verdict(offered: reasons.isEmpty, reasons: reasons)
    }
}

// MARK: - classifier protocol & router

public protocol EmpathyClassifier: Sendable {
    var info: EmpathyModelInfo { get }
    func score(_ text: String, head: EmpathyHead) async throws -> [DuckEmotion: Double]
}

/// One closed-set empathy decision, convertible to `DuckDecision.skill(name:)`.
public struct EmpathyResult: Equatable, Hashable, Sendable {
    public enum Preemption: String, Equatable, Hashable, Sendable, Codable {
        case stop
        case command
        case cancelled
        case cooldown
        case unavailableSkill = "unavailable_skill"
    }

    public let emotion: DuckEmotion
    public let probability: Double
    public let companionSound: DuckSound?
    public let preemptedBy: Preemption?
    public let usedFiller: Bool
    public let generation: UInt64

    public init(
        emotion: DuckEmotion,
        probability: Double,
        companionSound: DuckSound? = nil,
        preemptedBy: Preemption? = nil,
        usedFiller: Bool = false,
        generation: UInt64 = 0
    ) {
        self.emotion = emotion
        self.probability = probability
        self.companionSound = companionSound
        self.preemptedBy = preemptedBy
        self.usedFiller = usedFiller
        self.generation = generation
    }

    public var shouldPlay: Bool { preemptedBy == nil && emotion != .none }

    /// Exact `DuckDecision` handed to `BrainRunner` / `ControlArbiter` — never a separate path.
    public var decision: DuckDecision? {
        guard shouldPlay else { return nil }
        return .skill(name: emotion.rawValue)
    }
}

/// Deterministic wrapper around any `EmpathyClassifier`: stop preemption, command preemption,
/// cooldown gating, generation cancellation, expressiveness thresholding, and `robot.skills` filtering.
public actor EmpathyRouter {
    public let classifier: any EmpathyClassifier
    public let gate: EmpathyCancellationGate
    public var expressiveness: EmpathyExpressiveness
    public var cooldownSeconds: Double

    private let now: @Sendable () -> Double
    private var lastPlayedAt: Double?
    private var fillerTurn: Int = 0

    public init(
        classifier: any EmpathyClassifier,
        gate: EmpathyCancellationGate = EmpathyCancellationGate(),
        expressiveness: EmpathyExpressiveness = .standard,
        cooldownSeconds: Double = 2.5,
        now: @escaping @Sendable () -> Double = { ProcessInfo.processInfo.systemUptime }
    ) {
        self.classifier = classifier
        self.gate = gate
        self.expressiveness = expressiveness
        self.cooldownSeconds = cooldownSeconds
        self.now = now
    }

    /// Synchronously invalidates any in-flight classification without awaiting actor isolation,
    /// so `StopPath` never blocks on empathy.
    @discardableResult
    public nonisolated func cancel() -> UInt64 {
        gate.cancel()
    }

    /// Evaluate one finished utterance and return a closed-set `EmpathyResult`.
    ///
    /// - Parameters:
    ///   - text: Full utterance transcript (never split into individual sentences).
    ///   - head: `.react` for what a person said to the duck, `.say` for companion replies.
    ///   - availableSkills: When provided (from `robot.skills`), an emotion missing from the
    ///     daemon's skill list is refused cleanly with `.unavailableSkill`.
    ///   - allowFiller: Permits neutral fillers (`mmh`/`curious`) in `.everyTurn` mode.
    public func decide(
        _ text: String,
        head: EmpathyHead = .react,
        availableSkills: Set<String>? = nil,
        allowFiller: Bool = false
    ) async throws -> EmpathyResult {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let snapshot = gate.generation
        guard !trimmed.isEmpty else {
            return EmpathyResult(emotion: .none, probability: 0, generation: snapshot)
        }

        // 1. Stop words always preempt and bump the cancellation counter.
        let tokens = StopWords.tokens(trimmed)
        if StopWords.containsStop(trimmed) || tokens.contains("halt") {
            let bumped = gate.cancel()
            return EmpathyResult(emotion: .none, probability: 0, preemptedBy: .stop, generation: bumped)
        }

        // 2. Explicit robot commands belong to `DuckOrderMatcher` / `TellRouter`, not empathy.
        if head == .react {
            let skillList = availableSkills.map(Array.init) ?? []
            if DuckOrderMatcher.match(trimmed, skills: skillList) != nil {
                return EmpathyResult(emotion: .none, probability: 0, preemptedBy: .command, generation: snapshot)
            }
        }

        // 3. Cooldown guard prevents back-to-back emotion spam.
        let timestamp = now()
        if let last = lastPlayedAt, timestamp - last < cooldownSeconds {
            return EmpathyResult(emotion: .none, probability: 0, preemptedBy: .cooldown, generation: snapshot)
        }

        // 4. Score the whole turn with the local classifier.
        let probs = try await classifier.score(trimmed, head: head)

        // 5. Drop stale results if Stop / stick / explicit skill bumped the counter mid-flight.
        guard gate.isValid(snapshot) else {
            return EmpathyResult(
                emotion: .none,
                probability: 0,
                preemptedBy: .cancelled,
                generation: gate.generation
            )
        }

        // 6. Apply 4-level expressiveness threshold to `max_{e != .none} P(e)`.
        let selected = expressiveness.select(
            from: probs,
            allowFiller: allowFiller,
            fillerIndex: fillerTurn
        )
        guard selected.emotion != .none else {
            return EmpathyResult(emotion: .none, probability: selected.probability, generation: snapshot)
        }

        // 7. Confirm the connected daemon actually advertises this emotion skill.
        if let skills = availableSkills, !skills.contains(selected.emotion.rawValue) {
            return EmpathyResult(
                emotion: .none,
                probability: selected.probability,
                preemptedBy: .unavailableSkill,
                generation: snapshot
            )
        }

        if selected.usedFiller {
            fillerTurn += 1
        }
        lastPlayedAt = now()

        return EmpathyResult(
            emotion: selected.emotion,
            probability: selected.probability,
            companionSound: selected.usedFiller ? nil : selected.emotion.companionSound,
            preemptedBy: nil,
            usedFiller: selected.usedFiller,
            generation: snapshot
        )
    }
}
