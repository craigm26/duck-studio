import Foundation

/// Duck skate: the duck on its roller skates, down a course in the air.
///
/// A GAME, AND IT SAYS SO. Every other game in Moves is decided by something
/// the robot measured, and the slalom's whole point is that a real skater
/// cannot hold an arc tighter than 0.90 m. This one is not like that. The real
/// roller policy glides at about 0.45 m/s and would never clear a gap; here the
/// duck goes up to ten times faster and jumps, because it is a toy built on the
/// duck's model and its recorded swizzle, not a claim about the machine.
/// `Words.honesty` is the sentence the screen shows to say exactly that.
///
/// TWO INPUTS, LIKE THE THUMB ASKS FOR: faster or slower, left or right. The
/// skill is in the corners, which push the duck outward harder the faster it
/// goes, and in the gaps, which only the fast clear. Everything here is plain
/// arithmetic on one centre line, so `swift test` plays every level on Linux.
///
/// COORDINATES. The course is laid on a ground plane of (east, north) with
/// height up, the same ground the other modes use; the screen turns that into
/// RealityKit's (x, y, -z). Along the course, `s` is metres travelled on the
/// centre line and `x` is metres to the LEFT of it.
public enum DuckSkate {

    // MARK: - the course

    /// One length of course. Pieces join end to end; each turns, climbs and
    /// narrows smoothly across its own length.
    public struct Piece: Equatable, Sendable {
        /// Metres along the centre line.
        public var length: Double
        /// Radians turned over the piece, positive to the left.
        public var turn: Double
        /// Metres climbed over the piece; negative goes downhill.
        public var rise: Double
        /// Full width at the END of the piece; it narrows from the last one.
        public var width: Double
        /// False is a gap: nothing to stand on, so it has to be jumped.
        public var floor: Bool
        /// Low kerbs that stop the duck skating off the side.
        public var kerbs: Bool

        public init(length: Double, turn: Double = 0, rise: Double = 0,
                    width: Double = 1.0, floor: Bool = true, kerbs: Bool = false) {
            self.length = length; self.turn = turn; self.rise = rise
            self.width = width; self.floor = floor; self.kerbs = kerbs
        }
    }

    /// Things on the course.
    public enum ThingKind: String, Equatable, Sendable, CaseIterable {
        /// A bread crumb. One point each.
        case crumb
        /// A lost duckling. Ten points; three to a course.
        case duckling
        /// A lily pad: a burst of speed past the usual top.
        case lilyPad
        /// A puddle: the skates bog down to a crawl.
        case puddle
        /// A clump of reeds: bump into it and stop short.
        case reeds
        /// A goose, pacing across the course. Same as reeds, but it moves.
        case goose

        /// How close the duck's centre has to come, in metres.
        public var reach: Double {
            switch self {
            case .crumb: return 0.16
            case .duckling: return 0.2
            case .lilyPad: return 0.22
            case .puddle: return 0.3
            case .reeds: return 0.17
            case .goose: return 0.2
            }
        }

        /// Whether running into it is a bump rather than a pickup.
        public var blocks: Bool { self == .reeds || self == .goose }
    }

    public struct Thing: Equatable, Sendable, Identifiable {
        public let id: Int
        public let kind: ThingKind
        /// Where along the course.
        public let s: Double
        /// Where across it, metres left of centre.
        public let x: Double
        /// How far a goose paces either side of `x`, metres; zero stands still.
        public let sway: Double

        public init(id: Int, kind: ThingKind, s: Double, x: Double, sway: Double = 0) {
            self.id = id; self.kind = kind; self.s = s; self.x = x; self.sway = sway
        }

        /// Across-course position at a moment, for the goose.
        public func x(at time: Double) -> Double {
            sway == 0 ? x : x + sway * sin(time * 1.6 + Double(id))
        }
    }

    /// Where a level is: a real place the toy course is laid through. Central
    /// Park is the real ground and map (see `DuckSkatePlaces.swift`); the
    /// other three are built from things at their real sizes, so the duck is
    /// as small among them as it would be.
    public enum World: String, Equatable, Sendable, CaseIterable {
        case centralPark, playground, backyard, livingRoom

        public var name: String {
            switch self {
            case .centralPark: return "Central Park"
            case .playground: return "Playground"
            case .backyard: return "Backyard"
            case .livingRoom: return "Living room"
            }
        }

