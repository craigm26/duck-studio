import Foundation
import DuckKit

/// Play: the practice duck's play modes, the same set duckbench's browser duck has.
///
/// A PORT, NOT A SECOND DESIGN. The rules come from duckbench `site/play.mjs`,
/// `site/approach.js` and `site/playmodes.js` at 6536328 ("XR control for the
/// practice duck"), and `PlayTests` runs the cases of `sim/xrcheck.mjs` against
/// them. Where this file differs from the web it says why, next to the line.
///
/// THE DUCK HERE IS THE LAB'S DUCK. In the browser the duck is MuJoCo physics.
/// On a phone the Lab's games (Fetch, Follow me, Slalom) move a duck at the
/// measured envelope (`DuckSoccer.Capabilities.measured`: 0.106 m/s walking,
/// 0.34 rad/s turning) and draw it with a recorded gait. Play does the same, so
/// a lap time here is a time for the measured walk, not for a physics run.
///
/// COORDINATES are the floor seen from above, in metres: x ahead of where the
/// duck was put down, y to its left, heading in radians from +x, positive to
/// the left. AR and stage views convert to and from this frame and nothing else.
public enum Play {

    public typealias Point = DuckSoccer.Vec2

    // MARK: - the duck

    /// Where the duck stands and which way it faces.
    public struct Pose: Equatable, Sendable {
        public var x: Double
        public var y: Double
        public var yaw: Double
        public init(x: Double = 0, y: Double = 0, yaw: Double = 0) {
            self.x = x; self.y = y; self.yaw = yaw
        }
        public var point: Point { Point(x, y) }
    }

    /// A drive command: forward speed in m/s (negative backs up) and turn rate
    /// in rad/s (positive turns left).
    public struct Command: Equatable, Sendable {
        public var vx: Double
        public var vyaw: Double
        public init(vx: Double = 0, vyaw: Double = 0) { self.vx = vx; self.vyaw = vyaw }
        public static let zero = Command()
        public var isStill: Bool { abs(vx) < 1e-6 && abs(vyaw) < 1e-6 }
    }

    /// The duck's own command magnitudes: forward, backward (negative) and turn.
    public struct Speed: Equatable, Sendable {
        public let fwd: Double
        public let back: Double
        public let ang: Double
        public init(fwd: Double, back: Double, ang: Double) {
            self.fwd = fwd; self.back = back; self.ang = ang
        }
        /// The measured walk: the same numbers Fetch and Follow me move at.
        public static func of(_ c: DuckSoccer.Capabilities) -> Speed {
            Speed(fwd: c.walkSpeed, back: -c.backSpeed, ang: c.turnRate)
        }
        public static let measured = Speed.of(.measured)
    }

    /// One control step of the duck at the measured envelope. Turning on the
    /// spot is allowed, as Duck soccer's model allows it ("pivoting in place
    /// still steps"); the turn rate is the measured one.
    public static func step(_ pose: Pose, _ cmd: Command, speed: Speed, dt: Double) -> Pose {
        let vx = clamp(cmd.vx, speed.back, speed.fwd)
        let vyaw = clamp(cmd.vyaw, -speed.ang, speed.ang)
        var next = pose
        next.yaw = wrap(pose.yaw + vyaw * dt)
        next.x += cos(next.yaw) * vx * dt
        next.y += sin(next.yaw) * vx * dt
        return next
    }

    /// The on-screen stick (`JoystickView`: x is up, y is left, each -1...1)
    /// to a command. A thumb resting inside the dead band does nothing.
    public static func stickToCommand(_ stick: Point, speed: Speed) -> Command {
        guard stick.length >= 0.12 else { return .zero }
        let vx = stick.x > 0 ? stick.x * speed.fwd : -stick.x * speed.back
        return Command(vx: vx, vyaw: stick.y * speed.ang)
    }

    // MARK: - small maths

    public static func wrap(_ a: Double) -> Double { atan2(sin(a), cos(a)) }
    static func clamp(_ v: Double, _ lo: Double, _ hi: Double) -> Double { min(max(v, lo), hi) }

    // MARK: - safe area

    /// Whether a floor point is inside a polygon (even-odd rule).
    public static func pointInPolygon(_ p: Point, _ poly: [Point]) -> Bool {
        guard poly.count >= 3 else { return false }
        var inside = false
        var j = poly.count - 1
        for i in 0..<poly.count {
            let a = poly[i], b = poly[j]
            if (a.y > p.y) != (b.y > p.y), p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x {
                inside.toggle()
            }
            j = i
        }
        return inside
    }

