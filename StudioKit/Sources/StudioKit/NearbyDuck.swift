import Foundation

/// Anything that can put one JSON-RPC call to a duck and hand back its result:
/// Bluetooth in the room (`NearbyDuck`), or Pollen's rendezvous from anywhere
/// (`RendezvousSession`). The map screen holds either without asking which.
public protocol DuckCaller: Sendable {
    func call(_ method: String, params: Data?, timeout: TimeInterval?) async throws -> Data
    func stop() async
    var log: [String] { get async }
}

extension RendezvousSession: DuckCaller {}

/// Explore my room over Bluetooth: no account, no internet, nothing leaves the room.
///
/// THE DEFAULT, BECAUSE A CHILD'S ROOM IS NOT CLOUD DATA. Bluetooth reaches the
/// duck directly through Pollen's `btd`, which routes `robot.autonomous` and
/// `robot.mode` (btd/src/route.rs at microduck 56424ef). The map calls are
/// refused there today ("a phone asking where its duck is will be a reason to
/// forward `map.status`; not yet one anybody has"), so over Bluetooth the duck
/// explores and keeps its map to itself. The screen asks for the map anyway on
/// every connection: the day a release routes it, it appears, with no app
/// update.
///
/// PAIRING IS POLLEN'S DESIGN, UNCHANGED (`app-path-design.md` §5): a
/// just-works bond, then `system.authenticate` with the duck's six-digit code,
/// a string, three tries per connection. The factory code is `000000` and is
/// tried first, so a duck nobody has changed connects with no typing.
public enum NearbyDuck {

    // MARK: - the wire