        /// How high the toy course stands off the floor at its lowest, metres.
        public var deck: Double {
            switch self {
            case .centralPark: return 0.4
            case .playground: return 0.6
            case .backyard: return 0.5
            case .livingRoom: return 0.45
            }
        }

        /// The sky (or, indoors, the far walls), RGB 0…1.
        public var sky: (Double, Double, Double) {
            switch self {
            case .centralPark: return (0.64, 0.80, 0.95)
            case .playground: return (0.56, 0.78, 0.98)
            case .backyard: return (0.98, 0.83, 0.62)
            case .livingRoom: return (0.93, 0.88, 0.80)
            }
        }

        /// The skating surface.
        public var surface: (Double, Double, Double) { inks.surface.rgb }
        /// The edge stripe, so the edge reads at speed.
        public var edge: (Double, Double, Double) { inks.edge.rgb }
        /// The bands across the course every two metres.
        public var band: (Double, Double, Double) { inks.band.rgb }

        /// The toy course is the one thing in the scene in the microduck
        /// page's inks: cream track, neon edges and bands.
        public var inks: (surface: Look.Ink, edge: Look.Ink, band: Look.Ink) {
            switch self {
            case .centralPark: return (.cream, .orange, .yellow)
            case .playground: return (.cream, .pink, .cyan)
            case .backyard: return (.cream, .lilac, .orange)
            case .livingRoom: return (.cream, .orange, .pink)
            }
        }
    }

    public struct Level: Equatable, Sendable {
        public let number: Int
        public let world: World
        public let pieces: [Piece]
        public let things: [Thing]
        /// Where a fall puts the duck back, metres along the course.
        public let checkpoints: [Double]
        /// A time worth beating, seconds.
        public let par: Double

        public init(number: Int, world: World, pieces: [Piece], things: [Thing],
                    checkpoints: [Double], par: Double) {
            self.number = number; self.world = world; self.pieces = pieces
            self.things = things; self.checkpoints = checkpoints; self.par = par
        }

        public var length: Double { pieces.reduce(0) { $0 + $1.length } }
        public var ducklings: Int { things.filter { $0.kind == .duckling }.count }
    }

    // MARK: - the centre line, sampled

    /// A point on the centre line.
    public struct Sample: Equatable, Sendable {
        public let s: Double
        public let east: Double
        public let north: Double
        public let height: Double
        /// Direction of travel, radians anticlockwise from east.
        public let heading: Double
        public let halfWidth: Double
        public let floor: Bool
        public let kerbs: Bool
        /// Radians of turn per metre here, positive to the left.
        public let curvature: Double
        /// Metres up per metre along.
        public let grade: Double

        /// The ground point `x` metres left of the centre line.
        public func point(x: Double) -> (east: Double, north: Double, height: Double) {
            (east - sin(heading) * x, north + cos(heading) * x, height)
        }
    }

    /// The course as a list of samples every `step` metres, which is what
    /// both the physics and the drawing read from.
    public struct Track: Equatable, Sendable {
        public static let step = 0.05
        public let samples: [Sample]
        public let length: Double

        public init(_ pieces: [Piece]) {
            var out: [Sample] = []
            var east = 0.0, north = 0.0, height = 0.0, heading = 0.0, s = 0.0
            var width = pieces.first?.width ?? 1
            for piece in pieces {
                let n = max(Int((piece.length / Self.step).rounded()), 1)
                let ds = piece.length / Double(n)
                let startWidth = width
                for i in 0..<n {
                    let f = Double(i) / Double(n)
                    out.append(Sample(s: s, east: east, north: north, height: height,
                                      heading: heading,
                                      halfWidth: (startWidth + (piece.width - startWidth) * f) / 2,
                                      floor: piece.floor, kerbs: piece.kerbs,
                                      curvature: piece.turn / piece.length,
                                      grade: piece.rise / piece.length))
                    // Midpoint heading, so a bend lands where its arc says.
                    let mid = heading + piece.turn / Double(n) / 2
                    east += cos(mid) * ds
                    north += sin(mid) * ds
                    heading += piece.turn / Double(n)
                    height += piece.rise / Double(n)
                    s += ds
                }
                width = piece.width
            }
            let last = pieces.last ?? Piece(length: 1)
            out.append(Sample(s: s, east: east, north: north, height: height, heading: heading,
                              halfWidth: last.width / 2, floor: true, kerbs: last.kerbs,
                              curvature: 0, grade: 0))
            samples = out
            length = s
        }

