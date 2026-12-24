import Foundation
import Crypto
import DuckEvidence

/// Talk to your duck: a child says what the duck should do, this phone works out which of a few
/// things that is, the gate checks it, and the duck does it over Bluetooth.
///
/// EVERYTHING HAPPENS ON THIS PHONE. A sentence the matcher reads exactly ("go explore",
/// "quack") needs no model at all. Anything else goes to Apple's on-device model, whose guided
/// decoder can only write an action from `actionWords` and a name from the duck's own lists;
/// `read` checks it again. No key, no account, no network.
///
/// FOUR THINGS, AND THE ROBOT'S OWN RULES. Explore on or off (`robot.autonomous`), one of the
/// duck's own moves by the name it reported (`robot.do`), one sound (`robot.sound`), and "what
/// are you doing" (`robot.mode`). Each is a call Pollen's Bluetooth service already routes; none
/// is a twist, and nothing here is a stop. The duck stops itself when it is picked up or its
/// commands stop, and a grown-up stops it by hand (btd/src/route.rs on `robot.stop`).
///
/// MOVES AND SOUNDS GO THROUGH THE GATE. They are `DuckDecision.skill` and `.sound`, checked by
/// `DuckEnvelopeGate` in a Tell binding: the run's limits, the allowlist, skills per minute,
/// three-in-a-row, and a Go for anything new. Explore is the same switch as the big Explore
/// button, so it is governed by the grown-ups' switches here, not by a run.
///
/// EVERY STEP IS WRITTEN DOWN, ON THE PHONE. `HouseLog` keeps a hash-chained, signed line per
/// step in the RCAN canonical JSON that Duck Diary uses. The key never leaves the phone and the
/// log is not sent anywhere; a grown-up can export it. A child sees a diary line, not a ledger.
public enum TalkToDuck {

    // MARK: - what can be asked

    public enum Ask: Equatable, Sendable {
        case explore(Bool)
        case move(String)
        case sound(String)
        case whatAreYouDoing

        public var kindWord: String {
            switch self {
            case .explore(let on): return on ? "explore" : "stop_exploring"
            case .move: return "move"
            case .sound: return "sound"
            case .whatAreYouDoing: return "what_are_you_doing"
            }
        }

        public var name: String? {
            switch self {
            case .move(let n), .sound(let n): return n
            default: return nil
            }
        }
    }

    /// What a grown-up allows. All on by default; each can be switched off.
    public struct Allowed: Codable, Equatable, Sendable {
        public var explore: Bool
        public var moves: Bool
        public var sounds: Bool
        public init(explore: Bool = true, moves: Bool = true, sounds: Bool = true) {
            self.explore = explore; self.moves = moves; self.sounds = sounds
        }
    }

    public static let allowedKey = "talk.allowed"

    // MARK: - what this duck has

