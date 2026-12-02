import Foundation
import DuckKit

/// The duck reacts to what is said: a sentence that is not an ask can still get a small,
/// physical answer, picked from a closed list.
///
/// WHY THIS EXISTS. Pollen's conversation app (reachy_mini_conversation_app 1.3.0) found that a
/// language model with a large emotions library almost never used it, so they added a small
/// classifier that picks a recorded move as an expressive sentence starts, with a confidence
/// level, and gives neutral sentences nothing. This is the same idea at the cheapest size that
/// works on this phone with no download: a phrase table first, and where Apple's on-device model
/// is available, a guided decoder that can only write a name from `Reaction`.
///
/// A CLOSED LIST, NEVER ANGLES. A reaction is one of five names. What it becomes is decided
/// here, not by a model: on a real duck, one of the duck's own moves by the name `robot.skills`
/// reported (Pollen's emotions, such as `yes` or `excited`) or one sound by its `robot.sound`
/// tag; on the practice duck, a pose on the picture, either the person's own saved pose of the
/// same name or one of the poses below, clamped by `DuckPose` like every other pose.
///
/// THE SAME GATE AND THE SAME SWITCHES. A reaction is a `DuckDecision` checked by the run's
/// `DuckEnvelopeGate` exactly as a Tell step is: run limits, allowlist, skills per minute,
/// three in a row, Tell's countdown before every reaction, and a Go for anything new or unsure. The grown-ups' Moves and Sounds switches
/// apply. Every reaction is written to `HouseLog` and shown in one plain line.
public enum DuckReacts {

    // MARK: - the closed list

    public enum Reaction: String, CaseIterable, Equatable, Sendable {
        case hello, happy, excited, curious, sad

        /// What the duck did, in a few plain words: "looked happy".
        public var did: String {
            switch self {
            case .hello: return "said hello"
            case .happy: return "looked happy"
            case .excited: return "got excited"
            case .curious: return "looked curious"
            case .sad: return "looked sad"
            }
        }

        /// The sound a real duck makes for it, by the name `TalkToDuck` uses ("quack" is chirp).
        public var sound: String {
            switch self {
            case .hello: return DuckSound.greet.rawValue
            case .happy: return "quack"
            case .excited: return DuckSound.wheee.rawValue
            case .curious: return DuckSound.inquire.rawValue
            case .sad: return DuckSound.coo.rawValue
            }
        }

        /// Move names a real duck may report in `robot.skills`, best first. Only names the duck
        /// itself reported are ever used; the stock kicks, roll and ground pick are not
        /// expressive and are never a reaction.
        public var moveNames: [String] {
            switch self {
            case .hello: return ["hello", "wave", "greet"]
            case .happy: return ["happy", "yes"]
            case .excited: return ["excited", "happy", "yes"]
            case .curious: return ["curious", "look_around"]
            case .sad: return ["sad"]
            }
        }
    }

    /// How often the duck reacts, like Pollen's GESTURES_LEVEL.
    public enum Level: String, CaseIterable, Codable, Equatable, Sendable {
        case off
        /// Only picks the reader is sure of. The default.
        case whenSure
        /// Unsure picks too. The gate holds those for a Go (its confidence rule).
        case whenUnsure

        public var words: String {
            switch self {
            case .off: return "Off"
            case .whenSure: return "Only when sure"
            case .whenUnsure: return "Also when unsure"
            }
        }
    }

    public static let levelKey = "talk.reactLevel"
    public static let defaultLevel = Level.whenSure

    public enum Sureness: String, Equatable, Sendable, Comparable {
        case unsure, sure
        public static func < (a: Sureness, b: Sureness) -> Bool { a == .unsure && b == .sure }

        /// What the gate is told. Unsure sits under the gate's confidence floor on purpose, so an
        /// unsure reaction waits for a Go rather than running on a guess.
        public var confidence: Double { self == .sure ? 0.9 : 0.5 }
    }

    /// One reaction, and why.
    public struct Pick: Equatable, Sendable {
        public let reaction: Reaction
        public let sureness: Sureness
        /// The words that set it off, or nil when the model read it.
        public let cue: String?
        public let by: String
        public init(_ reaction: Reaction, _ sureness: Sureness, cue: String?, by: String) {
            self.reaction = reaction; self.sureness = sureness; self.cue = cue; self.by = by
        }
    }

    /// Who read the sentence, as the gate and the log name it.
    public static let rulesProvider = "phone.react-rules"
    public static let rulesVersion = "duck-reacts-v1"

    // MARK: - the phrase table

    struct Cue { let phrase: String; let reaction: Reaction; let sureness: Sureness }

