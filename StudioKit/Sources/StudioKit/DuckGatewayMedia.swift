import Foundation
import Crypto

/// The media door (9443): `mediad`'s signalling WebSocket, carried through the gateway's tunnel.
///
/// WHAT IS ON THE OTHER SIDE. The gateway joins an authenticated tunnel to 127.0.0.1:8443, which is
/// webrtcsink's signalling server inside `mediad`. The client sends a WebSocket upgrade as the first
/// plaintext (`duckctl/src/console.rs` forwards the browser's `GET / HTTP/1.1` the same way), then
/// speaks the JSON messages `DuckSignalling` transcribes: `welcome`, `list`, `startSession`,
/// `sessionStarted`, `peer` with an SDP or an ICE candidate, `endSession`.
///
/// WHAT IS NOT HERE: THE PEER CONNECTION. The producer offers video and opens the `control`
/// datachannel; answering that offer, gathering candidates and drawing frames need a WebRTC stack,
/// which belongs to the app and which this build of the app does not have. This file gets the app
/// as far as the offer. `/frame` stills are not reachable through the gateway at all (only
/// signalling is), so a secure duck's camera is video or nothing.
public enum DuckGatewayMedia {

    /// The host `mediad`'s signaller sees in the upgrade. It is the gateway's `--mediad` default.
    public static let signallingHost = "127.0.0.1:8443"
    static let acceptGUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
    /// A signalling message larger than this is not one: SDP offers are a few kilobytes.
    public static let maxMessage = 1 << 20

    // MARK: - the upgrade

    /// The upgrade request, and the `Sec-WebSocket-Accept` value a real answer must carry.
    public static func upgrade(key: Data) -> (request: Data, expectedAccept: String) {
        let encoded = key.base64EncodedString()
        let request = "GET / HTTP/1.1\r\n"
            + "Host: \(signallingHost)\r\n"
            + "Upgrade: websocket\r\n"
            + "Connection: Upgrade\r\n"
            + "Sec-WebSocket-Key: \(encoded)\r\n"
            + "Sec-WebSocket-Version: 13\r\n\r\n"
        return (Data(request.utf8), accept(for: encoded))
    }

    static func accept(for key: String) -> String {
        Data(Insecure.SHA1.hash(data: Data((key + acceptGUID).utf8))).base64EncodedString()
    }

    public enum Failure: Error, Equatable, Sendable {
        /// The signalling server answered something other than 101 with the right accept value.
        case upgradeRefused(String)
        /// A frame the protocol does not allow from a server, or one too large.
        case badFrame
        case closed
    }

    /// Read the upgrade answer out of `buffer`: nil while incomplete, otherwise the bytes after the
    /// head, which are already WebSocket frames.
    public static func readUpgrade(_ buffer: Data, expectedAccept: String) throws -> Data? {
        guard let end = buffer.range(of: Data("\r\n\r\n".utf8)) else {
            if buffer.count > 16 * 1024 { throw Failure.upgradeRefused("no end to the answer's head") }
            return nil
        }
        let head = String(decoding: buffer[buffer.startIndex..<end.lowerBound], as: UTF8.self)
        let lines = head.components(separatedBy: "\r\n")
        let status = lines.first ?? ""
        guard status.hasPrefix("HTTP/1.1 101") else { throw Failure.upgradeRefused(status) }
        let accept = lines.dropFirst().first { line in
            line.lowercased().hasPrefix("sec-websocket-accept:")
        }.map { String($0.drop(while: { $0 != ":" }).dropFirst()).trimmingCharacters(in: .whitespaces) }
        guard accept == expectedAccept else { throw Failure.upgradeRefused("wrong Sec-WebSocket-Accept") }
        return Data(buffer[end.upperBound...])
    }

    // MARK: - frames

    public enum Opcode: UInt8, Sendable {
        case continuation = 0x0, text = 0x1, binary = 0x2, close = 0x8, ping = 0x9, pong = 0xA
    }

    /// One client frame: final, masked, as a client must send.
    public static func frame(_ opcode: Opcode, _ payload: Data, mask: [UInt8]) -> Data {
        precondition(mask.count == 4)
        var out = Data([0x80 | opcode.rawValue])
        let n = payload.count
        if n < 126 {
            out.append(0x80 | UInt8(n))
        } else if n <= 0xFFFF {
            out.append(0x80 | 126)
            out.append(contentsOf: [UInt8(n >> 8), UInt8(n & 0xFF)])
        } else {
            out.append(0x80 | 127)
            for shift in stride(from: 56, through: 0, by: -8) { out.append(UInt8((UInt64(n) >> UInt64(shift)) & 0xFF)) }
        }
        out.append(contentsOf: mask)
        var index = 0
        for byte in payload {
            out.append(byte ^ mask[index & 3])
            index += 1
        }
        return out
    }

    public struct Message: Equatable, Sendable {
        public let opcode: Opcode
        public let payload: Data
    }

    /// Whole messages out of the server's frames, continuations joined.
    public struct FrameReader: Sendable {
        private var buffer = Data()
        private var partial: (Opcode, Data)?
        public init() {}

