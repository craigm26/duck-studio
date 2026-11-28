import XCTest
@testable import StudioKit

final class KeepWordsTests: XCTestCase {
    func testLabelsAreLabelsAndSentencesAreSentences() {
        for label in KeepWords.labels { XCTAssertFalse(label.hasSuffix("."), label) }
        XCTAssertTrue(KeepWords.shareMotionSaid.hasSuffix("."))
        for said in KeepWords.everySentence {
            XCTAssertFalse(said.contains("\u{2014}"), said)
            XCTAssertFalse(said.isEmpty)
        }
    }

    func testSharingNeverPromisesANetwork() {
        XCTAssertTrue(KeepWords.shareMotionSaid.contains("not a trained network"))
    }
}
