import Foundation

/// A Microduck's setup code: `md1:<robot id>:<64 hex characters>`.
///
/// Read off Pollen's code at pollen-robotics/microduck 7b56044: `robotd-params/src/label.rs` writes
/// it and `duckctl/src/setup_code.rs` reads it. Format 1 carries the robot's first name
/// (`duck-xxxx`, from its SoC serial, so a rename does not change it) and its 32-byte key. The QR on
/// a production duck is the label serial, a colon, then the code; a paste of either is accepted,
/// as duckctl accepts it.
///
/// THE KEY IS A BEARER SECRET. Anybody who has it can open the duck's camera and its Wi-Fi lane, so
/// this type never prints it: `description` and `debugDescription` name the duck and nothing else,
/// and the only way to the key is `key`, which the handshake reads.
public struct DuckSetupCode: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {

    /// The robot's first name, bound into the handshake's prologue.
    public let robotId: String
    /// The 32-byte key.
    public let key: Data

    public init(robotId: String, key: Data) throws {
        guard DuckSetupCode.validId(robotId) else { throw Problem.badId }
        guard key.count == 32 else { throw Problem.badKey }
        self.robotId = robotId
        self.key = key
    }

    public enum Problem: Error, Equatable, Sendable {
        case noPrefix
        case wrongShape
        case badId
        case badKey

        public var said: String {
            switch self {
            case .noPrefix: return Words.noPrefix
            case .wrongShape: return Words.wrongShape
            case .badId: return Words.badId
            case .badKey: return Words.badKey
            }
        }
    }

    /// Parse what was typed, pasted or scanned.
    public static func parse(_ text: String) throws -> DuckSetupCode {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let start = trimmed.range(of: "md1:") else { throw Problem.noPrefix }
        let fields = trimmed[start.upperBound...].split(separator: ":", omittingEmptySubsequences: false)
        guard fields.count == 2 else { throw Problem.wrongShape }
        let id = String(fields[0]), hex = String(fields[1])
        guard validId(id) else { throw Problem.badId }
        guard hex.count == 64, let key = Data(hexString: hex) else { throw Problem.badKey }
        return try DuckSetupCode(robotId: id, key: key)
    }

    /// The same bounds `duck-auth` puts on the id it binds: ASCII, 1 to 128 characters, no spaces.
    static func validId(_ id: String) -> Bool {
        !id.isEmpty && id.utf8.count <= 128 && id.allSatisfy { $0.isASCII && !$0.isWhitespace && $0 != ":" }
    }

    /// Back to `md1:<id>:<key>`, for the Keychain and nowhere else.
    public var storedText: String {
        "md1:\(robotId):" + key.map { String(format: "%02x", $0) }.joined()
    }

    public var description: String { "setup code for \(robotId)" }
    public var debugDescription: String { description }

    public enum Words {
        public static let heading = "Setup code"
        public static let placeholder = "md1:duck-xxxx:..."
        public static let footer =
            "The code on your duck's QR label, or the line `sudo robotctl system setup-code` prints "
          + "on the duck. Studio keeps it in this device's Keychain and uses it to prove to the duck's "
          + "gateway that you may connect. Anyone with the code can do the same, so do not share it."
        public static let save = "Save code"
        public static let forget = "Forget code"
        public static let scan = "Scan the QR label"
        public static func saved(_ id: String) -> String { "Code saved for \(id)." }
        public static let noPrefix = "A setup code starts with md1:."
        public static let wrongShape = "A setup code is md1:, the duck's id, a colon, then 64 hexadecimal characters."
        public static let badId = "The duck's id in that code is not one a duck could have printed."
        public static let badKey = "The key in that code must be 64 hexadecimal characters."
    }
}

/// Where setup codes are kept, keyed by robot id.
///
/// The app's store is the Keychain (device only, readable after first unlock, never synced). This
/// protocol exists so the rules around it run in `swift test` on Linux, where there is no Keychain.
public protocol DuckSetupCodeStore: AnyObject {
    func code(for robotId: String) throws -> DuckSetupCode?
    /// Every duck a code is kept for, so a screen can offer them without the keys.
    func robotIds() throws -> [String]
    func save(_ code: DuckSetupCode) throws
    func forget(robotId: String) throws
}

/// A store that keeps codes in memory: for tests, and for a device where the Keychain refused.
public final class InMemoryDuckSetupCodeStore: DuckSetupCodeStore, @unchecked Sendable {
    private var codes: [String: DuckSetupCode] = [:]
    private let lock = NSLock()

    public init() {}

    public func code(for robotId: String) throws -> DuckSetupCode? {
        lock.lock(); defer { lock.unlock() }
        return codes[robotId]
    }

    public func robotIds() throws -> [String] {
        lock.lock(); defer { lock.unlock() }
        return codes.keys.sorted()
    }

    public func save(_ code: DuckSetupCode) throws {
        lock.lock(); defer { lock.unlock() }
        codes[code.robotId] = code
    }

    public func forget(robotId: String) throws {
        lock.lock(); defer { lock.unlock() }
        codes[robotId] = nil
    }
}

extension Data {
    /// Exactly an even number of hex digits, or nil.
    init?(hexString: String) {
        let chars = Array(hexString.utf8)
        guard chars.count % 2 == 0 else { return nil }
        var out = Data(capacity: chars.count / 2)
        func nibble(_ c: UInt8) -> UInt8? {
            switch c {
            case UInt8(ascii: "0")...UInt8(ascii: "9"): return c - UInt8(ascii: "0")
            case UInt8(ascii: "a")...UInt8(ascii: "f"): return c - UInt8(ascii: "a") + 10
            case UInt8(ascii: "A")...UInt8(ascii: "F"): return c - UInt8(ascii: "A") + 10
            default: return nil
            }
        }
        var index = 0
        while index < chars.count {
            guard let high = nibble(chars[index]), let low = nibble(chars[index + 1]) else { return nil }
            out.append(high << 4 | low)
            index += 2
        }
        self = out
    }
}
