import Foundation

/// Where Duck skate's courses are: real places, at real size.
///
/// AFTER THE FIRST BUILD ON A PHONE the ask was a course that feels like a
/// real scene, not a ribbon over a coloured void. So every course is now a toy
/// track standing on posts in a real place, and the duck is as small among
/// the place's things as a 25 cm robot would be.
///
/// CENTRAL PARK IS THE REAL GROUND AND MAP. `tools/skate-places/build_central_park.py`
/// writes `Resources/SkatePlaces/central-park.json` from the USGS 3DEP 1 m
/// survey (lidar, public domain) and OpenStreetMap (ODbL): a 2 m grid of
/// ground height and what covers it (lawn, water, wood, paths, rock,
/// buildings), the trees, the buildings with their heights, the skyline from
/// Kith's scene, and Kith's walking route from Bethesda Fountain to Belvedere
/// Castle. Each park level lays its course down at a real spot along that
/// route, pointing the way the path goes, at the spot in its stretch where the
/// ground under the course is flattest, then lifts the course until it clears
/// the ground everywhere by `World.deck`. Where the course crosses the Lake,
/// going off the track is a splash; on the lawn it is a tumble.
///
/// THE OTHER THREE ARE BUILT, NOT SURVEYED: a playground, a backyard and a
/// living room, from things at their real sizes (a slide is 2.3 m to the top
/// of its ladder, a sofa 0.85 m high), placed beside the course the same way
/// every time. Under every gap goes what you would land in there: a kiddie
/// pool, a sandbox, a sofa cushion.
///
/// EVERYTHING HERE IS IN THE COURSE'S OWN FRAME (east and north from the
/// start, height as the track has it), so the app draws it exactly where the
/// track is without knowing anything about latitude, grids or survey heights.
extension DuckSkate {

    /// What covers the ground. The first ten are the park file's classes, in
    /// its order; the rest are for the built places.
    public enum Cover: Int, Sendable, CaseIterable {
        case lawn, garden, wood, pitch, sand, rock, water, dirt, paved, building
        case floor, rug, mulch, patio

        public var rgb: (Double, Double, Double) {
            switch self {
            case .lawn: return (0.45, 0.68, 0.33)
            case .garden: return (0.52, 0.72, 0.38)
            case .wood: return (0.28, 0.46, 0.24)
            case .pitch: return (0.70, 0.58, 0.42)
            case .sand: return (0.90, 0.82, 0.62)
            case .rock: return (0.56, 0.55, 0.52)
            case .water: return (0.30, 0.52, 0.66)
            case .dirt: return (0.62, 0.50, 0.36)
            case .paved: return (0.74, 0.73, 0.70)
            case .building: return (0.50, 0.47, 0.45)
            case .floor: return (0.70, 0.52, 0.34)
            case .rug: return (0.62, 0.30, 0.32)
            case .mulch: return (0.55, 0.38, 0.30)
            case .patio: return (0.78, 0.74, 0.68)
            }
        }

        public var wet: Bool { self == .water }
    }

    // MARK: - the park's data

    /// Central Park from Bethesda Terrace to Belvedere Castle, in metres east
    /// and north of Bethesda Fountain. Loaded once from the bundled file.
    public struct Park: @unchecked Sendable {
        public let credit: String
        let east0: Double, north0: Double, de: Double, dn: Double
        let cols: Int, rows: Int
        let heights: [Int16]           // decimetres, rows south to north
        let cover: [UInt8]
        /// Kith's walking route: metres along it, east, north.
        public let route: [(s: Double, e: Double, n: Double)]
        public let trees: [(e: Double, n: Double, height: Double, mapped: Bool)]
        public let blocks: [(name: String, base: Double, height: Double, corners: [(e: Double, n: Double)])]
        public let skyline: [(e: Double, n: Double, height: Double, width: Double, base: Double)]
        public let landmarks: [(name: String, e: Double, n: Double)]

