import SwiftUI
import Crypto
import DuckEvidence
import StudioKit
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Talk to your duck: one sentence, one step, over the connection the map screen already holds.
///
/// The kit (`TalkToDuck`, `HouseLog`, `DuckEnvelopeGate`) decides every word, every check and
/// every record. This runs the model, keeps the session's state and talks to the duck.
@MainActor
final class TalkToDuckSession: ObservableObject {

    enum Phase: Equatable {
        case idle
        case thinking
        /// About to run. A countdown goes by itself; `needsTap` waits for Go.
        case preview(line: String, needsTap: Bool)
        case running(String)
        case said(String)
        case over
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var diary: [String] = []
    @Published var allowed: TalkToDuck.Allowed {
        didSet { if let data = try? JSONEncoder().encode(allowed) { UserDefaults.standard.set(data, forKey: TalkToDuck.allowedKey) } }
    }
    /// How often the duck reacts to a sentence that is not an ask (`DuckReacts.Level`).
    @Published var reactLevel: DuckReacts.Level {
        didSet { UserDefaults.standard.set(reactLevel.rawValue, forKey: DuckReacts.levelKey) }
    }
    /// The practice duck's pose for its last reaction, drawn on the card. Nil on a real duck.
    @Published private(set) var reactionPose: DuckPose?

    /// Nil is the practice duck: nothing is sent anywhere, and reactions are poses on the picture.
    private let caller: DuckCaller?
    var isPractice: Bool { caller == nil }
    private var skills: [String] = []
    private var skillList: [DuckReacts.Skill] = []
    private var savedPoses: [DuckPose] = []
    /// Every decision that ran this run, newest last, so a reaction can skip before a repeat
    /// would make the gate cut the run.
    private var ran: [DuckDecision] = []
    private var pendingReaction: (said: String, heardBy: PlannerInfo, pick: DuckReacts.Pick, act: DuckReacts.Act)?
    /// The gate's answer for a reaction it passed, kept while the step waits for a signed
    /// approval (`PlanApproval`). Nil for a reaction the gate itself held for Go.
    private var passedCheck: DuckEnvelopeGate.DecisionCheck?
    /// The signed approval for the waiting step, once the person gave it.
    private var receipt: PlanApprovalReceipt?
    private var gate = DuckEnvelopeGate()
    private var started = Date()
    private var exploreGone = false
    private var pending: (said: String, heardBy: PlannerInfo, ask: TalkToDuck.Ask)?
    private var countdown: Task<Void, Never>?
    private var log = HouseLog()
    private var key: Curve25519.Signing.PrivateKey?

    private static let logFile = "house-log.ndjson"
    private static let keys = KeychainSigningKeyStore(service: "com.duckstudio.house-log", account: "ed25519")

    init(caller: DuckCaller?, poses: [DuckPose] = []) {
        self.caller = caller
        self.savedPoses = poses
        reactLevel = UserDefaults.standard.string(forKey: DuckReacts.levelKey).flatMap(DuckReacts.Level.init(rawValue:))
            ?? DuckReacts.defaultLevel
        if let raw = UserDefaults.standard.data(forKey: TalkToDuck.allowedKey),
           let saved = try? JSONDecoder().decode(TalkToDuck.Allowed.self, from: raw) {
            allowed = saved
        } else {
            allowed = TalkToDuck.Allowed()
        }
        key = try? Self.keys.loadOrCreateIdentity()
        loadLog()
    }

    private var sounds: [String] { isPractice ? [] : TalkToDuck.soundNames }

    private var reactRules: PlannerInfo {
        PlannerInfo(id: DuckReacts.rulesProvider, modelVersion: DuckReacts.rulesVersion,
                    label: "Read word for word, on this phone", runsOn: .thisPhone, key: .none,
                    decisionDeadline: .seconds(1))
    }

    private var phrase: PlannerInfo {
        PlannerInfo(id: TalkToDuck.phraseProvider, modelVersion: TalkToDuck.phraseVersion,
                    label: "Read word for word, on this phone", runsOn: .thisPhone, key: .none,
                    decisionDeadline: .seconds(1))
    }

    /// Ask the duck what it can do, then open a fresh run.
    func start() async {
        if let caller, let raw = try? await caller.call("robot.skills", params: nil, timeout: nil) {
            skills = TalkToDuck.skillNames(fromSkillsAnswer: raw)
            skillList = DuckReacts.skills(fromSkillsAnswer: raw)
        }
        newRun()
    }

