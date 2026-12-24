import XCTest
import DuckKit
@testable import StudioKit

/// A shared motion has to survive the trip and arrive saying what it is.
final class IntentExportTests: XCTestCase {

    private func clip(_ name: String = "sit") throws -> DuckIntentClip {
        try XCTUnwrap(DuckIntentClip.bundled()[name])
    }

    func testItRoundTrips() throws {
        let original = IntentExport(clip: try clip(), policyFingerprint: "abc123", note: "hi")
        let decoded = try IntentExport.decode(try original.encoded())
        XCTAssertEqual(decoded, original)
    }

    /// The measured postures travel, because "this one falls over" is the most
    /// useful thing a recipient can be told and it cannot be recomputed from
    /// joint angles alone.
    func testThePostureVerdictTravels() throws {
        let export = IntentExport(clip: try clip("step_up"), policyFingerprint: nil)
        let decoded = try IntentExport.decode(try export.encoded())
        XCTAssertEqual(decoded.endsIn, "toppled")
    }

    /// The filename says it is a motion, not a network — the confusion this
    /// whole app is organised to prevent.
    func testTheFilenameDistinguishesAMotionFromANetwork() throws {
        let export = IntentExport(clip: try clip("roulade"), policyFingerprint: nil)
        XCTAssertEqual(export.suggestedFilename, "roulade.duckintent")
        XCTAssertFalse(export.suggestedFilename.hasSuffix(".onnx"))
    }

    // MARK: - reading what someone sent

    func testGarbageIsRefused() {
        XCTAssertThrowsError(try IntentExport.decode(Data("not json".utf8))) {
            XCTAssertEqual($0 as? IntentExport.ImportError, .notAnIntent)
        }
        XCTAssertThrowsError(try IntentExport.decode(Data("{}".utf8))) {
            XCTAssertEqual($0 as? IntentExport.ImportError, .notAnIntent)
        }
    }

    /// A future format must be refused by NAME rather than silently misread —
    /// a reader that guessed would play a motion it does not understand.
    func testAnUnknownFormatIsRefusedByName() throws {
        let future = try JSONSerialization.data(withJSONObject: [
            "format": "duck-intent/9", "frames": [[Double]](),
        ])
        XCTAssertThrowsError(try IntentExport.decode(future)) { error in
            guard case IntentExport.ImportError.unsupportedFormat(let f) = error else {
                return XCTFail("wrong error")
            }
            XCTAssertEqual(f, "duck-intent/9")
        }
    }

    /// The 14-vs-15 trap again, on the import path this time. The message has
    /// to explain the shape rather than just report a count.
    func testAWrongJointCountExplainsTheShape() throws {
        let wrong = try JSONSerialization.data(withJSONObject: [
            "format": IntentExport.format,
            "frames": [[Double](repeating: 0, count: 15)],
        ])
        XCTAssertThrowsError(try IntentExport.decode(wrong)) { error in
            guard case IntentExport.ImportError.wrongJointCount(_, let got) = error else {
                return XCTFail("wrong error")
            }
            XCTAssertEqual(got, 15)
            XCTAssertTrue((error as! IntentExport.ImportError).message.contains("mouth left out"))
        }
    }

    // MARK: - what the package claims

    /// The sentence must say what the digest establishes and what it does not.
    func testProvenanceSaysWhatIsAndIsNotEstablished() throws {
        let withDigest = IntentExport(clip: try clip(), policyFingerprint: "deadbeef")
        XCTAssertTrue(withDigest.provenanceSentence(recipientHoldsPolicy: true)
                        .contains("digest matches"))
        XCTAssertTrue(withDigest.provenanceSentence(recipientHoldsPolicy: false)
                        .contains("cannot reproduce this motion"))

        let without = IntentExport(clip: try clip(), policyFingerprint: nil)
        let sentence = without.provenanceSentence(recipientHoldsPolicy: nil)
        XCTAssertTrue(sentence.contains("no way to check"),
                      "a filename alone is not provenance and must not read as it: \(sentence)")
    }

    /// The package makes a checkable claim and declines an unverifiable one.
    /// If a signature ever appears here, this is where the argument happens.
    func testItDoesNotClaimAuthorship() throws {
        let data = try IntentExport(clip: try clip(), policyFingerprint: "abc").encoded()
        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: data) as? [String: Any])
        // Checked as KEYS, not as a substring of the whole document: the
        // legitimate `authored` field — meaning "a keyframe track rather than
        // the policy's own output" — contains "author" and is not a claim
        // about who wrote anything.
        let keys = Set(object.keys.map { $0.lowercased() })
        for claim in ["signature", "signedby", "signer", "verifiedby", "trusted"] {
            XCTAssertFalse(keys.contains(claim),
                           "a signature without an anchored key says nothing a recipient can act on")
        }
        XCTAssertTrue(keys.contains("authored"), "and that field is about the motion, not a person")
        XCTAssertTrue(keys.contains("policyfingerprint"), "the one checkable claim IS made")
    }
}

// MARK: - format 2: the world and the path travel with the motion

extension IntentExportTests {

