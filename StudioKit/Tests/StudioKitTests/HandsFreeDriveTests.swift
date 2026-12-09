import XCTest
@testable import StudioKit

final class HandsFreeDriveTests: XCTestCase {

    let t0 = Date(timeIntervalSinceReferenceDate: 5_000)
    func at(_ s: Double) -> Date { t0.addingTimeInterval(s) }

    typealias T = HandsFreeDrive.Tuning
    /// A millisecond past a threshold: adding seconds to a Date is floating point, and a frame
    /// landing on the exact boundary is not what these tests are about.
    let past = 0.001

    func face(turn: Double = 0, nod: Double = 0, brow: Double = 0, jaw: Double = 0) -> HandsFreeDrive.Reading {
        HandsFreeDrive.Reading(turn: turn, nod: nod, browRaise: brow, jawOpen: jaw)
    }

    /// On, and engaged by a held eyebrow raise at the given head pose.
    func driving(_ duck: DuckIdentity.Kind = .sim, turn: Double = 0, nod: Double = 0) -> HandsFreeDrive {
        var hf = HandsFreeDrive()
        hf.turnOn(duck: duck)
        _ = hf.read(face(turn: turn, nod: nod, brow: 0.9), at: at(0))
        let out = hf.read(face(turn: turn, nod: nod, brow: 0.9), at: at(T.browHold + past))
        XCTAssertEqual(out.event, .engaged)
        XCTAssertEqual(hf.phase, .driving)
        return hf
    }

    // MARK: - nothing moves until asked

    func testOffMakesNoSticksWhateverTheFaceDoes() {
        var hf = HandsFreeDrive()
        let out = hf.read(face(turn: 1, nod: 1, brow: 1), at: at(0))
        XCTAssertEqual(out.sticks, .centred)
        XCTAssertNil(out.event)
        XCTAssertEqual(hf.phase, .off)
    }

    func testTurningOnWaitsAndATurnedHeadDoesNotDrive() {
        var hf = HandsFreeDrive()
        hf.turnOn(duck: .sim)
        XCTAssertEqual(hf.phase, .waiting)
        let out = hf.read(face(turn: 0.4, nod: 0.4), at: at(1))
        XCTAssertEqual(out.sticks, .centred)
        XCTAssertNil(out.event)
    }

    func testABriefEyebrowFlickDoesNotEngage() {
        var hf = HandsFreeDrive()
        hf.turnOn(duck: .sim)
        _ = hf.read(face(brow: 0.9), at: at(0))
        _ = hf.read(face(brow: 0.1), at: at(T.browHold / 2))
        let out = hf.read(face(brow: 0.9), at: at(T.browHold + past))
        XCTAssertNil(out.event, "the hold restarts after the brows drop")
        XCTAssertEqual(hf.phase, .waiting)
    }

    func testHeldEyebrowsEngageWithCentredSticks() {
        var hf = HandsFreeDrive()
        hf.turnOn(duck: .sim)
        _ = hf.read(face(turn: 0.3, brow: 0.9), at: at(0))
        let out = hf.read(face(turn: 0.3, brow: 0.9), at: at(T.browHold + past))
        XCTAssertEqual(out.event, .engaged)
        XCTAssertEqual(out.sticks, .centred, "the engaging frame never moves the duck")
    }

    // MARK: - straight ahead is wherever the head was

    func testThePoseAtEngageIsStraightAhead() {
        var hf = driving(turn: 0.3, nod: -0.2)
        let out = hf.read(face(turn: 0.3, nod: -0.2), at: at(1))
        XCTAssertEqual(out.sticks, .centred)
    }

    func testSmallMovementsAreRest() {
        var hf = driving()
        let out = hf.read(face(turn: T.deadZone * 0.9, nod: -T.deadZone * 0.9), at: at(1))
        XCTAssertEqual(out.sticks, .centred)
    }

    // MARK: - the mapping, through the kit's own twist

    func testTurningRightTurnsTheDuckRight() {
        var hf = driving()
        let out = hf.read(face(turn: T.fullTilt), at: at(1))
        XCTAssertEqual(out.sticks.right.x, T.practiceMax, accuracy: 1e-9)
        XCTAssertEqual(out.sticks.left, .centred)
        // padd's convention: vyaw positive turns LEFT, so a right turn is negative.
        XCTAssertLessThan(DuckDrive.twist(for: out.sticks).vyaw, 0)
    }

    func testChinDownWalksForwardAndChinUpBacksUp() {
        var hf = driving()
        let forward = hf.read(face(nod: T.fullTilt), at: at(1))
        XCTAssertGreaterThan(DuckDrive.twist(for: forward.sticks).vx, 0)
        let back = hf.read(face(nod: -T.fullTilt), at: at(1.1))
        XCTAssertLessThan(DuckDrive.twist(for: back.sticks).vx, 0)
        XCTAssertEqual(DuckDrive.twist(for: back.sticks).vy, 0, "hands-free never strafes")
    }

