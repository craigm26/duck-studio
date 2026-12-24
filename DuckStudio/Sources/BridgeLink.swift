import Foundation
import Combine
import StudioKit
import DuckKit

/// The one open link to a real robot, held for as long as the app runs.
///
/// WHY IT IS NOT A `@State` ON THE SCREEN THAT OPENS IT. It was: `RobotBridgeView`
/// owned a `BridgeClient` in a `@State` and closed it in `onDisappear`, which is
/// correct for a screen whose only job is to put one file on a disk and leave.
/// It is wrong the moment a second screen drives the same robot: connecting on
/// the Robot tab and then walking to Control would have destroyed the
/// connection on the way, and the Play tab would have had to dial its own —
/// two sockets to one `robotd`, whose command slot is last-writer-wins, which
/// `intents.rs` says produces "a robot that obeys neither".
///
/// SO THERE IS EXACTLY ONE, OWNED WHERE THE APP IS. A link to a robot is a
/// thing that exists in the world — a socket, a duck standing on a floor — and
/// it should outlive every screen that can see it, exactly as `EvalRunner` does
/// and for the same reason: leaving a screen should be leaving a screen.
///
/// IT NEVER DIALS ANYTHING BY ITSELF. Nothing here reconnects, retries, or
/// remembers an address to try at launch. A robot that starts walking because
/// an app came back from the background is the failure this whole family of
/// code is written to avoid, and the only way to be sure of it is for every
/// connection to begin with somebody pressing Connect.
@MainActor final class BridgeLink: ObservableObject {

    /// The connection, or nil. `private(set)` because the two doors in and out
    /// are `connect` and `disconnect`, and a screen that could assign this
    /// could drop a live socket without closing it.
    @Published private(set) var client: BridgeClient?

    /// What the bridge said about itself when it accepted the relay: its
    /// version, its deadman, and whether it can install a policy.
    @Published private(set) var greeting: BridgeHandshake.Greeting?

    /// Where this is pointed, for a screen that wants to name the robot it is
    /// about to drive.
    @Published private(set) var host = ""

    /// What `robot.subscribe` answered — which networks this robot is running.
    /// Nil until it has been asked, which is a different thing from a robot
    /// that answered nothing. See `DuckSubscription.notAskedYet`.
    @Published private(set) var subscription: DuckSubscription?

    /// The newest `robot.state` this link has heard, or nil if none has
    /// arrived.
    ///
    /// THE NEWEST AND NOT A HISTORY. `DuckState` carries `receivedAt`, so
    /// anything that wants to know whether this is stale asks the value rather
    /// than a timer running beside a label — and a screen showing a
    /// three-second-old "walking" is describing a robot that may have been on
    /// its side for two and a half of them.
    @Published private(set) var lastState: DuckState?

    /// How many states have arrived. FOR A READOUT AND FOR A DIAGNOSIS, not for
    /// a decision: a subscription that was accepted and has published nothing
    /// is a specific, findable fault, and it is invisible if the only evidence
    /// is a label that stayed empty.
    @Published private(set) var statesHeard = 0

    private var pump: Task<Void, Never>?

    /// Which way this link reached the duck: the secure gateway's Wi-Fi lane, or the old direct
    /// bridge. Nil while not connected. Screens say it beside the connection.
    @Published private(set) var path: DuckGateway.Path?

    /// The Wi-Fi lane through `duck-gateway`, when that is the path. `client` is nil then.
    private var lane: DuckGatewayTunnel?
    private var lanePeer: LinePeer?
    private var laneReading: Task<Void, Never>?
    private var laneLease: Task<Void, Never>?

    /// The live session beside the lane: the duck's video, and the only channel a secure duck takes
    /// a twist on. Nil until it is open. Losing it leaves the lane connected.
    @Published private(set) var live: DuckLiveVideo?
    /// Why there is no live session, when one was tried and is not open.
    @Published private(set) var liveProblem: String?
    @Published private(set) var openingLive = false
    /// The page that holds the connection. `DuckStudioApp` puts it in the window.
    let liveHost = LiveVideoHost()
    private var livePump: Task<Void, Never>?
    private var liveReading: Task<Void, Never>?
    /// Bumped by `disconnect`, so a session still opening for an old connection is dropped.
    private var liveTurn = 0

    var isConnected: Bool { client != nil || lanePeer != nil }

    /// The peer, as the vocabulary rather than as a socket. THE TYPE THE DRIVE
    /// LOOP TAKES: `any DuckPeer`, so nothing on the Play tab has to know
    /// this is a bridge rather than a bench. THE LIVE CHANNEL FIRST, because it
    /// carries steering and state. On the Wi-Fi lane alone the reach is Pollen's
    /// Bluetooth table, so a twist is refused here with the reason.
    var peer: (any DuckPeer)? { live?.peer ?? lanePeer ?? client?.peer }

    /// How fast this app must send twists to keep this particular robot's
    /// deadmen fed. Derived from what the bridge reported, never assumed.
    var interval: TimeInterval {
        BridgeDrive.interval(bridgeDeadmanMilliseconds: greeting?.deadmanMilliseconds)
    }

    /// The three-timer sentence, with this bridge's own number in it.
    var deadmanSaid: String {
        if live != nil { return DuckLiveVideo.Words.deadman }
        return BridgeDrive.deadmanChainSaid(bridgeDeadmanMilliseconds: greeting?.deadmanMilliseconds)
    }

    // MARK: - opening and closing