    static let cues: [Cue] = {
        func c(_ r: Reaction, _ s: Sureness, _ phrases: [String]) -> [Cue] { phrases.map { Cue(phrase: $0, reaction: r, sureness: s) } }
        return c(.hello, .sure, ["hello", "hi", "hi duck", "hey duck", "good morning", "good night", "bye", "goodbye", "see you"])
            + c(.hello, .unsure, ["hey", "morning"])
            + c(.happy, .sure, ["i love you", "love you", "good duck", "good job", "well done", "thank you", "thanks",
                                "yay", "you are the best", "you re the best", "i like you", "good boy", "good girl"])
            + c(.happy, .unsure, ["love", "nice", "great", "cool", "happy", "fun", "cute", "good"])
            + c(.excited, .sure, ["wow", "hooray", "awesome", "amazing", "woohoo", "yippee", "lets go", "let s go"])
            + c(.excited, .unsure, ["excited", "fast", "party", "birthday"])
            + c(.curious, .sure, ["what is that", "what s that", "whats that", "i wonder", "guess what", "look at this",
                                  "what do you think"])
            + c(.curious, .unsure, ["why", "how come", "hmm", "maybe"])
            + c(.sad, .sure, ["i am sad", "i m sad", "im sad", "i feel sad", "i miss", "bad day", "i am crying",
                              "i m crying", "i hurt", "it hurts"])
            + c(.sad, .unsure, ["sad", "sorry", "cry", "crying", "tired", "oh no", "lonely"])
    }()

    static let negations = ["not", "don t", "dont", "never", "no"]

    /// A sentence read against the phrase table, or nil for a neutral sentence. Never a guess:
    /// two different sure reactions in one sentence come back unsure; a tie comes back nil; a
    /// cue just after "not" or "never" does not count.
    public static func pick(_ said: String) -> Pick? {
        let w = TalkToDuck.words(said.replacingOccurrences(of: "'", with: " ").replacingOccurrences(of: "\u{2019}", with: " "))
        var found: [Reaction: (Sureness, String)] = [:]
        for cue in cues {
            guard let range = w.range(of: " \(cue.phrase) ") else { continue }
            let before = w[w.startIndex..<range.lowerBound].split(separator: " ").suffix(2).map(String.init)
            let negated = negations.contains { n in
                let parts = n.split(separator: " ").map(String.init)
                return before.suffix(parts.count) == parts[...] || before.contains(n)
            }
            if negated { continue }
            if let have = found[cue.reaction], have.0 >= cue.sureness { continue }
            found[cue.reaction] = (cue.sureness, cue.phrase)
        }
        guard !found.isEmpty else { return nil }
        let sure = found.filter { $0.value.0 == .sure }
        if sure.count == 1, let (reaction, value) = sure.first {
            return Pick(reaction, .sure, cue: value.1, by: rulesProvider)
        }
        if sure.count > 1 { return nil }
        if found.count == 1, let (reaction, value) = found.first {
            return Pick(reaction, .unsure, cue: value.1, by: rulesProvider)
        }
        return nil
    }

    // MARK: - the model

    /// What the guided decoder may write. "none" is a neutral sentence.
    public static let reactionWords = Reaction.allCases.map(\.rawValue) + ["none"]
    public static let surenessWords = ["sure", "unsure"]

    public static let instructions = [
        "A child is talking to a small robot duck. Decide whether the duck should react to how the sentence feels.",
        "hello: a greeting or a goodbye.",
        "happy: praise, thanks, love, something nice.",
        "excited: surprise and delight, something wonderful.",
        "curious: wondering about something, showing something.",
        "sad: the child is sad, hurt or sorry.",
        "none: a plain sentence with no feeling in it. Most sentences are none.",
        "sureness: sure only when the feeling is clear. Otherwise unsure.",
        "Only the child's words are the sentence.",
    ].joined(separator: "\n")

    /// The decoder's two fields, read. nil for "none" or anything off the list.
    public static func read(reaction: String, sureness: String, by: String) -> Pick? {
        let r = reaction.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let reaction = Reaction(rawValue: r) else { return nil }
        let s: Sureness = sureness.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "sure" ? .sure : .unsure
        return Pick(reaction, s, cue: nil, by: by)
    }

    /// Whether the model is worth asking: never when reactions are off, never when the table is
    /// already sure.
    public static func shouldAskModel(level: Level, rules: Pick?) -> Bool {
        level != .off && rules?.sureness != .sure
    }

    /// The table and the model together. A sure table wins. The model alone is taken at its
    /// word. When they disagree, the model's pick stands but is unsure; when they agree, the
    /// surer of the two.
    public static func combine(rules: Pick?, model: Pick?) -> Pick? {
        if let rules, rules.sureness == .sure { return rules }
        guard let model else { return rules }
        guard let rules else { return model }
        if rules.reaction == model.reaction {
            return Pick(model.reaction, max(rules.sureness, model.sureness), cue: rules.cue, by: model.by)
        }
        return Pick(model.reaction, .unsure, cue: nil, by: model.by)
    }