    /// One request, framed: sorted keys, newline-terminated. `params` is a JSON
    /// object already encoded; nil leaves the member out, as JSON-RPC allows.
    public static func request(method: String, params: Data?, id: Int) -> Data {
        var body: [String: Any] = ["jsonrpc": "2.0", "id": id, "method": method]
        if let params, let object = try? JSONSerialization.jsonObject(with: params) { body["params"] = object }
        var data = (try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])) ?? Data()
        data.append(0x0A)
        return data
    }

    /// One line off the pipe, sorted.
    public enum Line: Equatable {
        /// The `result` of call `id`, re-encoded as JSON (`null` as the bytes `null`).
        case answer(id: Int, result: Data)
        case refusal(id: Int, code: Int, message: String)
        /// A notification, or a line with no id: not an answer to anything.
        case other
    }

    public static func line(_ data: Data) -> Line {
        guard let top = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let id = top["id"] as? Int else { return .other }
        if let error = top["error"] as? [String: Any] {
            return .refusal(id: id, code: error["code"] as? Int ?? 0,
                            message: error["message"] as? String ?? "no reason given")
        }
        let result = top["result"] ?? NSNull()
        let bytes = (try? JSONSerialization.data(withJSONObject: result, options: [.fragmentsAllowed, .sortedKeys]))
            ?? Data("null".utf8)
        return .answer(id: id, result: bytes)
    }

    /// `system.authenticate`'s answer (duck-ipc-proto `AuthenticateResult`).
    public struct Authenticated: Codable, Equatable, Sendable {
        public var authenticated: Bool
        public var attemptsRemaining: Int
        enum CodingKeys: String, CodingKey { case authenticated, attemptsRemaining = "attempts_remaining" }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            authenticated = try c.decodeIfPresent(Bool.self, forKey: .authenticated) ?? false
            attemptsRemaining = try c.decodeIfPresent(Int.self, forKey: .attemptsRemaining) ?? 0
        }
    }

    public static let factoryCode = "000000"

    /// A code is six digits, kept as typed: `042042` is not `42042`.
    public static func isCode(_ text: String) -> Bool {
        text.count == 6 && text.allSatisfy { $0.isASCII && $0.isNumber }
    }

    public static func authenticateParams(code: String) -> Data {
        (try? JSONSerialization.data(withJSONObject: ["pin": code], options: [.sortedKeys])) ?? Data()
    }

    /// Keychain account for a duck's code, by its Bluetooth identifier.
    public static func codeAccount(peripheral: UUID) -> String { "nearby-duck-code.\(peripheral.uuidString)" }
    public static let rememberedKey = "nearby-duck.remembered"

    public enum CallError: Error, Equatable {
        case notConnected
        case noAnswer(String)
        case refused(method: String, code: Int, message: String)
        case lost

        public var message: String {
            switch self {
            case .notConnected: return "Not connected to your duck."
            case .noAnswer(let method): return "Your duck did not answer \(method) in time."
            case .refused(let method, _, let message): return "Your duck refused \(method): \(message)"
            case .lost: return "The Bluetooth link to your duck dropped."
            }
        }
    }

    /// Calls are answered in a second or two; a whole map at 10 cm is about a
    /// dozen 512-byte notifications on an iPhone (`app-path-design.md` §3.6).
    public static let callTimeout: TimeInterval = 8
    /// The version read can hang forever on a link that wanted encryption
    /// (`app-path-design.md` §5.5). It is not waited on past this.
    public static let readTimeout: TimeInterval = 4
    public static let scanSeconds: TimeInterval = 12

    // MARK: - what a child and a grown-up see

    public enum Stage: Equatable, Sendable {
        case bluetoothOff
        case bluetoothNotAllowed
        case looking
        case choose
        case connecting
        case needCode(triesLeft: Int?)
        case connected
        case notFound
        case failed(String)
    }

    public static func words(_ stage: Stage) -> RoomMap.Words {
        switch stage {
        case .bluetoothOff:
            return .init(big: "Bluetooth is off",
                         small: "Ask a grown-up to turn on Bluetooth in Settings.", symbol: "antenna.radiowaves.left.and.right.slash")
        case .bluetoothNotAllowed:
            return .init(big: "This app cannot use Bluetooth",
                         small: "A grown-up can allow it in Settings, under Microduck Studio.", symbol: "antenna.radiowaves.left.and.right.slash")
        case .looking:
            return .init(big: "Looking for your duck",
                         small: "Turn your duck on and hold the phone close to it.", symbol: "dot.radiowaves.left.and.right")
        case .choose:
            return .init(big: "Which duck is yours?",
                         small: "Tap your duck's name.", symbol: "bird")
        case .connecting:
            return .init(big: "Saying hello",
                         small: "Your duck and this phone are getting to know each other.", symbol: "hand.wave")
        case .needCode(let tries):
            let left = tries.map { $0 == 1 ? " One try left." : " \($0) tries left." } ?? ""
            return .init(big: "Your duck has a secret code",
                         small: "A grown-up can type the duck's 6-number code here.\(left)", symbol: "lock")
        case .connected:
            return .init(big: "Connected", small: "Your duck is listening.", symbol: "checkmark.circle")
        case .notFound:
            return .init(big: "No duck nearby",
                         small: "Is your duck switched on? Bring the phone closer and try again.", symbol: "questionmark.circle")
        case .failed:
            return .init(big: "That did not work",
                         small: "Switch your duck off and on, then try again.", symbol: "exclamationmark.triangle")
        }
    }

    public static let tryAgain = "Try again"
    public static let codeField = "6-number code"
    public static let codeButton = "Use this code"
}

// MARK: - the two ways to reach the duck

extension RoomMap {

    /// How this screen reaches the duck, and what that means for a family's data.
    public enum Route: String, CaseIterable, Sendable {
        case nearby, anywhere

        public var title: String {
            switch self {
            case .nearby: return "Nearby"
            case .anywhere: return "From anywhere"
            }
        }

        /// One plain sentence a parent can check: where the data goes.
        public var dataLine: String {
            switch self {
            case .nearby:
                return "Bluetooth only. No account, no internet, and nothing leaves the room. Your "
                     + "duck keeps its map on the duck."
            case .anywhere:
                return "Needs a Hugging Face account for you and your duck. The map of your room and "
                     + "where your duck is go through Pollen Robotics' server on Hugging Face to "
                     + "reach this phone. Stickers stay on this phone."
            }
        }
    }

    /// When the map cannot be read on this connection, the screen still says
    /// what the duck is doing, from `robot.mode`.
    public static func phase(mapHidden exploring: Bool) -> Phase {
        exploring ? .exploringMapOnDuck : .restingMapOnDuck
    }

    public static let mapOnDuck =
        "Your duck keeps its map on the duck. This phone shows it when your duck's software lets "
      + "Bluetooth share it."
    public static let grownUpsAnywhere = "For grown-ups: see the map from anywhere"
}
