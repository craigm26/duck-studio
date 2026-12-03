import Foundation

/// Walk the duck to a spot, then hand over: duckbench `site/approach.js`'s
/// `planApproach`, ported line for line.
///
/// A SERVO AROUND THE WALK, NOT AROUND THE JOINTS. The only handles are a
/// forward speed and a turn rate, the same two a person has on the stick. The
/// web file explains every threshold below with what was measured on the
/// MuJoCo duck; the numbers are kept as they are so the two controllers make
/// the same decisions. It gives up out loud instead of circling for ever.
public struct PlayApproach: Equatable, Sendable {

    public enum Phase: String, Equatable, Sendable { case turn, walk, align, done, failed }

    public struct Target: Equatable, Sendable {
        public let x: Double, y: Double, yaw: Double
        public init(x: Double, y: Double, yaw: Double) { self.x = x; self.y = y; self.yaw = yaw }
    }

    public struct Tolerance: Equatable, Sendable {
        public let pos: Double, yaw: Double
        public init(pos: Double, yaw: Double) { self.pos = pos; self.yaw = yaw }
        /// "Send to a spot" is about where, not which way: any heading will do.
        public static let spot = Tolerance(pos: 0.06, yaw: .pi)
        /// The web's default for lining up a kick.
        public static let lineUp = Tolerance(pos: 0.03, yaw: 0.15)
    }

    public struct Step: Equatable, Sendable {
        public let cmd: Play.Command
        public let phase: Phase
        public let note: String
        public var done: Bool { phase == .done }
        public var failed: Bool { phase == .failed }
    }

    struct Waypoint: Equatable, Sendable { let x: Double, y: Double, via: Bool }

    public let target: Target
    public let tolerance: Tolerance
    public let speed: Play.Speed
    /// Control ticks before it gives up. The web budgets 1600 ticks at 50 Hz;
    /// the measured walk is slower than the MuJoCo duck, so a caller may pass
    /// more (see `PlaySession`).
    public let budget: Int
    public let direct: Bool
    public private(set) var phase: Phase = .turn
    private var ticks = 0
    private var turning = 0
    private var rev = false
    private var best = Double.infinity
    private var sinceBest = 0
    private var route: [Waypoint]?

    static let aimEnter = 0.75, aimExit = 0.30, turnPatience = 120

    public init(target: Target, tolerance: Tolerance, speed: Play.Speed,
                budget: Int = 1600, direct: Bool = false) {
        self.target = target; self.tolerance = tolerance; self.speed = speed
        self.budget = budget; self.direct = direct
    }

    public var isRunning: Bool { phase != .done && phase != .failed }

    private static func err(_ dist: Double, _ ang: Double) -> Double { dist + abs(ang) * 0.06 }

    public mutating func step(_ pose: Play.Pose) -> Step {
        ticks += 1
        let wrap = Play.wrap
        if route == nil {
            let face = (x: cos(target.yaw), y: sin(target.yaw))
            let d0 = hypot(pose.x - target.x, pose.y - target.y)
            route = d0 > 0.15 && !direct
                ? [Waypoint(x: target.x - 0.38 * face.x, y: target.y - 0.38 * face.y, via: true),
                   Waypoint(x: target.x, y: target.y, via: false)]
                : [Waypoint(x: target.x, y: target.y, via: false)]
        }
        let wp = route![0]
        let dx = wp.x - pose.x, dy = wp.y - pose.y
        let dist = hypot(dx, dy)
        let bearing = wrap(atan2(dy, dx) - pose.yaw)
        let dyaw = wrap(target.yaw - pose.yaw)
        let sign: Double = bearing == 0 ? 1 : (bearing > 0 ? 1 : -1)
        let revAim = abs(wrap(bearing - sign * .pi))
        if !rev && abs(bearing) > 2.84 && dist < 1.2 { rev = true }
        else if rev && revAim > 1.2 { rev = false }
        let aim = rev ? wrap(bearing - (bearing > 0 ? 1 : -1) * .pi) : bearing
        let posTol = wp.via ? 0.11 : tolerance.pos

        let closing = phase != .align && dist > posTol
        let e = Self.err(dist, closing ? aim : dyaw)
        if e < best - 0.005 { best = e; sinceBest = 0 } else { sinceBest += 1 }
        if ticks > budget || sinceBest > 600 {
            phase = .failed
            return Step(cmd: .zero, phase: phase,
                        note: "\(Int((dist * 1000).rounded())) mm and \(Int((abs(dyaw) * 57.3).rounded())) degrees out after \(ticks) ticks")
        }

        if phase != .align && dist > posTol {
            if phase == .turn && (abs(aim) < Self.aimExit
                                  || (turning > Self.turnPatience && abs(aim) < 0.9)) {
                phase = .walk; turning = 0
            } else if phase == .walk && abs(aim) > Self.aimEnter {
                phase = .turn; turning = 0
            }
            if phase == .turn {
                turning += 1
                return Step(cmd: Play.Command(vx: 0, vyaw: Play.clamp(aim * 3, -1, 1) * speed.ang),
                            phase: phase, note: "lining up, \(Int((aim * 57.3).rounded())) degrees off")
            }
            return Step(cmd: Play.Command(vx: rev ? speed.back : speed.fwd,
                                          vyaw: Play.clamp(aim * 1.5, -0.8, 0.8) * speed.ang),
                        phase: phase,
                        note: "\(rev ? "backing up" : "walking"), \(Int((dist * 1000).rounded())) mm to go")
        }

        if route!.count > 1 {
            route!.removeFirst()
            best = .infinity; sinceBest = 0; phase = .turn; rev = false
            return Step(cmd: .zero, phase: phase, note: "lined up behind the mark")
        }

        phase = .align
        if abs(dyaw) > tolerance.yaw * 0.6 {
            return Step(cmd: Play.Command(vx: 0, vyaw: Play.clamp(dyaw * 3, -1, 1) * speed.ang),
                        phase: phase, note: "squaring up, \(Int((abs(dyaw) * 57.3).rounded())) degrees off")
        }
        if dist > tolerance.pos * 1.6 {
            phase = .turn
            return Step(cmd: .zero, phase: phase, note: "drifted off the mark, going again")
        }
        phase = .done
        return Step(cmd: .zero, phase: phase, note: "on the mark, \(Int((dist * 1000).rounded())) mm out")
    }
}
