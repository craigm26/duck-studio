import Foundation

/// Driving the duck with your face: the front TrueDepth camera reads where your head points and two
/// deliberate expressions, and this turns them into the same two thumb sticks a person's hands make.
///
/// BASED ON HEARAURA'S GRAFT ASSIST; THRESHOLDS DIFFER. The mouth and eyebrow thresholds in
/// `Tuning` are this file's own and do not match GraftAssist's, so a number tuned in one app does
/// not carry to the other. Look to aim, raise your eyebrows to say "go", open your mouth wide to
/// say "stop". It is an input for a person who cannot hold a phone and
/// work two sticks at once, and for anyone whose hands are busy with the duck.
///
/// IT MAKES STICKS AND NOTHING ELSE. What leaves this file is a `DuckDrive.Sticks`, so
/// `DuckDrive.twist(for:)` keeps every sign, every per-axis dead zone and every speed cap Pollen's
/// `padd` wrote down, and DriveView's one `onChange(of: sticks)` keeps every takeover rule. There is
/// no second way to move the duck here, only a third pair of thumbs.
///
/// THE RULES, as a pure state machine fed readings with the time they arrived (no clock, no camera,
/// so every rule is a Linux test):
///
/// - NOTHING MOVES UNTIL YOU ASK. Turning it on puts it in `.waiting`, sticks centred. Eyebrows held
///   up for `Tuning.browHold` engage it, and the head pose at that moment becomes "straight ahead",
///   so the duck does not lurch because the phone is propped at an angle.
/// - A WIDE-OPEN MOUTH IS STOP, every time, heard in `Tuning.jawHold`. It answers `.stopAsked`, which
///   the app sends down the one Stop path, and drops back to `.waiting`: driving again is another
///   deliberate eyebrow raise, never a relaxed face.
/// - A FACE THE CAMERA CANNOT SEE STOPS THE DUCK. Lost for `Tuning.lostAfter` centres the sticks and
///   drops to `.waiting`, so a person who turns away, sneezes or puts the phone down is not still
///   steering. On a real duck, centred sticks already end the drive with `robot.stop`.
/// - SMALL HEAD MOVEMENTS DO NOTHING. `Tuning.deadZone` either side of straight ahead is rest, so
///   talking and glancing at the screen do not walk the duck.
/// - A REAL DUCK GETS GENTLER STICKS. Full head travel is `Tuning.realDuckMax` of a stick on a
///   real duck, `Tuning.practiceMax` on the practice duck, because steering with a neck is coarser
///   than with a thumb.
public struct HandsFreeDrive: Equatable, Sendable {

    /// One frame from the face camera, in the person's own terms. The app converts ARKit's anchor
    /// into these; nothing below knows about cameras or coordinate frames.
    public struct Reading: Equatable, Sendable {
        /// Radians. Positive when the person turns their head to THEIR right.
        public let turn: Double
        /// Radians. Positive when the person tips their chin DOWN.
        public let nod: Double
        /// 0...1, how far both brows are raised (ARKit's `browInnerUp`).
        public let browRaise: Double
        /// 0...1, how far the jaw is open (ARKit's `jawOpen`).
        public let jawOpen: Double

        public init(turn: Double, nod: Double, browRaise: Double, jawOpen: Double) {
            self.turn = turn
            self.nod = nod
            self.browRaise = browRaise
            self.jawOpen = jawOpen
        }

        /// Non-finite numbers read as no face, never as a direction.
        var isUsable: Bool {
            turn.isFinite && nod.isFinite && browRaise.isFinite && jawOpen.isFinite
        }
    }

    public enum Phase: String, Equatable, Sendable {
        /// Switched off: the camera is closed.
        case off
        /// Watching for the eyebrow raise. The sticks are centred.
        case waiting
        /// Driving: the head pose is the sticks.
        case driving
    }

    /// Something that happened on this reading that the app must act on.
    public enum Event: Equatable, Sendable {
        /// Eyebrows held: driving starts.
        case engaged
        /// Mouth held wide open: send the one Stop.
        case stopAsked
        /// The face went out of view while driving: the sticks are centred.
        case faceLost
    }

    public struct Output: Equatable, Sendable {
        public let sticks: DuckDrive.Sticks
        public let event: Event?
    }

