// Linux only: this is the Pi's check against a gateway it runs itself (POSIX sockets, Glibc).
#if os(Linux)
import XCTest
import Glibc
@testable import StudioKit

/// Studio's client against Pollen's running `duck-gateway`.
///
/// Skipped unless `scripts/gateway_interop.sh run` started the gateway and set the environment:
/// that script builds Pollen's `duck-gateway` binary and `btd`'s lane from a pinned commit and
/// runs these tests against them. The key in `DUCK_GATEWAY_INTEROP_CODE` is a throwaway made for
/// the run.
final class DuckGatewayInteropTests: XCTestCase {

    struct Setup {
        let host: String
        let mediaPort: Int
        let lanePort: Int
        let code: DuckSetupCode
    }

    func setup() throws -> Setup {
        let env = ProcessInfo.processInfo.environment
        guard let host = env["DUCK_GATEWAY_INTEROP_HOST"],
              let media = env["DUCK_GATEWAY_INTEROP_MEDIA_PORT"].flatMap(Int.init),
              let lane = env["DUCK_GATEWAY_INTEROP_LANE_PORT"].flatMap(Int.init),
              let text = env["DUCK_GATEWAY_INTEROP_CODE"] else {
            throw XCTSkip("Pollen's gateway is not running here; scripts/gateway_interop.sh run starts it.")
        }
        return Setup(host: host, mediaPort: media, lanePort: lane, code: try DuckSetupCode.parse(text))
    }

    // MARK: - the lane

    func testTheLaneOpensWithTheRightCodeAndCarriesPollensRoutes() async throws {
        let s = try setup()
        let stream = try PosixStream.connect(host: s.host, port: s.lanePort)
        let tunnel = try await DuckGatewayTunnel.open(over: stream, door: .lane, code: s.code)
        let peer = await DuckGatewayLane.peer(over: tunnel, name: s.code.robotId)
        let reading = Task { await peer.read() }
        defer { reading.cancel(); tunnel.close() }

        let hello = try await peer.call(.hello)
        XCTAssertNil(hello.failure, hello.failure?.says ?? "")
        let mode = try await peer.call(.mode)
        XCTAssertNil(mode.failure)
        for call: DuckCall in [.autonomous(true), .doSkill("bow"), .sound(.chirp), .skills, .policies] {
            let reply = try await peer.call(call)
            XCTAssertNil(reply.failure, "\(call.method.rawValue): \(reply.failure?.says ?? "")")
        }
    }

    func testTheLaneRefusesSteeringByNameInPollensOwnWords() async throws {
        let s = try setup()
        let stream = try PosixStream.connect(host: s.host, port: s.lanePort)
        let tunnel = try await DuckGatewayTunnel.open(over: stream, door: .lane, code: s.code)
        defer { tunnel.close() }
        // Written by hand, past Studio's own reach check, to see the robot's answer.
        let move = #"{"jsonrpc":"2.0","id":9,"method":"robot.move","params":{"vx":0.1,"vy":0,"vyaw":0}}"#
        try await tunnel.send(Data((move + "\n").utf8))
        var text = ""
        while !text.contains("\n") {
            guard let chunk = try await tunnel.receive() else { break }
            text += String(decoding: chunk, as: UTF8.self)
        }
        XCTAssertTrue(text.contains("\"id\":9"), text)
        XCTAssertTrue(text.contains("not available over Bluetooth"), text)
    }

    func testAWrongCodeOrAnotherDucksIdIsRefused() async throws {
        let s = try setup()
        var key = s.code.key
        key[key.startIndex] ^= 0xFF
        for code in [try DuckSetupCode(robotId: s.code.robotId, key: key),
                     try DuckSetupCode(robotId: "duck-0000", key: s.code.key)] {
            for port in [s.lanePort, s.mediaPort] {
                let stream = try PosixStream.connect(host: s.host, port: port)
                do {
                    _ = try await DuckGatewayTunnel.open(over: stream, door: .lane, code: code)
                    XCTFail("the gateway admitted \(code) on \(port)")
                } catch {
                    XCTAssertEqual(error as? DuckGateway.Failure, .notAccepted)
                }
            }
        }
    }

    func testAPortWithNoGatewayIsRefusedNotMistakenForAWrongCode() throws {
        let s = try setup()
        // Port 9 (discard) is closed on this machine, as 9444 is on a duck without a gateway.
        XCTAssertThrowsError(try PosixStream.connect(host: s.host, port: 9)) {
            XCTAssertEqual($0 as? DuckGateway.Failure, .noGateway)
        }
    }

    // MARK: - the media door

    func testTheMediaDoorCarriesTheSignallingWebSocket() async throws {
        let s = try setup()
        let stream = try PosixStream.connect(host: s.host, port: s.mediaPort)
        let tunnel = try await DuckGatewayTunnel.open(over: stream, door: .media, code: s.code)
        let signaller = try await DuckGatewaySignaller.open(tunnel)
        guard case .welcome = try await signaller.next() else { return XCTFail("no welcome") }
        try await signaller.send(DuckSignalling.list())
        guard case .producers(let producers) = try await signaller.next() else { return XCTFail("no list") }
        XCTAssertEqual(producers.first?.name, "harness duck")
        try await signaller.send(DuckSignalling.startSession(with: producers[0].id))
        guard case .sessionStarted(let session, _) = try await signaller.next() else { return XCTFail("no session") }
        guard case .sdp(session, "offer", _) = try await signaller.next() else { return XCTFail("no offer") }
        await signaller.close()
    }
}

/// A blocking POSIX TCP socket, read and written off the cooperative pool.
final class PosixStream: DuckGatewayStream, @unchecked Sendable {
    private let fd: Int32
    private let lock = NSLock()
    private var isClosed = false

    private init(fd: Int32) { self.fd = fd }

    static func connect(host: String, port: Int) throws -> PosixStream {
        let fd = socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
        guard fd >= 0 else { throw DuckGateway.Failure.unreachable }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = in_port_t(UInt16(port).bigEndian)
        inet_pton(AF_INET, host, &address.sin_addr)
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Glibc.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if result != 0 {
            let error = errno
            _ = Glibc.close(fd)
            throw error == ECONNREFUSED ? DuckGateway.Failure.noGateway : DuckGateway.Failure.unreachable
        }
        return PosixStream(fd: fd)
    }

    func send(_ data: Data) async throws {
        try await Task.detached { [fd] in
            try data.withUnsafeBytes { raw in
                var offset = 0
                while offset < raw.count {
                    let n = Glibc.send(fd, raw.baseAddress! + offset, raw.count - offset, Int32(MSG_NOSIGNAL))
                    if n <= 0 { throw DuckGateway.Failure.closed }
                    offset += n
                }
            }
        }.value
    }

    func receive() async throws -> Data {
        try await Task.detached { [fd] in
            var buffer = [UInt8](repeating: 0, count: 65536)
            let n = recv(fd, &buffer, buffer.count, 0)
            return n > 0 ? Data(buffer[0..<n]) : Data()
        }.value
    }

    func close() {
        lock.lock(); defer { lock.unlock() }
        guard !isClosed else { return }
        isClosed = true
        shutdown(fd, Int32(SHUT_RDWR))
        _ = Glibc.close(fd)
    }
}
#endif
