import Foundation
import DuckKit

/// The play modes, in the order the web page lists them.
public enum PlayMode: String, CaseIterable, Equatable, Sendable, Identifiable {
    case help, spot, plan, posehand, safe, laser, ball, talk, race

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .help: return "Controls help"
        case .spot: return "Send to a spot"
        case .plan: return "Plan, then Go"
        case .posehand: return "Pose with your hands"
        case .safe: return "Safe area"
        case .laser: return "Laser pointer"
        case .ball: return "Ball"
        case .talk: return "Talk to the duck"
        case .race: return "Race track"
        }
    }

    public var symbol: String {
        switch self {
        case .help: return "questionmark.circle"
        case .spot: return "mappin.and.ellipse"
        case .plan: return "point.topleft.down.to.point.bottomright.curvepath"
        case .posehand: return "hand.raised"
        case .safe: return "square.dashed"
        case .laser: return "light.max"
        case .ball: return "soccerball"
        case .talk: return "bubble.left"
        case .race: return "flag.checkered"
        }
    }

    /// How to use it, for the device and the venue it is on. `tap` is "Tap" on
    /// a phone and "Click" on a Mac.
    public func hint(tap: String, ar: Bool) -> String {
        let floor = ar ? "your floor" : "the floor"
        switch self {
        case .help:
            return "Pick a mode, then \(tap.lowercased()) \(floor). Use the stick to walk and turn the duck."
        case .spot:
            return "\(tap) a spot on \(floor). The duck walks there."
        case .plan:
            return "\(tap) \(floor) to plan a walk. A see-through duck shows the plan. Press Go to run it."
        case .posehand:
            return ar
                ? "Turn, tilt and raise \(DeviceWords.current.the): the ghost's head and neck follow. Keep saves it as a pose."
                : "Drag in the picture to turn and nod the ghost head. Switch to Neck and tilt to lift the neck and tilt the head. Keep saves it as a pose."
        case .safe:
            return "\(tap) three or more corners on \(floor), then Close. The duck stops at the edge."
        case .laser:
            return ar
                ? "Hold your finger on \(floor) and move it. The duck chases the dot."
                : "Hold down on \(floor) and drag. The duck chases the dot."
        case .ball:
            return "\(tap) \(floor) to put the ball there, or press Drop to put it in front of the left foot. Kick walks up to it if it has to, then kicks."
        case .talk:
            return "Type or say a sentence. If it has a clear feeling in it, the duck reacts with its head after a 3 second countdown you can cancel."
        case .race:
            return "\(tap) three or more gates in order, then Start. Drive through every gate and back to the first for a lap."
        }
    }
}

/// Every sentence the Play screen shows that is not a caption built in
/// `PlaySession`. Tested in `PlayTests`, so no screen types its own.
public enum PlayWords {
    public static let title = "Play"
    public static let modeHeading = "Mode"
    public static let captionsHeading = "What the duck is doing"
    public static let clear = "Clear"
    public static let drop = "Drop"
    public static let keep = "Keep"
    public static let turnAndNod = "Turn and nod"
    public static let neckAndTilt = "Neck and tilt"
    public static let send = "Say it"
    public static let field = "Say something to the duck"
    public static let listen = "Listen"
    public static let pictureLabel = "The practice duck, with the play markers on the floor"
    public static let stickHint = "Walks and turns the practice duck."
    /// The real-duck step on Plan, then Go: shown, and off, with the reason.
    public static let realDuckButton = "Send to your duck"
    public static let realDuckReason =
        "Only the practice duck moves here. The app has no walk-to-a-spot step for a real duck yet."
    public static let placeFirst = "Tap your floor to put the duck down."
    public static let noFloor = "No floor found there yet. Move the phone slowly over the floor and try again."
    public static let practiceNote =
        "The practice duck moves at the measured walk, 0.106 m/s, and turns at 0.34 rad/s, as in Fetch and Follow me. It is not a physics run."
    public static let hintHeading = "How to play"

    /// The Lab grid's cell name for this screen.
    public static let labCell = "Play"