    /// The thresholds, named so the tests and the app read the same numbers.
    public enum Tuning {
        /// Either side of straight ahead that counts as straight ahead: about 8 degrees.
        public static let deadZone = 0.14
        /// Head travel that is a full stick: about 24 degrees, a comfortable turn.
        public static let fullTilt = 0.42
        /// How far the brows must rise, and for how long, to engage.
        public static let browThreshold = 0.55
        public static let browHold = 0.4
        /// How wide the jaw must open, and for how long, to stop. Short, because a stop
        /// should not wait.
        public static let jawThreshold = 0.55
        public static let jawHold = 0.15
        /// How long a face may be missing before the sticks are centred.
        public static let lostAfter = 0.3
        /// The most of a stick a full head turn gives.
        public static let realDuckMax = 0.5
        public static let practiceMax = 0.8
    }

    public private(set) var phase: Phase = .off
    /// Head pose taken as straight ahead, captured when driving starts.
    private var neutral: (turn: Double, nod: Double) = (0, 0)
    private var browSince: Date?
    private var jawSince: Date?
    private var lastSeen: Date?
    /// The biggest stick a full head turn gives, for this duck.
    private var reach: Double = Tuning.practiceMax

    public init() {}

    public static func == (a: HandsFreeDrive, b: HandsFreeDrive) -> Bool {
        a.phase == b.phase && a.neutral.turn == b.neutral.turn && a.neutral.nod == b.neutral.nod
            && a.browSince == b.browSince && a.jawSince == b.jawSince && a.lastSeen == b.lastSeen
            && a.reach == b.reach
    }

    /// Switch on, for this duck. Starts in `.waiting`: nothing moves until the eyebrows say so.
    public mutating func turnOn(duck: DuckIdentity.Kind) {
        self = HandsFreeDrive()
        phase = .waiting
        reach = duck == .real ? Tuning.realDuckMax : Tuning.practiceMax
    }

    /// Switch off. The sticks the caller holds must go back to centred.
    public mutating func turnOff() {
        self = HandsFreeDrive()
    }

    /// Back to `.waiting` without closing the camera: the app's own Stop came from somewhere else
    /// (the disc, a heard "stop", a takeover), and driving again must be another eyebrow raise.
    public mutating func pause() {
        guard phase != .off else { return }
        phase = .waiting
        browSince = nil
        jawSince = nil
    }

    // MARK: - a head with no face: Vision Pro, and anything else that tracks a head and not a face

    /// "Go", said with a gesture instead of the eyebrows: a pinch on Vision Pro, a tap, a button.
    ///
    /// FOR A SOURCE THAT KNOWS WHERE THE HEAD POINTS AND NOTHING ABOUT THE FACE. Apple Vision Pro
    /// gives an app the head's pose (ARKit's device anchor) but no eyebrows and no jaw, so engaging
    /// is a deliberate gesture and the pose at that moment becomes straight ahead, exactly as the
    /// eyebrows' does. Such a source feeds `read(_:at:)` with `browRaise` and `jawOpen` at zero, so
    /// the face rules never fire, and everything else (dead zone, lost tracking, reach) is shared.
    /// Only from `.waiting`, and only with a usable pose: nil otherwise.
    public mutating func engage(_ reading: Reading, at now: Date) -> Event? {
        guard phase == .waiting, reading.isUsable else { return nil }
        neutral = (reading.turn, reading.nod)
        browSince = nil
        jawSince = nil
        lastSeen = now
        phase = .driving
        return .engaged
    }

    /// "Stop", said with a gesture instead of the mouth. The app sends the one Stop; nil when off.
    public mutating func askStop() -> Event? {
        guard phase != .off else { return nil }
        pause()
        return .stopAsked
    }