    func newRun() {
        if isPractice {
            gate.bind(DuckReacts.practiceBinding(providerId: OnDeviceDecision.providerId, modelVersion: DuckReacts.rulesVersion))
        } else {
            gate.bind(TalkToDuck.binding(providerId: OnDeviceDecision.providerId, modelVersion: TalkToDuck.phraseVersion,
                                         skills: skills, sounds: sounds))
        }
        ran = []
        started = Date()
        exploreGone = false
        phase = .idle
    }

    private var t: Double { Date().timeIntervalSince(started) }

    // MARK: - a sentence

    func say(_ text: String) async {
        let said = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !said.isEmpty, phase != .thinking, phase != .over else { return }
        phase = .thinking
        // An ask read exactly comes first, as before. On the practice duck it is refused in words.
        if let ask = TalkToDuck.match(said, skills: skills, sounds: sounds) ?? (isPractice ? TalkToDuck.match(said, skills: [], sounds: ["quack"]) : nil) {
            if isPractice {
                record(said, by: phrase.id, ask: nil, outcome: .refused, rule: nil, answer: DuckReacts.practiceOnly)
                phase = .said(DuckReacts.practiceOnly)
                return
            }
            hear(said, ask, phrase)
            return
        }
        // Then a clear feeling, read word for word: a reaction, with no model.
        let rules = DuckReacts.pick(said)
        if let pick = DuckReacts.admits(rules, level: reactLevel), pick.sureness == .sure {
            react(said, pick); return
        }
        // Then the model for an ask (a real duck only), then for a reaction.
        if !isPractice {
            do {
                let heard = try await model(said)
                hear(said, heard.0, heard.1)
                return
            } catch let refusal as TalkToDuck.Refusal where refusal != .didNotUnderstand {
                record(said, by: phrase.id, ask: nil, outcome: .refused, rule: nil, answer: refusal.words)
                phase = .said(refusal.words)
                return
            } catch {}
        }
        var pick = rules
        if DuckReacts.shouldAskModel(level: reactLevel, rules: rules) {
            pick = DuckReacts.combine(rules: rules, model: await reactionModel(said))
        }
        if let pick = DuckReacts.admits(pick, level: reactLevel) { react(said, pick); return }
        let words = isPractice ? DuckReacts.practiceOnly : TalkToDuck.Refusal.didNotUnderstand.words
        record(said, by: phrase.id, ask: nil, outcome: .refused, rule: nil, answer: words)
        phase = .said(words)
    }

    private func hear(_ said: String, _ ask: TalkToDuck.Ask, _ by: PlannerInfo) {
        do {
            try TalkToDuck.check(ask, allowed: allowed)
        } catch let refusal as TalkToDuck.Refusal {
            record(said, by: by.id, ask: nil, outcome: .refused, rule: nil, answer: refusal.words)
            phase = .said(refusal.words)
            return
        } catch {
            phase = .said(TalkToDuck.Refusal.didNotUnderstand.words)
            return
        }
        judge(said, by, ask)
    }

    private func reactionModel(_ said: String) async -> DuckReacts.Pick? {
#if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, *), case .available = SystemLanguageModel.default.availability {
            let session = LanguageModelSession(instructions: DuckReacts.instructions)
            guard let out = try? await session.respond(to: said, generating: ReactChoice.self).content else { return nil }
            return DuckReacts.read(reaction: out.reaction, sureness: out.sureness, by: OnDeviceDecision.providerId)
        }
#endif
        return nil
    }

    // MARK: - a reaction