        /// The sample at `s`, interpolated so nothing steps at sample edges.
        public func at(_ s: Double) -> Sample {
            let clamped = min(max(s, 0), length)
            let i = min(Int(clamped / Self.step), samples.count - 2)
            let a = samples[i], b = samples[i + 1]
            let span = max(b.s - a.s, 1e-9)
            let f = min(max((clamped - a.s) / span, 0), 1)
            func lerp(_ p: Double, _ q: Double) -> Double { p + (q - p) * f }
            return Sample(s: clamped, east: lerp(a.east, b.east), north: lerp(a.north, b.north),
                          height: lerp(a.height, b.height), heading: lerp(a.heading, b.heading),
                          halfWidth: lerp(a.halfWidth, b.halfWidth), floor: a.floor,
                          kerbs: a.kerbs, curvature: a.curvature, grade: a.grade)
        }
    }

    // MARK: - how the duck moves

    /// The arcade's numbers, in one place so tests and tuning read the same.
    public struct Feel: Equatable, Sendable {
        public var slowest = 0.8
        public var cruise = 2.4
        public var fastest = 4.6
        /// Extra speed a lily pad adds, and for how long.
        public var boost = 1.6
        public var boostSeconds = 1.2
        /// How quickly speed chases the stick, per second.
        public var pickUp = 1.8
        /// Sideways speed at full stick, m/s, and how firmly the wheels grip.
        public var sideSpeed = 1.7
        public var grip = 7.0
        /// How much of a corner's outward push reaches the duck.
        public var slide = 0.33
        /// Gravity, softened so a jump reads in the air.
        public var gravity = 6.0
        /// How much a slope speeds or slows the duck.
        public var slope = 3.5
        /// How long a fall lasts before the duck is put back.
        public var fallSeconds = 1.1

        public init() {}
        public static let standard = Feel()

        /// How far a jump off a lip at `speed` and `grade` carries before it
        /// comes back to the lip's height: the projectile range.
        public func carry(speed: Double, grade: Double) -> Double {
            let angle = atan(grade)
            return speed * speed * sin(2 * angle) / gravity
        }
    }

    public enum Phase: Equatable, Sendable {
        case ready
        case skating
        case airborne
        /// Off the edge or into a gap, seconds since it began.
        case falling(Double)
        case finished
    }

    /// Something that happened this tick, for sound, haptics and words.
    public enum Event: Equatable, Sendable {
        case picked(ThingKind)
        case bumped
        case splashed
        case backOn
        case jumped
        case landed
        case finished
    }

    // MARK: - one run

    public struct Run: Equatable, Sendable {
        public let level: Level
        public let track: Track
        public let feel: Feel

        public private(set) var phase: Phase = .ready
        public private(set) var s = 0.0
        public private(set) var x = 0.0
        /// Height above the centre line, for jumps and falls.
        public private(set) var lift = 0.0
        public private(set) var speed: Double
        public private(set) var sideways = 0.0
        public private(set) var climb = 0.0
        public private(set) var time = 0.0
        public private(set) var crumbs = 0
        public private(set) var ducklings = 0
        public private(set) var falls = 0
        public private(set) var bumps = 0
        /// Things already picked up, by id.
        public private(set) var taken: Set<Int> = []
        public private(set) var boostLeft = 0.0
        public private(set) var shaken = 0.0
        /// Where the duck was put back after its last fall.
        private var lastCheckpoint = 0.0

        public init(level: Level, feel: Feel = .standard) {
            self.level = level
            self.track = Track(level.pieces)
            self.feel = feel
            self.speed = feel.cruise
        }

        public var score: Int { crumbs + ducklings * 10 }
        public var progress: Double { min(s / max(track.length, 0.01), 1) }
        public var isFinished: Bool { phase == .finished }

        /// One star for finishing, one for every duckling, one for par.
        public var stars: Int {
            guard isFinished else { return 0 }
            return 1 + (ducklings == level.ducklings ? 1 : 0) + (time <= level.par ? 1 : 0)
        }