        public static let shared: Park? = {
            guard let url = Bundle.module.url(forResource: "SkatePlaces/central-park", withExtension: "json"),
                  let data = try? Data(contentsOf: url) else { return nil }
            return Park(json: data)
        }()

        init?(json data: Data) {
            guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let grid = root["grid"] as? [String: Any],
                  let h64 = root["heights_dm"] as? String, let c64 = root["cover"] as? String,
                  let hData = Data(base64Encoded: h64), let cData = Data(base64Encoded: c64) else { return nil }
            func num(_ any: Any?) -> Double { (any as? NSNumber)?.doubleValue ?? 0 }
            credit = root["credit"] as? String ?? ""
            east0 = num(grid["east"]); north0 = num(grid["north"])
            de = num(grid["de"]); dn = num(grid["dn"])
            let width = Int(num(grid["cols"])), depth = Int(num(grid["rows"]))
            guard width > 1, depth > 1, hData.count == width * depth * 2, cData.count == width * depth else { return nil }
            cols = width; rows = depth
            heights = hData.withUnsafeBytes { raw in
                (0..<(width * depth)).map { Int16(littleEndian: raw.loadUnaligned(fromByteOffset: $0 * 2, as: Int16.self)) }
            }
            cover = [UInt8](cData)
            route = (root["route"] as? [[Any]] ?? []).map { (num($0[0]), num($0[1]), num($0[2])) }
            trees = (root["trees"] as? [[Any]] ?? []).map { (num($0[0]), num($0[1]), num($0[2]), num($0[3]) > 0) }
            blocks = (root["blocks"] as? [[String: Any]] ?? []).map { b in
                (b["name"] as? String ?? "", num(b["base"]), num(b["h"]),
                 (b["c"] as? [[Any]] ?? []).map { (num($0[0]), num($0[1])) })
            }
            skyline = (root["skyline"] as? [[Any]] ?? []).map { (num($0[0]), num($0[1]), num($0[2]), num($0[3]), num($0[4])) }
            landmarks = (root["landmarks"] as? [[String: Any]] ?? []).map {
                ($0["name"] as? String ?? "", num($0["e"]), num($0["n"]))
            }
        }

        /// Survey ground height, metres above sea level, or nil off the grid.
        public func height(_ e: Double, _ n: Double) -> Double? {
            let x = (e - east0) / de - 0.5, y = (n - north0) / dn - 0.5
            guard x >= 0, y >= 0, x < Double(cols - 1), y < Double(rows - 1) else { return nil }
            let c = Int(x), r = Int(y), fx = x - Double(c), fy = y - Double(r)
            func z(_ r: Int, _ c: Int) -> Double { Double(heights[r * cols + c]) / 10 }
            let low = z(r, c) * (1 - fx) + z(r, c + 1) * fx
            let high = z(r + 1, c) * (1 - fx) + z(r + 1, c + 1) * fx
            return low * (1 - fy) + high * fy
        }

        /// What covers the ground there, or nil off the grid.
        public func cover(_ e: Double, _ n: Double) -> Cover? {
            let c = Int(((e - east0) / de).rounded(.down)), r = Int(((n - north0) / dn).rounded(.down))
            guard c >= 0, r >= 0, c < cols, r < rows else { return nil }
            return Cover(rawValue: Int(cover[r * cols + c]))
        }
    }

    // MARK: - what is around a course

    public struct Scenery: Sendable {
        public struct Cell: Sendable {
            /// Four corners, counter-clockwise from above: (east, north, height).
            public let corners: [SIMD3<Double>]
            public let cover: Cover
        }
        public struct Tree: Sendable {
            public let east: Double, north: Double, base: Double, height: Double
        }
        public struct Block: Sendable {
            public let corners: [SIMD2<Double>]
            public let base: Double, top: Double
            /// The skyline: far enough that it is a shape, not a building.
            public let far: Bool
        }
        public enum PropKind: String, Sendable, CaseIterable {
            case slide, swings, climbingFrame, seesaw, springRider, bench, bush
            case shed, grill, parasol, gardenBed, trampoline, lawnChair
            case sofa, armchair, coffeeTable, bookshelf, floorLamp, tvStand, pottedPlant
            case kiddiePool, sandbox, cushion, rug

