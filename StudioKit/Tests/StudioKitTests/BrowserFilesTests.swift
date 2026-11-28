import XCTest
import DuckKit
@testable import StudioKit

/// Files written by the browser Studio (duckbench `site/studio.js`) open here.
///
/// THE FIXTURES ARE THE BROWSER'S OWN OUTPUT, captured by duckbench's
/// `sim/studiocheck.mjs` (STUDIO_OUT) from a real Chromium run: a pose posed
/// with a key and a handle drag, and a two-pose motion. If either side changes
/// its file shape, this fails, which is the point: the two apps share files,
/// not code (docs/plans/desktop-and-pose-library.md, "Keeping it in step").
final class BrowserFilesTests: XCTestCase {

    private func fixture(_ name: String, _ ext: String) throws -> Data {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "Fixtures/desktop/\(name)",
                                                  withExtension: ext))
        return try Data(contentsOf: url)
    }

    func testABrowserPoseOpens() throws {
        let pose = try DuckPose.decode(try fixture("browser", "duckpose"))
        XCTAssertEqual(pose.name, "Wing up")
        XCTAssertEqual(pose.about, "for greetings")
        let neck = DuckModel.jointIndex(of: "neck_pitch")!
        let knee = DuckModel.jointIndex(of: "left_knee")!
        XCTAssertEqual((pose.angles[neck] - DuckModel.homePose[neck]) * 180 / .pi, 20, accuracy: 0.01)
        XCTAssertEqual((pose.angles[knee] - DuckModel.homePose[knee]) * 180 / .pi, 20, accuracy: 0.6)
        XCTAssertEqual(pose.angles[DuckModel.mouthIndex], DuckModel.homePose[DuckModel.mouthIndex])
        XCTAssertEqual(pose.summary, "neck +20°, left knee +20°")
    }

    func testABrowserMotionOpens() throws {
        let motion = try IntentExport.decode(try fixture("browser", "duckintent"))
        XCTAssertEqual(motion.hz, 50)
        XCTAssertGreaterThan(motion.frames.count, 50)
        XCTAssertTrue(motion.frames.allSatisfy { $0.count == DuckModel.policyJointCount })
        XCTAssertTrue(motion.authored)
        XCTAssertEqual(motion.startsFrom, "standing")
    }
}