        /// Advance by `dt` seconds. `throttle` is −1 (slow) … +1 (fast) and
        /// `steer` −1 (right) … +1 (left), as the stick reports them.
        @discardableResult
        public mutating func advance(dt: Double, throttle: Double, steer: Double) -> [Event] {
            guard dt > 0, phase != .finished else { return [] }
            if phase == .ready { phase = .skating }
            var events: [Event] = []
            // Fixed small steps, so a dropped frame cannot tunnel through a
            // goose or skip the lip of a gap.
            var left = min(dt, 0.25)
            while left > 1e-9, phase != .finished {
                let h = min(left, 1.0 / 120)
                events += step(h, throttle: min(max(throttle, -1), 1), steer: min(max(steer, -1), 1))
                left -= h
            }
            return events
        }

        private mutating func step(_ h: Double, throttle: Double, steer: Double) -> [Event] {
            var events: [Event] = []
            time += h

            if case .falling(let since) = phase {
                let t = since + h
                climb -= feel.gravity * h
                lift += climb * h
                if t >= feel.fallSeconds {
                    putBack()
                    events.append(.backOn)
                } else {
                    phase = .falling(t)
                }
                return events
            }

            let here = track.at(s)

            // Speed chases the stick; a slope adds to it; a lily pad lifts the cap.
            let target = throttle >= 0
                ? feel.cruise + (feel.fastest - feel.cruise) * throttle
                : feel.cruise + (feel.cruise - feel.slowest) * throttle
            boostLeft = max(boostLeft - h, 0)
            let cap = feel.fastest + (boostLeft > 0 ? feel.boost : 0)
            let chase = boostLeft > 0 ? cap : target
            if phase == .skating {
                speed += (chase - speed) * min(feel.pickUp * h, 1)
                speed -= feel.slope * here.grade * h
            }
            speed = min(max(speed, feel.slowest * 0.5), cap + 0.5)
            shaken = max(shaken - h, 0)

            // Sideways: the stick asks, the wheels grip, the corner pushes out.
            let wanted = steer * feel.sideSpeed
            if phase == .skating {
                sideways += (wanted - sideways) * min(feel.grip * h, 1)
                sideways -= speed * speed * here.curvature * feel.slide * h
            }
            x += sideways * h
            s += speed * h

            if phase == .airborne {
                climb -= feel.gravity * h
                // Height is measured from the centre line, which keeps going
                // across a gap; a course that drops across one lands lower.
                lift += (climb - here.grade * speed) * h
                let under = track.at(s)
                if lift <= 0 {
                    if under.floor && abs(x) <= under.halfWidth {
                        lift = 0; climb = 0
                        phase = .skating
                        events.append(.landed)
                    } else if lift < -0.25 {
                        events.append(contentsOf: fall())
                        return events
                    }
                }
            } else {
                let under = track.at(s)
                if !under.floor {
                    // Off the lip: the ramp's own slope throws the duck up.
                    phase = .airborne
                    climb = speed * sin(atan(max(here.grade, 0))) + 0.4
                    lift = 0
                    events.append(.jumped)
                } else if abs(x) > under.halfWidth {
                    if under.kerbs {
                        x = x > 0 ? under.halfWidth : -under.halfWidth
                        sideways = 0
                        speed *= 1 - 0.6 * h
                    } else {
                        events.append(contentsOf: fall())
                        return events
                    }
                }
            }

            // Pickups and bumps, against things near enough along the course.
            if phase != .airborne || lift < 0.12 {
                for thing in level.things where !taken.contains(thing.id) {
                    guard abs(thing.s - s) < thing.kind.reach else { continue }
                    let across = abs(thing.x(at: time) - x)
                    guard across < thing.kind.reach else { continue }
                    switch thing.kind {
                    case .crumb:
                        taken.insert(thing.id); crumbs += 1
                        events.append(.picked(.crumb))
                    case .duckling:
                        taken.insert(thing.id); ducklings += 1
                        events.append(.picked(.duckling))
                    case .lilyPad:
                        taken.insert(thing.id); boostLeft = feel.boostSeconds
                        speed = max(speed, feel.fastest)
                        events.append(.picked(.lilyPad))
                    case .puddle:
                        if phase == .skating { speed = min(speed, feel.slowest) }
                    case .reeds, .goose:
                        guard shaken == 0 else { continue }
                        shaken = 0.7
                        bumps += 1
                        speed = min(speed, feel.slowest)
                        sideways = (x >= thing.x(at: time) ? 1 : -1) * feel.sideSpeed * 1.2
                        events.append(.bumped)
                    }
                }
            }

            if let passed = level.checkpoints.last(where: { $0 <= s }) {
                lastCheckpoint = max(lastCheckpoint, passed)
            }
            if s >= track.length {
                s = track.length
                phase = .finished
                events.append(.finished)
            }
            return events
        }

