import Foundation

/// The duck's own map of a room: what Pollen's `mapd` keeps on the robot,
/// read over the control lane, drawn for a child and exported for a lab.
///
/// THE ROBOT MAKES THE MAP; THIS APP ONLY SHOWS IT. `mapd` builds a floor plan
/// from the head distance sensor and the legs, keeps it across reboots, and
/// knows where the duck is in it or says why not
/// (pollen-robotics/microduck `docs/design/mapping-design.md`). `autod`, the
/// duck on its own, is what walks it about and stops to look. This file decodes
/// `map.status` and `map.grid` (duck-ipc-proto `MapStatusResult`,
/// `MapGridResult`, API v59 and later) and turns them into a picture and words.
/// Nothing here estimates a pose or a wall.
///
/// EVERY FIELD IS OPTIONAL ON THE WAY IN. The robot's types are
/// `#[serde(default)]`, so a field it leaves out means its default, and a
/// newer robot may add fields. Decoding never fails on either.
public enum RoomMap {

    // MARK: - what the robot says

    public struct Pose: Codable, Equatable, Sendable {
        public var x: Double
        public var y: Double
        public var yaw: Double
        public init(x: Double, y: Double, yaw: Double) { self.x = x; self.y = y; self.yaw = yaw }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            x = try c.decodeIfPresent(Double.self, forKey: .x) ?? 0
            y = try c.decodeIfPresent(Double.self, forKey: .y) ?? 0
            yaw = try c.decodeIfPresent(Double.self, forKey: .yaw) ?? 0
        }
    }

    /// `map.state`: where the duck is, or why it does not know.
    public struct State: Codable, Equatable, Sendable {
        public var tNs: UInt64
        public var pose: Pose?
        /// `boot`, `carried`, `bumped`, `sat`, `fell`, `contradiction`, or a
        /// word this app does not know yet, which still means lost.
        public var lost: String?
        /// Standing still and looking: the stop is going into the map.
        public var collecting: Bool
        public var keyframes: Int

        enum CodingKeys: String, CodingKey { case tNs = "t_ns", pose, lost, collecting, keyframes }

        public init(tNs: UInt64 = 0, pose: Pose? = nil, lost: String? = nil,
                    collecting: Bool = false, keyframes: Int = 0) {
            self.tNs = tNs; self.pose = pose; self.lost = lost
            self.collecting = collecting; self.keyframes = keyframes
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            tNs = try c.decodeIfPresent(UInt64.self, forKey: .tNs) ?? 0
            pose = try c.decodeIfPresent(Pose.self, forKey: .pose)
            lost = try c.decodeIfPresent(String.self, forKey: .lost)
            collecting = try c.decodeIfPresent(Bool.self, forKey: .collecting) ?? false
            keyframes = try c.decodeIfPresent(Int.self, forKey: .keyframes) ?? 0
        }
    }

    /// `map.status`.
    public struct Status: Codable, Equatable, Sendable {
        public var state: State
        /// Why it is not mapping at all. Absent while the inputs flow.
        public var unavailable: String?
        public var loops: Int
        public var relocalizations: Int
        public var islandKeyframes: Int
        public var path: String
        public var savedAt: UInt64?

        enum CodingKeys: String, CodingKey {
            case state, unavailable, loops, relocalizations
            case islandKeyframes = "island_keyframes", path, savedAt = "saved_at"
        }

        public init(state: State = State(), unavailable: String? = nil, loops: Int = 0,
                    relocalizations: Int = 0, islandKeyframes: Int = 0, path: String = "",
                    savedAt: UInt64? = nil) {
            self.state = state; self.unavailable = unavailable; self.loops = loops
            self.relocalizations = relocalizations; self.islandKeyframes = islandKeyframes
            self.path = path; self.savedAt = savedAt
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            state = try c.decodeIfPresent(State.self, forKey: .state) ?? State()
            unavailable = try c.decodeIfPresent(String.self, forKey: .unavailable)
            loops = try c.decodeIfPresent(Int.self, forKey: .loops) ?? 0
            relocalizations = try c.decodeIfPresent(Int.self, forKey: .relocalizations) ?? 0
            islandKeyframes = try c.decodeIfPresent(Int.self, forKey: .islandKeyframes) ?? 0
            path = try c.decodeIfPresent(String.self, forKey: .path) ?? ""
            savedAt = try c.decodeIfPresent(UInt64.self, forKey: .savedAt)
        }
    }

    /// `map.grid`: one character a cell, row-major from the lowest y.
    /// `?` unknown, `.` floor, `#` something in the way.
    public struct Grid: Codable, Equatable, Sendable {
        public var resM: Double
        public var origin: [Double]
        public var width: Int
        public var height: Int
        public var cells: String
        public var keyframes: [Pose]
        public var pose: Pose?

        enum CodingKeys: String, CodingKey { case resM = "res_m", origin, width, height, cells, keyframes, pose }

        public init(resM: Double, origin: [Double], width: Int, height: Int, cells: String,
                    keyframes: [Pose] = [], pose: Pose? = nil) {
            self.resM = resM; self.origin = origin; self.width = width; self.height = height
            self.cells = cells; self.keyframes = keyframes; self.pose = pose
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            resM = try c.decodeIfPresent(Double.self, forKey: .resM) ?? 0
            origin = try c.decodeIfPresent([Double].self, forKey: .origin) ?? [0, 0]
            width = try c.decodeIfPresent(Int.self, forKey: .width) ?? 0
            height = try c.decodeIfPresent(Int.self, forKey: .height) ?? 0
            cells = try c.decodeIfPresent(String.self, forKey: .cells) ?? ""
            keyframes = try c.decodeIfPresent([Pose].self, forKey: .keyframes) ?? []
            pose = try c.decodeIfPresent(Pose.self, forKey: .pose)
        }

        public var originX: Double { origin.first ?? 0 }
        public var originY: Double { origin.count > 1 ? origin[1] : 0 }
        /// A grid whose cell string matches its size. Anything else is drawn as nothing.
        public var isWhole: Bool { width > 0 && height > 0 && resM > 0 && cells.utf8.count == width * height }
        public var isEmpty: Bool { !cells.utf8.contains(UInt8(ascii: ".")) && !cells.utf8.contains(UInt8(ascii: "#")) }
    }

    /// `IntentResult`: refusals come back as `accepted: false`, not as errors.
    public struct Intent: Codable, Equatable, Sendable {
        public var accepted: Bool
        public var reason: String?
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            accepted = try c.decodeIfPresent(Bool.self, forKey: .accepted) ?? false
            reason = try c.decodeIfPresent(String.self, forKey: .reason)
        }
        enum CodingKeys: String, CodingKey { case accepted, reason }
    }

    /// `robot.mode`'s answer; only the switch this screen reads.
    public struct Mode: Codable, Equatable, Sendable {
        public var mode: String
        public var autonomous: Bool
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            mode = try c.decodeIfPresent(String.self, forKey: .mode) ?? "walk"
            autonomous = try c.decodeIfPresent(Bool.self, forKey: .autonomous) ?? false
        }
        enum CodingKeys: String, CodingKey { case mode, autonomous }
    }

    public static func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        try JSONDecoder().decode(T.self, from: data)
    }

    // MARK: - the calls, by Pollen's names

    public enum Method {
        public static let status = "map.status"
        public static let grid = "map.grid"
        public static let wipe = "map.wipe"
        public static let autonomous = "robot.autonomous"
        public static let mode = "robot.mode"
    }

    /// The grid is asked for at 10 cm: a room of 8 by 6 m is 4,800 cells,
    /// plenty for a child's picture and small on the control lane.
    public static let drawRes = 0.1

    public static func gridParams(res: Double = drawRes) -> Data {
        Data(#"{"res_m":\#(res)}"#.utf8)
    }

    public static func autonomousParams(on: Bool) -> Data {
        Data(#"{"active":\#(on)}"#.utf8)
    }

    /// How often the screen asks. Status every 2 s and the grid every 10 s is
    /// 36 calls a minute, a thirtieth of the rendezvous's limit per peer.
    public static let statusEvery: TimeInterval = 2
    public static let gridEvery: TimeInterval = 10

    /// The wait between polls, for `Task.sleep`.
    public static let pollNanoseconds = UInt64(statusEvery * 1_000_000_000)

    /// Whether poll number `tick` (1, 2, 3, ...) also fetches the grid.
    public static func fetchesGrid(onTick tick: Int) -> Bool {
        tick > 0 && tick % max(1, Int((gridEvery / statusEvery).rounded())) == 0
    }

    // MARK: - what a child sees

    public enum Phase: Equatable, Sendable {
        /// Connected, the duck is not exploring.
        case resting
        /// Exploring and knows where it is.
        case exploring(looking: Bool)
        /// Exploring, but lost, with the robot's reason.
        case lost(String)
        /// The map cannot run at all, with the robot's reason (Lab view only).
        case cannotMap(String)
        /// Over a connection that cannot read the map (Bluetooth today): what
        /// the duck is doing, from `robot.mode`, with the map left on the duck.
        case exploringMapOnDuck
        case restingMapOnDuck

        public static func from(status: Status, exploring: Bool) -> Phase {
            if let why = status.unavailable { return .cannotMap(why) }
            guard exploring else { return .resting }
            if let lost = status.state.lost { return .lost(lost) }
            if status.state.pose == nil { return .lost("boot") }
            return .exploring(looking: status.state.collecting)
        }
    }

    /// Big words first, one short line under them. Read aloud, every one is
    /// something a six-year-old already says.
    public struct Words: Equatable, Sendable {
        public let big: String
        public let small: String
        public let symbol: String
    }

    public static func words(_ phase: Phase) -> Words {
        switch phase {
        case .resting:
            return Words(big: "Ready to explore",
                         small: "Press the big button and your duck walks around and draws a map.",
                         symbol: "map")
        case .exploring(looking: true):
            return Words(big: "Looking around",
                         small: "Your duck stands still and looks. That is how the map grows.",
                         symbol: "eyes")
        case .exploring(looking: false):
            return Words(big: "Exploring!",
                         small: "Your duck is walking to somewhere new.",
                         symbol: "figure.walk")
        case .lost(let why):
            switch why {
            case "carried":
                return Words(big: "Whee! Someone carried me",
                             small: "I will look around to find where I am.", symbol: "questionmark.circle")
            case "bumped":
                return Words(big: "Oops, a bump",
                             small: "I am checking that I am still in the same spot.", symbol: "questionmark.circle")
            case "sat":
                return Words(big: "I sat down",
                             small: "Am I in the same spot? I will look and see.", symbol: "questionmark.circle")
            case "fell":
                return Words(big: "I fell over",
                             small: "I will look around near where I fell.", symbol: "questionmark.circle")
            case "boot":
                return Words(big: "Where am I?",
                             small: "I just woke up. I will look around until I know this room.",
                             symbol: "questionmark.circle")
            default:
                return Words(big: "Hmm, this looks different",
                             small: "I will look around to find where I am.", symbol: "questionmark.circle")
            }
        case .exploringMapOnDuck:
            return Words(big: "Exploring!",
                         small: "Your duck is walking around and drawing a map in its head.",
                         symbol: "figure.walk")
        case .restingMapOnDuck:
            return Words(big: "Ready to explore",
                         small: "Press the big button and your duck walks around and learns your room.",
                         symbol: "map")
        case .cannotMap:
            return Words(big: "My map cannot start",
                         small: "Ask a grown-up to open the Lab view and read why.",
                         symbol: "exclamationmark.triangle")
        }
    }

    public static let title = "Explore my room"
    public static let rowLine = "Your duck walks around and draws a map."
    public static let goButton = "Explore!"
    public static let stopButton = "Stop exploring"
    public static let startOverButton = "Start over"
    public static let startOverHint = "Grown-ups: press and hold to erase the map. It cannot be undone."
    public static let stickerHint = "Tap a sticker, then tap the map to put it there."
    public static let noVideo = "This connection carries the map, not the camera."
    public static let needSignIn =
        "To see your duck's map, sign in with Hugging Face in My Microduck, and sign your duck in "
      + "with `account login` on the robot."
    public static let needDuck = "No Microduck on this account yet."
    public static let emptyMap = "No map yet. It starts the first time your duck stops to look."
    public static let notOfficial = "Microduck Studio is not the official Microduck app."

    // MARK: - the picture

    /// A rectangle in view points, y down. Kept free of CoreGraphics so it is
    /// tested on Linux; the app turns it into a `CGRect` and fills it.
    public struct Box: Equatable, Sendable {
        public var x: Double, y: Double, w: Double, h: Double
        public init(x: Double, y: Double, w: Double, h: Double) { self.x = x; self.y = y; self.w = w; self.h = h }
    }

    public struct Point: Equatable, Sendable {
        public var x: Double, y: Double
        public init(x: Double, y: Double) { self.x = x; self.y = y }
    }

    /// The grid fitted into a view, north up (map +y is up the screen), with a
    /// margin, square cells, centred. Runs of the same cell in a row become one
    /// box, so a 100-cell wall is one rectangle to fill.
    public struct Drawing: Equatable, Sendable {
        public let floor: [Box]
        public let walls: [Box]
        public let stops: [Point]
        public let duck: Point?
        /// The duck's heading on screen, radians clockwise from up.
        public let duckTurn: Double
        public let cell: Double
        let originX: Double, originY: Double, left: Double, bottom: Double

        /// View point to map metres, for placing a sticker.
        public func mapPoint(_ p: Point) -> Point {
            Point(x: originX + (p.x - left) / cell * resM, y: originY + (bottom - p.y) / cell * resM)
        }

        /// Map metres to view point, for drawing a sticker.
        public func viewPoint(_ p: Point) -> Point {
            Point(x: left + (p.x - originX) / resM * cell, y: bottom - (p.y - originY) / resM * cell)
        }

        let resM: Double
    }

    public static func drawing(_ grid: Grid, width: Double, height: Double, margin: Double = 16) -> Drawing? {
        guard grid.isWhole, width > 2 * margin, height > 2 * margin else { return nil }
        let cell = min((width - 2 * margin) / Double(grid.width), (height - 2 * margin) / Double(grid.height))
        let left = (width - cell * Double(grid.width)) / 2
        let top = (height - cell * Double(grid.height)) / 2
        let bottom = top + cell * Double(grid.height)
        let bytes = Array(grid.cells.utf8)
        var floor: [Box] = [], walls: [Box] = []
        for j in 0..<grid.height {
            let y = bottom - Double(j + 1) * cell
            var i = 0
            while i < grid.width {
                let kind = bytes[j * grid.width + i]
                var end = i + 1
                while end < grid.width, bytes[j * grid.width + end] == kind { end += 1 }
                let box = Box(x: left + Double(i) * cell, y: y, w: Double(end - i) * cell, h: cell)
                if kind == UInt8(ascii: "#") { walls.append(box) } else if kind == UInt8(ascii: ".") { floor.append(box) }
                i = end
            }
        }
        func view(_ p: Pose) -> Point {
            Point(x: left + (p.x - grid.originX) / grid.resM * cell, y: bottom - (p.y - grid.originY) / grid.resM * cell)
        }
        return Drawing(floor: floor, walls: walls, stops: grid.keyframes.map(view),
                       duck: grid.pose.map(view),
                       // Map yaw is counter-clockwise from +x; the screen turns clockwise from up.
                       duckTurn: grid.pose.map { Double.pi / 2 - $0.yaw } ?? 0,
                       cell: cell, originX: grid.originX, originY: grid.originY,
                       left: left, bottom: bottom, resM: grid.resM)
    }

    // MARK: - stickers

    /// Places a child names on the map. Kept by this app, in the map's own
    /// metres, per duck. A wiped map wipes them too: the frame they were in is gone.
    public struct Sticker: Codable, Equatable, Identifiable, Sendable {
        public enum Kind: String, Codable, CaseIterable, Sendable {
            case bed, couch, kitchen, toys, door, plant, bath, star

            public var name: String {
                switch self {
                case .bed: return "Bed"
                case .couch: return "Couch"
                case .kitchen: return "Kitchen"
                case .toys: return "Toys"
                case .door: return "Door"
                case .plant: return "Plant"
                case .bath: return "Bath"
                case .star: return "My spot"
                }
            }

            public var symbol: String {
                switch self {
                case .bed: return "bed.double.fill"
                case .couch: return "sofa.fill"
                case .kitchen: return "fork.knife"
                case .toys: return "teddybear.fill"
                case .door: return "door.left.hand.open"
                case .plant: return "leaf.fill"
                case .bath: return "bathtub.fill"
                case .star: return "star.fill"
                }
            }
        }

        public var id: UUID
        public var kind: Kind
        public var x: Double
        public var y: Double

        public init(id: UUID = UUID(), kind: Kind, x: Double, y: Double) {
            self.id = id; self.kind = kind; self.x = x; self.y = y
        }
    }

    /// A tap near a sticker that is already there moves it rather than adding
    /// a second one of the same kind: a room has one bed in a child's map.
    public static func place(_ kind: Sticker.Kind, at p: Point, in stickers: [Sticker]) -> [Sticker] {
        var out = stickers.filter { $0.kind != kind }
        out.append(Sticker(kind: kind, x: p.x, y: p.y))
        return out
    }

    /// Where a duck's stickers are kept, by the duck's name on the account.
    public static func stickerKey(duck: String) -> String { "roommap.stickers.\(duck)" }

    // MARK: - for the lab

    /// The grid as a binary PGM, the bytes `robotctl map show --pgm` writes:
    /// north up, `#` black, `.` white, unknown grey 160.
    public static func pgm(_ grid: Grid) -> Data? {
        guard grid.isWhole else { return nil }
        var out = Data("P5\n\(grid.width) \(grid.height)\n255\n".utf8)
        let bytes = Array(grid.cells.utf8)
        for j in stride(from: grid.height - 1, through: 0, by: -1) {
            for i in 0..<grid.width {
                switch bytes[j * grid.width + i] {
                case UInt8(ascii: "#"): out.append(0)
                case UInt8(ascii: "."): out.append(255)
                default: out.append(160)
                }
            }
        }
        return out
    }

    /// One row of the session timeline: what the phone heard, when.
    public struct Sample: Codable, Equatable, Sendable {
        public var at: Date
        public var status: Status
        public init(at: Date, status: Status) { self.at = at; self.status = status }
    }

    public static let csvHeader =
        "phone_time_iso,robot_t_ns,x_m,y_m,yaw_rad,lost,collecting,keyframes,island_keyframes,loops,relocalizations,unavailable"

    /// The timeline as CSV. Times are the phone's clock and the robot's
    /// `CLOCK_MONOTONIC` side by side; nothing is converted.
    public static func csv(_ samples: [Sample]) -> String {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        func field(_ s: String?) -> String {
            guard let s, !s.isEmpty else { return "" }
            return s.contains(",") || s.contains("\"") ? "\"\(s.replacingOccurrences(of: "\"", with: "\"\""))\"" : s
        }
        var lines = [csvHeader]
        for sample in samples {
            let st = sample.status.state
            let p = st.pose
            lines.append([
                iso.string(from: sample.at), String(st.tNs),
                p.map { String($0.x) } ?? "", p.map { String($0.y) } ?? "", p.map { String($0.yaw) } ?? "",
                field(st.lost), st.collecting ? "1" : "0", String(st.keyframes),
                String(sample.status.islandKeyframes), String(sample.status.loops),
                String(sample.status.relocalizations), field(sample.status.unavailable),
            ].joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Changes worth a line in the Lab view's timeline: found, lost (and why),
    /// a loop closed, a relocalization. Not every poll.
    public static func events(from old: Status?, to new: Status) -> [String] {
        guard let old else { return ["connected: \(new.state.keyframes) stops in the map"] }
        var out: [String] = []
        if old.state.lost != new.state.lost {
            if let why = new.state.lost { out.append("lost: \(why)") } else { out.append("found itself") }
        }
        if new.loops > old.loops { out.append("loop closed (\(new.loops) so far)") }
        if new.relocalizations > old.relocalizations { out.append("relocalized (\(new.relocalizations) so far)") }
        if old.unavailable != new.unavailable {
            out.append(new.unavailable.map { "not mapping: \($0)" } ?? "mapping again")
        }
        if new.state.keyframes < old.state.keyframes { out.append("map erased") }
        return out
    }

    /// What goes in the export folder, by file name. The raw answers are kept
    /// byte for byte so a reader at Pollen sees exactly what `mapd` said.
    public static func exportFiles(lastStatus: Data?, lastGrid: Data?, grid: Grid?,
                                   samples: [Sample], events: [String], duck: String,
                                   appVersion: String, at now: Date) -> [String: Data] {
        var files: [String: Data] = [:]
        if let lastStatus { files["map_status.json"] = lastStatus }
        if let lastGrid { files["map_grid.json"] = lastGrid }
        if let grid, let image = pgm(grid) { files["map.pgm"] = image }
        files["timeline.csv"] = Data(csv(samples).utf8)
        files["events.txt"] = Data((events.joined(separator: "\n") + "\n").utf8)
        let iso = ISO8601DateFormatter()
        let readme = """
        Microduck map session, exported by Microduck Studio \(appVersion)
        (an independent app, not the official Microduck app).

        duck: \(duck)
        exported: \(iso.string(from: now))
        transport: Pollen's rendezvous control lane (map.status every \(Int(statusEvery)) s, map.grid at \(drawRes) m every \(Int(gridEvery)) s)

        map_status.json  the last map.status answer, as the robot sent it
        map_grid.json    the last map.grid answer, as the robot sent it
        map.pgm          that grid as robotctl map show --pgm writes it
        timeline.csv     every map.status this phone received: phone time, robot t_ns, pose, lost, stops
        events.txt       lost, found, loop closures, relocalizations, in order

        Nothing here was computed by the app except the PGM and the CSV layout.

        """
        files["README.txt"] = Data(readme.utf8)
        return files
    }
}