            /// Metres from its centre to the edge of its footprint.
            public var radius: Double {
                switch self {
                case .slide: return 2.0
                case .swings: return 1.9
                case .climbingFrame: return 1.6
                case .seesaw: return 1.8
                case .springRider: return 0.5
                case .bench: return 0.9
                case .bush: return 0.7
                case .shed: return 1.6
                case .grill: return 0.5
                case .parasol: return 1.3
                case .gardenBed: return 1.4
                case .trampoline: return 1.8
                case .lawnChair: return 0.5
                case .sofa: return 1.1
                case .armchair: return 0.5
                case .coffeeTable: return 0.6
                case .bookshelf: return 0.9
                case .floorLamp: return 0.25
                case .tvStand: return 0.8
                case .pottedPlant: return 0.3
                case .kiddiePool: return 1.0
                case .sandbox: return 1.2
                case .cushion: return 0.45
                case .rug: return 1.6
                }
            }

            /// Lies flat on the floor; the course may pass over it.
            public var flat: Bool { [.kiddiePool, .sandbox, .cushion, .rug].contains(self) }
        }
        public struct Prop: Sendable {
            public let kind: PropKind
            public let east: Double, north: Double, base: Double
            /// Radians, counter-clockwise from east; the prop's front faces this way.
            public let yaw: Double
        }
        /// A leg under the toy course, from the slab down to the ground.
        public struct Post: Sendable {
            public let east: Double, north: Double, top: Double, bottom: Double
        }

        public let world: World
        public let cells: [Cell]
        /// The ground beyond the cells, as one flat height.
        public let floor: Double
        public let trees: [Tree]
        public let blocks: [Block]
        public let props: [Prop]
        public let posts: [Post]
        /// Where the course is, in words, for the ready card.
        public let place: String
        public let credit: String?
        let frame: Frame?
        let park: Park?

        /// Ground height under a course-frame point.
        public func ground(_ e: Double, _ n: Double) -> Double {
            if let frame, let park, let z = park.height(frame.real(e, n).e, frame.real(e, n).n) { return z - frame.lift }
            return floor
        }

        /// Whether a fall there lands in water.
        public func wet(_ e: Double, _ n: Double) -> Bool {
            if let frame, let park {
                let p = frame.real(e, n)
                return park.cover(p.e, p.n)?.wet ?? false
            }
            return props.contains { $0.kind == .kiddiePool && hypot($0.east - e, $0.north - n) < $0.kind.radius + 0.4 }
        }
    }

    /// The course's start placed in the park: course (e, n) to real (east,
    /// north), and how far survey heights drop to course heights.
    struct Frame: Sendable {
        let e0: Double, n0: Double, cosH: Double, sinH: Double, lift: Double
        func real(_ e: Double, _ n: Double) -> (e: Double, n: Double) {
            (e0 + cosH * e - sinH * n, n0 + sinH * e + cosH * n)
        }
        func course(_ e: Double, _ n: Double) -> (e: Double, n: Double) {
            let dx = e - e0, dy = n - n0
            return (cosH * dx + sinH * dy, -sinH * dx + cosH * dy)
        }
    }

    /// The scenery for a level, the same every time.
    public static func scenery(_ level: Level, track: Track) -> Scenery {
        if level.world == .centralPark, let park = Park.shared,
           let scene = parkScenery(level, track: track, park: park) {
            return scene
        }
        return builtScenery(level, track: track)
    }

    // MARK: - placing a course in the park

    /// Course points to test the ground under: centre and both edges, every 20 cm.
    private static func footprint(_ track: Track) -> [(e: Double, n: Double, h: Double)] {
        var out: [(Double, Double, Double)] = []
        for (i, s) in track.samples.enumerated() where i % 4 == 0 && s.floor {
            for x in [0, s.halfWidth, -s.halfWidth] {
                let p = s.point(x: x)
                out.append((p.east, p.north, p.height))
            }
        }
        return out
    }

