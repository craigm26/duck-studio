import XCTest
import DuckKit
@testable import StudioKit

/// duckbench `sim/xrcheck.mjs` (the play.mjs half) and the flat-page flows of
/// `sim/xrsessioncheck.mjs`, against the Swift port.
final class PlayTests: XCTestCase {

    typealias P = Play.Point
    let speed = Play.Speed.measured

    // MARK: - stick

    func testStickMapsUpToForwardDownToBackLeftToLeft() {
        XCTAssertEqual(Play.stickToCommand(P(1, 0), speed: speed).vx, speed.fwd, accuracy: 1e-12)
        XCTAssertEqual(Play.stickToCommand(P(-1, 0), speed: speed).vx, speed.back, accuracy: 1e-12)
        XCTAssertGreaterThan(Play.stickToCommand(P(0, 1), speed: speed).vyaw, 0)
        XCTAssertLessThan(Play.stickToCommand(P(0, -1), speed: speed).vyaw, 0)
        XCTAssertEqual(Play.stickToCommand(P(0.05, 0.08), speed: speed), .zero, "a resting thumb does nothing")
    }

    func testStepTurnsOnTheSpotAndWalksAtTheMeasuredSpeed() {
        var p = Play.Pose()
        for _ in 0..<50 { p = Play.step(p, .init(vx: 1, vyaw: 0), speed: speed, dt: 0.02) }
        XCTAssertEqual(p.x, 0.106, accuracy: 1e-9, "clamped to the measured walk")
        var q = Play.Pose()
        for _ in 0..<50 { q = Play.step(q, .init(vx: 0, vyaw: 5), speed: speed, dt: 0.02) }
        XCTAssertEqual(q.yaw, 0.34, accuracy: 1e-9)
        XCTAssertEqual(q.x, 0, accuracy: 1e-12)
    }

    // MARK: - safe area

    let square = [P(0, 0), P(1, 0), P(1, 1), P(0, 1)]
    let forward = Play.Command(vx: 0.1, vyaw: 0)

    func testPointInPolygon() {
        XCTAssertTrue(Play.pointInPolygon(P(0.5, 0.5), square))
        XCTAssertFalse(Play.pointInPolygon(P(1.5, 0.5), square))
    }

    func testSafeGateMatchesTheWebCases() {
        XCTAssertNil(Play.safeGate(.init(x: 0.5, y: 0.5, yaw: 0), forward, square).blocked, "middle")
        let edge = Play.safeGate(.init(x: 0.95, y: 0.5, yaw: 0), forward, square)
        XCTAssertEqual(edge.blocked, .edge); XCTAssertEqual(edge.cmd.vx, 0)
        let turn = Play.safeGate(.init(x: 0.95, y: 0.5, yaw: 0), .init(vx: 0, vyaw: 1), square)
        XCTAssertNil(turn.blocked); XCTAssertEqual(turn.cmd.vyaw, 1, "turning at the edge is allowed")
        XCTAssertNil(Play.safeGate(.init(x: 0.95, y: 0.5, yaw: .pi), forward, square).blocked, "walking away")
        XCTAssertEqual(Play.safeGate(.init(x: 0.95, y: 0.5, yaw: .pi), .init(vx: -0.1, vyaw: 0), square).blocked,
                       .edge, "backing over the edge is stopped too")
        XCTAssertNil(Play.safeGate(.init(x: 1.5, y: 0.5, yaw: .pi), forward, square).blocked, "heading back in")
        XCTAssertEqual(Play.safeGate(.init(x: 1.5, y: 0.5, yaw: 0), forward, square).blocked, .outside)
        XCTAssertNil(Play.safeGate(.init(x: 5, y: 5, yaw: 0), forward, [P(0, 0), P(1, 0)]).blocked,
                     "fewer than 3 corners is no area")
    }

    // MARK: - captions

