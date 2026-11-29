import XCTest
@testable import StudioKit

final class DuckSkatePlacesTests: XCTestCase {
    typealias S = DuckSkate

    func testTheParkLoadsWithItsRealGround() throws {
        let park = try XCTUnwrap(S.Park.shared, "central-park.json is bundled and parses")
        // Kith's origin by Bethesda Fountain: USGS's point service reads 17.20 m there. The
        // grid once read 23 m, because the image server had quietly widened the box.
        let fountain = try XCTUnwrap(park.height(0, 0))
        XCTAssertEqual(fountain, 17.2, accuracy: 0.5)
        XCTAssertGreaterThan(park.trees.count, 1000)
        XCTAssertGreaterThan(park.skyline.count, 500)
        XCTAssertTrue(park.landmarks.contains { $0.name == "Bow Bridge" })
        XCTAssertTrue(park.credit.contains("3DEP") && park.credit.contains("OpenStreetMap"))
        XCTAssertNil(park.height(5000, 0), "off the survey is unknown, not zero")
    }

    func testTheLakeIsWater() throws {
        let park = try XCTUnwrap(S.Park.shared)
        // The Lake's open water west of Bow Bridge, about 150 m west and 150 m north of the fountain.
        var wet = 0
        for e in stride(from: -260.0, through: -120, by: 20) {
            for n in stride(from: 60.0, through: 260, by: 20) where park.cover(e, n) == .water { wet += 1 }
        }
        XCTAssertGreaterThan(wet, 10)
    }

    func testParkLevelsAreInTheParkAndTheCourseClearsTheGround() throws {
        for n in 1...S.levelCount where S.worldFor(n) == .centralPark {
            let level = S.level(n)
            let track = S.Track(level.pieces)
            let scene = S.scenery(level, track: track)
            XCTAssertEqual(scene.world, .centralPark)
            XCTAssertTrue(scene.place.hasPrefix("Central Park, by "), scene.place)
            XCTAssertNotNil(scene.credit)
            XCTAssertGreaterThan(scene.cells.count, 1000, "level \(n)")
            for (i, s) in track.samples.enumerated() where i % 7 == 0 && s.floor {
                for x in [0, s.halfWidth, -s.halfWidth] {
                    let p = s.point(x: x)
                    XCTAssertGreaterThanOrEqual(p.height - scene.ground(p.east, p.north), S.World.centralPark.deck - 0.02,
                                                "level \(n) at \(s.s) m")
                }
            }
            XCTAssertFalse(scene.posts.isEmpty)
            XCTAssertTrue(scene.blocks.contains { $0.far }, "the skyline is there")
        }
    }

    func testParkLevelsWalkTheRouteInOrder() throws {
        let park = try XCTUnwrap(S.Park.shared)
        let starts = (1...S.levelCount).filter { S.worldFor($0) == .centralPark }.map { n -> Double in
            let level = S.level(n)
            let frame = S.parkFrame(level, track: S.Track(level.pieces), park: park)!
            return park.route.min { hypot($0.e - frame.e0, $0.n - frame.n0) < hypot($1.e - frame.e0, $1.n - frame.n0) }!.s
        }
        XCTAssertEqual(starts, starts.sorted(), "Bethesda first, Belvedere last")
        XCTAssertEqual(Set(starts).count, starts.count)
    }

    func testNoTreeOrPropStandsOnTheCourse() {
        for n in 1...S.levelCount {
            let level = S.level(n)
            let track = S.Track(level.pieces)
            let scene = S.scenery(level, track: track)
            let line = track.samples.enumerated().compactMap { i, s in i % 20 == 0 ? (e: s.east, n: s.north, half: s.halfWidth) : nil }
            for tree in scene.trees {
                XCTAssertGreaterThan(S.clearance(tree.east, tree.north, line), 0.5, "level \(n) tree")
            }
            for prop in scene.props where !prop.kind.flat {
                XCTAssertGreaterThan(S.clearance(prop.east, prop.north, line), prop.kind.radius, "level \(n) \(prop.kind)")
            }
        }
    }

    func testEveryBuiltPlaceHasThingsAndSomethingUnderEachGap() {
        for n in 1...S.levelCount where S.worldFor(n) != .centralPark {
            let level = S.level(n)
            let track = S.Track(level.pieces)
            let scene = S.scenery(level, track: track)
            XCTAssertGreaterThan(scene.props.filter { !$0.kind.flat }.count, 6, "level \(n) \(level.world)")
            let gaps = zip(track.samples, track.samples.dropFirst()).filter { $0.floor && !$1.floor }.count
            let landing = scene.props.filter { [.kiddiePool, .sandbox, .cushion].contains($0.kind) }.count
            XCTAssertEqual(landing, gaps, "level \(n)")
            if level.world == .backyard, let pool = scene.props.first(where: { $0.kind == .kiddiePool }) {
                XCTAssertTrue(scene.wet(pool.east, pool.north))
            }
            XCTAssertEqual(scene.ground(0, 0), scene.floor)
        }
    }

    func testEveryPlaceComesRoundAndLevelOneIsThePark() {
        XCTAssertEqual(S.level(1).world, .centralPark)
        XCTAssertEqual(Set((1...S.levelCount).map { S.level($0).world }), Set(S.World.allCases))
        for n in 1...S.levelCount { XCTAssertEqual(S.level(n).world, S.worldFor(n)) }
    }
}
