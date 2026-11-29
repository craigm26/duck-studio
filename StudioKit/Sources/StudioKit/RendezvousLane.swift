import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking   // URLRequest lives here on Linux, where these tests run
#endif

/// Stage 2 of `docs/REMOTE-REACH.md`: JSON-RPC to a duck through Pollen's
/// rendezvous, with no WebRTC in the path at all.
///
/// THIS IS POLLEN'S CONTROL LANE, PORTED, NOT A DESIGN OF OURS. The robot's
/// `mediad::relay` answers a `peer` envelope that carries an `rpc` key out of
/// the same routing table its WebRTC datachannel uses
/// (`docs/design/remote-access-design.md` §3.8 in pollen-robotics/microduck).
/// Their browser client is `spaces/policy-playground/web/src/rendezvous.ts`;
/// every rule below is one it states, read at microduck 56424ef (0.23.x):
///
/// - `POST /send` before `GET /events` is a 400. The stream binds the peer,
///   so it opens first and everything waits for the `welcome`.
/// - `startSession` and `list` answer in the POST body. Everything else
///   answers on the stream.
/// - SSE may arrive with CRLF. Normalise before splitting on blank lines.
/// - One consumer per robot: `sessionRejected` means somebody else has it.
/// - 1200 requests a minute per peer, and a 429 lands on everything the token
///   does. This app polls at the rate of a behaviour, and `Budget` refuses
///   well before the service would.
///
/// WHY NOT WEBRTC. Since robot release 0.23.0 `mediad` binds its signalling
/// server to loopback until "an authenticated local gateway" exists, so a LAN
/// WebRTC client cannot reach a production duck at all. This lane needs only
/// HTTP and the account sign-in the app already has, and Pollen said a
/// third-party client is welcome on it "as long as it stays reasonable"
/// (pollen-robotics/microduck#329). No video comes over it; the map does.
public enum RendezvousLane {

    // MARK: - requests

    public static func eventsRequest(token: String, version: String,
                                     base: URL = RemoteReach.rendezvous) -> URLRequest {
        var request = URLRequest(url: base.appendingPathComponent("events"))
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue(RemoteReach.userAgent(version: version), forHTTPHeaderField: "User-Agent")
        // The stream sends a comment ping every 30 s; much longer silence is a dead stream.
        request.timeoutInterval = 90
        return request
    }

    public static func sendRequest(token: String, version: String, envelope: Data,
                                   base: URL = RemoteReach.rendezvous) -> URLRequest {
        var request = URLRequest(url: base.appendingPathComponent("send"))
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(RemoteReach.userAgent(version: version), forHTTPHeaderField: "User-Agent")
        request.httpBody = envelope
        request.timeoutInterval = 20
        return request
    }

    // MARK: - envelopes

