import XCTest
@testable import StudioKit

final class DuckSkateTests: XCTestCase {
    typealias S = DuckSkate

    func testTheTrackAddsUpAndTurns() {
        let track = S.Track([S.Piece(length: 2), S.Piece(length: .pi, turn: .pi / 2), S.Piece(length: 1)])
        XCTAssertEqual(track.length, 2 + .pi + 1, accuracy: 1e-9)
        XCTAssertEqual(track.at(track.length).heading, .pi / 2, accuracy: 1e-6)
        // A quarter circle of radius 2 starting 2 m east: ends 4 m east, 2 m north, then 1 m more north.
        let end = track.at(track.length)
        XCTAssertEqual(end.east, 4, accuracy: 0.02)
        XCTAssertEqual(end.north, 3, accuracy: 0.02)
        // Left of the centre line is north while heading east.
        XCTAssertEqual(track.at(1).point(x: 0.5).north, 0.5, accuracy: 1e-9)
    }

    func testLevelsAreTheSameEveryTime() {
        XCTAssertEqual(S.level(7), S.level(7))
        XCTAssertNotEqual(S.level(7), S.level(8))
    }

    func testEveryLevelIsFair() {
        let feel = S.Feel.standard
        for n in 1...S.levelCount {
            let level = S.level(n)
            let track = S.Track(level.pieces)
            XCTAssertEqual(level.ducklings, 3, "level \(n)")
            XCTAssertLessThan(level.length, 150, "level \(n) is too long to play")
            for thing in level.things {
                let here = track.at(thing.s)
                XCTAssertTrue(here.floor, "level \(n): \(thing.kind) over a gap")
                XCTAssertLessThanOrEqual(abs(thing.x) + thing.sway, here.halfWidth + 1e-9,
                                         "level \(n): \(thing.kind) off the edge")
            }
            // Every gap is shorter than the fastest duck carries off its ramp.
            for (i, piece) in level.pieces.enumerated() where !piece.floor {
                let ramp = level.pieces[i - 1]
                let boosted = level.things.contains { $0.kind == .lilyPad }
                let fastest = feel.fastest + (boosted ? feel.boost : 0)
                XCTAssertLessThan(piece.length, feel.carry(speed: fastest, grade: ramp.rise / ramp.length),
                                  "level \(n): gap \(i) cannot be cleared")
            }
        }
    }

    private func straight(kerbs: Bool) -> S.Level {
        S.Level(number: 0, world: .centralPark,
                pieces: [S.Piece(length: 10, width: 1, kerbs: kerbs)],
                things: [], checkpoints: [0], par: 5)
    }

    func testFlatOutDownAStraightFinishes() {
        var run = S.Run(level: straight(kerbs: true))
        var events: [S.Event] = []
        for _ in 0..<600 where !run.isFinished { events += run.advance(dt: 1 / 60, throttle: 1, steer: 0) }
        XCTAssertTrue(run.isFinished)
        XCTAssertEqual(events.last, .finished)
        XCTAssertLessThan(run.time, 3.5)
        XCTAssertEqual(run.falls, 0)
    }

    func testKerbsHoldAndNoKerbsSplash() {
        var held = S.Run(level: straight(kerbs: true))
        for _ in 0..<60 { held.advance(dt: 1 / 60, throttle: 0, steer: 1) }
        XCTAssertEqual(held.falls, 0)
        XCTAssertEqual(held.x, 0.5, accuracy: 1e-9)

        var off = S.Run(level: straight(kerbs: false))
        var events: [S.Event] = []
        for _ in 0..<60 { events += off.advance(dt: 1 / 60, throttle: 0, steer: 1) }
        XCTAssertEqual(off.falls, 1)
        XCTAssertTrue(events.contains(.splashed))
        // A fall lasts its second, then the duck is back at the start.
        for _ in 0..<90 { events += off.advance(dt: 1 / 60, throttle: 0, steer: 0) }
        XCTAssertTrue(events.contains(.backOn))
    }

    private func gap(_ length: Double) -> S.Level {
        S.Level(number: 0, world: .centralPark,
                pieces: [S.Piece(length: 6, kerbs: true), S.Piece(length: 1.2, rise: 0.3, kerbs: true),
                         S.Piece(length: length, floor: false), S.Piece(length: 3, kerbs: true)],
                things: [], checkpoints: [0], par: 5)
    }

    private func play(_ level: S.Level, throttle: Double) -> S.Run {
        var run = S.Run(level: level)
        for _ in 0..<(60 * 20) where !run.isFinished && run.falls == 0 {
            run.advance(dt: 1 / 60, throttle: throttle, steer: 0)
        }
        return run
    }

    func testAGapNeedsSpeed() {
        let level = gap(1.2)
        XCTAssertTrue(play(level, throttle: 1).isFinished, "flat out clears 1.2 m")
        XCTAssertEqual(play(level, throttle: -1).falls, 1, "the slowest duck drops in")
    }

    func testCornersPushOutwardHarderWhenFaster() {
        let bend = S.Level(number: 0, world: .centralPark,
                           pieces: [S.Piece(length: 8, turn: 2.5, width: 3)],
                           things: [], checkpoints: [0], par: 5)
        var slow = S.Run(level: bend), fast = S.Run(level: bend)
        for _ in 0..<45 {
            slow.advance(dt: 1 / 60, throttle: -1, steer: 0)
            fast.advance(dt: 1 / 60, throttle: 1, steer: 0)
        }
        XCTAssertLessThan(fast.x, slow.x - 0.05, "a left bend throws the fast duck right")
    }

