import XCTest
@testable import StudioKit

final class SignWatchTests: XCTestCase {

    // MARK: - made-up hands

    /// A flat open hand, fingers up, wrist at the origin, one unit from wrist to middle knuckle.
    static let openHand: [SIMD2<Double>] = {
        var p = [SIMD2<Double>(0, 0)]
        // thumb, off to the side
        p += [SIMD2(-0.4, 0.3), SIMD2(-0.6, 0.6), SIMD2(-0.75, 0.85), SIMD2(-0.9, 1.1)]
        for x in [-0.3, 0.0, 0.3, 0.55] {
            p += [SIMD2(x, 1.0), SIMD2(x, 1.4), SIMD2(x, 1.7), SIMD2(x, 2.0)]
        }
        return p
    }()

    /// A fist: fingers curled back toward the palm.
    static let fist: [SIMD2<Double>] = {
        var p = [SIMD2<Double>(0, 0)]
        p += [SIMD2(-0.4, 0.3), SIMD2(-0.5, 0.6), SIMD2(-0.3, 0.8), SIMD2(-0.1, 0.9)]
        for x in [-0.3, 0.0, 0.3, 0.55] {
            p += [SIMD2(x, 1.0), SIMD2(x, 1.25), SIMD2(x, 1.05), SIMD2(x, 0.8)]
        }
        return p
    }()

    /// A small, repeatable wobble so takes are alike but not identical.
    static func wobble(_ seed: Int, _ j: Int) -> SIMD2<Double> {
        let a = Double((seed * 7919 + j * 104729) % 1000) / 1000 - 0.5
        let b = Double((seed * 6271 + j * 15485863) % 1000) / 1000 - 0.5
        return SIMD2(a, b) * 0.04
    }

    static func hand(_ base: [SIMD2<Double>], at origin: SIMD2<Double>, size: Double,
                     seed: Int) -> Signs.Hand {
        Signs.Hand(points: base.enumerated().map { j, p in origin + (p + wobble(seed, j)) * size })
    }

    /// STOP as the tests make it: an open palm that drops a hand's height.
    static func stopSign(start: Double = 0, length: Double = 0.8, fps: Double = 15,
                         size: Double = 0.1, at: SIMD2<Double> = SIMD2(0.5, 0.5),
                         seed: Int = 0) -> [Signs.Frame] {
        let n = Int(length * fps)
        return (0...n).map { k in
            let f = Double(k) / Double(n)
            let o = at + SIMD2(0, -f * size)
            return Signs.Frame(time: start + Double(k) / fps, left: nil,
                               right: hand(openHand, at: o, size: size, seed: seed + k))
        }
    }

    /// Something else: a fist sweeping side to side.
    static func waveSign(start: Double = 0, length: Double = 0.8, fps: Double = 15,
                         size: Double = 0.1, seed: Int = 0) -> [Signs.Frame] {
        let n = Int(length * fps)
        return (0...n).map { k in
            let f = Double(k) / Double(n)
            let o = SIMD2(0.5 + sin(f * 2 * .pi) * size * 1.5, 0.5)
            return Signs.Frame(time: start + Double(k) / fps, left: nil,
                               right: hand(fist, at: o, size: size, seed: seed + k))
        }
    }

    static func empty(start: Double, length: Double, fps: Double = 15) -> [Signs.Frame] {
        (0..<Int(length * fps)).map { Signs.Frame(time: start + Double($0) / fps, left: nil, right: nil) }
    }

    static func taughtBook(view: String = "portrait") -> Signs.Book {
        var teach = Signs.Enrolment(command: .stop)
        for s in 0..<Signs.Enrolment.takesNeeded {
            _ = teach.add(empty(start: 0, length: 0.3) + stopSign(start: 0.3, seed: s * 31))
        }
        var book = Signs.Book(view: view)
        teach.save(into: &book)
        return book
    }

    // MARK: - hands

