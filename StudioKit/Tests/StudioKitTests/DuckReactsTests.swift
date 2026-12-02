import XCTest
import Crypto
import DuckEvidence
import DuckKit
@testable import StudioKit

/// The duck reacts to what is said: a closed list, a confidence level, nothing for a neutral
/// sentence, and every reaction through the same gate, switches and log as a Tell step.
final class DuckReactsTests: XCTestCase {

    let all = TalkToDuck.Allowed()

    // MARK: - the picker

    func testNeutralSentencesGetNoReaction() {
        for said in ["", "the table is brown", "it is three o'clock", "my shoes are blue", "walk to the door",
                     "I am not happy", "I don't love you", "this is not cool"] {
            XCTAssertNil(DuckReacts.pick(said), said)
        }
    }

    func testClearFeelingsGetTheExpectedReactionAndAreSure() {
        let expected: [String: DuckReacts.Reaction] = [
            "Hello duck!": .hello, "Good morning": .hello, "Bye bye": .hello,
            "Good duck!": .happy, "I love you": .happy, "Thank you so much": .happy, "Yay": .happy,
            "Wow!": .excited, "That was awesome": .excited, "Let's go!": .excited,
            "What is that?": .curious, "I wonder where the ball went": .curious,
            "I'm sad": .sad, "I had a bad day": .sad, "It hurts": .sad,
        ]
        for (said, reaction) in expected {
            let pick = DuckReacts.pick(said)
            XCTAssertEqual(pick?.reaction, reaction, said)
            XCTAssertEqual(pick?.sureness, .sure, said)
            XCTAssertEqual(pick?.by, DuckReacts.rulesProvider)
            XCTAssertNotNil(pick?.cue, said)
        }
    }

    func testWeakCuesAreUnsureAndTwoClearFeelingsAreNotAGuess() {
        XCTAssertEqual(DuckReacts.pick("that is nice"), DuckReacts.Pick(.happy, .unsure, cue: "nice", by: DuckReacts.rulesProvider))
        XCTAssertEqual(DuckReacts.pick("I am so tired")?.sureness, .unsure)
        XCTAssertNil(DuckReacts.pick("hello, I'm sad"), "two sure feelings at once is not a pick")
        XCTAssertNil(DuckReacts.pick("nice but sorry"), "two unsure feelings tie")
        XCTAssertEqual(DuckReacts.pick("good duck, that is nice")?.sureness, .sure)
    }

    // MARK: - confidence levels

    func testLevelsFilterBySureness() {
        let sure = DuckReacts.Pick(.happy, .sure, cue: "yay", by: "x")
        let unsure = DuckReacts.Pick(.happy, .unsure, cue: "nice", by: "x")
        XCTAssertNil(DuckReacts.admits(sure, level: .off))
        XCTAssertNil(DuckReacts.admits(unsure, level: .off))
        XCTAssertEqual(DuckReacts.admits(sure, level: .whenSure), sure)
        XCTAssertNil(DuckReacts.admits(unsure, level: .whenSure))
        XCTAssertEqual(DuckReacts.admits(sure, level: .whenUnsure), sure)
        XCTAssertEqual(DuckReacts.admits(unsure, level: .whenUnsure), unsure)
        for level in DuckReacts.Level.allCases { XCTAssertNil(DuckReacts.admits(nil, level: level), "neutral is never a reaction") }
        XCTAssertEqual(DuckReacts.defaultLevel, .whenSure)
    }