    func testBeyondFullTiltIsHeldAtTheCap() {
        var hf = driving()
        let out = hf.read(face(turn: 3 * T.fullTilt), at: at(1))
        XCTAssertEqual(out.sticks.right.x, T.practiceMax, accuracy: 1e-9)
    }

    func testARealDuckGetsGentlerSticks() {
        var hf = driving(.real)
        let out = hf.read(face(turn: -T.fullTilt), at: at(1))
        XCTAssertEqual(out.sticks.right.x, -T.realDuckMax, accuracy: 1e-9)
        XCTAssertLessThan(T.realDuckMax, T.practiceMax)
    }

    func testTheShapeIsContinuousAtTheDeadZoneAndMonotonic() {
        XCTAssertEqual(HandsFreeDrive.shape(T.deadZone), 0)
        XCTAssertEqual(HandsFreeDrive.shape(T.fullTilt), 1, accuracy: 1e-9)
        XCTAssertEqual(HandsFreeDrive.shape(-T.fullTilt), -1, accuracy: 1e-9)
        var last = 0.0
        for i in 0...50 {
            let v = HandsFreeDrive.shape(Double(i) / 50 * T.fullTilt)
            XCTAssertGreaterThanOrEqual(v, last)
            last = v
        }
    }

    // MARK: - stop

    func testAWideMouthHeldIsStopAndDrivingAgainNeedsTheBrows() {
        var hf = driving()
        _ = hf.read(face(turn: T.fullTilt), at: at(1))
        let opening = hf.read(face(turn: T.fullTilt, jaw: 0.9), at: at(1.01))
        XCTAssertEqual(opening.sticks, .centred, "an opening mouth does not keep walking")
        XCTAssertNil(opening.event)
        let stop = hf.read(face(turn: T.fullTilt, jaw: 0.9), at: at(1.01 + T.jawHold + past))
        XCTAssertEqual(stop.event, .stopAsked)
        XCTAssertEqual(stop.sticks, .centred)
        XCTAssertEqual(hf.phase, .waiting)
        // A relaxed face with the head still turned does not start the duck again.
        let after = hf.read(face(turn: T.fullTilt), at: at(2))
        XCTAssertEqual(after.sticks, .centred)
        XCTAssertNil(after.event)
    }

    func testStopIsHeardWhileWaitingToo() {
        var hf = HandsFreeDrive()
        hf.turnOn(duck: .real)
        _ = hf.read(face(jaw: 0.9), at: at(0))
        XCTAssertEqual(hf.read(face(jaw: 0.9), at: at(T.jawHold + past)).event, .stopAsked)
    }

    func testRaisedBrowsDuringAStopDoNotEngage() {
        var hf = HandsFreeDrive()
        hf.turnOn(duck: .sim)
        // Surprise: brows up and mouth open together. Stop wins, and nothing engages.
        for i in 0...10 {
            let out = hf.read(face(brow: 0.9, jaw: 0.9), at: at(Double(i) * 0.1))
            XCTAssertNotEqual(out.event, .engaged)
        }
        XCTAssertEqual(hf.phase, .waiting)
    }

    func testPauseDropsToWaitingAndKeepsTheCameraOn() {
        var hf = driving()
        hf.pause()
        XCTAssertEqual(hf.phase, .waiting)
        XCTAssertEqual(hf.read(face(turn: T.fullTilt), at: at(1)).sticks, .centred)
        var off = HandsFreeDrive()
        off.pause()
        XCTAssertEqual(off.phase, .off, "pausing something switched off does not switch it on")
    }

    // MARK: - a face the camera cannot see

    func testALostFaceCentresAtOnceAndDropsToWaitingAfterTheGrace() {
        var hf = driving()
        _ = hf.read(face(turn: T.fullTilt), at: at(1))
        let gap = hf.read(nil, at: at(1 + T.lostAfter / 2))
        XCTAssertEqual(gap.sticks, .centred, "no face, no steering, even inside the grace")
        XCTAssertNil(gap.event)
        XCTAssertEqual(hf.phase, .driving)
        let lost = hf.read(nil, at: at(1 + T.lostAfter + past))
        XCTAssertEqual(lost.event, .faceLost)
        XCTAssertEqual(hf.phase, .waiting)
        XCTAssertEqual(hf.read(face(turn: T.fullTilt), at: at(2)).sticks, .centred)
    }

    func testANonFiniteReadingIsNoFaceNotADirection() {
        var hf = driving()
        let out = hf.read(face(turn: .nan), at: at(1))
        XCTAssertEqual(out.sticks, .centred)
        let inf = hf.read(face(nod: .infinity), at: at(1 + T.lostAfter + 0.01))
        XCTAssertEqual(inf.sticks, .centred)
    }

    func testTurningOffForgetsEverything() {
        var hf = driving()
        hf.turnOff()
        XCTAssertEqual(hf, HandsFreeDrive())
        XCTAssertEqual(hf.read(face(turn: 1, brow: 1), at: at(9)).sticks, .centred)
    }