    public static func centroid(_ poly: [Point]) -> Point {
        guard !poly.isEmpty else { return .zero }
        let n = Double(poly.count)
        return Point(poly.reduce(0) { $0 + $1.x } / n, poly.reduce(0) { $0 + $1.y } / n)
    }

    /// Why the safe area held a command back.
    public enum Blocked: String, Equatable, Sendable { case edge, outside }

    /// Hold a drive command inside a closed area. Turning is always allowed. A
    /// forward or backward command that would carry the duck over the edge
    /// within `look` metres is zeroed; outside the area, only a command that
    /// heads back toward the middle is let through.
    public static func safeGate(_ pose: Pose, _ cmd: Command, _ poly: [Point],
                                look: Double = 0.12) -> (cmd: Command, blocked: Blocked?) {
        guard poly.count >= 3, abs(cmd.vx) >= 1e-6 else { return (cmd, nil) }
        let dir: Double = cmd.vx > 0 ? 1 : -1
        let hx = cos(pose.yaw) * dir, hy = sin(pose.yaw) * dir
        if pointInPolygon(pose.point, poly) {
            if pointInPolygon(Point(pose.x + hx * look, pose.y + hy * look), poly) { return (cmd, nil) }
            return (Command(vx: 0, vyaw: cmd.vyaw), .edge)
        }
        let c = centroid(poly)
        if hx * (c.x - pose.x) + hy * (c.y - pose.y) > 0 { return (cmd, nil) }
        return (Command(vx: 0, vyaw: cmd.vyaw), .outside)
    }

    // MARK: - what the duck is doing, in words

    public enum DuckState: String, Equatable, Sendable { case standing, walking, turning, doing }

    public static func duckState(cmd: Command, doing: String?) -> DuckState {
        if doing != nil { return .doing }
        if abs(cmd.vx) > 0.02 { return .walking }
        if abs(cmd.vyaw) > 0.02 { return .turning }
        return .standing
    }

    /// The caption for a change of state, or nil when it is not worth saying.
    /// The web's fallen and sitting lines are not here: the Lab's duck walks at
    /// the measured envelope and does not fall or sit.
    public static func stateCaption(from prev: DuckState?, to next: DuckState, doing: String?) -> String? {
        if prev == next && next != .doing { return nil }
        switch next {
        case .doing: return prev == .doing ? nil : "The duck is doing: \(doing ?? "a move")."
        case .walking: return "The duck is walking."
        case .turning: return "The duck is turning."
        case .standing:
            switch prev {
            case .doing: return "Done. The duck is standing."
            case .none: return "The duck is standing."
            default: return "The duck stopped."
            }
        }
    }

    public static func stateWords(_ state: DuckState, doing: String?) -> String {
        switch state {
        case .doing: return "Doing: \(doing ?? "a move")"
        case .walking: return "Duck is walking"
        case .turning: return "Duck is turning"
        case .standing: return "Duck is standing"
        }
    }

    // MARK: - following a point (laser pointer)

    /// Steer toward a floor point: turn, then walk at full speed; stop inside
    /// `near` metres. Turn-then-walk because the policy needs a real command
    /// before it walks at all.
    public static func steerTo(_ pose: Pose, _ target: Point, speed: Speed,
                               near: Double = 0.1) -> (cmd: Command, dist: Double) {
        let dx = target.x - pose.x, dy = target.y - pose.y
        let dist = (dx * dx + dy * dy).squareRoot()
        guard dist >= near else { return (.zero, dist) }
        let bearing = wrap(atan2(dy, dx) - pose.yaw)
        return (Command(vx: abs(bearing) < 0.6 ? speed.fwd : 0,
                        vyaw: clamp(bearing * 2, -1, 1) * speed.ang), dist)
    }

    // MARK: - race track

    /// Gates in order; a lap is every gate in turn and back through the first.
    public struct Race: Equatable, Sendable {
        public let gates: [Point]
        public let radius: Double
        public private(set) var next = 0
        public private(set) var lap = 0
        public private(set) var best: Double?
        public private(set) var last: Double?
        private var started: Double?

        public init(gates: [Point], radius: Double = 0.15) {
            self.gates = gates; self.radius = radius
        }

        public var running: Bool { started != nil }