    func testTheModelIsAskedOnlyWhenItCouldHelpAndCombinesWithoutGuessing() {
        let sure = DuckReacts.Pick(.sad, .sure, cue: "i m sad", by: "rules")
        let weak = DuckReacts.Pick(.happy, .unsure, cue: "nice", by: "rules")
        XCTAssertFalse(DuckReacts.shouldAskModel(level: .off, rules: nil))
        XCTAssertFalse(DuckReacts.shouldAskModel(level: .whenSure, rules: sure))
        XCTAssertTrue(DuckReacts.shouldAskModel(level: .whenSure, rules: weak))
        XCTAssertTrue(DuckReacts.shouldAskModel(level: .whenUnsure, rules: nil))

        let modelHappy = DuckReacts.read(reaction: "happy", sureness: "sure", by: "model")
        let modelSad = DuckReacts.read(reaction: " Sad ", sureness: "unsure", by: "model")
        XCTAssertNil(DuckReacts.read(reaction: "none", sureness: "sure", by: "model"))
        XCTAssertNil(DuckReacts.read(reaction: "angry", sureness: "sure", by: "model"), "off the list is nothing")
        XCTAssertEqual(DuckReacts.combine(rules: sure, model: modelHappy), sure, "a sure table wins")
        XCTAssertEqual(DuckReacts.combine(rules: weak, model: modelHappy)?.sureness, .sure, "agreeing, the surer")
        XCTAssertEqual(DuckReacts.combine(rules: weak, model: modelSad), DuckReacts.Pick(.sad, .unsure, cue: nil, by: "model"))
        XCTAssertEqual(DuckReacts.combine(rules: nil, model: modelHappy), modelHappy)
        XCTAssertEqual(DuckReacts.combine(rules: weak, model: nil), weak)
        XCTAssertEqual(DuckReacts.reactionWords, ["hello", "happy", "excited", "curious", "sad", "none"])
    }

    // MARK: - what the duck does