    func testAHandNeedsItsWristAndMostJoints() {
        XCTAssertTrue(Self.hand(Self.openHand, at: .zero, size: 1, seed: 0).isUsable)

        var noWrist: [SIMD2<Double>?] = Self.openHand
        noWrist[0] = nil
        XCTAssertFalse(Signs.Hand(points: noWrist).isUsable)

        var sparse: [SIMD2<Double>?] = Self.openHand
        for j in 10..<17 { sparse[j] = nil }
        XCTAssertFalse(Signs.Hand(points: sparse).isUsable, "14 joints is not a hand")

        XCTAssertFalse(Signs.Hand(points: Array(Self.openHand.prefix(20))).isUsable)
        var nan: [SIMD2<Double>?] = Self.openHand
        nan[9] = SIMD2(.nan, 0)
        XCTAssertFalse(Signs.Hand(points: nan).isUsable)
    }

    func testAFrameDropsAHandItCannotUse() {
        let f = Signs.Frame(time: 0, left: Signs.Hand(points: []), right: nil)
        XCTAssertNil(f.left)
        XCTAssertFalse(f.hasHand)
    }

    // MARK: - shape and distance

    func testTheSameSignCloserOrElsewhereIsTheSameShape() {
        let near = Signs.shape(of: Self.stopSign(size: 0.2, at: SIMD2(0.3, 0.6)))!
        let far = Signs.shape(of: Self.stopSign(size: 0.07, at: SIMD2(0.7, 0.4)))!
        XCTAssertEqual(near.count, Signs.steps)
        XCTAssertEqual(near[0].count, Signs.width)
        XCTAssertLessThan(Signs.distance(near, far), 0.2)
    }

    func testTheSameSignSlowerIsTheSameShape() {
        let quick = Signs.shape(of: Self.stopSign(length: 0.5))!
        let slow = Signs.shape(of: Self.stopSign(length: 1.4, seed: 5))!
        XCTAssertLessThan(Signs.distance(quick, slow), 0.3)
    }

    func testADifferentSignIsFarAway() {
        let stop = Signs.shape(of: Self.stopSign())!
        let wave = Signs.shape(of: Self.waveSign())!
        XCTAssertGreaterThan(Signs.distance(stop, wave), Signs.floor * 2)
    }

    func testTheOtherHandIsADifferentSign() {
        let right = Self.stopSign()
        let left = right.map { Signs.Frame(time: $0.time, left: $0.right, right: nil) }
        XCTAssertGreaterThan(Signs.distance(Signs.shape(of: right)!, Signs.shape(of: left)!),
                             Signs.floor)
    }

    func testNoHandsHasNoShape() {
        XCTAssertNil(Signs.shape(of: Self.empty(start: 0, length: 1)))
        XCTAssertNil(Signs.shape(of: []))
    }

    // MARK: - teaching

    func testTeachingKeepsFiveTakes() {
        var teach = Signs.Enrolment(command: .stop)
        for s in 0..<4 {
            XCTAssertEqual(teach.add(Self.stopSign(seed: s)), .kept(count: s + 1))
            XCTAssertFalse(teach.isDone)
        }
        XCTAssertEqual(teach.add(Self.stopSign(seed: 9)), .kept(count: 5))
        XCTAssertTrue(teach.isDone)
    }

    func testATakeWithNoHandIsNotKept() {
        var teach = Signs.Enrolment(command: .stop)
        XCTAssertEqual(teach.add([]), .noHand)
        XCTAssertEqual(teach.add(Self.empty(start: 0, length: 2)), .noHand)
        XCTAssertTrue(teach.takes.isEmpty)
    }

    func testAFlashOfAHandIsTooShort() {
        var teach = Signs.Enrolment(command: .stop)
        let flash = Self.empty(start: 0, length: 1) + Self.stopSign(start: 1, length: 0.2)
            + Self.empty(start: 1.3, length: 0.7)
        XCTAssertEqual(teach.add(flash), .tooShort)
    }

    func testATakeIsTrimmedToTheHand() {
        var teach = Signs.Enrolment(command: .stop)
        _ = teach.add(Self.empty(start: 0, length: 0.6) + Self.stopSign(start: 0.6, length: 0.8)
            + Self.empty(start: 1.5, length: 0.5))
        XCTAssertEqual(teach.takes[0].duration, 0.8, accuracy: 0.07)
    }

    // MARK: - the book

