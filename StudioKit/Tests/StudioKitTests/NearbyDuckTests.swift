import XCTest
@testable import StudioKit

/// Bluetooth is the default way to the duck: Pollen's framing, Pollen's PIN
/// rules, and words a parent can check about where the data goes.
final class NearbyDuckTests: XCTestCase {

    func testARequestIsOneSortedNewlineTerminatedLine() throws {
        let line = NearbyDuck.request(method: "robot.autonomous", params: RoomMap.autonomousParams(on: true), id: 7)
        XCTAssertEqual(line.last, 0x0A)
        XCTAssertEqual(line.filter { $0 == 0x0A }.count, 1, "NDJSON: the newline is the frame")
        XCTAssertEqual(String(decoding: line.dropLast(), as: UTF8.self),
                       #"{"id":7,"jsonrpc":"2.0","method":"robot.autonomous","params":{"active":true}}"#)
    }

    func testNoParamsMeansNoParamsMember() {
        let text = String(decoding: NearbyDuck.request(method: "robot.mode", params: nil, id: 1), as: UTF8.self)
        XCTAssertFalse(text.contains("params"))
    }

    func testTheCodeIsAStringSoLeadingZerosSurvive() throws {
        let params = try JSONSerialization.jsonObject(with: NearbyDuck.authenticateParams(code: "000000")) as? [String: Any]
        XCTAssertEqual(params?["pin"] as? String, "000000")
        XCTAssertTrue(NearbyDuck.isCode("042042"))
        XCTAssertFalse(NearbyDuck.isCode("42042"))
        XCTAssertFalse(NearbyDuck.isCode("12345a"))
        XCTAssertFalse(NearbyDuck.isCode("١٢٣٤٥٦"), "ASCII digits only")
        XCTAssertEqual(NearbyDuck.factoryCode, "000000")
    }

    func testLinesSortIntoAnswersRefusalsAndEverythingElse() throws {
        XCTAssertEqual(NearbyDuck.line(Data(#"{"jsonrpc":"2.0","id":3,"result":{"mode":"walk"}}"#.utf8)),
                       .answer(id: 3, result: Data(#"{"mode":"walk"}"#.utf8)))
        XCTAssertEqual(NearbyDuck.line(Data(#"{"jsonrpc":"2.0","id":4,"result":null}"#.utf8)),
                       .answer(id: 4, result: Data("null".utf8)))
        XCTAssertEqual(NearbyDuck.line(Data(#"{"jsonrpc":"2.0","id":5,"error":{"code":-32601,"message":"map.status is not available over BLE"}}"#.utf8)),
                       .refusal(id: 5, code: -32601, message: "map.status is not available over BLE"))
        XCTAssertEqual(NearbyDuck.line(Data(#"{"jsonrpc":"2.0","method":"update.progress","params":{}}"#.utf8)), .other)
        XCTAssertEqual(NearbyDuck.line(Data("garbage".utf8)), .other)
    }

    func testAuthenticateAnswerDecodesByTheRobotsNames() throws {
        let a = try RoomMap.decode(NearbyDuck.Authenticated.self, Data(#"{"authenticated":false,"attempts_remaining":2}"#.utf8))
        XCTAssertFalse(a.authenticated)
        XCTAssertEqual(a.attemptsRemaining, 2)
    }

    func testCodesAreKeptPerDuck() {
        XCTAssertNotEqual(NearbyDuck.codeAccount(peripheral: UUID()), NearbyDuck.codeAccount(peripheral: UUID()))
    }

    // MARK: - words

    func testEveryStageHasShortPlainWords() {
        let stages: [NearbyDuck.Stage] = [.bluetoothOff, .bluetoothNotAllowed, .looking, .choose, .connecting,
                                          .needCode(triesLeft: nil), .needCode(triesLeft: 1), .needCode(triesLeft: 2),
                                          .connected, .notFound, .failed("x")]
        for stage in stages {
            let w = NearbyDuck.words(stage)
            XCTAssertLessThanOrEqual(w.big.split(separator: " ").count, 7, w.big)
            XCTAssertLessThanOrEqual(w.small.split(separator: " ").count, 18, w.small)
            for jargon in ["PIN", "BLE", "GATT", "authenticate", "\u{2014}"] {
                XCTAssertFalse(w.big.contains(jargon) || w.small.contains(jargon), "\(jargon) in \(stage)")
            }
        }
        XCTAssertTrue(NearbyDuck.words(.needCode(triesLeft: 1)).small.contains("One try left"))
    }

    func testTheMapOnDuckPhasesSayWhatTheDuckIsDoing() {
        XCTAssertEqual(RoomMap.phase(mapHidden: true), .exploringMapOnDuck)
        XCTAssertEqual(RoomMap.phase(mapHidden: false), .restingMapOnDuck)
        XCTAssertEqual(RoomMap.words(.exploringMapOnDuck).big, "Exploring!")
    }

    // MARK: - where the data goes, said plainly

    func testNearbyIsTheDefaultAndPromisesNothingLeavesTheRoom() {
        XCTAssertEqual(RoomMap.Route.allCases.first, .nearby)
        let line = RoomMap.Route.nearby.dataLine
        XCTAssertTrue(line.contains("No account"))
        XCTAssertTrue(line.contains("nothing leaves the room"))
    }

    func testFromAnywhereNamesTheAccountTheServerAndWhatCrossesIt() {
        let line = RoomMap.Route.anywhere.dataLine
        XCTAssertTrue(line.contains("Hugging Face account"))
        XCTAssertTrue(line.contains("Pollen Robotics' server"))
        XCTAssertTrue(line.contains("map of your room"))
        XCTAssertFalse(line.contains("\u{2014}"))
    }
}

final class SignInSaysWhereTheMapGoesTests: XCTestCase {
    func testTheHuggingFaceSignInNamesTheServerAndTheNoAccountAlternative() {
        XCTAssertTrue(RemoteReach.explain.contains("Pollen Robotics' server on Hugging Face"))
        XCTAssertTrue(RemoteReach.explain.contains("needs no sign-in"))
    }
}