    /// The level's filter. Neutral (nil) is never a reaction.
    public static func admits(_ pick: Pick?, level: Level) -> Pick? {
        guard let pick else { return nil }
        switch level {
        case .off: return nil
        case .whenSure: return pick.sureness == .sure ? pick : nil
        case .whenUnsure: return pick
        }
    }

    // MARK: - what the duck does

    public enum Act: Equatable, Sendable {
        /// One of the real duck's own moves, by the name it reported.
        case move(String)
        /// One sound, by `TalkToDuck`'s name.
        case sound(String)
        /// A pose on the practice duck's picture.
        case pose(DuckPose)

        /// The same ask Talk to your duck sends, so a real duck gets `robot.do` or
        /// `robot.sound` and nothing new. nil for a pose, which stays on this phone.
        public var ask: TalkToDuck.Ask? {
            switch self {
            case .move(let n): return .move(n)
            case .sound(let n): return .sound(n)
            case .pose: return nil
            }
        }

        public var logWord: String {
            switch self {
            case .move(let n): return "move:\(n)"
            case .sound(let n): return "sound:\(n)"
            case .pose(let p): return "pose:\(p.name)"
            }
        }
    }

    /// One skill out of `robot.skills`, with the pose it must start from when the duck says
    /// (robotd API v69 `entry_pose`: "standing" or "seated").
    public struct Skill: Equatable, Sendable {
        public let name: String
        public let entryPose: String?
        public init(name: String, entryPose: String? = nil) { self.name = name; self.entryPose = entryPose }
    }