    /// A reaction goes through the same gate, switches and log as an ask. It never ends the run
    /// by repeating itself: it skips first.
    private func react(_ said: String, _ pick: DuckReacts.Pick) {
        let act = isPractice
            ? DuckReacts.act(pick.reaction, onPracticeDuck: savedPoses, allowed: allowed)
            : DuckReacts.act(pick.reaction, onRealDuck: skillList, allowed: allowed)
        let by = pick.by == DuckReacts.rulesProvider ? reactRules
            : PlannerInfo.appleOnDevice(system: ProcessInfo.processInfo.operatingSystemVersionString)
        guard let act else {
            recordReaction(said, by: by.id, pick: pick, act: nil, outcome: .refused, rule: nil)
            phase = .said(DuckReacts.held)
            return
        }
        let decision = DuckReacts.decision(act, for: pick.reaction)
        if DuckReacts.wouldRepeat(decision, after: ran, limit: gate.limits.maxIdenticalInARow) {
            recordReaction(said, by: by.id, pick: pick, act: act, outcome: .held, rule: "repeat")
            phase = .said(DuckReacts.repeated)
            return
        }
        let decided = Decided(decision: decision, why: said, confidence: pick.sureness.confidence, provider: by, latency: .zero)
        do {
            let check = try gate.check(decided, at: t)
            if check.verdict == .held, check.rule == .confirm {
                // Tell's countdown, like every Tell step: Not now stays on screen, and anything
                // new or unsure waits for Go.
                pendingReaction = (said, by, pick, act)
                countDown(DuckReacts.preview(pick, act), needsTap: DuckReacts.needsTap(check.confirmations))
                return
            }
            if approvalWanted, check.verdict == .pass || check.verdict == .clamped {
                // The gate passed it, and the person asked to approve every practice step.
                pendingReaction = (said, by, pick, act)
                passedCheck = check
                countDown(DuckReacts.preview(pick, act), needsTap: true)
                return
            }
            settle(check, said: said, by: by, pick: pick, act: act)
        } catch {
            phase = .said(DuckReacts.held)
        }
    }

    // MARK: - a signed approval (the practice duck only)

    /// True when a practice step waits for the approver's card instead of Go or the countdown.
    var approvalWanted: Bool { isPractice && PlanApproval.isOn }

    /// The waiting step, for the approver's card. Nil when nothing waits or approval is off.
    var approvalRequest: PlanApprovalRequest? {
        guard approvalWanted, case .preview(let line, _) = phase, let r = pendingReaction else { return nil }
        return PlanApprovalRequest(goal: line, said: r.said, steps: [DuckReacts.line(r.pick, r.act)],
                                   chosenBy: r.heardBy.id, modelVersion: r.heardBy.modelVersion,
                                   chosenByModel: r.pick.by != DuckReacts.rulesProvider,
                                   confidence: r.pick.sureness.confidence)
    }

    /// The approver's card answered. A receipt runs the step; nil cancels it.
    func approved(_ given: PlanApprovalReceipt?) async {
        guard let given else { cancel(); return }
        receipt = given
        await go()
    }

    private func settle(_ check: DuckEnvelopeGate.DecisionCheck, said: String, by: PlannerInfo,
                        pick: DuckReacts.Pick, act: DuckReacts.Act) {
        switch check.verdict {
        case .pass, .clamped:
            Task { await runReaction(said, by: by, pick: pick, act: act, decision: check.decision) }
        case .held:
            recordReaction(said, by: by.id, pick: pick, act: act, outcome: .held, rule: check.rule?.rawValue)
            phase = .said(DuckReacts.held)
        case .cut, .invalid, .slowed:
            recordReaction(said, by: by.id, pick: pick, act: act, outcome: .cut, rule: check.rule?.rawValue)
            phase = .over
        }
    }

    private func runReaction(_ said: String, by: PlannerInfo, pick: DuckReacts.Pick, act: DuckReacts.Act,
                             decision: DuckDecision) async {
        ran.append(decision)
        let line = DuckReacts.line(pick, act)
        if case .pose(let pose) = act {
            reactionPose = pose
            recordReaction(said, by: by.id, pick: pick, act: act, outcome: .ran, rule: nil)
            phase = .said(line)
            return
        }
        guard let caller, let ask = act.ask else { return }
        phase = .running(DuckReacts.preview(pick, act))
        let call = TalkToDuck.call(ask)
        do {
            let answer = try await caller.call(call.method, params: call.params, timeout: nil)
            recordReaction(said, by: by.id, pick: pick, act: act, outcome: .ran, rule: nil,
                           answer: String(decoding: answer.prefix(300), as: UTF8.self))
            // The robot may still say not now; its own words win over ours.
            let result = TalkToDuck.result(ask, answer: answer)
            phase = .said(result.hasPrefix("Your duck said not now") ? result : line)
        } catch {
            recordReaction(said, by: by.id, pick: pick, act: act, outcome: .failed, rule: nil, answer: "\(error)")
            phase = .said((error as? NearbyDuck.CallError)?.message ?? "Your duck didn't answer.")
        }
    }