        /// Where the duck is at time `now` (seconds). Returns a caption when
        /// something happened.
        public mutating func step(_ p: Point, now: Double) -> String? {
            guard !gates.isEmpty else { return nil }
            let g = gates[next]
            guard (p - g).length <= radius else { return nil }
            guard let start = started else {
                started = now; next = 1
                return "Go! The clock is running. Gate 2 next."
            }
            if next == 0 {
                let t = now - start
                lap += 1; last = t; started = now; next = 1
                let isBest = best.map { t < $0 } ?? true
                if isBest { best = t }
                return String(format: "Lap %d: %.1f s%@. Keep going.", lap, t, isBest ? ", best so far" : "")
            }
            next = (next + 1) % gates.count
            return next == 0 ? "Last gate. Back to gate 1 to finish the lap."
                             : "Gate \(next) done. Gate \(next + 1) next."
        }
    }

    // MARK: - posing with your hands

    /// What moves the ghost's head and neck, relative to where it began: turn,
    /// nod, lift and tilt. In AR it is the phone's own turn, tilt and height;
    /// on a stage it is a drag.
    public struct HandInputs: Equatable, Sendable {
        public var yaw: Double
        public var pitch: Double
        public var lift: Double
        public var roll: Double
        public init(yaw: Double = 0, pitch: Double = 0, lift: Double = 0, roll: Double = 0) {
            self.yaw = yaw; self.pitch = pitch; self.lift = lift; self.roll = roll
        }
    }

    /// The inputs to the duck's head and neck: turn and it turns its head; nod
    /// (pitch down is negative) and it nods; lift and it raises its neck; tilt
    /// and it tilts its head. The legs stay standing. All fifteen joints, at
    /// home where nothing moves them, clamped to each joint's travel.
    public static func handPose(_ input: HandInputs) -> [Double] {
        var q = DuckModel.homePose
        func set(_ name: String, _ delta: Double) {
            guard let k = DuckModel.jointNames.firstIndex(of: name) else { return }
            let r = DuckModel.jointRanges[k]
            q[k] = clamp(DuckModel.homePose[k] + delta, r.lower, r.upper)
        }
        set("head_yaw", input.yaw)
        set("head_pitch", -input.pitch)
        set("neck_pitch", input.lift * 4)
        set("head_roll", input.roll)
        return q
    }

    /// A rotation as a quaternion in a y-up frame that looks down -z (WebXR's
    /// and ARKit's camera convention).
    public struct Quat: Equatable, Sendable {
        public let x: Double, y: Double, z: Double, w: Double
        public init(x: Double, y: Double, z: Double, w: Double) {
            self.x = x; self.y = y; self.z = z; self.w = w
        }
    }

    /// Where it looks: the quaternion applied to (0, 0, -1).
    public static func forwardOf(_ q: Quat) -> (x: Double, y: Double, z: Double) {
        (-2 * (q.x * q.z + q.w * q.y), -2 * (q.y * q.z - q.w * q.x), -(1 - 2 * (q.x * q.x + q.y * q.y)))
    }
    /// Heading about the vertical, radians, positive turning left.
    public static func yawOf(_ q: Quat) -> Double {
        let f = forwardOf(q)
        return atan2(-f.x, -f.z)
    }
    /// Pitch, radians, positive looking up.
    public static func pitchOf(_ q: Quat) -> Double { asin(clamp(forwardOf(q).y, -1, 1)) }
    /// Roll about the forward axis, positive tilting right.
    public static func rollOf(_ q: Quat) -> Double {
        let rx = 1 - 2 * (q.y * q.y + q.z * q.z), ry = 2 * (q.x * q.y + q.w * q.z)
        return -atan2(ry, hypot(rx, 2 * (q.x * q.z - q.w * q.y)))
    }

    /// The phone (or a head) now against where it was when posing began, to
    /// hand inputs: turn, nod, lift by height in metres, tilt.
    public static func handInputs(now: Quat, height: Double, base: Quat, baseHeight: Double) -> HandInputs {
        HandInputs(yaw: wrap(yawOf(now) - yawOf(base)), pitch: pitchOf(now) - pitchOf(base),
                   lift: height - baseHeight, roll: wrap(rollOf(now) - rollOf(base)))
    }

    /// A floor point in an AR anchor's own frame (y up, x right, -z ahead) to
    /// this file's floor frame, and back.
    public static func floorPoint(localX: Double, localZ: Double) -> Point { Point(localX, -localZ) }
    public static func local(_ p: Point) -> (x: Double, z: Double) { (p.x, -p.y) }