    /// The thing format 1 promised in its own documentation and did not do.
    func testAStairClimbTakesItsStaircaseAndItsPathWithIt() throws {
        // Every clip with props, in a fixed order: a dictionary's `first` is a
        // different clip each run. Compared with a tolerance because JSON text
        // may move a coordinate by its last binary digit.
        let sources = try DuckIntentClip.bundled().values
            .filter { $0.environment.hasProps }.sorted { $0.name < $1.name }
        XCTAssertFalse(sources.isEmpty)
        for source in sources {
            let export = IntentExport(clip: source, policyFingerprint: nil)
            let back = try IntentExport.decode(try export.encoded())

            XCTAssertTrue(back.hasRecordedPath, source.name)
            XCTAssertEqual(back.roots.count, source.frames.count, source.name)

            let rebuilt = back.clip
            XCTAssertEqual(rebuilt.roots.last?.x ?? 0, source.roots.last?.x ?? -1, accuracy: 1e-9)
            XCTAssertEqual(rebuilt.roots.last?.z ?? 0, source.roots.last?.z ?? -1, accuracy: 1e-9)

            let world = try XCTUnwrap(back.environment, source.name)
            XCTAssertEqual(rebuilt.environment, world, source.name)
            XCTAssertEqual(world.ground, source.environment.ground, source.name)
            XCTAssertEqual(world.yaw, source.environment.yaw, accuracy: 1e-9, source.name)
            XCTAssertEqual(world.steps.count, source.environment.steps.count, source.name)
            for (got, sent) in zip(world.steps, source.environment.steps) {
                XCTAssertEqual(got.x, sent.x, accuracy: 1e-9, source.name)
                XCTAssertEqual(got.y, sent.y, accuracy: 1e-9, source.name)
                XCTAssertEqual(got.top, sent.top, accuracy: 1e-9, source.name)
                XCTAssertEqual(got.halfDepth, sent.halfDepth, accuracy: 1e-9, source.name)
                XCTAssertEqual(got.halfWidth, sent.halfWidth, accuracy: 1e-9, source.name)
                XCTAssertEqual(got.halfHeight, sent.halfHeight, accuracy: 1e-9, source.name)
            }
            XCTAssertEqual(world.walls.count, source.environment.walls.count, source.name)
            for (got, sent) in zip(world.walls, source.environment.walls) {
                XCTAssertEqual(got.x, sent.x, accuracy: 1e-9, source.name)
                XCTAssertEqual(got.y, sent.y, accuracy: 1e-9, source.name)
                XCTAssertEqual(got.halfThickness, sent.halfThickness, accuracy: 1e-9, source.name)
                XCTAssertEqual(got.height, sent.height, accuracy: 1e-9, source.name)
                XCTAssertEqual(got.halfLength, sent.halfLength, accuracy: 1e-9, source.name)
            }
        }
    }

    /// The reward panel has to work on the receiving phone too.
    func testTelemetryTravelsSoTheRecipientCanScoreItToo() throws {
        let clip = try XCTUnwrap(try DuckIntentClip.bundled()["kick_left"])
        let back = try IntentExport.decode(
            try IntentExport(clip: clip, policyFingerprint: nil).encoded())
        XCTAssertFalse(back.telemetry.isEmpty)
        let metrics = RunMetrics(clip: back.clip)
        XCTAssertFalse(metrics.telemetryMissing)
        XCTAssertTrue(metrics.rewards.contains { $0.name == "action_rate_l2" && $0.isEvaluated })
    }

    /// A format-1 file is still a real motion and must still open.
    func testAFormatOneFileStillOpensAndSaysItHasNoPath() throws {
        let json = """
        {"format":"duck-intent/1","name":"old","hz":50,
         "frames":[[0,0,0,0,0,0,0,0,0,0,0,0,0,0],[0,0,0,0,0,0,0,0,0,0,0,0,0,0]],
         "netYaw":0,"loops":false,"startsFrom":"standing","endsIn":"standing",
         "policy":"alpha_walking.onnx","authored":false}
        """
        let export = try IntentExport.decode(Data(json.utf8))
        XCTAssertFalse(export.hasRecordedPath)
        // Placed standing at the origin — never drawn as a trail, because there
        // is no path to draw and a flat line would look like a decision.
        XCTAssertEqual(export.clip.roots.count, 2)
        XCTAssertEqual(export.clip.roots[0].z, 0.11622, accuracy: 1e-9)
    }

    /// A short root array is dropped, not padded: padding snaps the tail of the
    /// motion back to the origin, which is a plausible-looking lie.
    func testAShortRootArrayIsDroppedRatherThanPadded() throws {
        let json = """
        {"format":"duck-intent/2","name":"short","hz":50,
         "frames":[[0,0,0,0,0,0,0,0,0,0,0,0,0,0],[0,0,0,0,0,0,0,0,0,0,0,0,0,0]],
         "roots":[[0.5,0,0.1,1,0,0,0]],
         "netYaw":0,"loops":false,"startsFrom":"standing","endsIn":"standing",
         "policy":"x.onnx","authored":false}
        """
        let export = try IntentExport.decode(Data(json.utf8))
        XCTAssertFalse(export.hasRecordedPath)
        XCTAssertTrue(export.roots.isEmpty)
    }

