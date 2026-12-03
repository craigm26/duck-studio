import Foundation
import Crypto

/// Pollen's `duck-gateway`: the only way into a Microduck from the Wi-Fi since daemon 0.19.
///
/// WHAT CHANGED ON THE ROBOT. Since daemon 0.19 (`b23644e5`) `mediad` binds 127.0.0.1, so its
/// console, its `GET /frame` on 8080 and its signalling on 8443 are not on the network any more.
/// The network reaches one process, `duck-gateway`, on two ports, and it admits a peer only after
/// that peer has proved the robot's setup code through a Noise handshake (`DuckNoise`):
///
/// - **9443, media**: joined to `mediad`'s signalling WebSocket on 127.0.0.1:8443, the
///   webrtcsink protocol `DuckSignalling` transcribes. Video and the control datachannel are then
///   WebRTC. `/frame` is not reachable through it.
/// - **9444, the Wi-Fi lane**: joined to `btd`'s lane socket, a Bluetooth session that arrived by
///   another wire. One JSON-RPC object per line, Bluetooth's routing table word for word
///   (`DuckMethod.reach(for: .lane)`), closed after 60 s without an inbound request.
///
/// Read at pollen-robotics/microduck 7b56044 (`duck-gateway/src/main.rs`, `duck-auth/src/tcp.rs`,
/// `btd/src/lane.rs`, `docs/design/mobile-app.md` 1.3). The gateway only runs on a robot that has
/// a setup code; a robot without one refuses the TCP connection, which is how a client tells an
/// older or PIN-mode duck from one with a gateway.
///
/// THE WIRE, AFTER TCP CONNECTS. Every message both ways is a record: a two-byte big-endian length
/// (1 to 16384) and that many bytes. The first four records are the handshake: the phone's
/// `start`, the robot's `challenge`, the phone's `confirm`, the robot's `ready`. Every record after
/// that is one Noise transport message carrying opaque bytes of the service behind the door. The
/// gateway does not parse them; record boundaries mean nothing to the service. The robot gives the
/// handshake 10 seconds and serves at most 8 sessions across both doors.
public enum DuckGateway {

    public static let mediaPort = 9443
    public static let lanePort = 9444
    /// `duck-auth/src/tcp.rs` MAX_RECORD.
    public static let maxRecord = 16 * 1024
    /// How much plaintext goes in one record. Pollen's own proxy reads 4096 bytes at a time.
    public static let chunk = 4096
    /// The robot's handshake deadline. The phone waits no longer than the robot would.
    public static let handshakeTimeout: TimeInterval = 10
    /// `btd::lane::IDLE`: a lane with no inbound line for this long is closed by the robot.
    public static let laneIdle: TimeInterval = 60
    /// How often a quiet lane is renewed with a read-only request. The interval Pollen's app uses
    /// for the secure Bluetooth session's identical lease.
    public static let laneKeepAlive: TimeInterval = 20

    /// Which of the gateway's two doors.
    public enum Door: String, Sendable, CaseIterable {
        case media, lane
        public var port: Int { self == .media ? DuckGateway.mediaPort : DuckGateway.lanePort }
    }

    // MARK: - records

    /// One record: the length, then the bytes.
    public static func record(_ bytes: Data) throws -> Data {
        guard !bytes.isEmpty, bytes.count <= maxRecord else { throw Failure.badRecord }
        var out = Data([UInt8(bytes.count >> 8), UInt8(bytes.count & 0xFF)])
        out.append(bytes)
        return out
    }

    /// Whole records out of a byte stream that arrives in any chunking.
    public struct RecordReader: Sendable {
        private var buffer = Data()
        public init() {}

        /// Every record completed by `chunk`. Throws on a length of zero or over the ceiling,
        /// which is what Pollen's reader refuses too; the connection is not worth reading on.
        public mutating func append(_ chunk: Data) throws -> [Data] {
            buffer.append(chunk)
            var out: [Data] = []
            while buffer.count >= 2 {
                let start = buffer.startIndex
                let size = Int(buffer[start]) << 8 | Int(buffer[start + 1])
                guard size > 0, size <= DuckGateway.maxRecord else { throw Failure.badRecord }
                guard buffer.count >= 2 + size else { break }
                out.append(Data(buffer[(start + 2)..<(start + 2 + size)]))
                buffer = Data(buffer[(start + 2 + size)...])
            }
            return out
        }

        public var pending: Int { buffer.count }
    }

    // MARK: - what can go wrong, in words

    public enum Failure: Error, Equatable, Sendable {
        /// TCP was refused: no gateway on this duck. A daemon before 0.19, or a duck with no setup
        /// code, which serves the PIN path and leaves the gateway stopped.
        case noGateway
        /// Nothing answered at all.
        case unreachable
        /// The gateway closed the connection or the handshake did not verify. A wrong or stale
        /// code and a code for a different duck look identical from here, by design.
        case notAccepted
        /// The handshake took longer than the robot allows.
        case timedOut
        /// A record with a length of zero or over 16 KiB.
        case badRecord
        /// The session ended, or failed to decrypt a message and was closed.
        case closed