    private func model(_ said: String) async throws -> (TalkToDuck.Ask, PlannerInfo) {
#if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, *), case .available = SystemLanguageModel.default.availability {
            let session = LanguageModelSession(instructions: TalkToDuck.instructions(skills: skills, sounds: sounds))
            let out = try await session.respond(to: said, generating: TalkChoice.self).content
            let ask = try TalkToDuck.read(action: out.action, name: out.name, skills: skills, sounds: sounds)
            return (ask, .appleOnDevice(system: ProcessInfo.processInfo.operatingSystemVersionString))
        }
#endif
        throw TalkToDuck.Refusal.didNotUnderstand
    }

    // MARK: - the gate

    private func judge(_ said: String, _ by: PlannerInfo, _ ask: TalkToDuck.Ask) {
        pending = (said, by, ask)
        guard let decision = TalkToDuck.decision(ask) else {
            if case .explore(true) = ask {
                show(ask, needsTap: TalkToDuck.needsTap(exploreOnAlreadyGoneThisSession: exploreGone))
            } else {
                Task { await run() }
            }
            return
        }
        do {
            let check = try gate.check(Decided(decision: decision, why: said, provider: by, latency: .zero), at: t)
            switch check.verdict {
            case .pass, .clamped:
                Task { await run() }
            case .held where check.rule == .confirm:
                show(ask, needsTap: TalkToDuck.needsTap(check.confirmations))
            case .held:
                record(said, by: by.id, ask: ask, outcome: .held, rule: check.rule?.rawValue, answer: nil)
                phase = .said("Not right now. Try something else.")
            case .cut, .invalid, .slowed:
                record(said, by: by.id, ask: ask, outcome: .cut, rule: check.rule?.rawValue, answer: nil)
                phase = .over
            }
        } catch {
            phase = .said(TalkToDuck.Refusal.didNotUnderstand.words)
        }
    }

    private func show(_ ask: TalkToDuck.Ask, needsTap: Bool) {
        countDown(TalkToDuck.preview(ask), needsTap: needsTap)
    }

    /// The Go card: a countdown that goes by itself, or a wait for Go.
    private func countDown(_ line: String, needsTap: Bool) {
        // With a signed approval asked for, nothing goes by itself.
        let needsTap = needsTap || (approvalWanted && pendingReaction != nil)
        phase = .preview(line: line, needsTap: needsTap)
        countdown?.cancel()
        guard !needsTap else { return }
        countdown = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(TellGoCard.countdownSeconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await self?.go()
        }
    }

    func go() async {
        countdown?.cancel()
        // A practice step that waits for a signed approval runs only with its receipt.
        if approvalWanted, pendingReaction != nil, receipt == nil { return }
        if let r = pendingReaction, case .preview = phase {
            pendingReaction = nil
            if let check = passedCheck {
                passedCheck = nil
                settle(check, said: r.said, by: r.heardBy, pick: r.pick, act: r.act)
                return
            }
            let decided = Decided(decision: DuckReacts.decision(r.act, for: r.pick.reaction), why: r.said,
                                  confidence: r.pick.sureness.confidence, provider: r.heardBy, latency: .zero)
            guard let check = try? gate.confirm(decided, at: t) else { phase = .said(DuckReacts.held); return }
            settle(check, said: r.said, by: r.heardBy, pick: r.pick, act: r.act)
            return
        }
        guard let p = pending, case .preview = phase else { return }
        if let decision = TalkToDuck.decision(p.ask) {
            let check = try? gate.confirm(Decided(decision: decision, why: p.said, provider: p.heardBy, latency: .zero), at: t)
            guard let check, check.verdict == .pass || check.verdict == .clamped else {
                record(p.said, by: p.heardBy.id, ask: p.ask, outcome: .cut, rule: check?.rule?.rawValue, answer: nil)
                phase = .over
                return
            }
        }
        await run()
    }

    func cancel() {
        countdown?.cancel()
        if let p = pending { record(p.said, by: p.heardBy.id, ask: p.ask, outcome: .cancelled, rule: nil, answer: nil) }
        if let r = pendingReaction {
            recordReaction(r.said, by: r.heardBy.id, pick: r.pick, act: r.act, outcome: .cancelled, rule: nil)
        }
        pending = nil
        pendingReaction = nil
        passedCheck = nil
        receipt = nil
        phase = .idle
    }

    private func run() async {
        guard let p = pending else { return }
        pending = nil
        phase = .running(TalkToDuck.preview(p.ask))
        let call = TalkToDuck.call(p.ask)
        guard let caller else { phase = .said(DuckReacts.practiceOnly); return }
        do {
            let answer = try await caller.call(call.method, params: call.params, timeout: nil)
            if case .explore(true) = p.ask { exploreGone = true }
            if let d = TalkToDuck.decision(p.ask) { ran.append(d) }
            let line = TalkToDuck.result(p.ask, answer: answer)
            record(p.said, by: p.heardBy.id, ask: p.ask, outcome: .ran, rule: nil,
                   answer: String(decoding: answer.prefix(300), as: UTF8.self))
            phase = .said(line)
        } catch {
            record(p.said, by: p.heardBy.id, ask: p.ask, outcome: .failed, rule: nil, answer: "\(error)")
            phase = .said((error as? NearbyDuck.CallError)?.message ?? "Your duck didn't answer.")
        }
    }

    // MARK: - the household log

    private var logURL: URL? {
        try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent(Self.logFile)
    }

    private func loadLog() {
        guard let key, let url = logURL, let data = try? Data(contentsOf: url) else { return }
        let records = data.split(separator: 0x0A).compactMap { try? CanonicalJSONParser.parse(String(decoding: $0, as: UTF8.self)) }
        if let restored = HouseLog(records: records, publicKey: key.publicKey) {
            log = restored
            diary = Array(records.compactMap(HouseLog.diaryLine).suffix(20))
        }
    }

    private func record(_ said: String, by: String, ask: TalkToDuck.Ask?, outcome: TalkToDuck.Outcome,
                        rule: String?, answer: String?) {
        write(HouseLog.Entry(at: Date(), said: said, heardBy: by, ask: ask?.kindWord ?? "none",
                             name: ask?.name, verdict: outcome.rawValue, rule: rule, answer: answer))
    }

    /// A reaction's line in the log: ask "react", the reaction's name, and what the duck did.
    private func recordReaction(_ said: String, by: String, pick: DuckReacts.Pick, act: DuckReacts.Act?,
                                outcome: TalkToDuck.Outcome, rule: String?, answer: String? = nil) {
        // A signed approval is written beside the step it approved, once.
        let signed = outcome == .ran ? receipt?.logWords : nil
        receipt = nil
        let did = [act?.logWord, pick.sureness.rawValue, answer, signed].compactMap { $0 }.joined(separator: " ")
        write(HouseLog.Entry(at: Date(), said: said, heardBy: by, ask: "react", name: pick.reaction.rawValue,
                             verdict: outcome.rawValue, rule: rule, answer: did))
    }

    private func write(_ entry: HouseLog.Entry) {
        guard let key else { return }
        guard let signed = try? log.append(entry, key: key) else { return }
        if let line = HouseLog.diaryLine(signed) { diary = Array((diary + [line]).suffix(20)) }
        if let url = logURL { try? log.ndjson().write(to: url, options: .atomic) }
    }

    /// The log and its public key, for a grown-up to keep or hand on.
    func exportLog() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
        let file = dir.appendingPathComponent("duck-house-log.ndjson")
        try log.ndjson().write(to: file, options: .atomic)
        if let key {
            let pub = dir.appendingPathComponent("duck-house-log.public-key.txt")
            try Data(("kid \(DuckSigning.kid(for: key.publicKey))\ned25519 "
                      + key.publicKey.rawRepresentation.base64EncodedString() + "\n").utf8).write(to: pub, options: .atomic)
        }
        return file
    }