        public mutating func append(_ chunk: Data) throws -> [Message] {
            buffer.append(chunk)
            var out: [Message] = []
            while true {
                let bytes = [UInt8](buffer.prefix(14))
                guard bytes.count >= 2 else { break }
                let fin = bytes[0] & 0x80 != 0
                guard bytes[0] & 0x70 == 0, let opcode = Opcode(rawValue: bytes[0] & 0x0F) else {
                    throw Failure.badFrame
                }
                let masked = bytes[1] & 0x80 != 0
                var length = Int(bytes[1] & 0x7F)
                var offset = 2
                if length == 126 {
                    guard bytes.count >= 4 else { break }
                    length = Int(bytes[2]) << 8 | Int(bytes[3]); offset = 4
                } else if length == 127 {
                    guard bytes.count >= 10 else { break }
                    var value: UInt64 = 0
                    for i in 2..<10 { value = value << 8 | UInt64(bytes[i]) }
                    guard value <= UInt64(DuckGatewayMedia.maxMessage) else { throw Failure.badFrame }
                    length = Int(value); offset = 10
                }
                guard length <= DuckGatewayMedia.maxMessage else { throw Failure.badFrame }
                var mask: [UInt8] = []
                if masked {
                    guard bytes.count >= offset + 4 else { break }
                    mask = Array(bytes[offset..<offset + 4]); offset += 4
                }
                guard buffer.count >= offset + length else { break }
                let start = buffer.startIndex + offset
                var payload = Data(buffer[start..<(start + length)])
                if masked {
                    payload = Data(payload.enumerated().map { $0.element ^ mask[$0.offset & 3] })
                }
                buffer = Data(buffer[(start + length)...])
                switch opcode {
                case .continuation:
                    guard let (kind, sofar) = partial else { throw Failure.badFrame }
                    let joined = sofar + payload
                    guard joined.count <= DuckGatewayMedia.maxMessage else { throw Failure.badFrame }
                    if fin { out.append(Message(opcode: kind, payload: joined)); partial = nil }
                    else { partial = (kind, joined) }
                case .text, .binary:
                    if fin { out.append(Message(opcode: opcode, payload: payload)) }
                    else { partial = (opcode, payload) }
                case .close, .ping, .pong:
                    guard fin, length <= 125 else { throw Failure.badFrame }
                    out.append(Message(opcode: opcode, payload: payload))
                }
            }
            return out
        }
    }
}

/// `mediad`'s signalling, through the gateway: open it, send `DuckSignalling` messages, read them.
public actor DuckGatewaySignaller {
    private let tunnel: DuckGatewayTunnel
    private var reader: DuckGatewayMedia.FrameReader
    private var waiting: [DuckGatewayMedia.Message]
    private let maskSource: @Sendable () -> [UInt8]

    private init(tunnel: DuckGatewayTunnel, reader: DuckGatewayMedia.FrameReader,
                 waiting: [DuckGatewayMedia.Message], mask: @escaping @Sendable () -> [UInt8]) {
        self.tunnel = tunnel
        self.reader = reader
        self.waiting = waiting
        self.maskSource = mask
    }

    public static func randomBytes(_ n: Int) -> [UInt8] {
        var g = SystemRandomNumberGenerator()
        return (0..<n).map { _ in UInt8.random(in: 0...255, using: &g) }
    }

    /// Upgrade the media tunnel to a WebSocket. The tunnel must be through the media door.
    public static func open(_ tunnel: DuckGatewayTunnel,
                            key: Data = Data(DuckGatewaySignaller.randomBytes(16)),
                            mask: @escaping @Sendable () -> [UInt8] = { DuckGatewaySignaller.randomBytes(4) })
        async throws -> DuckGatewaySignaller {
        let (request, accept) = DuckGatewayMedia.upgrade(key: key)
        try await tunnel.send(request)
        var buffer = Data()
        var rest: Data?
        while rest == nil {
            guard let chunk = try await tunnel.receive() else { throw DuckGatewayMedia.Failure.closed }
            buffer.append(chunk)
            rest = try DuckGatewayMedia.readUpgrade(buffer, expectedAccept: accept)
        }
        var reader = DuckGatewayMedia.FrameReader()
        let first = try reader.append(rest ?? Data())
        return DuckGatewaySignaller(tunnel: tunnel, reader: reader, waiting: first, mask: mask)
    }

    /// Send one signalling message, as one text frame.
    public func send(_ message: Data) async throws {
        try await tunnel.send(DuckGatewayMedia.frame(.text, message, mask: maskSource()))
    }

    /// The next signalling message, or nil when the robot closed the WebSocket or the tunnel.
    /// Pings are answered here and never surface.
    public func next() async throws -> DuckSignalling.Inbound? {
        while true {
            while !waiting.isEmpty {
                let message = waiting.removeFirst()
                switch message.opcode {
                case .text: return DuckSignalling.read(message.payload)
                case .ping: try await tunnel.send(DuckGatewayMedia.frame(.pong, message.payload, mask: maskSource()))
                case .close: return nil
                case .binary, .pong, .continuation: continue
                }
            }
            guard let chunk = try await tunnel.receive() else { return nil }
            waiting.append(contentsOf: try reader.append(chunk))
        }
    }

    public func close() async {
        try? await tunnel.send(DuckGatewayMedia.frame(.close, Data([0x03, 0xE8]), mask: maskSource()))
        tunnel.close()
    }
}
