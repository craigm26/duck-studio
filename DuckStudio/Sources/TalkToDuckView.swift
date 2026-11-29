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

    private let caller: DuckCaller
    private var skills: [String] = []
    private var gate = DuckEnvelopeGate()
    private var started = Date()
    private var exploreGone = false
    private var pending: (said: String, heardBy: PlannerInfo, ask: TalkToDuck.Ask)?
    private var countdown: Task<Void, Never>?
    private var log = HouseLog()
    private var key: Curve25519.Signing.PrivateKey?

    private static let logFile = "house-log.ndjson"
    private static let keys = KeychainSigningKeyStore(service: "com.duckstudio.house-log", account: "ed25519")

    init(caller: DuckCaller) {
        self.caller = caller
        if let raw = UserDefaults.standard.data(forKey: TalkToDuck.allowedKey),
           let saved = try? JSONDecoder().decode(TalkToDuck.Allowed.self, from: raw) {
            allowed = saved
        } else {
            allowed = TalkToDuck.Allowed()
        }
        key = try? Self.keys.loadOrCreateIdentity()
        loadLog()
    }

    private var sounds: [String] { TalkToDuck.soundNames }

    private var phrase: PlannerInfo {
        PlannerInfo(id: TalkToDuck.phraseProvider, modelVersion: TalkToDuck.phraseVersion,
                    label: "Read word for word, on this phone", runsOn: .thisPhone, key: .none,
                    decisionDeadline: .seconds(1))
    }

    /// Ask the duck what it can do, then open a fresh run.
    func start() async {
        if let raw = try? await caller.call("robot.skills", params: nil, timeout: nil) {
            skills = TalkToDuck.skillNames(fromSkillsAnswer: raw)
        }
        newRun()
    }

    func newRun() {
        gate.bind(TalkToDuck.binding(providerId: OnDeviceDecision.providerId, modelVersion: TalkToDuck.phraseVersion,
                                     skills: skills, sounds: sounds))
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
        let heard: (TalkToDuck.Ask, PlannerInfo)
        do {
            if let ask = TalkToDuck.match(said, skills: skills, sounds: sounds) {
                heard = (ask, phrase)
            } else {
                heard = try await model(said)
            }
            try TalkToDuck.check(heard.0, allowed: allowed)
        } catch let refusal as TalkToDuck.Refusal {
            record(said, by: phrase.id, ask: nil, outcome: .refused, rule: nil, answer: refusal.words)
            phase = .said(refusal.words)
            return
        } catch {
            phase = .said(TalkToDuck.Refusal.didNotUnderstand.words)
            return
        }
        judge(said, heard.1, heard.0)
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
        phase = .preview(line: TalkToDuck.preview(ask), needsTap: needsTap)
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
        pending = nil
        phase = .idle
    }

    private func run() async {
        guard let p = pending else { return }
        pending = nil
        phase = .running(TalkToDuck.preview(p.ask))
        let call = TalkToDuck.call(p.ask)
        do {
            let answer = try await caller.call(call.method, params: call.params, timeout: nil)
            if case .explore(true) = p.ask { exploreGone = true }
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
        guard let key else { return }
        let entry = HouseLog.Entry(at: Date(), said: said, heardBy: by, ask: ask?.kindWord ?? "none",
                                   name: ask?.name, verdict: outcome.rawValue, rule: rule, answer: answer)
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
#endif
}

/// The card on Explore my room, nearby. Big words, a text field, a few examples, a Go.
struct TalkToDuckCard: View {
    @ObservedObject var session: TalkToDuckSession
    @State private var text = ""
    @State private var showSwitches = false
    @State private var exported: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(TalkToDuck.title, systemImage: "bubble.left.and.text.bubble.right")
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
                    ForEach(TalkToDuck.examples, id: \.self) { example in
                        Button(example) { text = example; send() }
                            .font(.callout.bold())
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .background(Capsule().fill(Theme.actionYellow))
                            .foregroundStyle(Theme.actionInk)
                            .buttonStyle(.plain)
                    }
                }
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
                HStack {
                    Button(TalkToDuck.cancel) { session.cancel() }.buttonStyle(.bordered)
                    Button(needsTap ? TalkToDuck.go : "\(TalkToDuck.go)…") { Task { await session.go() } }
                        .buttonStyle(.primaryAction)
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