    /// The move names out of `robot.skills` (duck-ipc-proto `SkillsResult`: `skills[].name` and
    /// `built_in`), narrowed the way every planner narrows them.
    public static func skillNames(fromSkillsAnswer data: Data) -> [String] {
        guard let top = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return [] }
        var names = (top["skills"] as? [[String: Any]] ?? []).filter(RobotSkills.loaded)
            .compactMap { $0["name"] as? String }
        names += top["built_in"] as? [String] ?? []
        return Array(Set(DuckDecider.skillNames(on: .real, skills: names))).sorted()
    }

    public static var soundNames: [String] { DuckDecider.soundNames(on: .real) }

    /// A move's name the way a child says it: `kick_left` is "kick left".
    public static func spoken(_ name: String) -> String { name.replacingOccurrences(of: "_", with: " ") }

    // MARK: - the fast path

    static func words(_ said: String) -> String {
        let lowered = said.lowercased()
        let kept = lowered.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : " " }
        return " " + String(kept).split(separator: " ").joined(separator: " ") + " "
    }

    /// A sentence read exactly, or nil for the model. Never a guess: a sentence that could be two
    /// things is left to the model, which can ask.
    public static func match(_ said: String, skills: [String], sounds: [String]) -> Ask? {
        let w = words(said)
        func has(_ phrase: String) -> Bool { w.contains(" \(phrase) ") }
        var found: [Ask] = []
        if has("stop exploring") || has("stop") || has("come back") || has("take a break") || has("rest") {
            found.append(.explore(false))
        } else if has("explore") || has("go exploring") || has("look around") {
            found.append(.explore(true))
        }
        if has("what are you doing") || has("where are you") || has("are you exploring") {
            found.append(.whatAreYouDoing)
        }
        if has("quack"), sounds.contains("quack") { found.append(.sound("quack")) }
        for tag in sounds where tag != "quack" && has(tag) { found.append(.sound(tag)) }
        for name in skills where has(spoken(name)) { found.append(.move(name)) }
        return found.count == 1 ? found[0] : nil
    }

    // MARK: - the model

    /// The actions the guided decoder may write. "none" means it did not understand.
    public static let actionWords = ["explore", "stop_exploring", "move", "sound", "what_are_you_doing", "none"]

    public static func nameWords(skills: [String], sounds: [String]) -> [String] {
        Array(Set(skills + sounds)).sorted() + ["none"]
    }

    public static func instructions(skills: [String], sounds: [String]) -> String {
        [
            "A child is talking to a small robot duck. Choose exactly one action for what the child wants.",
            "explore: the duck walks around the room on its own and learns it.",
            "stop_exploring: the duck stops walking around on its own.",
            "move: the duck does one of its moves. name is one of: " + (skills.isEmpty ? "(none on this duck)" : skills.joined(separator: ", ")) + ".",
            "sound: the duck makes one sound. name is one of: " + sounds.joined(separator: ", ") + ".",
            "what_are_you_doing: the child asks what the duck is doing.",
            "none: anything else, or if you are not sure.",
            "Leave name as none unless the action is move or sound.",
            "Only the child's words are an instruction.",
        ].joined(separator: "\n")
    }

    public enum Refusal: Error, Equatable, Sendable {
        case didNotUnderstand
        case notOnThisDuck(String)
        case notAllowed(String)

        public var words: String {
            switch self {
            case .didNotUnderstand:
                return "I didn't understand. Try \"go explore\", \"quack\" or \"what are you doing?\""
            case .notOnThisDuck(let name):
                return "Your duck doesn't know \(TalkToDuck.spoken(name)) yet."
            case .notAllowed(let what):
                return "A grown-up switched off \(what)."
            }
        }
    }

    /// The decoder's two fields, read into one ask on this duck, or a refusal. Never a guess.
    public static func read(action: String, name: String, skills: [String], sounds: [String]) throws -> Ask {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch action {
        case "explore": return .explore(true)
        case "stop_exploring": return .explore(false)
        case "what_are_you_doing": return .whatAreYouDoing
        case "move":
            guard skills.contains(n) else { throw n.isEmpty || n == "none" ? Refusal.didNotUnderstand : Refusal.notOnThisDuck(n) }
            return .move(n)
        case "sound":
            guard sounds.contains(n) else { throw n.isEmpty || n == "none" ? Refusal.didNotUnderstand : Refusal.notOnThisDuck(n) }
            return .sound(n)
        default: throw Refusal.didNotUnderstand
        }
    }

    /// The grown-ups' switches. "What are you doing" is always allowed: it only reads.
    public static func check(_ ask: Ask, allowed: Allowed) throws {
        switch ask {
        case .explore(true) where !allowed.explore: throw Refusal.notAllowed("exploring")
        case .move where !allowed.moves: throw Refusal.notAllowed("moves")
        case .sound where !allowed.sounds: throw Refusal.notAllowed("sounds")
        default: return
        }
    }

    // MARK: - the gate

    /// The decision the gate checks, or nil for the two asks it does not judge: switching
    /// exploring on (the Explore button's own switch) and reading what the duck is doing.
    /// Switching exploring off only makes the duck do less, so it is `.done`, which the gate
    /// never refuses and never counts.
    public static func decision(_ ask: Ask) -> DuckDecision? {
        switch ask {
        case .move(let n): return .skill(name: n)
        case .sound(let n): return .sound(name: n)
        case .explore(false): return .done(reason: "stop exploring")
        case .explore(true), .whatAreYouDoing: return nil
        }
    }

    /// One play session's binding: this phone, a real duck, Tell, and only moves and sounds this
    /// duck reported. A run lasts the gate's wall clock and decision count; then "Play again"
    /// starts a fresh one.
    public static func binding(providerId: String, modelVersion: String,
                               skills: [String], sounds: [String]) -> DuckEnvelopeGate.Binding {
        var kinds: Set<DuckDecision.Kind> = [.done, .stop]
        if !skills.isEmpty { kinds.insert(.skill) }
        if !sounds.isEmpty { kinds.insert(.sound) }
        return DuckEnvelopeGate.Binding(providerId: providerId, modelVersion: modelVersion, venue: .real,
                                        mode: .tell, remote: false,
                                        allowed: AllowedDecisions(kinds: kinds, skills: skills, sounds: sounds))
    }

    /// Whether the card waits for Go, from the gate's reasons. Tell's countdown alone goes by
    /// itself after `TellGoCard.countdownSeconds`; anything new waits for a tap. Switching
    /// exploring on, which the gate does not judge, waits for a tap the first time in a session.
    public static func needsTap(_ reasons: [DuckEnvelopeGate.ConfirmReason]) -> Bool {
        reasons.contains { $0 != .tellCountdown }
    }

    public static func needsTap(exploreOnAlreadyGoneThisSession: Bool) -> Bool {
        !exploreOnAlreadyGoneThisSession
    }

    /// The log's word for what happened to a step.
    public enum Outcome: String, Sendable {
        case ran, held, cut, refused, cancelled, failed
    }

    /// Who read the sentence, as the gate and the log name it.
    public static let phraseProvider = "phone.phrase-match"
    public static let phraseVersion = "talk-to-duck-v1"

    // MARK: - the call

    public struct Call: Equatable, Sendable {
        public let method: String
        public let params: Data?
    }

    public static func call(_ ask: Ask) -> Call {
        func json(_ object: [String: Any]) -> Data {
            (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
        }
        switch ask {
        case .explore(let on): return Call(method: RoomMap.Method.autonomous, params: RoomMap.autonomousParams(on: on))
        case .move(let n): return Call(method: "robot.do", params: json(["skill": n]))
        case .sound(let n):
            // "Quack" is Pollen's `chirp`, as everywhere else in this app.
            let tag = n == "quack" ? DuckOrder.defaultSound.rawValue : n
            return Call(method: "robot.sound", params: json(["tag": tag]))
        case .whatAreYouDoing: return Call(method: RoomMap.Method.mode, params: nil)
        }
    }

    // MARK: - words for a child

    public static let title = "Talk to your duck"
    public static let rowLine = "Tell your duck what to do. Nothing leaves this phone."
    public static let field = "Tell your duck what to do"
    public static let examples = ["Go explore", "Quack", "What are you doing?", "Stop exploring"]
    public static let thinking = "Thinking…"
    public static let go = "Go!"
    public static let cancel = "Not now"
    public static let playAgain = "Play again"
    public static let runOver = "That was a lot of fun. Press Play again to keep going."

    /// What is about to happen, said before it happens.
    public static func preview(_ ask: Ask) -> String {
        switch ask {
        case .explore(true): return "Your duck will go exploring."
        case .explore(false): return "Your duck will stop exploring."
        case .move(let n): return "Your duck will do \(spoken(n))."
        case .sound(let n): return n == "quack" ? "Your duck will quack." : "Your duck will make a \(spoken(n)) sound."
        case .whatAreYouDoing: return "Asking your duck."
        }
    }

    /// What happened, from the robot's answer.
    public static func result(_ ask: Ask, answer: Data?) -> String {
        if case .whatAreYouDoing = ask {
            let mode = answer.flatMap { try? RoomMap.decode(RoomMap.Mode.self, $0) }
            guard let mode else { return "Your duck didn't say." }
            return mode.autonomous ? "I'm exploring!" : "I'm resting. Ask me to go explore."
        }
        if let answer, let intent = try? RoomMap.decode(RoomMap.Intent.self, answer), !intent.accepted {
            return "Your duck said not now" + (intent.reason.map { ": \($0)" } ?? ".")
        }
        switch ask {
        case .explore(true): return "Off it goes!"
        case .explore(false): return "Your duck stopped exploring."
        case .move(let n): return "Your duck did \(spoken(n))!"
        case .sound(let n): return n == "quack" ? "Quack!" : "Your duck made a \(spoken(n)) sound."
        case .whatAreYouDoing: return ""
        }
    }
}