        private mutating func fall() -> [Event] {
            falls += 1
            phase = .falling(0)
            climb = min(climb, 0)
            return [.splashed]
        }

        private mutating func putBack() {
            s = lastCheckpoint
            x = 0; lift = 0; climb = 0; sideways = 0
            speed = feel.cruise
            boostLeft = 0
            phase = .skating
        }

        /// Where the duck is drawn: ground position, height, heading, and lean
        /// (radians about its forward axis; negative tips it to its left).
        public var pose: (east: Double, north: Double, height: Double, heading: Double, lean: Double) {
            let here = track.at(s)
            let p = here.point(x: x)
            // Leans into the turn it is making, like a skater does.
            let lean = max(min(-(sideways * 0.18 + speed * speed * here.curvature * 0.05), 0.5), -0.5)
            return (p.east, p.north, p.height + lift, here.heading, lean)
        }
    }

    // MARK: - the chase camera

    /// Where the camera stands and what it looks at, behind and above the duck.
    /// Lives here because the app may point a camera but not work out where.
    public static func chase(_ run: Run) -> (eye: (Double, Double, Double), look: (Double, Double, Double)) {
        let here = run.track.at(run.s)
        // Aim well up the course and stand a little higher, so the duck sits
        // low in the picture and most of the screen is the way ahead.
        let ahead = run.track.at(run.s + 3.2)
        let duck = run.pose
        let back = 1.6 + run.speed * 0.12
        // Keep the camera on the course's centre line, half-following the
        // duck across, so a hard steer does not swing the whole picture.
        let cam = here.point(x: run.x * 0.5)
        let eye = (cam.east - cos(here.heading) * back,
                   cam.north - sin(here.heading) * back,
                   max(here.height, duck.height - 0.6) + 0.95)
        let aim = ahead.point(x: run.x * 0.4)
        return (eye, (aim.east, aim.north, ahead.height + 0.05))
    }

    // MARK: - levels

    /// A small deterministic generator, so a level is the same on every phone
    /// and in every test.
    struct Dice {
        private var state: UInt64
        init(_ seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 | 1 }
        mutating func next() -> Double {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            z ^= z >> 31
            return Double(z >> 11) / Double(1 << 53)
        }
        mutating func pick<T>(_ items: [T]) -> T { items[min(Int(next() * Double(items.count)), items.count - 1)] }
        mutating func between(_ a: Double, _ b: Double) -> Double { a + (b - a) * next() }
    }

    /// How many levels there are. Past the last, the hardest settings repeat
    /// with new dice.
    public static let levelCount = 30

    /// The widest gap a level may ask for at a difficulty, as a share of what
    /// the fastest duck carries off the ramp before it. Kept under one with
    /// room to spare: every gap here can be cleared flat out.
    static let gapShare = 0.72