        public var said: String {
            switch self {
            case .noGateway: return Words.noGateway
            case .unreachable: return Words.unreachable
            case .notAccepted: return Words.notAccepted
            case .timedOut: return Words.timedOut
            case .badRecord: return Words.badRecord
            case .closed: return Words.closed
            }
        }
    }

    /// Which way Studio reached a duck, said on screen beside the connection.
    public enum Path: Equatable, Sendable {
        /// The authenticated gateway, through one of its doors.
        case gateway(Door)
        /// The old direct connection: Studio's own bridge on the duck, or `/frame` on 8080. For
        /// daemons before 0.19 and for Pollen's simulator, which has no gateway.
        case direct

        public var said: String {
            switch self {
            case .gateway(.lane): return Words.viaLane
            case .gateway(.media): return Words.viaMedia
            case .direct: return Words.viaDirect
            }
        }

        public var isAuthenticated: Bool {
            if case .gateway = self { return true }
            return false
        }

        /// The SF Symbol beside `said`: a closed lock for the gateway, an open one for the old path.
        public var symbol: String { isAuthenticated ? "lock" : "lock.open" }
    }

    public enum Words {
        public static let viaLane =
            "Connected through the duck's secure gateway (Wi-Fi lane, port 9444). The duck checked this device's setup code."
        public static let viaMedia =
            "Camera through the duck's secure gateway (port 9443). The duck checked this device's setup code."
        public static let viaDirect =
            "Connected directly, without the secure gateway. This is the path for ducks on daemons older than 0.19 and for the simulator."
        public static let noGateway =
            "This duck has no secure gateway running: it refused port 9444. Ducks on daemons before 0.19 and ducks without a setup code have none."
        public static let unreachable =
            "Nothing answered. Check the duck is on and on this network."
        public static let notAccepted =
            "The duck did not accept this setup code. Check it was copied from this duck, and that the duck's code has not been replaced since."
        public static let timedOut =
            "The duck's gateway did not finish checking the setup code in 10 seconds."
        public static let badRecord =
            "The duck's gateway sent something that is not a gateway record, so the connection was closed."
        public static let closed =
            "The connection to the duck's gateway closed."
        /// What the Wi-Fi lane is for, and what it is not.
        public static let laneDoesNotSteer =
            "The Wi-Fi lane carries the duck's switches, skills, sounds and status, by the same rules "
          + "as Bluetooth. Steering is not on it: Pollen keeps robot.move on the live video "
          + "connection, so the sticks on the Control tab are refused here."
        public static let needsCode =
            "This duck has a secure gateway. Add its setup code to connect."
        /// Why a secure duck's camera shows no picture in this build.
        public static let cameraNeedsWebRTC =
            "On this duck the camera is only reachable as live video (WebRTC) through its secure gateway, "
          + "and the still pictures this card shows are not served there. Studio reached the gateway and "
          + "the duck's video service answered; showing the video needs a WebRTC player, which this "
          + "build does not have yet."
        /// What the video service said about itself through the gateway.
        public static func cameraAnswered(name: String?, release: String?) -> String {
            let who = name.map { "as \($0)" } ?? "without a name"
            let which = release.map { ", release \($0)" } ?? ""
            return "The duck's video service answered through the gateway \(who)\(which)."
        }
        public static let fallingBack =
            "No secure gateway on this duck, so Studio is trying the direct connection used by older daemons."
    }
}

// MARK: - the transport underneath

/// A connected byte stream to the gateway. The app gives an `NWConnection`; the tests give a POSIX
/// socket. Nothing in this package opens a socket itself.
public protocol DuckGatewayStream: AnyObject, Sendable {
    func send(_ data: Data) async throws
    /// The next bytes, in whatever chunking the network gave. Empty at end of stream.
    func receive() async throws -> Data
    func close()
}

