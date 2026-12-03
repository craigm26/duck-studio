import Foundation
import Network
import Security
import StudioKit

/// A TCP connection to a duck's `duck-gateway`, handed to `DuckGatewayTunnel` as its stream.
///
/// I/O ONLY. The handshake, the records and the encryption are StudioKit's (`DuckNoise`,
/// `DuckGateway`), tested on Linux against Pollen's own gateway. This opens an `NWConnection` and
/// moves bytes.
final class GatewayStream: DuckGatewayStream, @unchecked Sendable {
    let connection: NWConnection

    private init(connection: NWConnection) { self.connection = connection }

    /// Connect, or say which of the two failures it was: refused (no gateway on this duck) or
    /// nothing answering.
    static func connect(host: String, port: Int, timeout: TimeInterval = 5) async throws -> GatewayStream {
        let endpoint = NWEndpoint.hostPort(host: NWEndpoint.Host(host),
                                           port: NWEndpoint.Port(integerLiteral: UInt16(clamping: port)))
        let connection = NWConnection(to: endpoint, using: .tcp)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let once = Once()
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    once.run { continuation.resume() }
                case .waiting(let error), .failed(let error):
                    // iOS parks a refused connection in `.waiting` rather than failing it.
                    let refused: Bool
                    if case .posix(let code) = error, code == .ECONNREFUSED { refused = true } else { refused = false }
                    once.run {
                        connection.cancel()
                        continuation.resume(throwing: refused ? DuckGateway.Failure.noGateway
                                                              : DuckGateway.Failure.unreachable)
                    }
                case .cancelled:
                    once.run { continuation.resume(throwing: DuckGateway.Failure.unreachable) }
                default:
                    break
                }
            }
            connection.start(queue: .global(qos: .userInitiated))
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                once.run {
                    connection.cancel()
                    continuation.resume(throwing: DuckGateway.Failure.unreachable)
                }
            }
        }
        return GatewayStream(connection: connection)
    }

    func send(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if error != nil { continuation.resume(throwing: DuckGateway.Failure.closed) }
                else { continuation.resume() }
            })
        }
    }

    func receive() async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, done, error in
                if let data, !data.isEmpty { continuation.resume(returning: data); return }
                if done || error != nil { continuation.resume(returning: Data()); return }
                continuation.resume(returning: Data())
            }
        }
    }

    func close() { connection.cancel() }

    /// Resume a continuation once, whichever of the state handler and the timer gets there first.
    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var done = false
        func run(_ body: () -> Void) {
            lock.lock()
            guard !done else { lock.unlock(); return }
            done = true
            lock.unlock()
            body()
        }
    }
}

/// Setup codes in the Keychain, one item per duck.
///
/// Device only and unlock-gated, like every other secret this app keeps (`KeychainSecret`), under
/// its own service name so no other credential can overwrite one. The key is never logged: a
/// `DuckSetupCode` prints only the duck's id.
final class KeychainDuckSetupCodeStore: DuckSetupCodeStore, @unchecked Sendable {
    static let shared = KeychainDuckSetupCodeStore()
    private let service = "com.duckstudio.duck-setup-code"

    /// The duck whose code was saved or used last, so a screen that has only an address knows
    /// which code to try. Its id, not its key.
    static var currentRobotId: String? {
        get { UserDefaults.standard.string(forKey: "gateway.robotId") }
        set { UserDefaults.standard.set(newValue, forKey: "gateway.robotId") }
    }

    /// The code to try at a gateway: the last one used, if it is still kept.
    static var current: DuckSetupCode? {
        currentRobotId.flatMap { try? shared.code(for: $0) }
    }

    func code(for robotId: String) throws -> DuckSetupCode? {
        KeychainSecret.load(service: service, account: robotId).flatMap { try? DuckSetupCode.parse($0) }
    }

    func robotIds() throws -> [String] {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll,
        ]
        var items: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &items) == errSecSuccess,
              let rows = items as? [[String: Any]] else { return [] }
        return rows.compactMap { $0[kSecAttrAccount as String] as? String }.sorted()
    }

    func save(_ code: DuckSetupCode) throws {
        KeychainSecret.save(code.storedText, service: service, account: code.robotId)
        Self.currentRobotId = code.robotId
    }

    func forget(robotId: String) throws {
        KeychainSecret.clear(service: service, account: robotId)
        if Self.currentRobotId == robotId { Self.currentRobotId = nil }
    }
}