    /// Open a link, and start listening to whatever the robot says.
    ///
    /// THE ORDER IS THE ONE `DuckPeer.states()` INSISTS ON: take the stream,
    /// then start the thing that fills it. `states()` is deliberately not
    /// `async` so that is a sequence rather than a race — a subscribe sent
    /// before anybody was reading would put the first states nowhere.
    func connect(host: String, port: Int, token: String) async throws {
        disconnect()
        let made = try await BridgeClient.connect(host: host, port: port,
                                                  token: token, named: host)
        client = made
        greeting = made.greeting
        self.host = host
        path = .direct
        listen(to: made.peer)
    }

    /// Open the duck's Wi-Fi lane through its secure gateway (port 9444), proving `code`.
    ///
    /// Throws `DuckGateway.Failure`: `.noGateway` when the port refused, which is the one answer a
    /// caller may follow with the old bridge (`DuckGatewayLane.next`). A code the duck did not
    /// accept is never followed by the old path.
    func connectGateway(host: String, code: DuckSetupCode) async throws {
        disconnect()
        let stream = try await GatewayStream.connect(host: host, port: DuckGateway.lanePort)
        let tunnel = try await DuckGatewayTunnel.open(over: stream, door: .lane, code: code)
        let peer = await DuckGatewayLane.peer(over: tunnel, name: code.robotId)
        lane = tunnel
        lanePeer = peer
        self.host = host
        path = .gateway(.lane)
        listen(to: peer)
        laneReading = Task { await peer.read() }
        laneLease = Task { await DuckGatewayLane.keepAlive(peer) }
        await openLive(code: code)
    }

    /// Open the duck's live video and control channel (port 9443) beside the lane.
    ///
    /// IT DOES NOT THROW: the lane is already open and useful without it, so a failure is a
    /// sentence on the screen and a button to try again. Never retried by itself, like every other
    /// connection here.
    func openLive(code: DuckSetupCode) async {
        guard lanePeer != nil, live == nil, !openingLive else { return }
        openingLive = true
        liveProblem = nil
        let turn = liveTurn
        let host = self.host
        defer { if turn == liveTurn { openingLive = false } }
        do {
            let stream = try await GatewayStream.connect(host: host, port: DuckGateway.mediaPort)
            let tunnel = try await DuckGatewayTunnel.open(over: stream, door: .media, code: code)
            let signaller = try await DuckGatewaySignaller.open(tunnel)
            guard turn == liveTurn else { await signaller.close(); return }
            let session = DuckLiveVideo(name: code.robotId, signaller: signaller,
                                        connection: liveHost.connection())
            let states = session.peer.states()
            liveReading = Task { await session.peer.read() }
            try await session.open()
            guard turn == liveTurn else { await session.close(); return }
            live = session
            livePump = Task { [weak self] in
                for await state in states {
                    guard let self else { return }
                    self.lastState = state
                    self.statesHeard += 1
                }
                // The session ended by itself. The lane may still be fine, so only this goes.
                let why = await session.ended
                guard let self, self.live === session else { return }
                self.dropLive()
                self.liveProblem = (why ?? .connectionFailed).said
            }
        } catch {
            guard turn == liveTurn else { return }
            liveReading?.cancel(); liveReading = nil
            switch error {
            case let failure as DuckLiveVideo.Failure: liveProblem = failure.said
            case let failure as DuckGateway.Failure: liveProblem = failure.said
            default: liveProblem = DuckGateway.Words.closed
            }
        }
    }

    private func dropLive() {
        livePump?.cancel(); livePump = nil
        liveReading?.cancel(); liveReading = nil
        if let live { Task { await live.close() } }
        live = nil
        subscription = nil
        lastState = nil
        statesHeard = 0
    }

    /// Ask the robot to start pushing its state, and record what it is running.
    ///
    /// SEPARATE FROM `connect` ON PURPOSE. Connecting is a thing a person did;
    /// subscribing is a thing a screen wants. The install screen has no use for
    /// a 10 Hz stream and should not turn one on, and the drive screen needs it
    /// before the first twist — so the screen that wants it asks for it, once,
    /// and a second ask is harmless because `robot.subscribe` is idempotent per
    /// connection.
    @discardableResult
    func subscribeToState() async throws -> DuckSubscription {
        guard let peer else { throw LinkGone.notConnected }
        let reply = try await peer.call(.subscribe(hz: DuckSubscription.watchingRateHz))
        if let refusal = reply.failure {
            throw LinkGone.refused(refusal.says)
        }
        let read = try DuckSubscription.read(reply)
        subscription = read
        return read
    }

    /// Close it, and say so. EVERY PARKED CALLER IS RESUMED by `LinePeer.close`
    /// rather than left waiting on an answer that is not coming.
    func disconnect() {
        liveTurn += 1
        openingLive = false
        dropLive()
        liveProblem = nil
        pump?.cancel()
        pump = nil
        client?.close()
        client = nil
        laneLease?.cancel(); laneLease = nil
        laneReading?.cancel(); laneReading = nil
        if let lanePeer { Task { await lanePeer.close() } }
        lanePeer = nil
        lane?.close(); lane = nil
        path = nil
        greeting = nil
        subscription = nil
        lastState = nil
        statesHeard = 0
        host = ""
    }

    /// What can go wrong before a byte moves.
    enum LinkGone: Error, Equatable {
        case notConnected
        case refused(String)

        var message: String {
            switch self {
            case .notConnected:
                return BridgeDrive.connectFirst
            case .refused(let why):
                return why
            }
        }
    }

    // MARK: - listening

    private func listen(to peer: LinePeer) {
        let stream = peer.states()
        pump = Task { [weak self] in
            for await state in stream {
                guard let self else { return }
                self.lastState = state
                self.statesHeard += 1
            }
            // THE STREAM ENDING IS THE LINK ENDING, and it is said rather than
            // gone quiet: a `for await` that simply stops producing looks
            // exactly like a duck standing still.
            guard let self, self.isConnected else { return }
            self.disconnect()
        }
    }
}
