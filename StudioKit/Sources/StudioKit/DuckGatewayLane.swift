import Foundation

/// The Wi-Fi lane (9444) as a `DuckPeer`, and the rule for choosing it over the old direct path.
///
/// THE LANE IS LINES. Behind the tunnel, `btd/src/lane.rs` reads one JSON-RPC object per line and
/// writes replies and notifications one per line, sorted out by id. That is exactly what
/// `LinePeer` already speaks to Studio's bridge, so the lane is a `LinePeer` over `.lane` whose
/// wire seals each line into the tunnel. `DuckMethod.reach(for: .lane)` is Pollen's Bluetooth
/// table: no `robot.move`, no `robot.stop`, no `robot.subscribe`.
///
/// THE LEASE. The robot closes a lane after 60 seconds without an inbound line, and only inbound
/// lines renew it. `keepAlive` sends `hello` every 20 seconds while a screen holds the lane open.
public enum DuckGatewayLane {

    /// A peer that speaks over an open lane tunnel. Start `peer.read()` after taking `states()`.
    public static func peer(over tunnel: DuckGatewayTunnel, name: String) async -> LinePeer {
        let inbound = await tunnel.inbound()
        return LinePeer(identity: DuckIdentity(name: name, kind: .real), over: .lane, inbound: inbound) { stamped in
            try await tunnel.send(stamped.line)
        }
    }

    /// Renew the lane's lease until cancelled or until the duck stops answering.
    public static func keepAlive(_ peer: any DuckPeer,
                                 every interval: TimeInterval = DuckGateway.laneKeepAlive) async {
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
            if Task.isCancelled { return }
            do { _ = try await peer.call(.hello) } catch { return }
        }
    }

    // MARK: - which path

    /// What trying the gateway came to.
    public enum Outcome: Equatable, Sendable {
        /// The handshake finished; the tunnel is open.
        case opened
        /// TCP to the gateway's port was refused: no gateway on this duck.
        case refused
        /// The port answered and no setup code is saved for this duck.
        case answeredWithoutCode
        /// The handshake failed or timed out.
        case failed(DuckGateway.Failure)
        /// Nothing answered at all.
        case unreachable

        /// What a failed attempt to connect and authenticate came to.
        public init(_ failure: DuckGateway.Failure) {
            switch failure {
            case .noGateway: self = .refused
            case .unreachable: self = .unreachable
            case .notAccepted, .timedOut, .badRecord, .closed: self = .failed(failure)
            }
        }
    }

    /// What to do next.
    public enum Next: Equatable, Sendable {
        case useGateway
        /// Try the old direct path, and say on screen that it is the old path.
        case useDirect
        /// Ask for this duck's setup code; the gateway is there.
        case askForCode
        /// Stop, and show this sentence.
        case stop(String)
    }

    /// THE GATEWAY FIRST, AND NEVER A DOWNGRADE BECAUSE AUTHENTICATION FAILED.
    ///
    /// Only a refused connection, which is what a duck without a gateway gives, falls back to the
    /// direct path. A duck that has a gateway and did not accept the code is not offered the old
    /// path instead: Pollen found and fixed exactly that downgrade in their own app
    /// (`docs/robot/authenticated-app-mvp.md`, "a lost BLE ready flag made open_secure_media return
    /// the legacy direct-LAN path"), and on a secure duck the direct path does not answer anyway.
    public static func next(after outcome: Outcome, directConfigured: Bool) -> Next {
        switch outcome {
        case .opened:
            return .useGateway
        case .refused:
            return directConfigured ? .useDirect : .stop(DuckGateway.Words.noGateway)
        case .answeredWithoutCode:
            return .askForCode
        case .failed(let failure):
            return .stop(failure.said)
        case .unreachable:
            return .stop(DuckGateway.Words.unreachable)
        }
    }
}