    func testACaptionForEveryChangeOfState() {
        let pairs: [(Play.DuckState?, Play.DuckState)] = [
            (.standing, .walking), (.walking, .standing), (.standing, .doing), (.doing, .standing),
            (.standing, .turning), (nil, .standing),
        ]
        let said = pairs.map { Play.stateCaption(from: $0.0, to: $0.1, doing: "Kick left") }
        XCTAssertEqual(said, ["The duck is walking.", "The duck stopped.", "The duck is doing: Kick left.",
                              "Done. The duck is standing.", "The duck is turning.", "The duck is standing."])
        XCTAssertNil(Play.stateCaption(from: .standing, to: .standing, doing: nil))
        XCTAssertNil(Play.stateCaption(from: .doing, to: .doing, doing: "x"))
        XCTAssertEqual(Play.duckState(cmd: forward, doing: nil), .walking)
        XCTAssertEqual(Play.duckState(cmd: forward, doing: "Kick left"), .doing)
    }

    // MARK: - laser

    func testLaserTurnsFirstThenWalks() {
        let ahead = Play.steerTo(.init(), P(1, 0), speed: speed)
        XCTAssertEqual(ahead.cmd.vx, speed.fwd); XCTAssertEqual(ahead.cmd.vyaw, 0, accuracy: 1e-12)
        let left = Play.steerTo(.init(), P(0, 1), speed: speed)
        XCTAssertEqual(left.cmd.vx, 0); XCTAssertGreaterThan(left.cmd.vyaw, 0)
        XCTAssertEqual(Play.steerTo(.init(), P(0.05, 0), speed: speed).cmd, .zero, "on the dot, stop")
    }

    // MARK: - race

    func testRaceLapsAndBestTime() {
        var race = Play.Race(gates: [P(0, 0), P(1, 0), P(1, 1)])
        let said = [race.step(P(0.5, 0.5), now: 0), race.step(P(0, 0.05), now: 1), race.step(P(0, 0), now: 1.5),
                    race.step(P(1, 0), now: 4), race.step(P(1, 1), now: 7), race.step(P(0.02, 0), now: 10)]
        XCTAssertNil(said[0])
        XCTAssertEqual(said[1], "Go! The clock is running. Gate 2 next.")
        XCTAssertNil(said[2])
        XCTAssertEqual(said[3], "Gate 2 done. Gate 3 next.")
        XCTAssertEqual(said[4], "Last gate. Back to gate 1 to finish the lap.")
        XCTAssertEqual(said[5], "Lap 1: 9.0 s, best so far. Keep going.")
        XCTAssertEqual(race.lap, 1); XCTAssertEqual(race.best, 9); XCTAssertEqual(race.next, 1)
        XCTAssertNil(race.step(P(1, 1), now: 11), "a gate out of order does not count")
    }

    // MARK: - hand pose

    func testHandPoseMovesHeadAndNeckOnlyAndClamps() {
        let names = DuckModel.jointNames
        let q = Play.handPose(.init(yaw: 0.3, pitch: -0.2, lift: 0.05, roll: 9))
        let home = DuckModel.homePose
        func at(_ n: String) -> Int { names.firstIndex(of: n)! }
        XCTAssertEqual(q[at("head_yaw")] - home[at("head_yaw")], 0.3, accuracy: 1e-9)
        XCTAssertEqual(q[at("head_pitch")] - home[at("head_pitch")], 0.2, accuracy: 1e-9, "nod down is beak down")
        XCTAssertEqual(q[at("neck_pitch")] - home[at("neck_pitch")], 0.2, accuracy: 1e-9)
        XCTAssertEqual(q[at("head_roll")], DuckModel.jointRanges[at("head_roll")].upper, "tilt clamped to travel")
        XCTAssertEqual(q[at("left_knee")], home[at("left_knee")]); XCTAssertEqual(q.count, 15)
        let pose = DuckPose(name: "Hand pose", angles: q)
        XCTAssertEqual(pose.angles, q, "a kept hand pose is already inside the travel")
    }