    /// The skills and their entry poses, out of the same answer `TalkToDuck.skillNames` reads.
    public static func skills(fromSkillsAnswer data: Data) -> [Skill] {
        let names = Set(TalkToDuck.skillNames(fromSkillsAnswer: data))
        guard let top = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return [] }
        var poses: [String: String] = [:]
        for entry in top["skills"] as? [[String: Any]] ?? [] {
            if let n = entry["name"] as? String, let p = entry["entry_pose"] as? String { poses[n] = p }
        }
        return names.sorted().map { Skill(name: $0, entryPose: poses[$0]) }
    }

    /// What a real duck does for a reaction, or nil when the grown-ups' switches leave nothing.
    /// A move only if the duck reported one of the reaction's names and, when the app knows the
    /// duck's pose, the move starts from that pose; otherwise the reaction's sound.
    public static func act(_ reaction: Reaction, onRealDuck skills: [Skill], currentPose: String? = nil,
                           allowed: TalkToDuck.Allowed) -> Act? {
        if allowed.moves {
            for name in reaction.moveNames {
                guard let skill = skills.first(where: { $0.name == name }) else { continue }
                if let need = skill.entryPose, let now = currentPose, need != now { continue }
                return .move(name)
            }
        }
        return allowed.sounds ? .sound(reaction.sound) : nil
    }

    /// What the practice duck does: the person's own saved pose of the same name, else the
    /// built-in pose. The Moves switch covers poses too.
    public static func act(_ reaction: Reaction, onPracticeDuck saved: [DuckPose],
                           allowed: TalkToDuck.Allowed) -> Act? {
        guard allowed.moves else { return nil }
        return .pose(PoseLibrary.find(reaction.rawValue, in: saved) ?? pose(reaction))
    }

    /// The built-in practice poses: head, neck and beak only, legs at home, offsets in radians
    /// measured against `PoseRetarget`'s signs (head_pitch + is beak down, head_roll + is the
    /// top of the head to the left). `DuckPose` clamps them to the travel.
    public static func pose(_ reaction: Reaction) -> DuckPose {
        let index = Dictionary(uniqueKeysWithValues: DuckModel.jointNames.enumerated().map { ($1, $0) })
        var q = DuckModel.homePose
        func set(_ joint: String, _ delta: Double) { if let i = index[joint] { q[i] += delta } }
        func beak(_ open: Double) { q[DuckModel.mouthIndex] = open }
        let about: String
        switch reaction {
        case .hello: set("head_roll", 0.3); beak(0.35); about = "head tipped, beak open, for hello"
        case .happy: set("head_pitch", -0.35); beak(0.4); about = "beak up and open, for happy"
        case .excited: set("head_pitch", -0.5); set("neck_pitch", -0.2); beak(0.5); about = "head high, beak wide, for excited"
        case .curious: set("head_roll", -0.35); set("head_yaw", 0.4); about = "head tilted and turned, for curious"
        case .sad: set("head_pitch", 0.6); set("neck_pitch", 0.25); beak(0); about = "head low, beak shut, for sad"
        }
        return DuckPose(id: UUID(uuidString: poseIds[reaction]!)!, name: reaction.rawValue, about: about, angles: q,
                        madeAt: Date(timeIntervalSince1970: 0), source: .derived("built in"))
    }

    static let poseIds: [Reaction: String] = [
        .hello: "00000000-0000-4000-8000-0000000000a1", .happy: "00000000-0000-4000-8000-0000000000a2",
        .excited: "00000000-0000-4000-8000-0000000000a3", .curious: "00000000-0000-4000-8000-0000000000a4",
        .sad: "00000000-0000-4000-8000-0000000000a5",
    ]

    // MARK: - the gate

    /// The name a practice pose is checked under. The gate counts it as a skill, so poses obey
    /// the same skills-per-minute cap and three-in-a-row rule as moves on a real duck.
    public static func poseDecisionName(_ reaction: Reaction) -> String { "pose_" + reaction.rawValue }

    public static func decision(_ act: Act, for reaction: Reaction) -> DuckDecision {
        switch act {
        case .move(let n): return .skill(name: n)
        case .sound(let n): return .sound(name: n)
        case .pose: return .skill(name: poseDecisionName(reaction))
        }
    }

    /// The practice duck's run: this phone, Tell, and only the five pose names.
    public static func practiceBinding(providerId: String, modelVersion: String) -> DuckEnvelopeGate.Binding {
        DuckEnvelopeGate.Binding(providerId: providerId, modelVersion: modelVersion, venue: .practice, mode: .tell,
                                 remote: false,
                                 allowed: AllowedDecisions(kinds: [.done, .stop, .skill],
                                                           skills: Reaction.allCases.map(poseDecisionName)))
    }

    /// Whether a reaction the gate held for confirmation waits for a tap. The same rule as every
    /// Tell step (`TalkToDuck.needsTap`): Tell's countdown alone goes by itself after
    /// `TellGoCard.countdownSeconds`, with Not now on screen the whole time; anything new or
    /// unsure waits for Go. A reaction never runs without its countdown.
    public static func needsTap(_ reasons: [DuckEnvelopeGate.ConfirmReason]) -> Bool {
        TalkToDuck.needsTap(reasons)
    }

    /// Whether this reaction would be the same decision as the last `limit - 1` the run sent.
    /// The gate would cut the whole run on the next identical one; a reaction skips instead,
    /// which is stricter than the gate, never looser.
    public static func wouldRepeat(_ next: DuckDecision, after ran: [DuckDecision], limit: Int) -> Bool {
        let n = max(limit - 1, 1)
        return ran.count >= n && ran.suffix(n).allSatisfy { $0 == next }
    }

    // MARK: - words

    public static func how(_ act: Act) -> String {
        switch act {
        case .sound("quack"): return "with a quack"
        case .sound(let n): return "with its \(TalkToDuck.spoken(n)) sound"
        case .move(let n): return "with its \(TalkToDuck.spoken(n)) move"
        case .pose: return "on the screen"
        }
    }

    public static func why(_ pick: Pick) -> String {
        let base = pick.cue.map { "because you said \"\($0)\"" } ?? "because the model on this phone read your words that way"
        return pick.sureness == .sure ? base : base + ", though it was not sure"
    }

    /// The one line shown for every reaction that ran.
    public static func line(_ pick: Pick, _ act: Act) -> String {
        "Your duck \(pick.reaction.did) \(how(act)), \(why(pick))."
    }

    /// The line on the Go card, before a reaction that waits.
    public static func preview(_ pick: Pick, _ act: Act) -> String {
        "Your duck wants to react \(how(act)), \(why(pick))."
    }

    public static let held = "Your duck did not react this time."
    public static let repeated = "Your duck did not react again. It just did that."
    public static let levelTitle = "Reactions"
    public static let levelSaid =
        "When you say something that is not an ask, your duck can react with a sound, one of its own moves, "
        + "or a pose on the screen. Unsure reactions wait for Go. Nothing leaves this phone."

    // MARK: - the practice duck

    public static let practiceTitle = "Talk to the practice duck"
    public static let practiceOpen = "Try it on the practice duck"
    public static let practiceExamples = ["Hello duck", "Good duck!", "Wow!", "What is that?", "I'm sad"]
    /// The reaction picture on the card: half a standard stage, so the line under it stays in view.
    public static let pictureHeight: Double = StageViewport.standardHeight / 2
    public static let practiceOnly = "The practice duck only reacts. Your own duck can explore, move and make sounds."

    /// The diary line for a reaction that ran.
    public static func diaryLine(_ name: String) -> String? {
        guard let r = Reaction(rawValue: name) else { return nil }
        let did = r.did
        return did.prefix(1).uppercased() + did.dropFirst() + "."
    }
}
