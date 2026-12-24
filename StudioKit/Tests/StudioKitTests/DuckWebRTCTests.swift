import XCTest
@testable import StudioKit

/// What was read about the transport, and what is still open, said separately.
final class DuckWebRTCTests: XCTestCase {
    func testWhatIsKnownIsTheContractAndWhatIsOpenIsSaidSeparately() {
        let known = DuckWebRTC.whatIsKnownNow
        XCTAssertTrue(known.contains("8443"))
        XCTAssertTrue(known.contains("ANSWERS the offer"))
        XCTAssertTrue(known.contains("`control`"))
        XCTAssertTrue(known.contains("duck-gateway"))
        let open = DuckWebRTC.twoThingsStillOpen
        XCTAssertTrue(open.contains("TURN"))
        XCTAssertTrue(open.contains("studio-to-studio"))
        XCTAssertFalse(open.contains("datachannel"), "the channel's label and shape are known now")
    }
}
