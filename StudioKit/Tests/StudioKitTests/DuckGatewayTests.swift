import XCTest
@testable import StudioKit

/// The gateway client against Pollen's own transcript.
///
/// `Fixtures/DuckGateway/noise-vectors.json` is made by `scripts/gateway_interop.sh vectors`:
/// `tools/gateway-harness` runs `snow` set up as `duck-auth` sets it up, with fixed ephemeral keys,
/// and refuses to print anything until `duck-auth`'s own client and robot have each completed a
/// handshake against it. Its `source` field names the microduck commit. Replaying it byte for byte
/// is what shows the Swift handshake is Pollen's handshake, not one that agrees with itself.
final class DuckGatewayTests: XCTestCase {

    struct Vectors: Decodable {
        struct Pair: Decodable { let plaintext: String; let ciphertext: String }
        let pattern: String
        let prologue: String
        let robot_id: String
        let psk: String
        let client_ephemeral: String
        let start: String
        let challenge: String
        let confirm: String
        let ready: String
        let client_to_robot: [Pair]
        let robot_to_client: [Pair]
        let source: String
    }

    static func vectors() throws -> Vectors {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "Fixtures/DuckGateway/noise-vectors",
                                                  withExtension: "json"))
        return try JSONDecoder().decode(Vectors.self, from: Data(contentsOf: url))
    }

    static func hex(_ s: String) -> Data { Data(hexString: s)! }

    // MARK: - the handshake, replayed

    func testTheFixtureNamesItsSource() throws {
        let v = try Self.vectors()
        XCTAssertTrue(v.source.hasPrefix("pollen-robotics/microduck@7b560444a3858e8df07c9909e3384cd98a259031"))
        XCTAssertEqual(v.pattern, DuckNoise.protocolName)
        XCTAssertEqual(Data(v.prologue.utf8), DuckNoise.prologue(robotId: v.robot_id))
    }

    func testTheHandshakeReproducesPollensTranscriptByteForByte() throws {
        let v = try Self.vectors()
        let (initiator, start) = try DuckNoise.Initiator.begin(key: Self.hex(v.psk), robotId: v.robot_id,
                                                               ephemeral: Self.hex(v.client_ephemeral))
        XCTAssertEqual(start, Self.hex(v.start))
        XCTAssertEqual(start.count, 48)
        let (confirming, confirm) = try initiator.respond(to: Self.hex(v.challenge))
        XCTAssertEqual(confirm, Self.hex(v.confirm))
        var session = try confirming.finish(with: Self.hex(v.ready))
        for pair in v.client_to_robot {
            XCTAssertEqual(try session.seal(Self.hex(pair.plaintext)), Self.hex(pair.ciphertext))
        }
        for pair in v.robot_to_client {
            XCTAssertEqual(try session.open(Self.hex(pair.ciphertext)), Self.hex(pair.plaintext))
        }
    }

    func testAWrongKeyOrAWrongDuckCannotReadTheRobotsAnswer() throws {
        let v = try Self.vectors()
        var other = Self.hex(v.psk)
        other[other.startIndex] ^= 1
        let (wrongKey, _) = try DuckNoise.Initiator.begin(key: other, robotId: v.robot_id,
                                                          ephemeral: Self.hex(v.client_ephemeral))
        XCTAssertThrowsError(try wrongKey.respond(to: Self.hex(v.challenge))) {
            XCTAssertEqual($0 as? DuckNoise.Failure, .notAuthenticated)
        }
        let (wrongDuck, _) = try DuckNoise.Initiator.begin(key: Self.hex(v.psk), robotId: "duck-0000",
                                                           ephemeral: Self.hex(v.client_ephemeral))
        XCTAssertThrowsError(try wrongDuck.respond(to: Self.hex(v.challenge)))
    }

    func testAConfirmationThatIsNotTheRobotsIsRefused() throws {
        let v = try Self.vectors()
        let (initiator, _) = try DuckNoise.Initiator.begin(key: Self.hex(v.psk), robotId: v.robot_id,
                                                           ephemeral: Self.hex(v.client_ephemeral))
        let (confirming, _) = try initiator.respond(to: Self.hex(v.challenge))
        var tampered = Self.hex(v.ready)
        tampered[tampered.startIndex] ^= 1
        XCTAssertThrowsError(try confirming.finish(with: tampered))
        XCTAssertThrowsError(try initiator.respond(to: Data(repeating: 0, count: 10))) {
            XCTAssertEqual($0 as? DuckNoise.Failure, .malformed)
        }
    }

    func testAReplayedOrAlteredMessageClosesTheSession() throws {
        let v = try Self.vectors()
        let (initiator, _) = try DuckNoise.Initiator.begin(key: Self.hex(v.psk), robotId: v.robot_id,
                                                           ephemeral: Self.hex(v.client_ephemeral))
        let (confirming, _) = try initiator.respond(to: Self.hex(v.challenge))
        var session = try confirming.finish(with: Self.hex(v.ready))
        let message = Self.hex(v.robot_to_client[0].ciphertext)
        _ = try session.open(message)
        XCTAssertThrowsError(try session.open(message))
        XCTAssertFalse(session.isOpen)
        XCTAssertThrowsError(try session.seal(Data("x".utf8))) {
            XCTAssertEqual($0 as? DuckNoise.Failure, .closed)
        }
    }

    // MARK: - records

    func testARecordIsABigEndianLengthAndTheBytes() throws {
        XCTAssertEqual(try DuckGateway.record(Data([1, 2, 3])), Data([0, 3, 1, 2, 3]))
        XCTAssertEqual(try DuckGateway.record(Data(count: 300)).prefix(2), Data([0x01, 0x2C]))
        XCTAssertThrowsError(try DuckGateway.record(Data()))
        XCTAssertThrowsError(try DuckGateway.record(Data(count: DuckGateway.maxRecord + 1)))
        XCTAssertNoThrow(try DuckGateway.record(Data(count: DuckGateway.maxRecord)))
    }

    func testRecordsSurviveAnyChunking() throws {
        let stream = try DuckGateway.record(Data([9, 9])) + DuckGateway.record(Data(count: 1000))
        var reader = DuckGateway.RecordReader()
        var got: [Data] = []
        for byte in stream { got += try reader.append(Data([byte])) }
        XCTAssertEqual(got.map(\.count), [2, 1000])
        XCTAssertEqual(reader.pending, 0)
        var bad = DuckGateway.RecordReader()
        XCTAssertThrowsError(try bad.append(Data([0, 0])))
        XCTAssertThrowsError(try bad.append(Data([0x40, 0x01])))
    }

    // MARK: - the tunnel over a scripted robot

    /// A stream whose far end is a script: what the robot sends, in order, then an end.
    final class ScriptedStream: DuckGatewayStream, @unchecked Sendable {
        private let lock = NSLock()
        private var script: [Data]
        private var hang: Bool
        private(set) var sent = Data()
        private(set) var closed = false

        init(_ script: [Data], hangAtEnd: Bool = false) { self.script = script; self.hang = hangAtEnd }

        func send(_ data: Data) async throws {
            lock.withLock { sent.append(data) }
        }

        func receive() async throws -> Data {
            while true {
                let next: Data? = lock.withLock {
                    if closed { return Data() }
                    if !script.isEmpty { return script.removeFirst() }
                    return hang ? nil : Data()
                }
                if let next { return next }
                try await Task.sleep(nanoseconds: 10_000_000)
            }
        }

        func close() { lock.withLock { closed = true } }
    }

    func code(_ v: Vectors) throws -> DuckSetupCode {
        try DuckSetupCode(robotId: v.robot_id, key: Self.hex(v.psk))
    }

    func testTheTunnelSendsPollensRecordsAndDecryptsTheAnswer() async throws {
        let v = try Self.vectors()
        // The robot's records arrive split oddly, as a network delivers them.
        let robot = try DuckGateway.record(Self.hex(v.challenge)) + DuckGateway.record(Self.hex(v.ready))
            + DuckGateway.record(Self.hex(v.robot_to_client[0].ciphertext))
        let stream = ScriptedStream([robot.prefix(5), robot.dropFirst(5).prefix(60), robot.dropFirst(65)].map { Data($0) })
        let tunnel = try await DuckGatewayTunnel.open(over: stream, door: .lane, code: try code(v), timeout: 5,
                                                      ephemeral: Self.hex(v.client_ephemeral))
        let expected = try DuckGateway.record(Self.hex(v.start)) + DuckGateway.record(Self.hex(v.confirm))
        XCTAssertEqual(stream.sent, expected)
        let first = try await tunnel.receive()
        XCTAssertEqual(first, Self.hex(v.robot_to_client[0].plaintext))
        try await tunnel.send(Self.hex(v.client_to_robot[0].plaintext))
        XCTAssertEqual(stream.sent.dropFirst(expected.count),
                       try DuckGateway.record(Self.hex(v.client_to_robot[0].ciphertext)))
        let end = try await tunnel.receive()
        XCTAssertNil(end)
    }

    func testARobotThatHangsUpIsAWrongCodeAndASilentOneTimesOut() async throws {
        let v = try Self.vectors()
        do {
            _ = try await DuckGatewayTunnel.open(over: ScriptedStream([]), door: .lane, code: try code(v))
            XCTFail("opened")
        } catch {
            XCTAssertEqual(error as? DuckGateway.Failure, .notAccepted)
        }
        let silent = ScriptedStream([], hangAtEnd: true)
        do {
            _ = try await DuckGatewayTunnel.open(over: silent, door: .lane, code: try code(v), timeout: 0.2)
            XCTFail("opened")
        } catch {
            XCTAssertEqual(error as? DuckGateway.Failure, .timedOut)
        }
        XCTAssertTrue(silent.closed)
    }

    func testLongPlaintextGoesInRecordsOfAtMostFourKilobytes() async throws {
        let v = try Self.vectors()
        let robot = try DuckGateway.record(Self.hex(v.challenge)) + DuckGateway.record(Self.hex(v.ready))
        let stream = ScriptedStream([robot])
        let tunnel = try await DuckGatewayTunnel.open(over: stream, door: .media, code: try code(v), timeout: 5,
                                                      ephemeral: Self.hex(v.client_ephemeral))
        let before = stream.sent.count
        try await tunnel.send(Data(count: 10_000))
        var reader = DuckGateway.RecordReader()
        let records = try reader.append(Data(stream.sent.dropFirst(before)))
        XCTAssertEqual(records.map(\.count), [4096 + 16, 4096 + 16, 1808 + 16])
    }

    // MARK: - setup codes

    static let key = String(repeating: "71", count: 31) + "aa"

    func testASetupCodeParsesAsDuckctlParsesIt() throws {
        let code = try DuckSetupCode.parse("md1:duck-ccf2:\(Self.key)")
        XCTAssertEqual(code.robotId, "duck-ccf2")
        XCTAssertEqual(code.key.count, 32)
        XCTAssertEqual(code.key.last, 0xAA)
        XCTAssertEqual(try DuckSetupCode.parse("  202004743264300098:md1:duck-ccf2:\(Self.key)\n"), code)
        XCTAssertEqual(try DuckSetupCode.parse("md1:duck-ccf2:\(Self.key.uppercased())"), code)
        XCTAssertEqual(code.storedText, "md1:duck-ccf2:\(Self.key)")
    }

    func testWhatADuckCouldNotHavePrintedIsRefused() {
        XCTAssertThrowsError(try DuckSetupCode.parse(Self.key)) { XCTAssertEqual($0 as? DuckSetupCode.Problem, .noPrefix) }
        XCTAssertThrowsError(try DuckSetupCode.parse("md1:duck-ccf2:\(Self.key.dropLast(2))"))
        XCTAssertThrowsError(try DuckSetupCode.parse("md1:duck-ccf2:\(Self.key.dropLast(2))zz"))
        XCTAssertThrowsError(try DuckSetupCode.parse("md1::\(Self.key)"))
        XCTAssertThrowsError(try DuckSetupCode.parse("md1:duck-ccf2:\(Self.key):extra"))
        XCTAssertThrowsError(try DuckSetupCode.parse("md1:duck ccf2:\(Self.key)"))
    }

    func testTheKeyNeverAppearsWhenACodeIsPrinted() throws {
        let code = try DuckSetupCode.parse("md1:duck-ccf2:\(Self.key)")
        for text in [String(describing: code), String(reflecting: code), "\(code)"] {
            XCTAssertFalse(text.contains("7171"), text)
            XCTAssertTrue(text.contains("duck-ccf2"))
        }
    }

    func testTheStoreKeepsCodesByDuck() throws {
        let store: DuckSetupCodeStore = InMemoryDuckSetupCodeStore()
        let a = try DuckSetupCode.parse("md1:duck-aaaa:\(Self.key)")
        try store.save(a)
        try store.save(try DuckSetupCode.parse("md1:duck-bbbb:\(Self.key)"))
        XCTAssertEqual(try store.code(for: "duck-aaaa"), a)
        XCTAssertEqual(try store.robotIds(), ["duck-aaaa", "duck-bbbb"])
        try store.forget(robotId: "duck-aaaa")
        XCTAssertNil(try store.code(for: "duck-aaaa"))
    }

    // MARK: - the lane's reach is Pollen's Bluetooth table

    func testTheLaneCarriesWhatBtdRoutesAndNothingElse() {
        XCTAssertEqual(DuckMethod.reach(for: .lane),
                       [.hello, .enable, .initPose, .doSkill, .skills, .policies, .sound, .mode, .autonomous, .update])
        for refused: DuckMethod in [.move, .head, .look, .stop, .relax, .subscribe, .pairingPin, .setPairingPin] {
            XCTAssertFalse(DuckMethod.reach(for: .lane).contains(refused), refused.rawValue)
        }
        XCTAssertEqual(DuckAuthority.of(.lane), .provedSetupCode)
        XCTAssertEqual(DuckLineTransport(.lane), .lane)
        XCTAssertEqual(DuckTransportKind.lane.label, "Wi-Fi lane")
    }

    func testModeAndAutonomousAreTheShapesTheProtoDecodes() throws {
        let mode = try XCTUnwrap(String(data: try DuckCall.mode.line(id: 3), encoding: .utf8))
        XCTAssertEqual(mode, "{\"id\":3,\"jsonrpc\":\"2.0\",\"method\":\"robot.mode\"}\n")
        let on = try XCTUnwrap(String(data: try DuckCall.autonomous(true).line(id: 4), encoding: .utf8))
        XCTAssertEqual(on, "{\"id\":4,\"jsonrpc\":\"2.0\",\"method\":\"robot.autonomous\",\"params\":{\"active\":true}}\n")
    }

    func testAPeerOnTheLaneWillNotSendATwist() async throws {
        let (inbound, _) = AsyncStream<Data>.makeStream()
        let peer = LinePeer(identity: DuckIdentity(name: "d", kind: .real), over: .lane, inbound: inbound) { _ in
            XCTFail("a refused call reached the wire")
        }
        do {
            try await peer.notify(.move(.still))
            XCTFail("sent")
        } catch {}
    }

    // MARK: - which path

    func testTheGatewayIsTriedFirstAndAFailedCodeNeverFallsBack() {
        XCTAssertEqual(DuckGatewayLane.next(after: .opened, directConfigured: true), .useGateway)
        XCTAssertEqual(DuckGatewayLane.next(after: .refused, directConfigured: true), .useDirect)
        XCTAssertEqual(DuckGatewayLane.next(after: .refused, directConfigured: false),
                       .stop(DuckGateway.Words.noGateway))
        XCTAssertEqual(DuckGatewayLane.next(after: .answeredWithoutCode, directConfigured: true), .askForCode)
        for failure: DuckGateway.Failure in [.notAccepted, .timedOut, .badRecord, .closed] {
            XCTAssertEqual(DuckGatewayLane.next(after: .failed(failure), directConfigured: true),
                           .stop(failure.said))
        }
        XCTAssertEqual(DuckGatewayLane.next(after: .unreachable, directConfigured: true),
                       .stop(DuckGateway.Words.unreachable))
        XCTAssertEqual(DuckGatewayLane.Outcome(.noGateway), .refused)
        XCTAssertEqual(DuckGatewayLane.Outcome(.unreachable), .unreachable)
        XCTAssertEqual(DuckGatewayLane.Outcome(.notAccepted), .failed(.notAccepted))
    }

    func testThePathIsSaidInWords() {
        XCTAssertTrue(DuckGateway.Path.gateway(.lane).said.contains("9444"))
        XCTAssertTrue(DuckGateway.Path.gateway(.media).said.contains("9443"))
        XCTAssertTrue(DuckGateway.Path.direct.said.contains("without the secure gateway"))
        XCTAssertTrue(DuckGateway.Path.gateway(.lane).isAuthenticated)
        XCTAssertFalse(DuckGateway.Path.direct.isAuthenticated)
        XCTAssertEqual(DuckGateway.Path.gateway(.media).symbol, "lock")
        XCTAssertEqual(DuckGateway.Path.direct.symbol, "lock.open")
    }

    // MARK: - the media door's WebSocket

    func testTheAcceptValueIsRFC6455s() {
        XCTAssertEqual(DuckGatewayMedia.accept(for: "dGhlIHNhbXBsZSBub25jZQ=="), "s3pPLMBiTxaQ9kYGzzhZRbK+xOo=")
        let (request, accept) = DuckGatewayMedia.upgrade(key: Data(base64Encoded: "dGhlIHNhbXBsZSBub25jZQ==")!)
        let text = String(decoding: request, as: UTF8.self)
        XCTAssertTrue(text.hasPrefix("GET / HTTP/1.1\r\nHost: 127.0.0.1:8443\r\n"))
        XCTAssertTrue(text.contains("Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n"))
        XCTAssertTrue(text.hasSuffix("\r\n\r\n"))
        XCTAssertEqual(accept, "s3pPLMBiTxaQ9kYGzzhZRbK+xOo=")
    }

    func testTheUpgradeAnswerIsCheckedAndWhatFollowsIsKept() throws {
        let head = "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
            + "sec-websocket-accept: s3pPLMBiTxaQ9kYGzzhZRbK+xOo=\r\n\r\n"
        let full = Data(head.utf8) + Data([0x81, 0x00])
        XCTAssertNil(try DuckGatewayMedia.readUpgrade(full.prefix(20), expectedAccept: "s3pPLMBiTxaQ9kYGzzhZRbK+xOo="))
        XCTAssertEqual(try DuckGatewayMedia.readUpgrade(full, expectedAccept: "s3pPLMBiTxaQ9kYGzzhZRbK+xOo="),
                       Data([0x81, 0x00]))
        XCTAssertThrowsError(try DuckGatewayMedia.readUpgrade(full, expectedAccept: "other"))
        XCTAssertThrowsError(try DuckGatewayMedia.readUpgrade(Data("HTTP/1.1 403 Forbidden\r\n\r\n".utf8),
                                                              expectedAccept: "x"))
    }

    func testClientFramesAreMaskedAsRFC6455Shows() {
        // RFC 6455 5.7: a masked "Hello".
        XCTAssertEqual(DuckGatewayMedia.frame(.text, Data("Hello".utf8), mask: [0x37, 0xFA, 0x21, 0x3D]),
                       Data([0x81, 0x85, 0x37, 0xFA, 0x21, 0x3D, 0x7F, 0x9F, 0x4D, 0x51, 0x58]))
        let long = DuckGatewayMedia.frame(.text, Data(count: 256), mask: [0, 0, 0, 0])
        XCTAssertEqual(Array(long.prefix(4)), [0x81, 0xFE, 0x01, 0x00])
    }

    func testServerFramesAreReadWholeWhateverTheChunking() throws {
        var reader = DuckGatewayMedia.FrameReader()
        // RFC 6455 5.7: an unmasked "Hello", then the same split in two fragments, then a ping.
        let bytes: [UInt8] = [0x81, 0x05, 0x48, 0x65, 0x6C, 0x6C, 0x6F,
                              0x01, 0x03, 0x48, 0x65, 0x6C, 0x80, 0x02, 0x6C, 0x6F,
                              0x89, 0x00]
        var got: [DuckGatewayMedia.Message] = []
        for b in bytes { got += try reader.append(Data([b])) }
        XCTAssertEqual(got.map(\.opcode), [.text, .text, .ping])
        XCTAssertEqual(got[0].payload, Data("Hello".utf8))
        XCTAssertEqual(got[1].payload, Data("Hello".utf8))
        var long = DuckGatewayMedia.FrameReader()
        let payload = Data(repeating: 0x41, count: 300)
        let message = try long.append(Data([0x81, 126, 0x01, 0x2C]) + payload)
        XCTAssertEqual(message.first?.payload, payload)
        var bad = DuckGatewayMedia.FrameReader()
        XCTAssertThrowsError(try bad.append(Data([0x80, 0x01, 0x00])))   // continuation of nothing
    }

    func testTheCameraSaysWhoAnswered() {
        XCTAssertEqual(DuckGateway.Words.cameraAnswered(name: "Ducky", release: "0.23.1"),
                       "The duck's video service answered through the gateway as Ducky, release 0.23.1.")
        XCTAssertEqual(DuckGateway.Words.cameraAnswered(name: nil, release: nil),
                       "The duck's video service answered through the gateway without a name.")
    }

    func testTheSecureCameraSentenceSaysWhatIsMissing() {
        XCTAssertTrue(DuckLiveVideo.Words.connectForVideo.contains("Connect to it"))
        XCTAssertTrue(DuckGateway.Words.laneDoesNotSteer.contains("only while that is open"))
        for sentence in [DuckLiveVideo.Words.connectForVideo, DuckGateway.Words.notAccepted,
                         DuckGateway.Words.noGateway, DuckSetupCode.Words.footer] {
            XCTAssertFalse(sentence.unicodeScalars.contains("\u{2014}"))
        }
    }
}