    static func json(_ object: [String: Any]) -> Data {
        (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data("{}".utf8)
    }

    /// A name in the listing, so the owner's other devices can see who holds
    /// the duck: the service reports a consumer's `meta.name` as `activeApp`.
    public static func setPeerStatus(label: String) -> Data {
        json(["type": "setPeerStatus", "roles": ["listener"], "meta": ["name": label]])
    }

    public static func startSession(peerID: String) -> Data {
        json(["type": "startSession", "peerId": peerID])
    }

    public static func endSession(sessionID: String) -> Data {
        json(["type": "endSession", "sessionId": sessionID])
    }

    /// One call. `params` is a JSON object already encoded; nil sends `{}`.
    public static func call(sessionID: String, id: Int, method: String, params: Data?) -> Data {
        let object = params.flatMap { try? JSONSerialization.jsonObject(with: $0) } ?? [String: Any]()
        return json(["type": "peer", "sessionId": sessionID,
                     "rpc": ["jsonrpc": "2.0", "id": id, "method": method, "params": object]])
    }

    // MARK: - what can go wrong, in words a person can act on

    public enum LaneError: Error, Equatable {
        case signInAgain
        case peerGone
        case rateLimited
        case busy(String?)
        case refused(String)
        case noWelcome
        case ended(String)
        case noAnswer(String)
        case callRefused(method: String, message: String)
        case answered(Int)
        case overBudget

        public var message: String {
            switch self {
            case .signInAgain:
                return "Your Hugging Face sign-in has expired or was refused. Sign in again."
            case .peerGone:
                return "The connection to Pollen's rendezvous dropped. Connect again."
            case .rateLimited:
                return "Pollen's rendezvous asked this app to slow down. Wait a minute, then connect again."
            case .busy(let app):
                return "Your duck is busy with \(app ?? "another app"). One app at a time, and the "
                     + "robot's own console counts."
            case .refused(let why): return "Pollen's rendezvous refused: \(why)"
            case .noWelcome:
                return "Pollen's rendezvous opened the stream but never said hello. Try again in a moment."
            case .ended(let why): return "The session ended: \(why)"
            case .noAnswer(let method): return "Your duck did not answer \(method) in time."
            case .callRefused(let method, let message): return "Your duck refused \(method): \(message)"
            case .answered(let status): return "Pollen's rendezvous answered HTTP \(status)."
            case .overBudget:
                return "This app has sent its share of calls for this minute. It will carry on shortly."
            }
        }
    }

    /// The status of any `POST /send`, read the way their client reads it.
    public static func check(status: Int) throws {
        switch status {
        case 200..<300: return
        case 400: throw LaneError.peerGone
        case 401: throw LaneError.signInAgain
        case 429: throw LaneError.rateLimited
        default: throw LaneError.answered(status)
        }
    }

    /// `startSession`'s answer, which arrives in the POST body.
    public static func sessionID(fromStartAnswer body: Data) throws -> String {
        let top = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
        switch top["type"] as? String {
        case "sessionStarted":
            guard let id = top["sessionId"] as? String, !id.isEmpty else {
                throw LaneError.refused("a session with no id")
            }
            return id
        case "sessionRejected": throw LaneError.busy(top["activeApp"] as? String)
        case "error": throw LaneError.refused(top["details"] as? String ?? "no reason given")
        default: throw LaneError.refused("startSession answered \(String(decoding: body, as: UTF8.self).prefix(160))")
        }
    }

    // MARK: - the stream

    /// Server-sent events, cut into the `data:` payloads of whole frames.
    ///
    /// Fed text as it arrives, in pieces of any size: a frame split across two
    /// reads comes out once, whole. CRLF is normalised first, because the
    /// framing is the service's and a proxy may rewrite it.
    public struct Framer: Sendable {
        private var buffer = ""
        public init() {}

        public mutating func feed(_ text: String) -> [String] {
            buffer += text.replacingOccurrences(of: "\r\n", with: "\n")
            var out: [String] = []
            while let cut = buffer.range(of: "\n\n") {
                let frame = buffer[..<cut.lowerBound]
                buffer = String(buffer[cut.upperBound...])
                let data = frame.split(separator: "\n", omittingEmptySubsequences: false)
                    .filter { $0.hasPrefix("data:") }
                    .map { $0.dropFirst(5).trimmingCharacters(in: .whitespaces) }
                    .joined()
                if !data.isEmpty { out.append(data) }
            }
            return out
        }
    }

    /// One frame off the stream, sorted.
    public enum Inbound: Equatable {
        case welcome(peerID: String?)
        /// A reply to call `id`: the `result` re-encoded as JSON, so a caller
        /// decodes it with Codable. `null` comes back as the bytes `null`.
        case reply(id: Int, result: Data)
        case refusal(id: Int, message: String)
        case ended(String)
        /// SDP or ICE for a negotiation this lane never started, a notification
        /// with no id, a comment, or a frame that does not parse. Not errors.
        case ignored
    }

    public static func inbound(_ data: String) -> Inbound {
        guard let top = (try? JSONSerialization.jsonObject(with: Data(data.utf8))) as? [String: Any] else {
            return .ignored
        }
        switch top["type"] as? String {
        case "welcome": return .welcome(peerID: top["peerId"] as? String)
        case "endSession", "sessionRejected":
            return .ended(top["reason"] as? String ?? "no reason given")
        case "peer":
            guard let rpc = top["rpc"] as? [String: Any], let id = rpc["id"] as? Int else { return .ignored }
            if let error = rpc["error"] as? [String: Any] {
                return .refusal(id: id, message: error["message"] as? String ?? "refused")
            }
            let result = rpc["result"] ?? NSNull()
            let bytes = (try? JSONSerialization.data(withJSONObject: result, options: [.fragmentsAllowed, .sortedKeys]))
                ?? Data("null".utf8)
            return .reply(id: id, result: bytes)
        default: return .ignored
        }
    }

    // MARK: - the budget

    /// Calls this app allows itself in a rolling minute: a quarter of what the
    /// rendezvous allows a peer, so a bug in a polling loop is caught here
    /// rather than as a 429 that also lands on the duck's own lease.
    public static let callsPerMinute = 300

    public struct Budget: Sendable {
        public let limit: Int
        public let window: TimeInterval
        private var sent: [Date] = []

        public init(limit: Int = RendezvousLane.callsPerMinute, window: TimeInterval = 60) {
            self.limit = limit; self.window = window
        }

        /// True, and the call counted, when it may go now.
        public mutating func take(at now: Date) -> Bool {
            sent.removeAll { now.timeIntervalSince($0) >= window }
            guard sent.count < limit else { return false }
            sent.append(now)
            return true
        }
    }
}

// MARK: - the session

/// The two things the network has to do, so the session runs against a fake
/// rendezvous on Linux and against URLSession in the app.
public protocol RendezvousHTTP: Sendable {
    /// One request; the status and the body.
    func send(_ request: URLRequest) async throws -> (Int, Data)
    /// The event stream: its status, then its text as it arrives.
    func stream(_ request: URLRequest) async throws -> (Int, AsyncThrowingStream<String, Error>)
}

/// One control-only session with one duck.
public actor RendezvousSession {
    public let peerID: String
    private let token: String
    private let label: String
    private let version: String
    private let http: RendezvousHTTP
    private let base: URL
    private let callTimeout: TimeInterval

    private var sessionID: String?
    private var nextID = 1
    private var framer = RendezvousLane.Framer()
    private var budget = RendezvousLane.Budget()
    private var reader: Task<Void, Never>?
    private var welcome: CheckedContinuation<String?, Error>?
    private var welcomed: String??
    private var pending: [Int: (method: String, wait: CheckedContinuation<Data, Error>)] = [:]
    private var endedWhy: String?

    /// The last lines of what happened, newest last, for the Lab view and for
    /// a tester's report. Every send, every answer, every refusal.
    public private(set) var log: [String] = []

    public init(token: String, peerID: String, label: String = "Microduck Studio",
                version: String, http: RendezvousHTTP,
                base: URL = RemoteReach.rendezvous, callTimeout: TimeInterval = 20) {
        self.token = token; self.peerID = peerID; self.label = label
        self.version = version; self.http = http; self.base = base; self.callTimeout = callTimeout
    }

    public var isOpen: Bool { sessionID != nil }

    private func note(_ line: String) {
        log.append(line)
        if log.count > 200 { log.removeFirst(log.count - 200) }
    }

    /// Opens the stream, waits for the welcome, names this app, starts the session.
    public func start(welcomeTimeout: TimeInterval = 20) async throws {
        let (status, chunks) = try await http.stream(
            RendezvousLane.eventsRequest(token: token, version: version, base: base))
        if status == 401 { throw RendezvousLane.LaneError.signInAgain }
        guard (200..<300).contains(status) else { throw RendezvousLane.LaneError.answered(status) }

        reader = Task { [weak self] in
            do {
                for try await text in chunks { await self?.feed(text) }
                await self?.end("the rendezvous closed the event stream")
            } catch is CancellationError {
            } catch {
                await self?.end("the event stream failed: \(error.localizedDescription)")
            }
        }

        let me = try await waitForWelcome(timeout: welcomeTimeout)
        note("welcome: peer \((me ?? "?").prefix(8))")
        _ = try await post(RendezvousLane.setPeerStatus(label: label))
        let body = try await post(RendezvousLane.startSession(peerID: peerID))
        let id = try RendezvousLane.sessionID(fromStartAnswer: body)
        sessionID = id
        note("session \(id.prefix(8)) open, control only")
    }

    private func waitForWelcome(timeout: TimeInterval) async throws -> String? {
        if let already = welcomed { return already }
        let timer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
            await self?.welcomeTimedOut()
        }
        defer { timer.cancel() }
        return try await withCheckedThrowingContinuation { welcome = $0 }
    }