    func testThingsArePickedOnceAndGeeseBump() {
        let level = S.Level(number: 0, world: .centralPark,
                            pieces: [S.Piece(length: 10, kerbs: true)],
                            things: [S.Thing(id: 0, kind: .crumb, s: 2, x: 0),
                                     S.Thing(id: 1, kind: .duckling, s: 3, x: 0),
                                     S.Thing(id: 2, kind: .reeds, s: 5, x: 0)],
                            checkpoints: [0], par: 5)
        var run = S.Run(level: level)
        var events: [S.Event] = []
        for _ in 0..<600 where !run.isFinished { events += run.advance(dt: 1 / 60, throttle: 0, steer: 0) }
        XCTAssertEqual(run.crumbs, 1)
        XCTAssertEqual(run.ducklings, 1)
        XCTAssertEqual(run.bumps, 1)
        XCTAssertEqual(run.score, 11)
        XCTAssertEqual(events.filter { $0 == .picked(.crumb) }.count, 1)
    }

    /// A plain bot: centre, dodge what blocks, flat out at gaps, easy in corners.
    private func bot(_ run: S.Run) -> (throttle: Double, steer: Double) {
        let track = run.track
        var target = 0.0
        var throttle = 0.4
        for look in stride(from: 0.0, through: 4.5, by: 0.25) where !track.at(run.s + look).floor {
            throttle = 1; break
        }
        if throttle < 1 {
            let curve = (0...8).map { abs(track.at(run.s + Double($0) * 0.5).curvature) }.max() ?? 0
            if curve > 0.35 { throttle = 0 }
        }
        for thing in run.level.things where thing.kind.blocks || thing.kind == .puddle {
            let ahead = thing.s - run.s
            guard ahead > -0.2, ahead < 2.5 else { continue }
            let half = track.at(thing.s).halfWidth
            let tx = thing.x(at: run.time + ahead / max(run.speed, 0.5))
            target = tx > 0 ? max(tx - 0.42, -half + 0.12) : min(tx + 0.42, half - 0.12)
            break
        }
        if throttle == 1 { target = 0 }
        let steer = min(max((target - run.x) * 4 - run.sideways * 0.4, -1), 1)
        return (throttle, steer)
    }

    func testEveryLevelCanBeFinished() {
        var report: [String] = []
        for n in 1...S.levelCount {
            var run = S.Run(level: S.level(n))
            for _ in 0..<(60 * 240) where !run.isFinished {
                let input = bot(run)
                run.advance(dt: 1 / 60, throttle: input.throttle, steer: input.steer)
            }
            XCTAssertTrue(run.isFinished, "level \(n) never finished (\(run.s) of \(run.track.length) m)")
            report.append("L\(n) \(Int(run.track.length))m \(String(format: "%.0f", run.time))s par \(Int(run.level.par)) falls \(run.falls) bumps \(run.bumps)")
            if n <= 3 { XCTAssertLessThanOrEqual(run.falls, 1, "level \(n) should be gentle") }
        }
        print(report.joined(separator: "\n"))
    }

    func testTheChaseCameraSitsBehindAndAbove() {
        var run = S.Run(level: straight(kerbs: true))
        run.advance(dt: 0.5, throttle: 0, steer: 0)
        let cam = S.chase(run)
        XCTAssertLessThan(cam.eye.0, run.pose.east)
        XCTAssertGreaterThan(cam.eye.2, run.pose.height + 0.3)
        XCTAssertGreaterThan(cam.look.0, run.pose.east)
    }
}

final class DuckSkateProgressTests: XCTestCase {
    func testProgressRoundTripsAndUnlocks() {
        var progress = DuckSkate.Progress(saved: "1:3,2:1,junk,9:7")
        XCTAssertEqual(progress.stars, [1: 3, 2: 1])
        XCTAssertEqual(progress.unlocked, 3)
        XCTAssertEqual(DuckSkate.Progress(saved: progress.saved), progress)
        var run = DuckSkate.Run(level: DuckSkate.Level(number: 3, world: .centralPark,
            pieces: [DuckSkate.Piece(length: 3, kerbs: true)], things: [], checkpoints: [0], par: 99))
        while !run.isFinished { run.advance(dt: 0.1, throttle: 1, steer: 0) }
        progress.record(run)
        XCTAssertEqual(progress.stars[3], 3, "finished, no ducklings to miss, under par")
        XCTAssertEqual(progress.unlocked, 4)
        XCTAssertEqual(DuckSkate.Progress().unlocked, 1)
    }
}

final class DuckSkateLeanTests: XCTestCase {
    func testTheDuckLeansIntoALeftBend() {
        let level = DuckSkate.Level(number: 0, world: .centralPark,
            pieces: [DuckSkate.Piece(length: 8, turn: 2, width: 3)], things: [], checkpoints: [0], par: 9)
        var run = DuckSkate.Run(level: level)
        run.advance(dt: 0.3, throttle: 1, steer: 1)
        XCTAssertLessThan(run.pose.lean, 0, "steering left through a left bend tips the duck left")
    }
}