#if canImport(FoundationModels)
    @available(iOS 26.0, macOS 26.0, *)
    @Generable
    struct TalkChoice {
        // ENFORCED AT DECODE, AND READ AGAIN BY THE KIT for this duck's own names.
        @Guide(description: "Exactly one action from the instructions.", .anyOf(TalkToDuck.actionWords))
        var action: String
        @Guide(description: "For move or sound: the name from the instructions. Otherwise none.", .anyOf(DuckDecider.nameWords))
        var name: String
    }

    @available(iOS 26.0, macOS 26.0, *)
    @Generable
    struct ReactChoice {
        // ENFORCED AT DECODE, AND READ AGAIN BY THE KIT: a name from the closed list, or none.
        @Guide(description: "Exactly one reaction from the instructions, or none.", .anyOf(DuckReacts.reactionWords))
        var reaction: String
        @Guide(description: "sure or unsure.", .anyOf(DuckReacts.surenessWords))
        var sureness: String
    }
#endif
}

/// The card on Explore my room, nearby. Big words, a text field, a few examples, a Go.
struct TalkToDuckCard: View {
    @ObservedObject var session: TalkToDuckSession
    @State private var text = ""
    @State private var showSwitches = false
    @State private var exported: URL?
    @State private var orbit = OrbitState()