    func testTheBookRoundTripsThroughJSON() throws {
        let book = Self.taughtBook()
        let back = try JSONDecoder().decode(Signs.Book.self, from: JSONEncoder().encode(book))
        XCTAssertEqual(back, book)
        XCTAssertEqual(back.commands, [.stop])
    }

    func testTheThresholdFollowsHowAlikeTheTakesAre() {
        let book = Self.taughtBook()
        XCTAssertGreaterThanOrEqual(book.threshold(.stop), Signs.floor)
        XCTAssertEqual(Signs.Book(view: "portrait").threshold(.stop), Signs.floor)
    }

    // MARK: - watching

    func testNothingTaughtMeansNothingToWatch() {
        XCTAssertNil(Signs.Watch(book: Signs.Book(view: "portrait"), view: "portrait"))
    }

    func testSignsTaughtHeldAnotherWayAreNotWatched() {
        XCTAssertNil(Signs.Watch(book: Self.taughtBook(view: "portrait"), view: "landscapeLeft"))
        XCTAssertNotNil(Signs.Watch(book: Self.taughtBook(view: "portrait"), view: "portrait"))
    }

    func testTakesFromAnOlderVersionAreNotWatched() throws {
        var json = try JSONSerialization.jsonObject(
            with: JSONEncoder().encode(Self.taughtBook())) as! [String: Any]
        json["version"] = 0
        let old = try JSONDecoder().decode(Signs.Book.self,
                                           from: JSONSerialization.data(withJSONObject: json))
        XCTAssertFalse(old.isCurrent)
        XCTAssertNil(Signs.Watch(book: old, view: "portrait"))
    }

    private func run(_ watch: inout Signs.Watch, _ frames: [Signs.Frame]) -> [Signs.Command] {
        frames.compactMap { watch.see($0) }
    }

    func testTheTaughtSignIsSeenOnce() {
        var watch = Signs.Watch(book: Self.taughtBook(), view: "portrait")!
        let seen = run(&watch, Self.empty(start: 0, length: 1)
            + Self.stopSign(start: 1, length: 0.9, size: 0.15, seed: 400)
            + Self.empty(start: 2, length: 1))
        XCTAssertEqual(seen, [.stop])
    }

    func testAnotherSignIsNotStop() {
        var watch = Signs.Watch(book: Self.taughtBook(), view: "portrait")!
        let seen = run(&watch, Self.empty(start: 0, length: 0.5)
            + Self.waveSign(start: 0.5, length: 0.8, seed: 7)
            + Self.waveSign(start: 1.4, length: 0.8, seed: 70))
        XCTAssertEqual(seen, [])
    }

    func testAHandRestingIsNotStop() {
        var watch = Signs.Watch(book: Self.taughtBook(), view: "portrait")!
        let still = (0..<45).map { k in
            Signs.Frame(time: Double(k) / 15, left: nil,
                        right: Self.hand(Self.fist, at: SIMD2(0.5, 0.3), size: 0.1, seed: k))
        }
        XCTAssertEqual(run(&watch, still), [])
    }

    func testSigningTwiceInARowIsTwoStopsOnlyAfterTheQuiet() {
        var watch = Signs.Watch(book: Self.taughtBook(), view: "portrait")!
        let seen = run(&watch, Self.stopSign(start: 0, seed: 500)
            + Self.stopSign(start: 0.9, seed: 600)
            + Self.empty(start: 1.8, length: 0.5)
            + Self.stopSign(start: 2.4, seed: 700))
        XCTAssertEqual(seen.count, 2, "the second sign lands inside the quiet; the third does not")
    }

    func testResetForgetsAHalfMadeSign() {
        var watch = Signs.Watch(book: Self.taughtBook(), view: "portrait")!
        let sign = Self.stopSign(start: 0, seed: 800)
        _ = run(&watch, Array(sign.prefix(6)))
        watch.reset()
        // The rest of the sign alone is too short to be the sign.
        XCTAssertEqual(run(&watch, Array(sign.dropFirst(6).prefix(4))), [])
    }

    func testTheWordsSayItIsNotTranslation() {
        XCTAssertTrue(Signs.Words.notTranslation.contains("does not translate"))
        XCTAssertTrue(Signs.Words.teachHint.contains("five"))
        XCTAssertEqual(Signs.Enrolment.takesNeeded, 5)
    }
}