    func testARealDuckUsesItsOwnReportedMovesThenFallsBackToItsSound() {
        let answer = Data(#"{"skills":[{"name":"yes","entry_pose":"standing"},{"name":"excited","entry_pose":"seated"},{"name":"kick_left"}],"built_in":["sit_toggle","ground_pick"]}"#.utf8)
        let skills = DuckReacts.skills(fromSkillsAnswer: answer)
        XCTAssertEqual(skills.first { $0.name == "yes" }?.entryPose, "standing")
        XCTAssertEqual(DuckReacts.act(.happy, onRealDuck: skills, allowed: all), .move("yes"))
        XCTAssertEqual(DuckReacts.act(.excited, onRealDuck: skills, allowed: all), .move("excited"))
        XCTAssertEqual(DuckReacts.act(.excited, onRealDuck: skills, currentPose: "standing", allowed: all), .move("yes"),
                       "a seated move is skipped while the duck stands")
        XCTAssertEqual(DuckReacts.act(.happy, onRealDuck: skills, currentPose: "seated", allowed: all), .sound("quack"))
        XCTAssertEqual(DuckReacts.act(.sad, onRealDuck: skills, allowed: all), .sound("coo"))
        XCTAssertEqual(DuckReacts.act(.happy, onRealDuck: skills, allowed: .init(moves: false)), .sound("quack"))
        XCTAssertNil(DuckReacts.act(.happy, onRealDuck: skills, allowed: .init(moves: false, sounds: false)))
        for reaction in DuckReacts.Reaction.allCases {
            XCTAssertTrue(DuckReacts.Reaction.allCases.map(\.sound).allSatisfy(TalkToDuck.soundNames.contains))
            XCTAssertFalse(reaction.moveNames.contains { RobotPlan.skillSeconds[$0] != nil }, "stock skills are never a reaction")
        }
    }

    func testARealDuckReactionIsTheSameCallTalkToDuckSends() throws {
        let move = try XCTUnwrap(DuckReacts.Act.move("yes").ask)
        XCTAssertEqual(TalkToDuck.call(move).method, "robot.do")
        let sound = try XCTUnwrap(DuckReacts.Act.sound("quack").ask)
        XCTAssertEqual(TalkToDuck.call(sound).method, "robot.sound")
        XCTAssertNil(DuckReacts.Act.pose(DuckReacts.pose(.happy)).ask, "a practice pose sends nothing")
    }

    func testThePracticeDuckStrikesASavedPoseOrABuiltInOneInsideTheTravel() {
        for reaction in DuckReacts.Reaction.allCases {
            let pose = DuckReacts.pose(reaction)
            XCTAssertEqual(pose.angles.count, DuckModel.jointCount)
            XCTAssertNotEqual(pose.angles, DuckModel.homePose, "\(reaction) looks like something")
            for (i, a) in pose.angles.enumerated() {
                XCTAssertGreaterThanOrEqual(a, DuckModel.jointRanges[i].lower)
                XCTAssertLessThanOrEqual(a, DuckModel.jointRanges[i].upper)
            }
            XCTAssertEqual(pose, DuckReacts.pose(reaction), "built-in poses are stable")
        }
        let mine = DuckPose(name: "Happy", angles: DuckModel.homePose)
        XCTAssertEqual(DuckReacts.act(.happy, onPracticeDuck: [mine], allowed: all), .pose(mine))
        XCTAssertEqual(DuckReacts.act(.sad, onPracticeDuck: [mine], allowed: all), .pose(DuckReacts.pose(.sad)))
        XCTAssertNil(DuckReacts.act(.sad, onPracticeDuck: [], allowed: .init(moves: false)), "the Moves switch covers poses")
    }

    // MARK: - the gate

    func decided(_ d: DuckDecision, _ pick: DuckReacts.Pick) -> Decided {
        Decided(decision: d, why: "said", confidence: pick.sureness.confidence,
                provider: .appleOnDevice(system: "test"), latency: .zero)
    }

    func testAFirstReactionWaitsForGoThenGoesThroughTellsCountdown() throws {
        var gate = DuckEnvelopeGate()
        gate.bind(TalkToDuck.binding(providerId: OnDeviceDecision.providerId, modelVersion: "test",
                                     skills: ["yes"], sounds: TalkToDuck.soundNames))
        let sure = DuckReacts.Pick(.happy, .sure, cue: "yay", by: "x")
        let d = DuckReacts.decision(.sound("quack"), for: .happy)
        let first = try gate.check(decided(d, sure), at: 1)
        XCTAssertEqual(first.verdict, .held)
        XCTAssertTrue(DuckReacts.needsTap(first.confirmations), "a new kind waits for a Go")
        XCTAssertEqual(try gate.confirm(decided(d, sure), at: 2).verdict, .pass)
        let second = try gate.check(decided(d, sure), at: 10)
        XCTAssertEqual(second.confirmations, [.tellCountdown])
        XCTAssertEqual(second.verdict, .held, "every reaction is held for Tell's countdown, never run at once")
        XCTAssertEqual(second.rule, .confirm)
        XCTAssertFalse(DuckReacts.needsTap(second.confirmations), "the countdown goes by itself, as for any Tell step")
        XCTAssertEqual(DuckReacts.needsTap(second.confirmations), TalkToDuck.needsTap(second.confirmations))
    }

    func testAnUnsureReactionAlwaysWaitsForGo() throws {
        var gate = DuckEnvelopeGate()
        gate.bind(TalkToDuck.binding(providerId: OnDeviceDecision.providerId, modelVersion: "test",
                                     skills: [], sounds: TalkToDuck.soundNames))
        let unsure = DuckReacts.Pick(.happy, .unsure, cue: "nice", by: "x")
        let d = DuckReacts.decision(.sound("quack"), for: .happy)
        _ = try gate.confirm(decided(d, unsure), at: 1)
        let again = try gate.check(decided(d, unsure), at: 10)
        XCTAssertTrue(again.confirmations.contains(.lowConfidence))
        XCTAssertTrue(DuckReacts.needsTap(again.confirmations))
    }

    func testReactionMovesCountAgainstSkillsPerMinuteAndTheAllowlist() throws {
        var gate = DuckEnvelopeGate()
        gate.bind(DuckReacts.practiceBinding(providerId: DuckReacts.rulesProvider, modelVersion: DuckReacts.rulesVersion))
        let sure = DuckReacts.Pick(.happy, .sure, cue: "yay", by: "x")
        let poses = DuckReacts.Reaction.allCases.map { DuckReacts.decision(.pose(DuckReacts.pose($0)), for: $0) }
        let cap = gate.limits.skillsPerMinute
        for i in 0..<cap { XCTAssertEqual(try gate.confirm(decided(poses[i % poses.count], sure), at: Double(i)).verdict, .pass) }
        let over = try gate.confirm(decided(poses[cap % poses.count], sure), at: Double(cap))
        XCTAssertEqual(over.verdict, .held)
        XCTAssertEqual(over.rule, .allowlist, "a fifth reaction move inside a minute is held")
        let stranger = try gate.confirm(decided(.skill(name: "kick_left"), sure), at: Double(cap) + 1)
        XCTAssertEqual(stranger.rule, .allowlist, "the practice run admits only the five pose names")
    }

    func testAReactionSkipsBeforeTheGateWouldCutTheRunOnRepeats() throws {
        let limit = DuckEnvelopeGate().limits.maxIdenticalInARow
        let quack = DuckDecision.sound(name: "quack")
        XCTAssertFalse(DuckReacts.wouldRepeat(quack, after: [quack], limit: limit))
        XCTAssertTrue(DuckReacts.wouldRepeat(quack, after: [quack, quack], limit: limit))
        XCTAssertFalse(DuckReacts.wouldRepeat(quack, after: [quack, .sound(name: "coo")], limit: limit))

        // Without the skip the gate cuts the run on the fourth identical decision.
        var gate = DuckEnvelopeGate()
        gate.bind(TalkToDuck.binding(providerId: "p", modelVersion: "v", skills: [], sounds: TalkToDuck.soundNames))
        let sure = DuckReacts.Pick(.happy, .sure, cue: "yay", by: "x")
        for t in [1.0, 2, 3] { _ = try gate.confirm(decided(quack, sure), at: t) }
        XCTAssertEqual(try gate.confirm(decided(quack, sure), at: 4).verdict, .cut)
    }

    // MARK: - words and the log

    func testEveryReactionHasOnePlainLineSayingWhatAndWhy() {
        let pick = DuckReacts.Pick(.happy, .sure, cue: "good duck", by: "x")
        XCTAssertEqual(DuckReacts.line(pick, .sound("quack")), "Your duck looked happy with a quack, because you said \"good duck\".")
        XCTAssertEqual(DuckReacts.line(DuckReacts.Pick(.sad, .unsure, cue: nil, by: "m"), .pose(DuckReacts.pose(.sad))),
                       "Your duck looked sad on the screen, because the model on this phone read your words that way, though it was not sure.")
        var lines = [DuckReacts.held, DuckReacts.repeated, DuckReacts.levelSaid, DuckReacts.practiceOnly,
                     DuckReacts.practiceTitle, DuckReacts.practiceOpen] + DuckReacts.Level.allCases.map(\.words)
        for r in DuckReacts.Reaction.allCases {
            for act in [DuckReacts.Act.sound(r.sound), .move("look_around"), .pose(DuckReacts.pose(r))] {
                lines.append(DuckReacts.line(DuckReacts.Pick(r, .sure, cue: "x", by: "x"), act))
                lines.append(DuckReacts.preview(DuckReacts.Pick(r, .unsure, cue: nil, by: "x"), act))
            }
        }
        for line in lines {
            for jargon in ["gate", "decision", "skill", "robot.", "\u{2014}", "_", "confidence"] {
                XCTAssertFalse(line.contains(jargon), "\(jargon) in \(line)")
            }
        }
    }

    func testAReactionIsLoggedSignedAndShownInTheDiary() throws {
        let key = Curve25519.Signing.PrivateKey()
        var log = HouseLog()
        let signed = try log.append(.init(at: Date(), said: "good duck", heardBy: DuckReacts.rulesProvider, ask: "react",
                                          name: "happy", verdict: "ran", answer: "sound:quack"), key: key)
        XCTAssertTrue(HouseLog.verify(log.records, publicKey: key.publicKey))
        XCTAssertEqual(HouseLog.diaryLine(signed), "Looked happy.")
        let held = try log.append(.init(at: Date(), said: "yay", heardBy: "x", ask: "react", name: "happy",
                                        verdict: "held", rule: "allowlist"), key: key)
        XCTAssertNil(HouseLog.diaryLine(held), "only what ran is in the diary")
    }
}