    public static func tapVerb(_ device: DeviceWords) -> String { device == .mac ? "Click" : "Tap" }

    // Talk to the duck: the captions around `TalkToDuckSession`'s own lines.
    public static let listening = "Listening. Say one sentence."
    public static func hearing(_ s: String) -> String { "Hearing: \"\(s)\"" }
    public static func heard(_ s: String) -> String { "Heard: \"\(s)\"" }
    public static func typed(_ s: String) -> String { "You said: \"\(s)\"" }
    public static let reactionsOff = "Reactions are off. Turn them on to see the duck react."
    public static let cancelled = "Cancelled. The duck did not react."
    public static let go = "Go"
    public static let cancel = "Cancel"
    /// The visible countdown before a reaction, one caption a second.
    public static func countdown(_ left: Int, _ line: String) -> String { "In \(left): \(line)" }
    public static func waitsForGo(_ line: String) -> String { "\(line) Press Go to let it." }
    public static let examplesHeading = "Try one"

    // Pose with your hands.
    public static let handPoseName = "Hand pose"
    public static let handPoseAbout = "made with your hands in Play"
    public static func kept(_ name: String) -> String { "Kept \"\(name)\" in your poses." }
    public static let notKept = "The pose could not be saved on this device."

    // Placing the duck.
    public static let onTheStage = "The practice duck is on the stage. Pick a mode."
    public static let onYourFloor = "The duck is on your floor. Pick a mode."
    public static let reset = "Put the duck back"
}

/// Play's state and rules: duckbench `site/playmodes.js` without the DOM.
///
/// THE SCREEN ONLY DRAWS AND FORWARDS. A tap on the floor, the Confirm button,
/// the stick and the clock come in here; what to draw (`markers`, `ghost`) and
/// what to say (`captions`) come out. Talking and saving a pose need things the
/// kit does not hold (the microphone, the pose folder), so those come back to
/// the screen as an `Action` and their outcome comes in again as a caption.
public struct PlaySession: Equatable, Sendable {

    /// Something only the screen can do.
    public enum Action: Equatable, Sendable {
        case none
        /// Talk mode: listen for one sentence (or show the text box).
        case listen
        /// Pose mode: keep these fifteen angles in the pose library.
        case keepPose([Double])
    }

    /// A move the duck is doing in place: a kick clip or a held pose.
    public struct Doing: Equatable, Sendable {
        public enum Kind: Equatable, Sendable {
            case kick(Play.Foot)
            case pose([Double])
        }
        public let kind: Kind
        public let name: String
        public let started: Double
        public let duration: Double
        public var kicked = false

        /// A held pose's fifteen angles `t` seconds in: in, hold, out, as the
        /// web's pose track does. Nil for a kick, which the screen plays as a clip.
        public func poseAngles(at t: Double, ramp: Double = 0.4) -> [Double]? {
            guard case .pose(let angles) = kind else { return nil }
            let w = t < ramp ? t / ramp : (t > duration - ramp ? max(duration - t, 0) / ramp : 1)
            return zip(DuckModel.homePose, angles).map { $0 + ($1 - $0) * min(max(w, 0), 1) }
        }
    }

    public struct Plan: Equatable, Sendable {
        public let from: Play.Pose
        public let to: Play.Point
        public let duration: Double
        public let started: Double
    }

    public struct Ball: Equatable, Sendable {
        public var position: Play.Point
        public var velocity: Play.Point = .zero
    }

    /// The ghost duck for this frame.
    public struct Ghost: Equatable, Sendable {
        public let pose: Play.Pose
        /// Walking (draw the gait) or holding these angles.
        public let walking: Bool
        public let angles: [Double]?
    }

    /// One thing to draw on the floor.
    public enum Marker: Equatable, Sendable {
        public enum Ink: String, Equatable, Sendable { case spot, plan, safe, safeHit, laser, race, raceNext }
        case ring(Play.Point, radius: Double, ink: Ink)
        case line(Play.Point, Play.Point, ink: Ink)
        case dot(Play.Point, ink: Ink)
    }