/// An authenticated tunnel through one of the gateway's doors.
///
/// Built by `open`, which runs the handshake and returns only once the robot has confirmed the key.
/// After that, `send` seals plaintext into records and `inbound()` yields what the robot sent,
/// decrypted, in order. The plaintext is the service's own bytes: lines for the lane, a WebSocket
/// for media.
public actor DuckGatewayTunnel {
    private let stream: DuckGatewayStream
    private var session: DuckNoise.Session
    private var reader: DuckGateway.RecordReader
    private var early: [Data]
    private var pumping = false
    public nonisolated let door: DuckGateway.Door
    public nonisolated let robotId: String

    private init(stream: DuckGatewayStream, session: DuckNoise.Session, reader: DuckGateway.RecordReader,
                 early: [Data], door: DuckGateway.Door, robotId: String) {
        self.stream = stream
        self.session = session
        self.reader = reader
        self.early = early
        self.door = door
        self.robotId = robotId
    }

    /// Run the handshake over an already-connected stream.
    public static func open(over stream: DuckGatewayStream, door: DuckGateway.Door, code: DuckSetupCode,
                            timeout: TimeInterval = DuckGateway.handshakeTimeout) async throws -> DuckGatewayTunnel {
        try await open(over: stream, door: door, code: code, timeout: timeout, ephemeral: nil)
    }

    /// `ephemeral` fixes the handshake key, for replaying Pollen's recorded transcript in a test.
    static func open(over stream: DuckGatewayStream, door: DuckGateway.Door, code: DuckSetupCode,
                     timeout: TimeInterval, ephemeral: Data?) async throws -> DuckGatewayTunnel {
        let began = Date()
        do {
            return try await withThrowingTaskGroup(of: DuckGatewayTunnel.self) { group in
                group.addTask {
                    try await handshake(over: stream, door: door, code: code, ephemeral: ephemeral)
                }
                group.addTask {
                    try await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                    // Closing is what unblocks the handshake's read, so the group can end.
                    stream.close()
                    throw DuckGateway.Failure.timedOut
                }
                guard let tunnel = try await group.next() else { throw DuckGateway.Failure.closed }
                group.cancelAll()
                return tunnel
            }
        } catch {
            stream.close()
            // Closing the stream on the deadline makes the handshake see an end of stream, and
            // that may reach the group first; the clock says which it was.
            if Date().timeIntervalSince(began) >= timeout { throw DuckGateway.Failure.timedOut }
            throw error
        }
    }

    private static func handshake(over stream: DuckGatewayStream, door: DuckGateway.Door,
                                  code: DuckSetupCode, ephemeral: Data?) async throws -> DuckGatewayTunnel {
        var reader = DuckGateway.RecordReader()
        var queue: [Data] = []
        func next() async throws -> Data {
            while queue.isEmpty {
                let bytes = try await stream.receive()
                // The robot closes without a word when the code is wrong.
                if bytes.isEmpty { throw DuckGateway.Failure.notAccepted }
                queue.append(contentsOf: try reader.append(bytes))
            }
            return queue.removeFirst()
        }
        let (initiator, start) = try DuckNoise.Initiator.begin(key: code.key, robotId: code.robotId,
                                                               ephemeral: ephemeral)
        try await stream.send(DuckGateway.record(start))
        let challenge = try await next()
        let confirming: DuckNoise.Confirming
        let confirm: Data
        do { (confirming, confirm) = try initiator.respond(to: challenge) }
        catch { throw DuckGateway.Failure.notAccepted }
        try await stream.send(DuckGateway.record(confirm))
        let ready = try await next()
        let session: DuckNoise.Session
        do { session = try confirming.finish(with: ready) }
        catch { throw DuckGateway.Failure.notAccepted }
        return DuckGatewayTunnel(stream: stream, session: session, reader: reader, early: queue,
                                 door: door, robotId: code.robotId)
    }

    /// Seal and send, in records of at most `DuckGateway.chunk` bytes of plaintext.
    public func send(_ plaintext: Data) async throws {
        var offset = plaintext.startIndex
        while offset < plaintext.endIndex {
            let end = plaintext.index(offset, offsetBy: DuckGateway.chunk, limitedBy: plaintext.endIndex)
                ?? plaintext.endIndex
            let sealed: Data
            do { sealed = try session.seal(Data(plaintext[offset..<end])) }
            catch { stream.close(); throw DuckGateway.Failure.closed }
            try await stream.send(DuckGateway.record(sealed))
            offset = end
        }
    }

    /// The next plaintext the robot sent, or nil when the tunnel has ended. Any record that fails
    /// to decrypt ends it.
    public func receive() async throws -> Data? {
        while early.isEmpty {
            let bytes = try await stream.receive()
            if bytes.isEmpty { return nil }
            do { early.append(contentsOf: try reader.append(bytes)) }
            catch { stream.close(); throw DuckGateway.Failure.badRecord }
        }
        let record = early.removeFirst()
        do { return try session.open(record) }
        catch { stream.close(); throw DuckGateway.Failure.closed }
    }

    /// Everything the robot sends, decrypted, until the tunnel ends. One reader only.
    public func inbound() -> AsyncStream<Data> {
        guard !pumping else { return AsyncStream { $0.finish() } }
        pumping = true
        return AsyncStream { continuation in
            let task = Task {
                while !Task.isCancelled {
                    guard let data = try? await self.receive() else { break }
                    continuation.yield(data)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public nonisolated func close() { stream.close() }
}