    // MARK: - the words

    func testEveryPhaseHasTheRightLine() {
        typealias W = HandsFreeDrive.Words
        XCTAssertNil(W.line(.off, after: nil))
        XCTAssertEqual(W.line(.waiting, after: nil), W.waiting)
        XCTAssertEqual(W.line(.waiting, after: .stopAsked), W.stopped)
        XCTAssertEqual(W.line(.waiting, after: .faceLost), W.faceLost)
        XCTAssertEqual(W.line(.driving, after: .engaged), W.driving)
        for line in [W.waiting, W.driving, W.stopped, W.faceLost, W.chipHint,
                     W.notOnThisDevice, W.notOnTheFloor] {
            XCTAssertTrue(line.hasSuffix("."), line)
            XCTAssertFalse(line.contains("—"), "no em-dashes: \(line)")
        }
        // Every line that can be on screen while driving says how to stop.
        XCTAssertTrue(W.driving.contains("mouth wide to stop"))
        XCTAssertTrue(W.chipHint.contains("mouth wide to stop"))
    }

    // MARK: - a head with no face (Vision Pro)

    func head(turn: Double = 0, nod: Double = 0) -> HandsFreeDrive.Reading {
        face(turn: turn, nod: nod)
    }

    func testAPinchEngagesAtTheCurrentPoseAndThePoseSteers() {
        var hf = HandsFreeDrive()
        hf.turnOn(duck: .sim)
        // Head pose alone never engages: no brows on this device.
        for i in 0...10 { XCTAssertNil(hf.read(head(turn: 0.2), at: at(Double(i) * 0.1)).event) }
        XCTAssertEqual(hf.engage(head(turn: 0.2, nod: 0.1), at: at(2)), .engaged)
        XCTAssertEqual(hf.read(head(turn: 0.2, nod: 0.1), at: at(2.1)).sticks, .centred)
        let right = hf.read(head(turn: 0.2 + T.fullTilt, nod: 0.1), at: at(2.2))
        XCTAssertLessThan(DuckDrive.twist(for: right.sticks).vyaw, 0)
    }

    func testAPinchOnlyEngagesFromWaitingWithAUsablePose() {
        var off = HandsFreeDrive()
        XCTAssertNil(off.engage(head(), at: at(0)))
        XCTAssertEqual(off.phase, .off)
        var hf = HandsFreeDrive()
        hf.turnOn(duck: .sim)
        XCTAssertNil(hf.engage(head(turn: .nan), at: at(0)))
        XCTAssertEqual(hf.phase, .waiting)
        XCTAssertEqual(hf.engage(head(), at: at(0)), .engaged)
        XCTAssertNil(hf.engage(head(turn: 0.3), at: at(1)), "a second pinch while driving does not move straight ahead")
    }

    func testAPinchStopIsTheSameStop() {
        var hf = HandsFreeDrive()
        hf.turnOn(duck: .real)
        _ = hf.engage(head(), at: at(0))
        XCTAssertEqual(hf.askStop(), .stopAsked)
        XCTAssertEqual(hf.phase, .waiting)
        XCTAssertEqual(hf.read(head(turn: T.fullTilt), at: at(1)).sticks, .centred)
        var off = HandsFreeDrive()
        XCTAssertNil(off.askStop())
    }

    func testLostHeadTrackingAfterAPinchStillStops() {
        var hf = HandsFreeDrive()
        hf.turnOn(duck: .sim)
        _ = hf.engage(head(), at: at(0))
        XCTAssertEqual(hf.read(nil, at: at(T.lostAfter + past)).event, .faceLost)
        XCTAssertEqual(hf.phase, .waiting)
    }

    func testThePinchLinesSayPinchAndNeverMentionTheFace() {
        typealias W = HandsFreeDrive.Words
        XCTAssertEqual(W.line(.waiting, after: nil, cue: .pinch), W.Pinch.waiting)
        XCTAssertEqual(W.line(.driving, after: .engaged, cue: .pinch), W.Pinch.driving)
        XCTAssertEqual(W.line(.waiting, after: .stopAsked, cue: .pinch), W.Pinch.stopped)
        XCTAssertEqual(W.line(.waiting, after: .faceLost, cue: .pinch), W.Pinch.lost)
        XCTAssertNil(W.line(.off, after: nil, cue: .pinch))
        for line in [W.Pinch.chipHint, W.Pinch.waiting, W.Pinch.driving, W.Pinch.stopped, W.Pinch.lost] {
            XCTAssertTrue(line.hasSuffix("."), line)
            XCTAssertFalse(line.lowercased().contains("eyebrow"), line)
            XCTAssertFalse(line.lowercased().contains("mouth"), line)
            XCTAssertFalse(line.contains("—"), line)
        }
        XCTAssertTrue(W.Pinch.driving.contains("Pinch to stop"))
    }
}