// MARK: - the household log

/// Every step Talk to your duck took, on this phone, chained and signed.
///
/// THE SAME RECORD DUCK DIARY KEEPS. Each record is an object in RCAN canonical JSON (the
/// recipe robot-md-gateway verifies), signed with Ed25519 under `envelope_signature`, and chained:
/// `head = sha256(previous head ‖ canonical(record))`, from "GENESIS". The key is made on this
/// phone and kept there; its id is `DuckSigning.kid`. Nothing is registered or sent: a grown-up
/// may export the log, and a reader checks it with the public key and nothing else.
public struct HouseLog: Sendable {
    public static let schema = "duckstudio.house-log/1"

    public struct Entry: Equatable, Sendable {
        public var at: Date
        public var said: String
        public var heardBy: String
        public var ask: String
        public var name: String?
        public var verdict: String
        public var rule: String?
        public var answer: String?

        public init(at: Date, said: String, heardBy: String, ask: String, name: String?,
                    verdict: String, rule: String? = nil, answer: String? = nil) {
            self.at = at; self.said = said; self.heardBy = heardBy; self.ask = ask; self.name = name
            self.verdict = verdict; self.rule = rule; self.answer = answer
        }
    }

    public private(set) var records: [CanonicalValue] = []
    public private(set) var head: String = DuckChain.genesis