    /// Where a park level's course goes: the flattest spot in its stretch of the route.
    static func parkFrame(_ level: Level, track: Track, park: Park) -> Frame? {
        let parkLevels = (1...levelCount).filter { worldFor($0) == .centralPark }
        let k = parkLevels.firstIndex(of: level.number) ?? (level.number % max(parkLevels.count, 1))
        let route = park.route
        guard route.count > 4, let total = route.last?.s else { return nil }
        let window = (total * Double(k) / Double(parkLevels.count), total * Double(k + 1) / Double(parkLevels.count))
        let feet = footprint(track)
        var best: (score: Double, frame: Frame)?
        for pass in 0..<2 {
            for i in 0..<(route.count - 3) {
                let s = route[i].s
                guard pass == 1 || (s >= window.0 && s < window.1) else { continue }
                let a = route[i], b = route[i + 3]
                let heading = atan2(b.n - a.n, b.e - a.e)
                let f = Frame(e0: a.e, n0: a.n, cosH: cos(heading), sinH: sin(heading), lift: 0)
                var low = Double.infinity, high = -Double.infinity, built = 0, ok = true
                for foot in feet {
                    let p = f.real(foot.e, foot.n)
                    guard let z = park.height(p.e, p.n) else { ok = false; break }
                    let gap = z - foot.h
                    low = min(low, gap); high = max(high, gap)
                    if park.cover(p.e, p.n) == .building { built += 1 }
                }
                guard ok else { continue }
                let score = (high - low) + 60 * Double(built) / Double(max(feet.count, 1))
                if best == nil || score < best!.score {
                    best = (score, Frame(e0: f.e0, n0: f.n0, cosH: f.cosH, sinH: f.sinH,
                                         lift: high + level.world.deck + 0.05))
                }
            }
            if best != nil { break }
        }
        return best?.frame
    }

    private static func parkScenery(_ level: Level, track: Track, park: Park) -> Scenery? {
        guard let frame = parkFrame(level, track: track, park: park) else { return nil }
        let bounds = box(track, margin: 46)
        let step = 2.0
        let cols = Int(((bounds.e1 - bounds.e0) / step).rounded(.up)), rows = Int(((bounds.n1 - bounds.n0) / step).rounded(.up))
        var floor = Double.infinity
        var z = [Double](repeating: 0, count: (cols + 1) * (rows + 1))
        for r in 0...rows {
            for c in 0...cols {
                let e = bounds.e0 + Double(c) * step, n = bounds.n0 + Double(r) * step
                let p = frame.real(e, n)
                let h = (park.height(p.e, p.n) ?? 20) - frame.lift
                z[r * (cols + 1) + c] = h
                floor = min(floor, h)
            }
        }
        var cells: [Scenery.Cell] = []
        cells.reserveCapacity(cols * rows)
        for r in 0..<rows {
            for c in 0..<cols {
                let e = bounds.e0 + Double(c) * step, n = bounds.n0 + Double(r) * step
                let centre = frame.real(e + step / 2, n + step / 2)
                let cover = park.cover(centre.e, centre.n) ?? .lawn
                func corner(_ dc: Int, _ dr: Int) -> SIMD3<Double> {
                    SIMD3(e + Double(dc) * step, n + Double(dr) * step, z[(r + dr) * (cols + 1) + c + dc])
                }
                cells.append(.init(corners: [corner(0, 0), corner(1, 0), corner(1, 1), corner(0, 1)], cover: cover))
            }
        }
        let line = spine(track)
        var trees: [Scenery.Tree] = []
        for t in park.trees {
            let p = frame.course(t.e, t.n)
            guard p.e > bounds.e0, p.e < bounds.e1, p.n > bounds.n0, p.n < bounds.n1 else { continue }
            guard clearance(p.e, p.n, line) > 0.7 else { continue }
            if park.cover(t.e, t.n) == .water { continue }
            trees.append(.init(east: p.e, north: p.n, base: (park.height(t.e, t.n) ?? 20) - frame.lift, height: t.height))
        }
        var blocks: [Scenery.Block] = []
        for b in park.blocks where b.corners.count >= 3 {
            let corners = b.corners.map { c -> SIMD2<Double> in let p = frame.course(c.e, c.n); return SIMD2(p.e, p.n) }
            guard !corners.contains(where: { clearance($0.x, $0.y, line) < 1 }) else { continue }
            let base = b.base - frame.lift
            blocks.append(.init(corners: corners, base: base, top: base + b.height, far: false))
        }
        // The city around the park stands on ground near 25 m above the sea.
        for s in park.skyline {
            let half = max(s.width, 8) / 2
            let corners = [(-half, -half), (half, -half), (half, half), (-half, half)].map { d -> SIMD2<Double> in
                let p = frame.course(s.e + d.0, s.n + d.1); return SIMD2(p.e, p.n)
            }
            let base = 25 + s.base - frame.lift
            blocks.append(.init(corners: corners, base: base, top: 25 + s.height - frame.lift, far: true))
        }
        let ground: (Double, Double) -> Double = { e, n in
            let p = frame.real(e, n); return (park.height(p.e, p.n) ?? 20) - frame.lift
        }
        let start = frame.real(0, 0)
        let near = park.landmarks.min { hypot($0.e - start.e, $0.n - start.n) < hypot($1.e - start.e, $1.n - start.n) }
        let place = near.map { "\(World.centralPark.name), by \($0.name)" } ?? World.centralPark.name
        return Scenery(world: .centralPark, cells: cells, floor: floor, trees: trees, blocks: blocks, props: [],
                       posts: posts(track, ground: ground), place: place, credit: park.credit, frame: frame, park: park)
    }