    /// Level `n` (1-based).
    public static func level(_ n: Int, feel: Feel = .standard) -> Level {
        let number = max(n, 1)
        var dice = Dice(UInt64(number) * 7919)
        let d = min(Double(number - 1) / Double(levelCount - 1), 1)   // 0…1
        let world = World.allCases[(number - 1) / 3 % World.allCases.count]

        var pieces: [Piece] = []
        var things: [Thing] = []
        var checkpoints: [Double] = [0]
        var s = 0.0
        var id = 0
        let wide = 1.3 - 0.45 * d
        let narrow = max(0.75 - 0.3 * d, 0.42)

        func add(_ p: Piece) { pieces.append(p); s += p.length }
        func put(_ kind: ThingKind, _ at: Double, _ x: Double, sway: Double = 0) {
            things.append(Thing(id: id, kind: kind, s: at, x: x, sway: sway)); id += 1
        }
        func crumbs(from a: Double, to b: Double, x: Double, curve: Double = 0) {
            var at = a
            var i = 0
            while at < b {
                put(.crumb, at, x + curve * sin(Double(i) * 0.7)); at += 0.45; i += 1
            }
        }

        // A run-up, kerbed, so the first second is free.
        add(Piece(length: 4, width: wide, kerbs: true))
        crumbs(from: 1.5, to: 4, x: 0)

        let chunkCount = 7 + Int(d * 8)
        let menu: [String] = number == 1
            ? ["straight", "bend", "straight", "gapEasy", "bend", "straight", "gapEasy"]
            : ["bend", "sBend", "narrow", "gap", "geese", "puddles", "reeds", "hill", "boostGap", "bend", "gap"]
        var ducklingSlots: [Int] = []
        while ducklingSlots.count < 3 {
            let slot = Int(dice.next() * Double(chunkCount))
            if !ducklingSlots.contains(slot) { ducklingSlots.append(slot) }
        }

        for chunk in 0..<chunkCount {
            let kind = number == 1 ? menu[chunk % menu.count] : dice.pick(menu)
            let start = s
            let side = dice.next() < 0.5 ? -1.0 : 1.0
            switch kind {
            case "straight":
                add(Piece(length: 5, width: wide, kerbs: true))
                crumbs(from: start + 0.5, to: s - 0.5, x: 0, curve: 0.25)
            case "bend":
                let angle = side * dice.between(0.7, 1.4 + 0.5 * d)
                let radius = dice.between(3.2 - 1.2 * d, 4.5 - 1.2 * d)
                add(Piece(length: abs(angle) * radius, turn: angle, width: wide, kerbs: d < 0.3))
                crumbs(from: start + 0.5, to: s - 0.3, x: side * 0.2)
            case "sBend":
                let angle = dice.between(0.6, 1.0)
                add(Piece(length: 3, turn: side * angle, width: wide))
                add(Piece(length: 3, turn: -side * angle, width: wide))
                crumbs(from: start + 0.5, to: s - 0.5, x: 0, curve: 0.3)
            case "narrow":
                add(Piece(length: 1.5, width: narrow))
                add(Piece(length: 3 + 3 * d, width: narrow))
                add(Piece(length: 1.5, width: wide))
                crumbs(from: start + 1.5, to: s - 1.5, x: 0)
            case "gap", "gapEasy", "boostGap":
                let boosted = kind == "boostGap"
                let ramp = 0.22 + 0.06 * d
                add(Piece(length: 3, width: wide))
                if boosted { put(.lilyPad, s - 2.6, 0) }
                add(Piece(length: 1.2, rise: 1.2 * ramp, width: wide))
                let fastest = feel.fastest + (boosted ? feel.boost * 0.6 : 0)
                let reach = feel.carry(speed: fastest, grade: ramp)
                let share = kind == "gapEasy" ? 0.35 : min(0.4 + 0.35 * d, gapShare)
                let gap = max(reach * share, 0.4)
                let drop = -dice.between(0, 0.25 + 0.3 * d)
                add(Piece(length: gap, rise: drop, width: wide, floor: false))
                checkpoints.append(s)
                add(Piece(length: 2.5, width: wide))
                put(.crumb, start + 3.6, 0)
            case "geese":
                add(Piece(length: 6, width: wide))
                let n = 1 + Int(d * 2.5)
                for g in 0..<n {
                    put(.goose, start + 1.5 + Double(g) * (4.0 / Double(n)), 0,
                        sway: wide / 2 - 0.15)
                }
            case "puddles":
                add(Piece(length: 6, width: wide))
                put(.puddle, start + 2, side * wide * 0.22)
                put(.puddle, start + 4, -side * wide * 0.22)
                crumbs(from: start + 1, to: s - 1, x: -side * wide * 0.3)
            case "reeds":
                add(Piece(length: 7, width: wide))
                var at = start + 1.5
                var flip = side
                while at < s - 1 {
                    put(.reeds, at, flip * wide * 0.2)
                    put(.crumb, at, -flip * wide * 0.25)
                    flip = -flip; at += 1.6 - 0.5 * d
                }
            case "hill":
                add(Piece(length: 3, rise: 0.5, width: wide))
                add(Piece(length: 4, rise: -0.9, width: wide))
                crumbs(from: start + 3.2, to: s - 0.3, x: side * 0.25)
            default:
                add(Piece(length: 4, width: wide))
            }
            if ducklingSlots.contains(chunk) {
                // Off to one side, so collecting it is a choice.
                put(.duckling, (start + s) / 2, side * max(wide / 2 - 0.2, 0.1))
            }
            if chunk % 2 == 1 { checkpoints.append(s) }
        }
        // The finish straight, kerbed, into the nest.
        add(Piece(length: 4, width: wide, kerbs: true))

        // Par: the course at nine-tenths of the way from cruise to flat out,
        // plus a little for each obstacle that has to be slowed for.
        let blockers = things.filter { $0.kind.blocks || $0.kind == .puddle }.count
        let pace = feel.cruise + 0.9 * (feel.fastest - feel.cruise)
        let par = (s / pace + Double(blockers) * 0.4).rounded(.up)
        // Things put on a gap have nothing under them: move them on.
        let track = Track(pieces)
        let grounded = things.map { thing -> Thing in
            var at = thing.s
            while !track.at(at).floor && at < track.length { at += 0.2 }
            // And inside the edges where they ended up: a narrow bridge is
            // narrower than the chunk that asked for the thing.
            let half = max(track.at(at).halfWidth - 0.12, 0)
            let x = min(max(thing.x, -half), half)
            return Thing(id: thing.id, kind: thing.kind, s: at, x: x,
                         sway: min(thing.sway, max(half - abs(x), 0)))
        }
        return Level(number: number, world: world, pieces: pieces, things: grounded,
                     checkpoints: checkpoints.sorted(), par: par)
    }

