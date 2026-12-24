import Foundation

/// A signalling connection to a duck's `mediad`: messages out, `DuckSignalling.Inbound` back.
/// `DuckGatewaySignaller` is the real one; tests hand in a script.
public protocol DuckSignaller: AnyObject, Sendable {
    func send(_ message: Data) async throws
    /// The next message, or nil when the robot closed the connection.
    func next() async throws -> DuckSignalling.Inbound?
    func close() async
}

extension DuckGatewaySignaller: DuckSignaller {}

/// The WebRTC stack, as this package needs it. The app's is a page in a `WKWebView`
/// (`LiveVideoHost`), because WebKit already carries one and nothing has to be linked.
public protocol DuckPeerConnection: AnyObject, Sendable {
    /// What the connection reports, in order. Taken once, before `start`.
    func events() -> AsyncStream<DuckLiveVideo.Event>
    func start() async throws
    /// Apply the robot's offer and return the answer's SDP.
    func answer(offer: String) async throws -> String
    func add(candidate: String, sdpMLineIndex: Int) async throws
    /// Put one JSON-RPC object on the control channel. When `droppable`, a line that would queue
    /// behind unsent ones is thrown away instead.
    func send(line: Data, droppable: Bool) async throws
    func close()
}

/// One live session with a duck: its video, and the control channel that steers it.
///
/// THE ORDER IS POLLEN'S OWN CLIENT'S (`mediad/webclient/index.html`): `welcome`, `list`,
/// `startSession`, `sessionStarted`, the robot's offer, our answer, candidates both ways, then the
/// robot opens `control`. The session lives as long as the signalling connection does, so it is
/// held open and read until the end.
///
/// THE CONTROL CHANNEL IS A `LinePeer` over `.webRTC`, so the drive loop, skills and telemetry use
/// it like any other link. When the session ends for any reason the peer ends too, a twist sent
/// after that throws, and the robot's own deadman zeroes the last one.
public actor DuckLiveVideo {

    public enum Event: Equatable, Sendable {
        case candidate(String, sdpMLineIndex: Int)
        case controlOpen
        case controlClosed
        /// One message off the control channel.
        case line(Data)
        /// The connection failed or the WebRTC stack went away.
        case failed
    }

    public enum Failure: Error, Equatable, Sendable {
        /// The video service answered and has nothing to show.
        case noCamera
        case timedOut
        /// The two ends could not reach each other, or the connection dropped.
        case connectionFailed
        /// The robot ended the session, or closed the signalling connection.
        case endedByTheDuck
        case closed

        public var said: String {
            switch self {
            case .noCamera: return Words.noCamera
            case .timedOut: return Words.timedOut
            case .connectionFailed: return Words.connectionFailed
            case .endedByTheDuck: return Words.endedByTheDuck
            case .closed: return Words.closed
            }
        }
    }

    /// How long from the first message to an open control channel.
    public static let openTimeout: TimeInterval = 15

    public nonisolated let peer: LinePeer
    /// Who the video service said it is, once it has.
    public private(set) var producer: DuckSignalling.Producer?
    /// Why the session ended, or nil while it has not.
    public private(set) var ended: Failure?

    private let signaller: any DuckSignaller
    private let connection: any DuckPeerConnection
    private nonisolated let lines: AsyncStream<Data>.Continuation
    private var session: String?
    private var opened = false
    private var waiting: CheckedContinuation<Void, Error>?
    private var tasks: [Task<Void, Never>] = []

    public init(name: String, signaller: any DuckSignaller, connection: any DuckPeerConnection) {
        self.signaller = signaller
        self.connection = connection
        var carry: AsyncStream<Data>.Continuation!
        let inbound = AsyncStream<Data> { carry = $0 }
        lines = carry
        peer = LinePeer(identity: DuckIdentity(name: name, kind: .real), over: .webRTC,
                        inbound: inbound) { [connection] stamped in
            try await connection.send(line: stamped.line, droppable: DuckLiveVideo.mayDrop(stamped.line))
        }
    }

    /// Negotiate, and return once the control channel is open. Take `peer.states()` first and run
    /// `peer.read()` after, as for any `LinePeer`. On a throw everything is already closed.
    public func open(timeout: TimeInterval = DuckLiveVideo.openTimeout) async throws {
        if let ended { throw ended }
        let events = connection.events()
        do { try await connection.start() } catch { finish(.connectionFailed) }
        if let ended { throw ended }
        tasks.append(Task { await self.hear(events) })
        tasks.append(Task { await self.signal() })
        tasks.append(Task {
            try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
            if !Task.isCancelled { self.giveUpOpening() }
        })
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            if let ended { continuation.resume(throwing: ended) }
            else if opened { continuation.resume() }
            else { waiting = continuation }
        }
    }

    public func close() { finish(.closed) }

    private func giveUpOpening() { if !opened { finish(.timedOut) } }

    // MARK: - the two streams

    private func signal() async {
        do {
            while ended == nil, let message = try await signaller.next() {
                switch message {
                case .welcome:
                    try await signaller.send(DuckSignalling.list())
                case .producers(let list):
                    // Later listings are news about the robot, not a reason for a second session.
                    guard producer == nil else { continue }
                    guard let first = list.first else { finish(.noCamera); return }
                    producer = first
                    try await signaller.send(DuckSignalling.startSession(with: first.id))
                case .sessionStarted(let id, _):
                    if session == nil { session = id }
                case .sdp(let id, let type, let sdp) where id == session && type == "offer":
                    let answer = try await connection.answer(offer: sdp)
                    try await signaller.send(DuckSignalling.answer(sessionId: id, sdp: answer))
                case .ice(let id, let candidate, let index) where id == session:
                    // One candidate the stack cannot use is not the end; the others may pair.
                    try? await connection.add(candidate: candidate, sdpMLineIndex: index)
                case .endSession(let id) where id == session:
                    finish(.endedByTheDuck); return
                case .sdp, .ice, .endSession, .peerStatusChanged, .unknown:
                    continue
                }
            }
            finish(.endedByTheDuck)
        } catch {
            finish(.connectionFailed)
        }
    }

    private func hear(_ events: AsyncStream<Event>) async {
        for await event in events {
            switch event {
            case .candidate(let candidate, let index):
                guard let session else { continue }
                try? await signaller.send(DuckSignalling.candidate(sessionId: session, candidate: candidate,
                                                                   sdpMLineIndex: index))
            case .controlOpen:
                opened = true
                waiting?.resume(); waiting = nil
            case .line(let line):
                // The channel carries one object per message; `LinePeer` reads lines.
                lines.yield(line + Data([0x0A]))
            case .controlClosed, .failed:
                finish(.connectionFailed); return
            }
        }
        finish(.connectionFailed)
    }

    private func finish(_ why: Failure) {
        guard ended == nil else { return }
        ended = why
        lines.finish()
        waiting?.resume(throwing: why); waiting = nil
        connection.close()
        let signaller = self.signaller
        Task { await signaller.close() }
        // Last: this may be running inside one of them.
        tasks.forEach { $0.cancel() }
        tasks = []
    }

    // MARK: - what may be thrown away

    /// Whether a line is only worth sending now.
    ///
    /// `control` is reliable and ordered, so on a poor link old twists would queue and then all
    /// arrive, each one fresh to the robot's deadman: a duck still walking after the stick was let
    /// go. A moving twist or a head pose is replaced by the next one, so it may go. A zero twist, a
    /// stop, and every request with an id always go.
    public static func mayDrop(_ line: Data) -> Bool {
        guard let top = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              top["id"] == nil, let method = top["method"] as? String else { return false }
        switch method {
        case DuckMethod.head.rawValue, DuckMethod.look.rawValue:
            return true
        case DuckMethod.move.rawValue:
            let params = top["params"] as? [String: Any] ?? [:]
            return ["vx", "vy", "vyaw"].contains { ((params[$0] as? NSNumber)?.doubleValue ?? 0) != 0 }
        default:
            return false
        }
    }

    // MARK: - words

    public enum Words {
        public static let connected =
            "Live video and steering are open. The sticks on the Control tab move this duck."
        public static let opening = "Opening the live video…"
        public static let retry = "Try the live video again"
        public static let deadman =
            "If this device stops sending, the duck stops by itself: it drops a twist that is older "
          + "than its own limit, half a second unless its settings were changed. That is not an "
          + "emergency stop."
        public static let noCamera =
            "The duck's video service answered but has no video to show. Its camera may not have started."
        public static let timedOut =
            "The duck's video service answered, but the live connection did not open in 15 seconds."
        public static let connectionFailed =
            "The live connection to the duck dropped. The sticks are off until it is opened again."
        public static let endedByTheDuck =
            "The duck ended the live connection. The sticks are off until it is opened again."
        public static let closed = "The live connection is closed."
        public static let stalled =
            "The video has stopped arriving. Look at the duck itself before you steer it."
        /// A secure duck's camera, asked for before it is connected.
        public static let connectForVideo =
            "This duck shows its camera as live video. Connect to it under Robot, Bridge, and the picture appears here."
    }
}