    /// Feed one frame: a reading, or nil when no face is tracked. Answers the sticks to drive with
    /// and anything the app must do.
    public mutating func read(_ reading: Reading?, at now: Date) -> Output {
        guard phase != .off else { return Output(sticks: .centred, event: nil) }

        guard let r = reading, r.isUsable else {
            browSince = nil
            jawSince = nil
            // A FACE THAT WAS NEVER SEEN IS NOT LOST, it has not arrived yet.
            guard phase == .driving, let seen = lastSeen,
                  now.timeIntervalSince(seen) >= Tuning.lostAfter else {
                return Output(sticks: .centred, event: nil)
            }
            phase = .waiting
            return Output(sticks: .centred, event: .faceLost)
        }
        lastSeen = now

        // STOP FIRST, IN EVERY PHASE. A wide-open mouth while waiting is still heard, so somebody
        // who is not sure the duck stopped can say it again.
        if r.jawOpen >= Tuning.jawThreshold {
            let since = jawSince ?? now
            jawSince = since
            if now.timeIntervalSince(since) >= Tuning.jawHold {
                jawSince = nil
                browSince = nil
                phase = .waiting
                return Output(sticks: .centred, event: .stopAsked)
            }
            // While the mouth is opening, the duck does not keep walking on the last pose.
            return Output(sticks: .centred, event: nil)
        }
        jawSince = nil

        switch phase {
        case .off:
            return Output(sticks: .centred, event: nil)
        case .waiting:
            guard r.browRaise >= Tuning.browThreshold else {
                browSince = nil
                return Output(sticks: .centred, event: nil)
            }
            let since = browSince ?? now
            browSince = since
            guard now.timeIntervalSince(since) >= Tuning.browHold else {
                return Output(sticks: .centred, event: nil)
            }
            browSince = nil
            neutral = (r.turn, r.nod)
            phase = .driving
            return Output(sticks: .centred, event: .engaged)
        case .driving:
            return Output(sticks: sticks(for: r), event: nil)
        }
    }

    /// The head pose as sticks: turning is the right stick's x, nodding is the left stick's y
    /// (chin down walks forward, chin up backs up). Strafe and the right stick's y stay centred.
    func sticks(for r: Reading) -> DuckDrive.Sticks {
        let turn = Self.shape(r.turn - neutral.turn) * reach
        let walk = Self.shape(r.nod - neutral.nod) * reach
        return DuckDrive.Sticks(left: DuckDrive.Stick(x: 0, y: walk),
                                right: DuckDrive.Stick(x: turn, y: 0))
    }

    /// Radians off straight ahead to a stick, -1...1: zero inside the dead zone, rising evenly to
    /// one at `Tuning.fullTilt`, and held there.
    static func shape(_ radians: Double) -> Double {
        let size = abs(radians)
        guard size > Tuning.deadZone else { return 0 }
        let span = Tuning.fullTilt - Tuning.deadZone
        let amount = min((size - Tuning.deadZone) / span, 1)
        return radians < 0 ? -amount : amount
    }

    // MARK: - the words

    public enum Words {
        public static let chip = "Hands-free"
        public static let chipHint = "Drive with your face. Raise your eyebrows to start, turn your head to steer, tip your chin down to walk, open your mouth wide to stop."
        public static let waiting = "Hands-free is on. Look at the screen and raise your eyebrows to start driving."
        public static let driving = "Driving with your face: turn your head to steer, chin down to walk, chin up to back up. Open your mouth wide to stop."
        public static let stopped = "Stopped. Raise your eyebrows to drive again."
        public static let faceLost = "The camera lost your face, so the duck is standing still. Look at the screen and raise your eyebrows to drive again."
        public static let notOnThisDevice = "Hands-free needs the front TrueDepth camera, the one Face ID uses."
        public static let notOnTheFloor = "Hands-free is off on \"Your floor\": that view is using the camera."

        /// The same lines for a head with no face (Vision Pro): a pinch says go and stop.
        public enum Pinch {
            public static let chipHint = "Drive with your head. Pinch to start, turn your head to steer, look down to walk, pinch again to stop."
            public static let waiting = "Hands-free is on. Look straight ahead and pinch to start driving."
            public static let driving = "Driving with your head: turn to steer, look down to walk, look up to back up. Pinch to stop."
            public static let stopped = "Stopped. Pinch to drive again."
            public static let lost = "Head tracking paused, so the duck is standing still. Pinch to drive again."
        }

        /// How the person says go and stop on this device.
        public enum Cue: Equatable, Sendable {
            /// Eyebrows and mouth, through the TrueDepth camera.
            case face
            /// A pinch or a tap, for a device that tracks the head but not the face.
            case pinch
        }

        /// The status line for a phase and the last event.
        public static func line(_ phase: Phase, after event: Event?, cue: Cue = .face) -> String? {
            switch (phase, event, cue) {
            case (.off, _, _): return nil
            case (.driving, _, .face): return driving
            case (.driving, _, .pinch): return Pinch.driving
            case (.waiting, .stopAsked?, .face): return stopped
            case (.waiting, .stopAsked?, .pinch): return Pinch.stopped
            case (.waiting, .faceLost?, .face): return faceLost
            case (.waiting, .faceLost?, .pinch): return Pinch.lost
            case (.waiting, _, .face): return waiting
            case (.waiting, _, .pinch): return Pinch.waiting
            }
        }
    }
}
