import XCTest
import StudioKit
@testable import StudioEmpathy

final class StudioEmpathyTests: XCTestCase {

    func testHTTPResponseDecodingAndProbabilityConversion() throws {
        let json = """
        {
          "emotion": "impatient",
          "probability": 0.749,
          "sound": null,
          "preempted_by": null,
          "filler": false,
          "should_play": true,
          "latency_ms": 10.1,
          "generation": 3
        }
        """
        let decoded = try JSONDecoder().decode(EmpathyHTTPResponse.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.emotion, "impatient")
        XCTAssertEqual(decoded.probability, 0.749, accuracy: 1e-6)
        XCTAssertTrue(decoded.shouldPlay)
        XCTAssertEqual(decoded.generation, 3)

        let probs = decoded.asProbabilities()
        XCTAssertEqual(probs[.impatient] ?? 0, 0.749, accuracy: 1e-6)
        XCTAssertEqual(probs[.none] ?? 0, 0.251, accuracy: 1e-6)
    }

    func testHTTPClassifierRejectsNonHTTPScheme() {
        let info = EmpathyModelInfo(
            id: "lan.empathy",
            modelVersion: "e003",
            label: "LAN empathy",
            runsOn: .lanComputer
        )
        XCTAssertThrowsError(try EmpathyHTTPClassifier(baseURL: URL(string: "ftp://127.0.0.1:8772")!, info: info))
    }
}