    func testAnUnknownFormatIsStillRefusedByName() {
        let json = #"{"format":"duck-intent/99","frames":[[0]]}"#
        XCTAssertThrowsError(try IntentExport.decode(Data(json.utf8))) {
            XCTAssertEqual($0 as? IntentExport.ImportError,
                           .unsupportedFormat("duck-intent/99"))
        }
    }
}

extension IntentExportTests {

    /// The crash a hostile or careless export could cause: a negative rate
    /// makes a negative frame index, and the player trapped on the playhead
    /// timer's first tick.
    func testARateThatIsNotARateIsRefusedByName() {
        for bad in ["-50", "0", "-0.5"] {
            let json = """
            {"format":"duck-intent/2","name":"hostile","hz":\(bad),
             "frames":[[0,0,0,0,0,0,0,0,0,0,0,0,0,0]],
             "policy":"x.onnx","startsFrom":"standing","endsIn":"standing"}
            """
            XCTAssertThrowsError(try IntentExport.decode(Data(json.utf8)),
                                 "hz \(bad) must be refused") { error in
                guard case IntentExport.ImportError.badRate = error else {
                    return XCTFail("wrong error for hz \(bad): \(error)")
                }
                XCTAssertTrue((error as! IntentExport.ImportError).message
                                .contains("has to be a positive number"))
            }
        }
    }

    /// And a file with no rate at all still opens at the default — older
    /// exporters omit it, and refusing them to tidy the reader would break
    /// every motion already shared.
    func testAMissingRateStillDefaults() throws {
        let json = """
        {"format":"duck-intent/2","name":"old",
         "frames":[[0,0,0,0,0,0,0,0,0,0,0,0,0,0]],
         "policy":"x.onnx","startsFrom":"standing","endsIn":"standing"}
        """
        let export = try IntentExport.decode(Data(json.utf8))
        XCTAssertEqual(export.hz, DuckModel.tickHz)
    }

    /// The variant survives a share: a roller clip comes back on rollers.
    func testTheVariantRoundTrips() throws {
        let clips = try DuckIntentClip.bundled()
        let crouch = try XCTUnwrap(clips["roller_crouch"])
        XCTAssertEqual(crouch.variant, .rollers)
        let data = try IntentExport(clip: crouch, policyFingerprint: nil).encoded()
        let back = try IntentExport.decode(data)
        XCTAssertEqual(back.variant, .rollers)
        XCTAssertEqual(back.clip.variant, .rollers)
    }

    /// A BENCH RECORDING HAS COMMANDS AND NO ACTIONS, and the reader used to
    /// throw the commands away because it gated all three channels on the
    /// length of `actions`. `DuckBench.readRecording` builds exactly this
    /// shape, so this was every bench run this app has ever exported.
    func testABenchRecordingKeepsItsCommandsWithNoActions() throws {
        let frames = [[Double]](repeating: [Double](repeating: 0, count: DuckModel.policyJointCount),
                                count: 3)
        let commands = [[Double]](repeating: [0.1, 0, 0], count: 3)
        let clip = DuckIntentClip(name: "bench run", hz: 50, frames: frames, roots: [],
                                  netYaw: 0, loops: false, startsFrom: .standing, endsIn: .standing,
                                  policy: "alpha_walking.onnx", authored: false,
                                  environment: .bareFloor, credit: nil,
                                  telemetry: .init(actions: [], commands: commands, twists: []),
                                  variant: .legs)
        let back = try IntentExport.decode(IntentExport(clip: clip, policyFingerprint: nil).encoded())
        XCTAssertEqual(back.telemetry.commands.count, 3, "the commands were in the file and were dropped")
        XCTAssertEqual(back.telemetry.commands.first ?? [], [0.1, 0, 0])
        XCTAssertTrue(back.telemetry.actions.isEmpty, "there were none, and none is not zeros")
        XCTAssertFalse(back.telemetry.isEmpty)
    }

    /// The other half of the same rule: a channel whose length disagrees with
    /// the frames is dropped, not padded. Padding would invent per-frame values
    /// nobody recorded, and a plot drawn from them looks like data.
    func testAChannelOfTheWrongLengthIsDroppedRatherThanPadded() throws {
        let frames = [[Double]](repeating: [Double](repeating: 0, count: DuckModel.policyJointCount),
                                count: 4)
        let clip = DuckIntentClip(name: "ragged", hz: 50, frames: frames, roots: [],
                                  netYaw: 0, loops: false, startsFrom: .standing, endsIn: .standing,
                                  policy: "p.onnx", authored: false, environment: .bareFloor,
                                  credit: nil,
                                  telemetry: .init(actions: [], commands: [[1, 2, 3]], twists: []),
                                  variant: .legs)
        let back = try IntentExport.decode(IntentExport(clip: clip, policyFingerprint: nil).encoded())
        XCTAssertTrue(back.telemetry.commands.isEmpty, "one row against four frames is not a recording")
    }
}