    public static let tick = 1.0 / 50.0
    public static let captionKeep = 20
    /// A held reaction pose: in, hold, out, as the web's pose track.
    public static let poseSeconds = 2.0

    public let speed: Play.Speed
    public let capabilities: DuckSoccer.Capabilities
    public private(set) var mode: PlayMode = .spot
    public private(set) var duck = Play.Pose()
    public private(set) var command = Play.Command.zero
    public private(set) var now = 0.0
    public private(set) var captions: [String] = []
    public private(set) var state: Play.DuckState?

    public private(set) var spot: Play.Point?
    public private(set) var plan: Plan?
    public private(set) var safePoints: [Play.Point] = []
    public private(set) var safeClosed = false
    public private(set) var safeBlocked: Play.Blocked?
    public private(set) var laser: Play.Point?
    public private(set) var laserOn = false
    public private(set) var gates: [Play.Point] = []
    public private(set) var race: Play.Race?
    public private(set) var ball: Ball?
    public private(set) var doing: Doing?
    public private(set) var hand = Play.HandInputs()
    public private(set) var handAngles: [Double]?

    private var stick = Play.Command.zero
    private var approach: PlayApproach?
    private enum Purpose: Equatable, Sendable { case spot, plan, lineUp(Play.Foot) }
    private var purpose: Purpose?
    private var accumulator = 0.0

    public init(capabilities: DuckSoccer.Capabilities = .measured) {
        self.capabilities = capabilities
        self.speed = .of(capabilities)
    }

    // MARK: - captions

    public var lastCaption: String? { captions.last }

    /// Add a caption line. The screen uses this for what only it knows: what
    /// was heard, a reaction's line, a pose kept or not.
    public mutating func say(_ text: String) {
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else { return }
        captions.append(line)
        if captions.count > Self.captionKeep { captions.removeFirst(captions.count - Self.captionKeep) }
    }

    // MARK: - modes

    public mutating func setMode(_ next: PlayMode, tap: String = "Tap", ar: Bool = false) {
        guard next != mode else { return }
        if mode == .laser { laserOn = false }
        if mode == .plan { plan = nil }
        mode = next
        if next == .posehand { hand = Play.HandInputs(); handAngles = nil }
        say("Mode: \(next.label). \(next.hint(tap: tap, ar: ar))")
    }

    /// The Confirm button's label in this mode, or nil to hide it.
    /// `reacting` is Talk's countdown, which the screen holds.
    public func confirmLabel(reacting: Bool = false) -> String? {
        if reacting { return "Cancel" }
        switch mode {
        case .plan: return plan == nil ? nil : "Go"
        case .posehand: return PlayWords.keep
        case .safe: return safeClosed ? nil : "Close"
        case .ball: return "Kick"
        case .race: return race == nil ? "Start" : nil
        default: return nil
        }
    }

    /// The whole cheat sheet, for Controls help.
    public static func cheatSheet(tap: String) -> [String] {
        [
            "Controls",
            "Pick a mode from the list. \(tap) the floor to do it.",
            "The button beside the list confirms: Go, Close, Kick, Start, Keep, Cancel.",
            "The stick walks and turns the duck. Clear empties the mode.",
            "Every change is written here as a caption.",
        ]
    }

    // MARK: - the main action