    func testDragTurnsAndNodsOrLiftsAndTilts() {
        let a = Play.dragInputs(from: .init(), dx: -100, dy: -40, neckAndTilt: false)
        XCTAssertEqual(a.yaw, 0.5, accuracy: 1e-12); XCTAssertEqual(a.pitch, 0.2, accuracy: 1e-12)
        let b = Play.dragInputs(from: a, dx: 50, dy: -200, neckAndTilt: true)
        XCTAssertEqual(b.yaw, 0.5); XCTAssertEqual(b.lift, 0.15, accuracy: 1e-12); XCTAssertEqual(b.roll, 0.25)
    }

    func testPhoneOrientationReadsLikeTheHeadsetHead() {
        func yq(_ a: Double) -> Play.Quat { .init(x: 0, y: sin(a / 2), z: 0, w: cos(a / 2)) }
        XCTAssertEqual(Play.forwardOf(yq(0)).z, -1, accuracy: 1e-12)
        XCTAssertEqual(Play.forwardOf(yq(.pi / 2)).x, -1, accuracy: 1e-12)
        XCTAssertEqual(Play.yawOf(yq(0.7)), 0.7, accuracy: 1e-12)
        let down = Play.Quat(x: sin(-0.4 / 2), y: 0, z: 0, w: cos(-0.4 / 2))
        XCTAssertEqual(Play.pitchOf(down), -0.4, accuracy: 1e-9)
        XCTAssertEqual(Play.yawOf(down), 0, accuracy: 1e-12, "looking down does not change the heading")
        let rollR = Play.Quat(x: 0, y: 0, z: sin(-0.3 / 2), w: cos(-0.3 / 2))
        XCTAssertEqual(Play.rollOf(rollR), 0.3, accuracy: 1e-9)
        let h = Play.handInputs(now: yq(0.5), height: 1.1, base: yq(0.2), baseHeight: 1.0)
        XCTAssertEqual(h.yaw, 0.3, accuracy: 1e-9); XCTAssertEqual(h.lift, 0.1, accuracy: 1e-9)
        let p = Play.floorPoint(localX: 0.3, localZ: -0.5)
        XCTAssertEqual(p, P(0.3, 0.5), "50 cm beyond the anchor is +y, as the web's sim maps -z to +y")
        XCTAssertEqual(Play.local(p).z, -0.5)
    }

    // MARK: - ghost plan

    func testGhostTurnsThenWalksAndEndsOnTheSpot() {
        let from = Play.Pose()
        let t = Play.ghostWalkTime(from: from, to: P(0, 0.3), speed: speed)
        XCTAssertEqual(t, (.pi / 2) / speed.ang + 0.3 / speed.fwd, accuracy: 1e-9)
        let early = Play.ghostWalkAt(from: from, to: P(0, 0.3), t: 0.5, speed: speed)
        XCTAssertEqual(early.pose.x, 0); XCTAssertGreaterThan(early.pose.yaw, 0); XCTAssertFalse(early.walking)
        let end = Play.ghostWalkAt(from: from, to: P(0, 0.3), t: t + 1, speed: speed)
        XCTAssertEqual(end.pose.y, 0.3, accuracy: 1e-9); XCTAssertFalse(end.walking)
    }

    // MARK: - ball

    func testBallReachAndFeet() {
        let f = Play.inFront(.init(x: 0, y: 0, yaw: .pi / 2), dist: 0.2)
        XCTAssertEqual(f.x, 0, accuracy: 1e-12); XCTAssertEqual(f.y, 0.2, accuracy: 1e-12)
        XCTAssertEqual(Play.kickSide(.init(), P(0.15, 0.05)), .left)
        XCTAssertEqual(Play.kickSide(.init(), P(0.15, -0.05)), .right)
        let duck = Play.Pose(x: 1, y: 1, yaw: .pi / 2)
        let kb = Play.kickBallSpot(duck, foot: .left)
        XCTAssertEqual(kb.x, 1 - Play.kickSpotSide, accuracy: 1e-12)
        XCTAssertEqual(kb.y, 1 + Play.kickSpotForward, accuracy: 1e-12)
        XCTAssertTrue(Play.kickReady(duck, kb))
        XCTAssertFalse(Play.kickReady(.init(), P(0.16, 0)), "16 cm ahead is out of reach")
        XCTAssertFalse(Play.kickReady(.init(), P(0.11, 0)), "dead centre misses")
        let lu = Play.kickLineUp(.init(), ball: P(0.5, 0.5), foot: .right)
        XCTAssertTrue(Play.kickReady(lu, P(0.5, 0.5))); XCTAssertEqual(Play.kickSide(lu, P(0.5, 0.5)), .right)
    }