    /// A drag on the stage, in points, to hand inputs. 200 points is a radian
    /// of turn or nod, as on the web page; the second kind of drag (shift-drag
    /// on the web) lifts the neck and tilts the head.
    public static func dragInputs(from base: HandInputs, dx: Double, dy: Double,
                                  neckAndTilt: Bool) -> HandInputs {
        var next = base
        if neckAndTilt {
            next.lift = base.lift - dy / 200 * 0.15
            next.roll = base.roll + dx / 200
        } else {
            next.yaw = base.yaw - dx / 200
            next.pitch = base.pitch - dy / 200
        }
        return next
    }

    // MARK: - the ghost of a plan

    /// Turn to face the spot, then walk to it, at the duck's own speeds.
    public static func ghostWalkTime(from: Pose, to: Point, speed: Speed) -> Double {
        let d = (to - from.point).length
        let turn = abs(wrap(atan2(to.y - from.y, to.x - from.x) - from.yaw))
        return turn / speed.ang + d / speed.fwd
    }

    /// Where the ghost is `t` seconds into a walk plan.
    public static func ghostWalkAt(from: Pose, to: Point, t: Double,
                                   speed: Speed) -> (pose: Pose, walking: Bool) {
        let want = atan2(to.y - from.y, to.x - from.x)
        let dyaw = wrap(want - from.yaw)
        let tTurn = abs(dyaw) / speed.ang
        if t < tTurn {
            let sign: Double = dyaw >= 0 ? 1 : -1
            return (Pose(x: from.x, y: from.y, yaw: from.yaw + sign * speed.ang * t), false)
        }
        let d = (to - from.point).length
        let s = min((t - tTurn) * speed.fwd, d)
        return (Pose(x: from.x + cos(want) * s, y: from.y + sin(want) * s, yaw: want), s < d)
    }

    // MARK: - the ball

    /// Where the ball must be, in the duck's own frame, for a kick to reach it.
    /// Measured in duckbench's sim: 10 to 12.5 cm ahead and 3.5 to 6 cm to the
    /// side of the kicking foot sends it 35 to 90 cm; 16 cm ahead, or dead
    /// centre, the foot misses.
    public static let kickSpotForward = 0.11
    public static let kickSpotSide = 0.045
    /// The kick clip's length; the ball leaves the foot part way through.
    public static let kickSeconds = 0.9
    public static let kickContact = 0.4
    /// Rolling resistance: Duck soccer's dry pitch (`ballDrag` 1.1), so a kick
    /// at `kickBallSpeed` (0.55 m/s, gameplay tuning) rolls about 50 cm, inside
    /// the 35 to 90 cm the web sim measured.
    public static let ballDrag = 1.1

    public static func inFront(_ pose: Pose, dist: Double = 0.16) -> Point {
        Point(pose.x + cos(pose.yaw) * dist, pose.y + sin(pose.yaw) * dist)
    }

    public static func ballInDuckFrame(_ pose: Pose, _ ball: Point) -> (fwd: Double, side: Double) {
        let dx = ball.x - pose.x, dy = ball.y - pose.y
        let c = cos(pose.yaw), s = sin(pose.yaw)
        return (c * dx + s * dy, -s * dx + c * dy)
    }

    public static func kickReady(_ pose: Pose, _ ball: Point) -> Bool {
        let b = ballInDuckFrame(pose, ball)
        return b.fwd >= 0.095 && b.fwd <= 0.13 && abs(b.side) >= 0.025 && abs(b.side) <= 0.065
    }

    public enum Foot: String, Equatable, Sendable {
        case left = "kick_left", right = "kick_right"
        var side: Double { self == .left ? 1 : -1 }
    }

    /// The ball spot in front of one foot.
    public static func kickBallSpot(_ pose: Pose, foot: Foot = .left) -> Point {
        let c = cos(pose.yaw), s = sin(pose.yaw), side = foot.side
        return Point(pose.x + c * kickSpotForward - s * kickSpotSide * side,
                     pose.y + s * kickSpotForward + c * kickSpotSide * side)
    }

    /// Where the duck should stand, facing the ball, to kick it with that foot.
    public static func kickLineUp(_ pose: Pose, ball: Point, foot: Foot) -> Pose {
        let yaw = atan2(ball.y - pose.y, ball.x - pose.x)
        let c = cos(yaw), s = sin(yaw), side = foot.side
        return Pose(x: ball.x - (c * kickSpotForward - s * kickSpotSide * side),
                    y: ball.y - (s * kickSpotForward + c * kickSpotSide * side), yaw: yaw)
    }

    /// The foot on the ball's side of the duck.
    public static func kickSide(_ pose: Pose, _ ball: Point) -> Foot {
        ballInDuckFrame(pose, ball).side >= 0 ? .left : .right
    }
}