    /// A tap on the floor, at a floor point, or nil when the tap found no floor.
    public mutating func tap(at point: Play.Point?, tapWord: String = "Tap") -> Action {
        switch mode {
        case .help:
            say(Self.cheatSheet(tap: tapWord).joined(separator: " "))
        case .spot:
            guard let pt = point else { say("Point at the floor to pick a spot."); return .none }
            spot = pt
            startApproach(to: pt, purpose: .spot)
            say("Walking to the spot, \(cm((pt - duck.point).length)) cm away.")
        case .plan:
            guard let pt = point else { say("Point at the floor to plan a walk."); return .none }
            plan = Plan(from: duck, to: pt, duration: Play.ghostWalkTime(from: duck, to: pt, speed: speed),
                        started: now)
            say("Planned: walk \(cm((pt - duck.point).length)) cm. The see-through duck shows it. Go runs it.")
        case .posehand:
            return keepHandPose()
        case .safe:
            if safeClosed {
                safePoints = []; safeClosed = false; safeBlocked = nil
                say("Safe area cleared. Add corners for a new one.")
            }
            guard let pt = point else { say("Point at the floor to add a corner."); return .none }
            safePoints.append(pt)
            let n = safePoints.count
            say(n < 3 ? "Corner \(n). Add \(3 - n) more, then close." : "Corner \(n). Close the area when you are done.")
        case .laser:
            laserHold(at: point)
        case .ball:
            let at = point ?? Play.kickBallSpot(duck, foot: .left)
            ball = Ball(position: at)
            say(point != nil ? "Ball placed. Kick walks the duck up to it and kicks."
                             : "Ball placed in front of the left foot. Kick!")
        case .talk:
            return .listen
        case .race:
            if race != nil {
                gates = []; race = nil
                say("Track cleared. Add gates for a new one.")
            }
            guard let pt = point else { say("Point at the floor to add a gate."); return .none }
            gates.append(pt)
            let n = gates.count
            say(n < 3 ? "Gate \(n). Add \(3 - n) more, then start." : "Gate \(n). Start when you are done.")
        }
        return .none
    }

    /// Drop the ball in front of the left foot (the Drop button).
    public mutating func dropBall() { _ = tap(at: nil) }

    /// Laser: a finger held on the floor moves the dot; the duck chases it.
    public mutating func laserHold(at point: Play.Point?) {
        guard mode == .laser, let point else { return }
        laser = point
        if !laserOn { laserOn = true; say("Laser on. The duck is chasing the dot.") }
    }

    public mutating func laserRelease() {
        guard laserOn else { return }
        laserOn = false
        say("Laser off.")
    }

    /// The second action: Go, Close, Kick, Start, Keep.
    public mutating func confirm() -> Action {
        switch mode {
        case .plan:
            guard let pl = plan else { say("Nothing planned yet. Point at the floor first."); return .none }
            plan = nil
            spot = pl.to
            startApproach(to: pl.to, purpose: .plan)
            say("Go: the duck is walking the plan.")
        case .posehand:
            return keepHandPose()
        case .safe:
            guard safePoints.count >= 3 else { say("A safe area needs at least 3 corners."); return .none }
            safeClosed = true
            say("Safe area closed, \(safePoints.count) corners. The duck will stop at the edge.")
        case .ball:
            guard let b = ball else { say("Put the ball down first."); return .none }
            let foot = Play.kickSide(duck, b.position)
            if Play.kickReady(duck, b.position) { kick(foot); return .none }
            let t = Play.kickLineUp(duck, ball: b.position, foot: foot)
            approach = PlayApproach(target: .init(x: t.x, y: t.y, yaw: t.yaw), tolerance: .lineUp,
                                    speed: speed, budget: budget(to: t.point))
            purpose = .lineUp(foot)
            say("Walking up to the ball to kick it.")
        case .race:
            guard gates.count >= 3 else { say("A track needs at least 3 gates."); return .none }
            race = Play.Race(gates: gates)
            say("Race ready. Drive through gate 1 to start the clock.")
        default:
            say("Nothing to confirm in this mode.")
        }
        return .none
    }

    /// Empty the current mode.
    public mutating func clear() {
        switch mode {
        case .safe: safePoints = []; safeClosed = false; safeBlocked = nil
        case .race: gates = []; race = nil
        case .plan: plan = nil
        case .spot: spot = nil; approach = nil; purpose = nil
        case .laser: laser = nil; laserOn = false
        case .posehand: hand = Play.HandInputs(); handAngles = nil
        case .ball: ball = nil
        default: break
        }
        say("Cleared.")
    }

    /// Put the duck back where it was set down, facing ahead.
    public mutating func resetDuck(saying line: String = "The duck is back where it started.") {
        duck = Play.Pose(); approach = nil; purpose = nil; doing = nil
        laserOn = false; stick = .zero; ball = nil; spot = nil; plan = nil
        state = nil
        say(line)
    }