    // MARK: - approach

    func testApproachArrivesFromAnywhereAtTheMeasuredWalk() {
        for target in [P(0.8, 0), P(0, 0.6), P(-0.5, 0.3), P(-0.4, -0.7), P(0.2, 0.05)] {
            var duck = Play.Pose()
            var a = PlayApproach(target: .init(x: target.x, y: target.y, yaw: atan2(target.y, target.x)),
                                 tolerance: .spot, speed: speed, budget: 6000, direct: true)
            var last: PlayApproach.Step?
            for _ in 0..<6000 where a.isRunning {
                let s = a.step(duck); last = s
                duck = Play.step(duck, s.cmd, speed: speed, dt: 0.02)
            }
            XCTAssertEqual(last?.phase, .done, "to \(target): \(last?.note ?? "")")
            XCTAssertLessThan((duck.point - target).length, 0.1, "to \(target)")
        }
    }

    func testApproachGivesUpOutLoud() {
        var a = PlayApproach(target: .init(x: 3, y: 0, yaw: 0), tolerance: .spot, speed: speed, budget: 10)
        var s = a.step(.init())
        for _ in 0..<20 where a.isRunning { s = a.step(.init()) }
        XCTAssertTrue(s.failed)
        XCTAssertTrue(s.note.hasSuffix("after 11 ticks"), s.note)
        XCTAssertFalse(s.note.contains("\u{2014}"))
    }

    // MARK: - the session, as the web page's flows

    private func run(_ s: inout PlaySession, seconds: Double) {
        for _ in 0..<Int(seconds * 50) { s.advance(dt: 0.02) }
    }

    func testSendToASpotWalksThereAndSaysSo() {
        var s = PlaySession()
        _ = s.tap(at: P(0.5, 0.2))
        XCTAssertTrue(s.isApproaching)
        XCTAssertEqual(s.lastCaption, "Walking to the spot, 54 cm away.")
        run(&s, seconds: 30)
        XCTAssertTrue(s.captions.contains("Reached the spot."), s.captions.joined(separator: " | "))
        XCTAssertLessThan((s.duck.point - P(0.5, 0.2)).length, 0.1)
        XCTAssertTrue(s.captions.contains("The duck is turning.") || s.captions.contains("The duck is walking."))
        XCTAssertTrue(s.captions.contains("The duck stopped."))
    }

    func testPlanShowsAGhostThenGoRunsIt() {
        var s = PlaySession()
        s.setMode(.plan)
        XCTAssertNil(s.confirmLabel())
        _ = s.tap(at: P(0.4, 0))
        XCTAssertEqual(s.confirmLabel(), "Go")
        XCTAssertNotNil(s.ghost)
        XCTAssertTrue(s.markers.contains(.ring(P(0.4, 0), radius: 0.05, ink: .plan)))
        run(&s, seconds: 1)
        XCTAssertEqual(s.duck, Play.Pose(), "nothing moves before Go")
        _ = s.confirm()
        XCTAssertNil(s.ghost, "Go runs the plan and the ghost goes")
        XCTAssertEqual(s.lastCaption, "Go: the duck is walking the plan.")
        run(&s, seconds: 20)
        XCTAssertGreaterThan(s.duck.x, 0.3)
        XCTAssertTrue(s.captions.contains("Reached the spot."))
    }