    // MARK: - the built places

    private static func builtScenery(_ level: Level, track: Track) -> Scenery {
        let world = level.world
        let lowest = track.samples.filter(\.floor).map(\.height).min() ?? 0
        let floor = lowest - world.deck
        var dice = Dice(UInt64(level.number) &* 104_729 &+ 17)
        let line = spine(track)
        let bounds = box(track, margin: 34)

        var props: [Scenery.Prop] = []
        func fits(_ kind: Scenery.PropKind, _ e: Double, _ n: Double, overCourse: Bool) -> Bool {
            if !overCourse, clearance(e, n, line) < kind.radius + 0.3 { return false }
            return !props.contains { !$0.kind.flat && !kind.flat && hypot($0.east - e, $0.north - n) < $0.kind.radius + kind.radius + 0.4 }
        }
        // What you would land in, under every gap.
        var i = 0
        let samples = track.samples
        while i < samples.count {
            guard !samples[i].floor else { i += 1; continue }
            var j = i
            while j < samples.count && !samples[j].floor { j += 1 }
            let mid = samples[(i + j) / 2]
            let kind: Scenery.PropKind = world == .backyard ? .kiddiePool : world == .playground ? .sandbox : .cushion
            props.append(.init(kind: kind, east: mid.east, north: mid.north, base: floor, yaw: mid.heading))
            i = j
        }
        let kinds: [Scenery.PropKind]
        switch world {
        case .playground: kinds = [.slide, .swings, .climbingFrame, .seesaw, .springRider, .bench, .bush, .springRider]
        case .backyard: kinds = [.shed, .grill, .parasol, .gardenBed, .trampoline, .lawnChair, .bush, .gardenBed, .lawnChair]
        default: kinds = [.sofa, .armchair, .coffeeTable, .bookshelf, .floorLamp, .tvStand, .pottedPlant, .armchair]
        }
        var s = 2.5
        var side = 1.0
        while s < track.length - 1 {
            let here = track.at(s)
            let kind = dice.pick(kinds)
            let x = side * (here.halfWidth + 0.45 + kind.radius + dice.between(0, 1.6))
            let p = here.point(x: x)
            if fits(kind, p.east, p.north, overCourse: false) {
                let facing = here.heading + (side > 0 ? -Double.pi / 2 : Double.pi / 2) + dice.between(-0.3, 0.3)
                props.append(.init(kind: kind, east: p.east, north: p.north, base: floor, yaw: facing))
            }
            if world == .livingRoom, Int(s) % 18 < 4, dice.next() < 0.5 {
                props.append(.init(kind: .rug, east: here.east, north: here.north, base: floor, yaw: here.heading))
            }
            side = dice.next() < 0.7 ? -side : side
            s += dice.between(3.2, 5.5)
        }
        // Trees in the playground and the backyard, further out.
        var trees: [Scenery.Tree] = []
        if world != .livingRoom {
            for _ in 0..<70 {
                let e = dice.between(bounds.e0, bounds.e1), n = dice.between(bounds.n0, bounds.n1)
                guard clearance(e, n, line) > 6 else { continue }
                trees.append(.init(east: e, north: n, base: floor, height: dice.between(6, 13)))
            }
        }
        // The floor: in squares of 4 m, by what it is near the course.
        var cells: [Scenery.Cell] = []
        let step = 4.0
        var n = bounds.n0
        while n < bounds.n1 {
            var e = bounds.e0
            while e < bounds.e1 {
                let d = clearance(e + step / 2, n + step / 2, line)
                let cover: Cover
                switch world {
                case .playground: cover = d < 7 ? .mulch : .lawn
                case .backyard: cover = d < 2.5 && Int((e + n) / step) % 5 == 0 ? .patio : .lawn
                default: cover = .floor
                }
                cells.append(.init(corners: [SIMD3(e, n, floor), SIMD3(e + step, n, floor),
                                             SIMD3(e + step, n + step, floor), SIMD3(e, n + step, floor)], cover: cover))
                e += step
            }
            n += step
        }
        return Scenery(world: world, cells: cells, floor: floor, trees: trees, blocks: [], props: props,
                       posts: posts(track, ground: { _, _ in floor }), place: world.name, credit: nil,
                       frame: nil, park: nil)
    }

