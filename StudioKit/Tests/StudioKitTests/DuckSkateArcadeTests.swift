import XCTest
@testable import StudioKit

final class DuckSkateArcadeTests: XCTestCase {
    typealias S = DuckSkate

    func testTheInksAreThePagesHex() {
        let orange = S.Look.Ink.orange.rgb
        XCTAssertEqual(orange.0, 1, accuracy: 1e-9)
        XCTAssertEqual(orange.1, 0x7A / 255.0, accuracy: 1e-9)
        XCTAssertEqual(orange.2, 0x2F / 255.0, accuracy: 1e-9)
        XCTAssertEqual(S.Look.Ink.ink.hex, 0x08080C)
        XCTAssertEqual(S.Look.Ink.cyan.hex, 0x2FF0E6)
    }

    func testTextOnEveryInkIsReadable() {
        // Burnt orange is mid-grey to the eye; it only ever sits under the
        // bakery course, never under words, and nothing reads well on it.
        for ink in S.Look.Ink.allCases where ink != .burnt {
            XCTAssertGreaterThanOrEqual(S.Look.contrast(ink, ink.onIt), 4.5, "\(ink) with \(ink.onIt) on it")
        }
    }

    func testEveryWorldsEdgeAndBandsShowOnItsSurface() {
        for world in S.World.allCases {
            let inks = world.inks
            XCTAssertGreaterThan(S.Look.contrast(inks.edge, inks.surface), 1.6, "\(world) edge")
            XCTAssertGreaterThan(S.Look.contrast(inks.band, inks.surface), 1.2, "\(world) bands")
        }
    }

    private func fresh() -> S.Run { S.Run(level: S.level(1)) }

    func testOnlyATenCrumbStreakIsCalledAndASplashEndsIt() {
        var hype = S.Hype()
        let r = fresh()
        for _ in 0..<9 { XCTAssertTrue(hype.take([.picked(.crumb)], run: r).isEmpty) }
        XCTAssertEqual(hype.take([.picked(.crumb)], run: r).map(\.text), ["×10 CRUMBS"])
        XCTAssertEqual(hype.take([.splashed], run: r, wet: true).map(\.text), [S.Words.splash])
        XCTAssertEqual(hype.streak, 0)
        XCTAssertEqual(hype.take([.splashed], run: r, wet: false).map(\.text), [S.Words.tumble])
    }

    func testBumpsLilyPadsAndLandingsStayQuiet() {
        var hype = S.Hype()
        let r = fresh()
        XCTAssertTrue(hype.take([.bumped, .picked(.lilyPad), .picked(.puddle), .backOn, .jumped, .landed], run: r).isEmpty)
    }

    func testABigJumpSaysItsAirTime() {
        // Skate a real level until the duck lands from a jump, feeding Hype.
        for n in 1...S.levelCount {
            var r = S.Run(level: S.level(n))
            var hype = S.Hype()
            var shouts: [S.Shout] = []
            var t = 0.0
            while !r.isFinished && t < 120 {
                // Flat out and steering back to the centre line, like the bot in DuckSkateTests.
                let events = r.advance(dt: 1.0 / 30, throttle: 1, steer: max(min(-r.x * 3, 1), -1))
                shouts += hype.take(events, run: r)
                t += 1.0 / 30
            }
            if let big = shouts.first(where: { $0.text.hasPrefix("BIG AIR") }) {
                XCTAssertFalse(big.big, "big air is a small shout now")
                XCTAssertEqual(big.ink, .pink)
                XCTAssertTrue(shouts.contains { $0.text == S.Words.perfect || $0.text == S.Words.nested })
                return
            }
        }
        XCTFail("no level ever gave big air flat out")
    }

    func testShoutIdsNeverRepeat() {
        var hype = S.Hype()
        let r = fresh()
        let a = hype.take([.splashed, .splashed, .splashed], run: r)
        let b = hype.go()
        XCTAssertEqual(Set(a.map(\.id) + [b.id]).count, 4)
        XCTAssertEqual(b.text, S.Words.go)
    }

    func testTheCountdownCountsThreeTwoOne() {
        let c = S.Look.countdown
        XCTAssertEqual(S.Words.countdown(left: c), "3")
        XCTAssertEqual(S.Words.countdown(left: c * 0.5), "2")
        XCTAssertEqual(S.Words.countdown(left: 0.01), "1")
        XCTAssertEqual(S.Words.countdown(left: c * 5), "3")
    }

    func testNoEmDashesInTheWords() {
        let words = [S.Words.ticker, S.Words.kicker, S.Words.shoutTitle, S.Words.levelSticker(fresh())]
        for w in words { XCTAssertFalse(w.contains("\u{2014}"), w) }
    }
}