    func testSafeAreaStopsTheDuckAtTheEdgeForEverySourceOfDrive() {
        var s = PlaySession()
        s.setMode(.safe)
        XCTAssertEqual(s.confirmLabel(), "Close")
        for p in [P(-0.3, -0.3), P(0.3, -0.3), P(0.3, 0.3), P(-0.3, 0.3)] { _ = s.tap(at: p) }
        _ = s.confirm()
        XCTAssertTrue(s.safeClosed); XCTAssertNil(s.confirmLabel())
        s.setStick(P(1, 0))
        run(&s, seconds: 7)
        XCTAssertLessThan(s.duck.x, 0.3, "held forward for 7 s, the duck stays inside")
        XCTAssertTrue(s.captions.contains("Stopped at the edge of the safe area. Turn to go another way."))
        XCTAssertTrue(s.markers.contains(where: { if case .line(_, _, .safeHit) = $0 { return true }; return false }),
                      "the line turns red")
        // A walk to a spot outside is held at the edge too.
        s.setStick(.zero)
        s.setMode(.spot)
        _ = s.tap(at: P(1.0, 0))
        run(&s, seconds: 10)
        XCTAssertLessThan(s.duck.x, 0.3)
    }

    func testLaserChasesTheDotAndStopsWhenLetGo() {
        var s = PlaySession()
        s.setMode(.laser)
        s.laserHold(at: P(0.6, 0))
        XCTAssertTrue(s.markers.contains(.dot(P(0.6, 0), ink: .laser)))
        run(&s, seconds: 3)
        XCTAssertGreaterThan(s.duck.x, 0.2)
        s.laserRelease()
        let x = s.duck.x
        run(&s, seconds: 1)
        XCTAssertEqual(s.duck.x, x, accuracy: 1e-9)
        XCTAssertEqual(s.lastCaption, "The duck stopped.")
    }

    func testBallDropKickAndWalkUp() {
        var s = PlaySession()
        s.setMode(.ball)
        s.dropBall()
        let b0 = s.ball!.position
        XCTAssertEqual(b0.x, 0.11, accuracy: 1e-9); XCTAssertEqual(b0.y, 0.045, accuracy: 1e-9)
        _ = s.confirm()
        XCTAssertEqual(s.lastCaption, "Kicking with the left foot.")
        run(&s, seconds: 3)
        let moved = (s.ball!.position - b0).length
        XCTAssertGreaterThan(moved, 0.35); XCTAssertLessThan(moved, 0.9, "inside the web's measured 35 to 90 cm")
        XCTAssertTrue(s.captions.contains("The duck is doing: Kick left."))
        XCTAssertTrue(s.captions.contains("Done. The duck is standing."))
        // Out of reach: it walks up first, then kicks.
        _ = s.tap(at: P(0.6, -0.3))
        _ = s.confirm()
        XCTAssertEqual(s.lastCaption, "Walking up to the ball to kick it.")
        run(&s, seconds: 60)
        XCTAssertTrue(s.captions.contains { $0.hasPrefix("Kicking with the") || $0.hasPrefix("Lined up") || $0.hasPrefix("Could not line up") },
                      s.captions.joined(separator: " | "))
    }

    func testRaceTrackLapsWithTheStick() {
        var s = PlaySession()
        s.setMode(.race)
        XCTAssertEqual(s.confirmLabel(), "Start")
        _ = s.confirm()
        XCTAssertEqual(s.lastCaption, "A track needs at least 3 gates.")
        for p in [P(0.05, 0), P(0.35, 0), P(0.65, 0)] { _ = s.tap(at: p) }
        _ = s.confirm()
        XCTAssertEqual(s.lastCaption, "Race ready. Drive through gate 1 to start the clock.")
        s.setStick(P(1, 0))
        run(&s, seconds: 8)
        XCTAssertTrue(s.captions.contains("Go! The clock is running. Gate 2 next."))
        XCTAssertTrue(s.captions.contains("Last gate. Back to gate 1 to finish the lap."))
        XCTAssertTrue(s.markers.contains(.ring(P(0.05, 0), radius: 0.15, ink: .raceNext)), "the next gate is yellow")
    }