    // MARK: - shared pieces

    static func worldFor(_ number: Int) -> World {
        World.allCases[(max(number, 1) - 1) / 3 % World.allCases.count]
    }

    /// The course centre every metre, for distance checks.
    private static func spine(_ track: Track) -> [(e: Double, n: Double, half: Double)] {
        track.samples.enumerated().compactMap { i, s in i % 20 == 0 ? (s.east, s.north, s.halfWidth) : nil }
    }

    /// Metres from a point to the nearest edge of the course (negative inside it).
    static func clearance(_ e: Double, _ n: Double, _ line: [(e: Double, n: Double, half: Double)]) -> Double {
        line.reduce(Double.infinity) { min($0, hypot($1.e - e, $1.n - n) - $1.half) }
    }

    private static func box(_ track: Track, margin: Double) -> (e0: Double, e1: Double, n0: Double, n1: Double) {
        let es = track.samples.map(\.east), ns = track.samples.map(\.north)
        return ((es.min() ?? 0) - margin, (es.max() ?? 0) + margin, (ns.min() ?? 0) - margin, (ns.max() ?? 0) + margin)
    }

    /// Legs under the course every three metres, a pair at a time.
    private static func posts(_ track: Track, ground: (Double, Double) -> Double) -> [Scenery.Post] {
        var out: [Scenery.Post] = []
        var next = 0.0
        for s in track.samples where s.floor && s.s >= next {
            next = s.s + 3
            for x in [s.halfWidth - 0.06, -(s.halfWidth - 0.06)] {
                let p = s.point(x: x)
                let bottom = ground(p.east, p.north)
                if p.height - 0.1 > bottom { out.append(.init(east: p.east, north: p.north, top: p.height - 0.1, bottom: bottom)) }
            }
        }
        return out
    }
}