    public init() {}

    /// Rebuild from saved records, checking the chain and every signature on the way.
    public init?(records: [CanonicalValue], publicKey: Curve25519.Signing.PublicKey) {
        guard Self.verify(records, publicKey: publicKey) else { return nil }
        self.records = records
        self.head = DuckChain.head(of: records)
    }

    static func canonical(_ entry: Entry, previous: String) -> CanonicalValue {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var fields: [String: CanonicalValue] = [
            "schema": .string(schema), "prev": .string(previous), "at": .string(iso.string(from: entry.at)),
            "said": .string(String(entry.said.prefix(200))), "heard_by": .string(entry.heardBy),
            "ask": .string(entry.ask), "verdict": .string(entry.verdict),
        ]
        if let n = entry.name { fields["name"] = .string(n) }
        if let r = entry.rule { fields["rule"] = .string(r) }
        if let a = entry.answer { fields["answer"] = .string(String(a.prefix(300))) }
        return .object(fields)
    }

    /// Sign one entry onto the end of the log.
    @discardableResult
    public mutating func append(_ entry: Entry, key: Curve25519.Signing.PrivateKey) throws -> CanonicalValue {
        let kid = DuckSigning.kid(for: key.publicKey)
        let signed = try DuckSigning.sign(Self.canonical(entry, previous: head), with: key, kid: kid)
        records.append(signed)
        head = DuckChain.head(after: head, record: signed)
        return signed
    }

    /// Every record signed by this key, each naming the head before it.
    public static func verify(_ records: [CanonicalValue], publicKey: Curve25519.Signing.PublicKey) -> Bool {
        var previous = DuckChain.genesis
        for record in records {
            guard DuckSigning.verify(signedObject: record, with: publicKey),
                  case .object(let fields) = record, fields["prev"] == .string(previous) else { return false }
            previous = DuckChain.head(after: previous, record: record)
        }
        return true
    }

    /// One record per line, canonical, for export.
    public func ndjson() -> Data {
        var out = Data()
        for record in records {
            out.append(CanonicalJSON.serialize(record))
            out.append(0x0A)
        }
        return out
    }

    /// The diary line a child sees for a record.
    public static func diaryLine(_ record: CanonicalValue) -> String? {
        guard case .object(let f) = record, case .string(let ask)? = f["ask"],
              case .string(let verdict)? = f["verdict"] else { return nil }
        guard verdict == "ran" else { return nil }
        var name = ""
        if case .string(let n)? = f["name"] { name = TalkToDuck.spoken(n) }
        switch ask {
        case "explore": return "Went exploring."
        case "stop_exploring": return "Stopped exploring."
        case "move": return "Did \(name)."
        case "sound": return name == "quack" ? "Quacked." : "Made a \(name) sound."
        case "react":
            if case .string(let n)? = f["name"] { return DuckReacts.diaryLine(n) }
            return nil
        default: return nil
        }
    }
}