    private var examples: [String] { session.isPractice ? DuckReacts.practiceExamples : TalkToDuck.examples }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(session.isPractice ? DuckReacts.practiceTitle : TalkToDuck.title,
                  systemImage: "bubble.left.and.text.bubble.right")
                .font(.title3.bold()).foregroundStyle(Theme.textPrimary)
            HStack {
                TextField(TalkToDuck.field, text: $text)
                    .font(.title3)
                    .submitLabel(.go)
                    .onSubmit(send)
                    .padding(12)
                    .background(Theme.surfaceElevated, in: RoundedRectangle(cornerRadius: 12))
                Button(action: send) {
                    Image(systemName: "arrow.up.circle.fill").font(.system(size: 36))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.actionPrimary)
                .disabled(text.isEmpty)
                .accessibilityLabel("Tell the duck")
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(examples, id: \.self) { example in
                        Button(example) { text = example; send() }
                            .font(.callout.bold())
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .background(Capsule().fill(Theme.actionYellow))
                            .foregroundStyle(Theme.actionInk)
                            .buttonStyle(.plain)
                    }
                }
            }
            if let pose = session.reactionPose {
                // The practice duck's reaction, on the picture. The line under it says what and why.
                DuckStage(pose: StagePose(jointAngles: pose.angles, root: StagePose.home.root),
                          environment: .bareFloor, orbit: $orbit)
                    .frame(height: CGFloat(DuckReacts.pictureHeight))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .accessibilityLabel(pose.about.isEmpty ? pose.name : pose.about)
            }
            phaseView
            if !session.diary.isEmpty {
                Text("Today").font(.footnote.bold()).foregroundStyle(Theme.textSecondary)
                ForEach(Array(session.diary.suffix(5).enumerated()), id: \.offset) { _, line in
                    Label(line, systemImage: "checkmark.circle").font(.footnote).foregroundStyle(Theme.textSecondary)
                }
            }
            DisclosureGroup("For grown-ups", isExpanded: $showSwitches) {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("Exploring", isOn: $session.allowed.explore)
                    Toggle("Moves", isOn: $session.allowed.moves)
                    Toggle("Sounds", isOn: $session.allowed.sounds)
                    Picker(DuckReacts.levelTitle, selection: $session.reactLevel) {
                        ForEach(DuckReacts.Level.allCases, id: \.self) { Text($0.words).tag($0) }
                    }
                    Text(DuckReacts.levelSaid).font(.caption).foregroundStyle(Theme.textSecondary)
                    if session.isPractice, let approver = PlanApproval.approver { approver.settingsRow() }
                    Text("Everything here stays on this phone. Each step is written to a signed log that only this phone holds.")
                        .font(.caption).foregroundStyle(Theme.textSecondary)
                    Button("Export the log") { exported = try? session.exportLog() }.font(.footnote)
                    if let exported {
                        ShareLink(item: exported) { Label("Share the log", systemImage: "square.and.arrow.up") }.font(.footnote)
                    }
                }
                .padding(.top, 6)
            }
            .font(.footnote)
        }
        .padding(16)
        .background(Theme.surfacePrimary, in: RoundedRectangle(cornerRadius: 20))
        .task { await session.start() }
    }

    @ViewBuilder private var phaseView: some View {
        switch session.phase {
        case .idle:
            EmptyView()
        case .thinking:
            ProgressView(TalkToDuck.thinking)
        case .preview(let line, let needsTap):
            VStack(spacing: 10) {
                Text(line).font(.title2.bold()).foregroundStyle(Theme.textPrimary).multilineTextAlignment(.center)
                if let request = session.approvalRequest, let approver = PlanApproval.approver {
                    approver.card(for: request) { receipt in Task { await session.approved(receipt) } }
                } else {
                HStack {
                    Button(TalkToDuck.cancel) { session.cancel() }.buttonStyle(.bordered)
                    Button(needsTap ? TalkToDuck.go : "\(TalkToDuck.go)…") { Task { await session.go() } }
                        .buttonStyle(.primaryAction)
                }
                }
            }
            .frame(maxWidth: .infinity)
        case .running(let line):
            ProgressView(line)
        case .said(let line):
            Text(line).font(.title3.bold()).foregroundStyle(Theme.textPrimary)
        case .over:
            VStack(spacing: 8) {
                Text(TalkToDuck.runOver).font(.callout).foregroundStyle(Theme.textSecondary)
                Button(TalkToDuck.playAgain) { session.newRun() }.buttonStyle(.primaryAction)
            }
        }
    }

    private func send() {
        let said = text
        text = ""
        Task { await session.say(said) }
    }
}