    func testPoseModeKeepsFifteenAnglesAndTalkAsksTheScreenToListen() {
        var s = PlaySession()
        s.setMode(.posehand)
        XCTAssertEqual(s.confirm(), .none, "nothing to keep before a move")
        s.setHandInputs(.init(yaw: 0.4))
        XCTAssertNotNil(s.ghost?.angles)
        guard case .keepPose(let q) = s.confirm() else { return XCTFail("Keep hands back the angles") }
        XCTAssertEqual(q.count, 15)
        s.setMode(.talk)
        XCTAssertEqual(s.tap(at: P(0, 0)), .listen)
        XCTAssertEqual(s.confirmLabel(reacting: true), "Cancel")
        s.react(angles: DuckReacts.pose(.happy).angles, name: "happy")
        run(&s, seconds: 0.1)
        XCTAssertEqual(s.lastCaption, "The duck is doing: happy.")
        run(&s, seconds: 3)
        XCTAssertEqual(s.lastCaption, "Done. The duck is standing.")
    }

    func testAReactionPoseGoesInHoldsAndComesBack() {
        var s = PlaySession()
        let happy = DuckReacts.pose(.happy).angles
        s.react(angles: happy, name: "happy")
        let d = try! XCTUnwrap(s.doing)
        XCTAssertEqual(d.poseAngles(at: 0), DuckModel.homePose)
        XCTAssertEqual(d.poseAngles(at: 1.0)!, happy)
        XCTAssertEqual(d.poseAngles(at: d.duration)!, DuckModel.homePose)
        XCTAssertNil(PlaySession.Doing(kind: .kick(.left), name: "Kick left", started: 0, duration: 0.9).poseAngles(at: 0.3))
        // A plan's ghost stands at home once it has arrived.
        s.setMode(.plan)
        _ = s.tap(at: P(0.2, 0))
        XCTAssertNil(s.ghost?.angles, "walking at first")
        for _ in 0..<(Int(Play.ghostWalkTime(from: .init(), to: P(0.2, 0), speed: speed) * 50) + 10) { s.advance(dt: 0.02) }
        XCTAssertEqual(s.ghost?.angles, DuckModel.homePose)
    }

    func testTheStickTakesOverFromAWalk() {
        var s = PlaySession()
        _ = s.tap(at: P(1, 0))
        s.setStick(P(0, 1))
        XCTAssertFalse(s.isApproaching)
        XCTAssertEqual(s.lastCaption, "You took over. The walk to the spot stopped.")
    }

    func testCaptionsKeepTheLastTwenty() {
        var s = PlaySession()
        for i in 0..<30 { s.say("line \(i)") }
        XCTAssertEqual(s.captions.count, 20); XCTAssertEqual(s.captions.first, "line 10")
    }

    // MARK: - words

    func testEveryModeHasCopyWithNoEmDashes() {
        XCTAssertEqual(PlayMode.allCases.count, 9)
        XCTAssertEqual(PlayMode.allCases.first, .help)
        for m in PlayMode.allCases {
            for ar in [false, true] {
                XCTAssertFalse(m.hint(tap: "Tap", ar: ar).contains("\u{2014}"), m.rawValue)
                XCTAssertFalse(m.hint(tap: "Tap", ar: ar).isEmpty)
            }
        }
        let words = [PlayWords.realDuckReason, PlayWords.practiceNote, PlayWords.noFloor, PlayWords.placeFirst]
            + PlaySession.cheatSheet(tap: "Click")
        XCTAssertFalse(words.joined().contains("\u{2014}"))
        XCTAssertEqual(PlayWords.tapVerb(.mac), "Click")
    }

    func testTheRealDuckStepSaysWhyInOneLine() {
        XCTAssertFalse(PlayWords.realDuckReason.contains("\n"))
        XCTAssertTrue(PlayWords.realDuckReason.contains("practice duck"))
    }
}