    // MARK: - inputs

    /// The on-screen stick (`JoystickView`'s vector).
    public mutating func setStick(_ v: Play.Point) {
        stick = Play.stickToCommand(v, speed: speed)
        // Driving by hand takes over from a walk to a spot, as on the web.
        if !stick.isStill, approach != nil {
            approach = nil; purpose = nil
            say("You took over. The walk to the spot stopped.")
        }
    }

    public mutating func setHandInputs(_ inputs: Play.HandInputs) {
        hand = inputs
        handAngles = Play.handPose(inputs)
    }

    private mutating func keepHandPose() -> Action {
        guard let q = handAngles else {
            say("Move \(DeviceWords.current.the) or drag in the picture first.")
            return .none
        }
        return .keepPose(q)
    }

    /// Talk: the duck strikes a reaction's pose (from `TalkToDuckSession`).
    public mutating func react(angles: [Double], name: String) {
        guard doing == nil else { say("The duck is busy, so it did not react this time."); return }
        approach = nil; purpose = nil
        doing = Doing(kind: .pose(angles), name: name, started: now, duration: Self.poseSeconds)
    }

    private mutating func kick(_ foot: Play.Foot) {
        doing = Doing(kind: .kick(foot), name: foot == .left ? "Kick left" : "Kick right",
                      started: now, duration: Play.kickSeconds)
        say(foot == .left ? "Kicking with the left foot." : "Kicking with the right foot.")
    }

    private func budget(to p: Play.Point) -> Int {
        // The web's 1600 ticks were set for the MuJoCo duck. The measured walk
        // is slower, so the budget is the larger of that and three times the
        // straight-line walk plus a half turn.
        let walk = (p - duck.point).length / speed.fwd + .pi / speed.ang
        return max(1600, Int(walk * 3 / Self.tick))
    }

    private mutating func startApproach(to pt: Play.Point, purpose: Purpose) {
        let yaw = atan2(pt.y - duck.y, pt.x - duck.x)
        approach = PlayApproach(target: .init(x: pt.x, y: pt.y, yaw: yaw), tolerance: .spot,
                                speed: speed, budget: budget(to: pt), direct: true)
        self.purpose = purpose
    }

    // MARK: - the clock

    /// Advance by `dt` seconds of wall time, in fixed 50 Hz control ticks.
    public mutating func advance(dt: Double) {
        accumulator += min(max(dt, 0), 0.25)
        while accumulator >= Self.tick {
            accumulator -= Self.tick
            tickOnce()
        }
    }

    public var isWalking: Bool { abs(command.vx) > 0.02 || abs(command.vyaw) > 0.02 }

    private mutating func tickOnce() {
        now += Self.tick
        var cmd = Play.Command.zero

        if let d = doing {
            let t = now - d.started
            if case .kick(let foot) = d.kind, !d.kicked, t >= Play.kickContact {
                doing?.kicked = true
                if var b = ball, Play.kickReady(duck, b.position) {
                    // Out along the duck's heading, a little to the kicking
                    // foot's side.
                    let dir = duck.yaw + (foot == .left ? 0.12 : -0.12)
                    b.velocity = Play.Point(cos(dir), sin(dir)) * capabilities.kickBallSpeed
                    ball = b
                } else {
                    say("The foot missed the ball.")
                }
            }
            if t >= d.duration { doing = nil }
        } else if var a = approach {
            let s = a.step(duck)
            approach = a
            cmd = s.cmd
            if !a.isRunning { finishApproach(s) }
        } else if mode == .laser, laserOn, let target = laser {
            cmd = Play.steerTo(duck, target, speed: speed).cmd
        } else {
            cmd = stick
        }

        if safeClosed {
            let gated = Play.safeGate(duck, cmd, safePoints)
            if let why = gated.blocked, why != safeBlocked {
                say(why == .edge ? "Stopped at the edge of the safe area. Turn to go another way."
                                 : "The duck is outside the safe area. Only moves back toward it are allowed.")
            }
            safeBlocked = gated.blocked
            cmd = gated.cmd
        }

        command = cmd
        duck = Play.step(duck, cmd, speed: speed, dt: Self.tick)

        if var b = ball, b.velocity.length > 0 {
            b.position = b.position + b.velocity * Self.tick
            b.velocity = b.velocity * exp(-Play.ballDrag * Self.tick)
            if b.velocity.length < 0.01 { b.velocity = .zero }
            ball = b
        }

        if var r = race {
            let said = r.step(duck.point, now: now)
            race = r
            if let said { say(said) }
        }

        let next = Play.duckState(cmd: cmd, doing: doing?.name)
        if let said = Play.stateCaption(from: state, to: next, doing: doing?.name) {
            // Walking and turning flicker on and off together; only say them
            // when they follow standing still, so the captions are not a strobe.
            let moving: Set<Play.DuckState> = [.walking, .turning]
            if !(moving.contains(next) && state.map(moving.contains) == true) { say(said) }
        }
        state = next
    }

