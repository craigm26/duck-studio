import XCTest
@testable import StudioKit

/// The map is the robot's. These pin the decoding to the field names in
/// duck-ipc-proto (`MapStatusResult`, `MapGridResult`, serde snake_case), the
/// picture to `robotctl map show`, and the words to things a child says.
final class RoomMapTests: XCTestCase {

    // As `mapd` sends it (duck-ipc-proto lib.rs, MapStatusResult).
    let statusJSON = #"""
    {"state":{"t_ns":123456789,"pose":{"x":1.5,"y":-0.25,"yaw":0.5},"collecting":true,"keyframes":42},
     "loops":3,"relocalizations":1,"island_keyframes":2,"path":"/var/lib/mapd/map.json","saved_at":1764400000}
    """#

    func testStatusDecodesEveryFieldByTheRobotsNames() throws {
        let s = try RoomMap.decode(RoomMap.Status.self, Data(statusJSON.utf8))
        XCTAssertEqual(s.state.tNs, 123456789)
        XCTAssertEqual(s.state.pose, RoomMap.Pose(x: 1.5, y: -0.25, yaw: 0.5))
        XCTAssertTrue(s.state.collecting)
        XCTAssertEqual(s.state.keyframes, 42)
        XCTAssertEqual(s.loops, 3)
        XCTAssertEqual(s.relocalizations, 1)
        XCTAssertEqual(s.islandKeyframes, 2)
        XCTAssertEqual(s.savedAt, 1764400000)
        XCTAssertNil(s.unavailable)
    }

    func testMissingFieldsAreDefaultsAndNewFieldsAreIgnoredAsSerdeDefaultMeans() throws {
        let s = try RoomMap.decode(RoomMap.Status.self, Data(#"{"state":{"lost":"carried"},"future_field":9}"#.utf8))
        XCTAssertEqual(s.state.lost, "carried")
        XCTAssertNil(s.state.pose)
        XCTAssertEqual(s.state.keyframes, 0)
        XCTAssertEqual(try RoomMap.decode(RoomMap.Status.self, Data("{}".utf8)), RoomMap.Status())
    }

    func testGridDecodesAndKnowsWhenItIsWhole() throws {
        let g = try RoomMap.decode(RoomMap.Grid.self, Data(#"""
        {"res_m":1.0,"origin":[0.0,0.0],"width":3,"height":2,"cells":"###...","keyframes":[{"x":0.5,"y":1.5,"yaw":0}],"pose":{"x":1.5,"y":1.5,"yaw":0}}
        """#.utf8))
        XCTAssertTrue(g.isWhole)
        XCTAssertFalse(g.isEmpty)
        XCTAssertEqual(g.keyframes.count, 1)
        var short = g
        short.cells = "###"
        XCTAssertFalse(short.isWhole)
        XCTAssertNil(RoomMap.drawing(short, width: 300, height: 300), "a mismatched grid draws nothing")
    }

    // MARK: - what a child sees

    func testPhaseFollowsTheRobot() {
        var s = RoomMap.Status()
        XCTAssertEqual(RoomMap.Phase.from(status: s, exploring: false), .resting)
        XCTAssertEqual(RoomMap.Phase.from(status: s, exploring: true), .lost("boot"), "no pose yet is not knowing where it is")
        s.state.pose = RoomMap.Pose(x: 0, y: 0, yaw: 0)
        s.state.collecting = true
        XCTAssertEqual(RoomMap.Phase.from(status: s, exploring: true), .exploring(looking: true))
        s.state.lost = "fell"
        XCTAssertEqual(RoomMap.Phase.from(status: s, exploring: true), .lost("fell"))
        s.unavailable = "tofd unreachable"
        XCTAssertEqual(RoomMap.Phase.from(status: s, exploring: true), .cannotMap("tofd unreachable"))
    }

    func testEveryLostReasonHasKidWordsAndAnUnknownOneStillReadsAsLost() {
        for why in ["boot", "carried", "bumped", "sat", "fell", "contradiction", "a-word-from-2027"] {
            let w = RoomMap.words(.lost(why))
            XCTAssertFalse(w.big.isEmpty)
            XCTAssertEqual(w.symbol, "questionmark.circle", why)
        }
        XCTAssertEqual(RoomMap.words(.lost("a-word-from-2027")), RoomMap.words(.lost("contradiction")))
    }

    func testKidWordsAreShortPlainAndNeverTheRobotsJargon() {
        let phases: [RoomMap.Phase] = [.resting, .exploring(looking: true), .exploring(looking: false),
                                       .lost("boot"), .lost("carried"), .lost("bumped"), .lost("sat"),
                                       .lost("fell"), .lost("x"), .cannotMap("tofd")]
        let jargon = ["keyframe", "reloc", "odometry", "ToF", "contradiction", "mapd", "autod", "pose", "\u{2014}"]
        for phase in phases {
            let w = RoomMap.words(phase)
            XCTAssertLessThanOrEqual(w.big.split(separator: " ").count, 6, w.big)
            XCTAssertLessThanOrEqual(w.small.split(separator: " ").count, 16, w.small)
            for word in jargon {
                XCTAssertFalse(w.big.contains(word) || w.small.contains(word), "\(word) in \(w)")
            }
        }
    }

    // MARK: - the picture

    func testDrawingIsNorthUpLikeRobotctlAndMergesRuns() throws {
        // Row 0 is the lowest y: a wall along the bottom, floor above it.
        let g = RoomMap.Grid(resM: 1, origin: [0, 0], width: 3, height: 2, cells: "###...",
                             keyframes: [], pose: RoomMap.Pose(x: 1.5, y: 1.5, yaw: .pi / 2))
        let d = try XCTUnwrap(RoomMap.drawing(g, width: 100, height: 100, margin: 20))
        XCTAssertEqual(d.walls.count, 1, "one run, one box")
        XCTAssertEqual(d.floor.count, 1)
        XCTAssertGreaterThan(d.walls[0].y, d.floor[0].y, "the wall is the lowest row, so lowest on screen")
        XCTAssertEqual(d.walls[0].w, 3 * d.cell, accuracy: 1e-9)
        let duck = try XCTUnwrap(d.duck)
        XCTAssertEqual(duck.y, d.floor[0].y + d.cell / 2, accuracy: 1e-9, "the duck is in the top row's middle")
        XCTAssertEqual(d.duckTurn, 0, accuracy: 1e-9, "facing +y is facing up the screen")
    }

    func testATapMapsBackToMetresAndAStickerLandsWhereItWasTapped() throws {
        let g = RoomMap.Grid(resM: 0.1, origin: [-2, -1], width: 40, height: 30,
                             cells: String(repeating: ".", count: 1200))
        let d = try XCTUnwrap(RoomMap.drawing(g, width: 390, height: 500))
        let tap = RoomMap.Point(x: 200, y: 260)
        let metres = d.mapPoint(tap)
        let back = d.viewPoint(metres)
        XCTAssertEqual(back.x, tap.x, accuracy: 1e-9)
        XCTAssertEqual(back.y, tap.y, accuracy: 1e-9)
        XCTAssertGreaterThan(metres.x, -2)
        XCTAssertLessThan(metres.x, 2)
    }

    func testOneStickerOfAKindAndTheirKeyIsPerDuck() {
        var stickers = RoomMap.place(.bed, at: .init(x: 1, y: 1), in: [])
        stickers = RoomMap.place(.toys, at: .init(x: 2, y: 2), in: stickers)
        stickers = RoomMap.place(.bed, at: .init(x: 3, y: 3), in: stickers)
        XCTAssertEqual(stickers.filter { $0.kind == .bed }.count, 1)
        XCTAssertEqual(stickers.first { $0.kind == .bed }?.x, 3)
        XCTAssertNotEqual(RoomMap.stickerKey(duck: "a"), RoomMap.stickerKey(duck: "b"))
        for kind in RoomMap.Sticker.Kind.allCases { XCTAssertFalse(kind.name.isEmpty) }
    }

    // MARK: - for the lab

    func testPGMIsByteForByteWhatRobotctlWrites() throws {
        let g = RoomMap.Grid(resM: 1, origin: [0, 0], width: 3, height: 2, cells: "#?.#..")
        let pgm = try XCTUnwrap(RoomMap.pgm(g))
        let header = Data("P5\n3 2\n255\n".utf8)
        XCTAssertEqual(pgm.prefix(header.count), header)
        // North up: the top row of the image is the grid's last row.
        XCTAssertEqual(Array(pgm.dropFirst(header.count)), [0, 255, 255, 0, 160, 255])
    }

    func testTheTimelineIsOneCSVRowPerStatusWithBothClocks() throws {
        let s = try RoomMap.decode(RoomMap.Status.self, Data(statusJSON.utf8))
        var lost = RoomMap.Status()
        lost.state.lost = "sat, then carried"
        let csv = RoomMap.csv([.init(at: Date(timeIntervalSince1970: 0), status: s),
                               .init(at: Date(timeIntervalSince1970: 2), status: lost)])
        let lines = csv.split(separator: "\n")
        XCTAssertEqual(lines.count, 3)
        XCTAssertEqual(String(lines[0]), RoomMap.csvHeader)
        XCTAssertTrue(lines[1].contains(",123456789,1.5,-0.25,0.5,,1,42,2,3,1,"))
        XCTAssertTrue(lines[2].contains("\"sat, then carried\""), "a comma in a field is quoted")
        XCTAssertEqual(lines[1].split(separator: ",", omittingEmptySubsequences: false).count,
                       RoomMap.csvHeader.split(separator: ",").count)
    }

    func testEventsAreChangesNotPolls() {
        var a = RoomMap.Status()
        a.state.pose = .init(x: 0, y: 0, yaw: 0)
        XCTAssertEqual(RoomMap.events(from: a, to: a), [])
        var b = a
        b.state.lost = "carried"
        b.loops = 1
        XCTAssertEqual(RoomMap.events(from: a, to: b), ["lost: carried", "loop closed (1 so far)"])
        XCTAssertEqual(RoomMap.events(from: b, to: a).first, "found itself")
    }

    func testTheExportKeepsTheRobotsAnswersVerbatimAndSaysItIsNotOfficial() {
        let raw = Data(statusJSON.utf8)
        let files = RoomMap.exportFiles(lastStatus: raw, lastGrid: nil, grid: nil, samples: [], events: [],
                                        duck: "duck", appVersion: "2.0 (108)", at: Date(timeIntervalSince1970: 0))
        XCTAssertEqual(files["map_status.json"], raw)
        let readme = String(decoding: files["README.txt"] ?? Data(), as: UTF8.self)
        XCTAssertTrue(readme.contains("not the official Microduck app"))
        XCTAssertFalse(readme.contains("\u{2014}"))
        XCTAssertNotNil(files["timeline.csv"])
    }

    func testTheGridComesEveryFifthPoll() {
        XCTAssertEqual((1...10).filter(RoomMap.fetchesGrid(onTick:)), [5, 10])
        XCTAssertFalse(RoomMap.fetchesGrid(onTick: 0))
    }

    func testCallParamsAreTheRobotsShapes() throws {
        let grid = try JSONSerialization.jsonObject(with: RoomMap.gridParams()) as? [String: Any]
        XCTAssertEqual(grid?["res_m"] as? Double, 0.1)
        let on = try JSONSerialization.jsonObject(with: RoomMap.autonomousParams(on: true)) as? [String: Any]
        XCTAssertEqual(on?["active"] as? Bool, true)
    }
}