    // MARK: - progress

    /// Stars per level, and which levels are open. Saved as a string so the
    /// screen can keep it in `@AppStorage` without a coder.
    public struct Progress: Equatable, Sendable {
        public private(set) var stars: [Int: Int] = [:]

        public init(stars: [Int: Int] = [:]) { self.stars = stars }

        /// "1:3,2:1" and back. Anything unreadable is dropped, not fatal.
        public init(saved: String) {
            for part in saved.split(separator: ",") {
                let pair = part.split(separator: ":")
                if pair.count == 2, let level = Int(pair[0]), let count = Int(pair[1]),
                   level >= 1, (0...3).contains(count) {
                    stars[level] = count
                }
            }
        }

        public var saved: String {
            stars.keys.sorted().map { "\($0):\(stars[$0]!)" }.joined(separator: ",")
        }

        /// The highest level that may be started: one past the best finished.
        public var unlocked: Int { (stars.filter { $0.value > 0 }.keys.max() ?? 0) + 1 }

        /// Keep the better of the old and new result.
        public mutating func record(_ run: Run) {
            guard run.isFinished else { return }
            stars[run.level.number] = max(stars[run.level.number] ?? 0, run.stars)
        }

        public var total: Int { stars.values.reduce(0, +) }
    }

    // MARK: - words

    public enum Words {
        public static let title = "Duck skate"
        public static let row = "Practice duck on skates. Steer down a course in the air."
        public static let honesty =
            "A game on the duck's skating model. The real skater glides at about 0.45 m/s "
          + "and cannot jump; this one is faster on purpose."
        public static let controls = "Stick up to speed up, down to slow, left and right to steer."

        public static func headline(_ run: Run) -> String {
            "Level \(run.level.number) · \(run.level.world.name)"
        }

        public static func result(_ run: Run) -> String {
            let stars = String(repeating: "★", count: run.stars)
                + String(repeating: "☆", count: 3 - run.stars)
            return "\(stars)  \(String(format: "%.1f", run.time)) s, par \(Int(run.level.par)) s"
        }

        public static func detail(_ run: Run) -> String {
            switch run.phase {
            case .ready: return controls
            case .finished:
                var parts = ["\(run.score) points"]
                parts.append("\(run.ducklings) of \(run.level.ducklings) ducklings")
                if run.falls > 0 { parts.append("\(run.falls) splash\(run.falls == 1 ? "" : "es")") }
                return parts.joined(separator: ", ") + "."
            case .falling: return "Off the track. Back to the last checkpoint."
            default:
                return "\(run.crumbs) crumbs · \(run.ducklings)/\(run.level.ducklings) ducklings"
            }
        }
    }
}