    private mutating func finishApproach(_ s: PlayApproach.Step) {
        let why = s.note
        let was = purpose
        approach = nil; purpose = nil
        switch was {
        case .spot, .plan, .none:
            say(s.failed ? "Could not get there: \(why)." : "Reached the spot.")
        case .lineUp:
            guard let b = ball else { return }
            if s.failed { say("Could not line up with the ball: \(why)."); return }
            if Play.kickReady(duck, b.position) { kick(Play.kickSide(duck, b.position)) }
            else { say("Lined up, but not quite close enough to kick. Nudge the duck and press Kick again.") }
        }
    }

    public var isApproaching: Bool { approach != nil }

    // MARK: - what to draw

    public var markers: [Marker] {
        var out: [Marker] = []
        if let s = spot, approach != nil, purpose == .spot || purpose == .plan {
            out.append(.ring(s, radius: 0.05, ink: .spot))
        }
        if let p = plan {
            out.append(.line(p.from.point, p.to, ink: .plan))
            out.append(.ring(p.to, radius: 0.05, ink: .plan))
        }
        if !safePoints.isEmpty {
            let ink: Marker.Ink = safeBlocked == nil ? .safe : .safeHit
            for (a, b) in zip(safePoints, safePoints.dropFirst()) { out.append(.line(a, b, ink: ink)) }
            if safeClosed, let first = safePoints.first, let last = safePoints.last, safePoints.count > 2 {
                out.append(.line(last, first, ink: ink))
            }
            for p in safePoints { out.append(.dot(p, ink: ink)) }
        }
        if mode == .laser, let l = laser, laserOn { out.append(.dot(l, ink: .laser)) }
        if !gates.isEmpty {
            for (a, b) in zip(gates, gates.dropFirst()) { out.append(.line(a, b, ink: .race)) }
            if race != nil, let first = gates.first, let last = gates.last, gates.count > 2 {
                out.append(.line(last, first, ink: .race))
            }
            for (i, g) in gates.enumerated() {
                out.append(.ring(g, radius: 0.15, ink: race?.next == i ? .raceNext : .race))
            }
        }
        return out
    }

    /// The see-through duck for this frame, or nil when there is none.
    public var ghost: Ghost? {
        if let p = plan {
            let t = (now - p.started).truncatingRemainder(dividingBy: p.duration + 1.0)
            let at = Play.ghostWalkAt(from: p.from, to: p.to, t: t, speed: speed)
            return Ghost(pose: at.pose, walking: at.walking, angles: at.walking ? nil : DuckModel.homePose)
        }
        if mode == .posehand, let q = handAngles {
            return Ghost(pose: duck, walking: false, angles: q)
        }
        return nil
    }

    /// The caption box's first line: the last thing said, else what the duck is doing.
    public var headline: String {
        lastCaption ?? Play.stateWords(state ?? .standing, doing: doing?.name)
    }

    private func cm(_ metres: Double) -> Int { Int((metres * 100).rounded()) }
}