    private func welcomeTimedOut() {
        welcome?.resume(throwing: RendezvousLane.LaneError.noWelcome)
        welcome = nil
    }

    /// Ends the session. A teardown that cannot be delivered still ends this side.
    public func stop() async {
        if let id = sessionID {
            sessionID = nil
            _ = try? await post(RendezvousLane.endSession(sessionID: id))
        }
        reader?.cancel()
        reader = nil
        abandon("disconnected")
        note("stopped")
    }

    /// One JSON-RPC call, answered on the stream. Returns the `result` as JSON.
    public func call(_ method: String, params: Data? = nil, timeout: TimeInterval? = nil) async throws -> Data {
        guard let session = sessionID else {
            throw RendezvousLane.LaneError.ended(endedWhy ?? "not connected to a duck")
        }
        guard budget.take(at: Date()) else { throw RendezvousLane.LaneError.overBudget }
        let id = nextID
        nextID += 1
        note("→ \(method)")
        let limit = timeout ?? callTimeout
        let timer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(limit * 1_000_000_000))
            await self?.timedOut(id)
        }
        defer { timer.cancel() }
        return try await withCheckedThrowingContinuation { (wait: CheckedContinuation<Data, Error>) in
            pending[id] = (method, wait)
            Task { await self.deliver(RendezvousLane.call(sessionID: session, id: id, method: method, params: params), for: id) }
        }
    }

    private func deliver(_ envelope: Data, for id: Int) async {
        do {
            _ = try await post(envelope)
        } catch {
            if let waiting = pending.removeValue(forKey: id) { waiting.wait.resume(throwing: error) }
        }
    }

    private func timedOut(_ id: Int) {
        guard let waiting = pending.removeValue(forKey: id) else { return }
        note("✕ \(waiting.method): no answer")
        waiting.wait.resume(throwing: RendezvousLane.LaneError.noAnswer(waiting.method))
    }

    private func feed(_ text: String) {
        for data in framer.feed(text) {
            switch RendezvousLane.inbound(data) {
            case .welcome(let me):
                if let welcome {
                    welcome.resume(returning: me)
                    self.welcome = nil
                } else {
                    welcomed = .some(me)
                }
            case .reply(let id, let result):
                guard let waiting = pending.removeValue(forKey: id) else { continue }
                note("← \(waiting.method)")
                waiting.wait.resume(returning: result)
            case .refusal(let id, let message):
                guard let waiting = pending.removeValue(forKey: id) else { continue }
                note("← \(waiting.method) refused: \(message)")
                waiting.wait.resume(throwing: RendezvousLane.LaneError.callRefused(method: waiting.method, message: message))
            case .ended(let why):
                end(why)
            case .ignored:
                continue
            }
        }
    }

    private func end(_ why: String) {
        guard sessionID != nil || welcome != nil || !pending.isEmpty else { return }
        sessionID = nil
        endedWhy = why
        note(why)
        welcome?.resume(throwing: RendezvousLane.LaneError.ended(why))
        welcome = nil
        abandon(why)
    }

    private func abandon(_ why: String) {
        let waiting = pending
        pending = [:]
        for (_, call) in waiting { call.wait.resume(throwing: RendezvousLane.LaneError.ended(why)) }
    }

    private func post(_ envelope: Data) async throws -> Data {
        let (status, body) = try await http.send(
            RendezvousLane.sendRequest(token: token, version: version, envelope: envelope, base: base))
        do {
            try RendezvousLane.check(status: status)
        } catch {
            note("POST /send: HTTP \(status)")
            throw error
        }
        return body
    }
}
