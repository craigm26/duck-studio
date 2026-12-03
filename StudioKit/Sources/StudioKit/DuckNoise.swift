import Foundation
import Crypto

/// The Noise handshake Pollen's `duck-gateway` admits a phone with, client side only.
///
/// WHAT IT IS, READ OFF POLLEN'S CODE (pollen-robotics/microduck 7b56044, `duck-auth/src/lib.rs`):
///
/// - pattern `Noise_NNpsk0_25519_ChaChaPoly_SHA256`: no static keys, an ephemeral X25519 key on
///   each side, and the robot's 32-byte setup-code key as the pre-shared key, mixed in first;
/// - prologue `microduck-ble-auth-v1:<robot id>`, so a code for one duck cannot open another;
/// - both handshake payloads empty; then a key confirmation each way, as the first transport
///   message: the phone sends `microduck client confirmed v1`, the robot answers
///   `microduck robot confirmed v1`. Nothing else may be sent until that answer has been opened.
///
/// ONLY THE INITIATOR. The responder is Pollen's, and the tests run against Pollen's: fixtures
/// made by `tools/gateway-harness` (which cross-checks `snow` against `duck-auth` before printing
/// them), and `scripts/gateway_interop.sh`, which starts the real `duck-gateway`. A Swift
/// responder here would only prove that this file agrees with itself.
///
/// The primitives are swift-crypto's (`Crypto`, already in the build through DuckKit): X25519,
/// ChaCha20-Poly1305 and SHA-256, with Noise's HMAC-based HKDF written out below because it is
/// not the same function as RFC 5869's.
public enum DuckNoise {

    public static let protocolName = "Noise_NNpsk0_25519_ChaChaPoly_SHA256"
    public static let clientConfirmation = Data("microduck client confirmed v1".utf8)
    public static let robotConfirmation = Data("microduck robot confirmed v1".utf8)
    /// snow's ceiling for one Noise message, and `duck-auth`'s.
    public static let maxMessage = 65_535
    static let tagLength = 16

    public static func prologue(robotId: String) -> Data {
        Data("microduck-ble-auth-v1:\(robotId)".utf8)
    }

    public enum Failure: Error, Equatable, Sendable {
        /// The robot's message did not decrypt: a different setup code or robot id, or a
        /// message damaged on the way. The two look identical by design.
        case notAuthenticated
        /// The robot's handshake message is the wrong length to be one.
        case malformed
        /// A message too large for one Noise frame.
        case tooLarge
        /// The robot's key confirmation was not the agreed sentence.
        case wrongConfirmation
        /// The session already failed once and was closed; nothing more goes through it.
        case closed
    }

    // MARK: - one direction of a session

    /// One key and its counter. Noise's CipherState.
    struct Cipher {
        var key: SymmetricKey?
        var nonce: UInt64 = 0

        /// 4 zero bytes and the counter, little-endian: Noise's ChaChaPoly nonce.
        private func nonceData() -> Data {
            var data = Data(count: 4)
            withUnsafeBytes(of: nonce.littleEndian) { data.append(contentsOf: $0) }
            return data
        }

        mutating func seal(_ plaintext: Data, ad: Data) throws -> Data {
            guard let key else { return plaintext }
            let box = try ChaChaPoly.seal(plaintext, using: key,
                                          nonce: try ChaChaPoly.Nonce(data: nonceData()),
                                          authenticating: ad)
            nonce += 1
            return box.ciphertext + box.tag
        }

        mutating func open(_ ciphertext: Data, ad: Data) throws -> Data {
            guard let key else { return ciphertext }
            guard ciphertext.count >= DuckNoise.tagLength else { throw Failure.notAuthenticated }
            let body = ciphertext.prefix(ciphertext.count - DuckNoise.tagLength)
            let tag = ciphertext.suffix(DuckNoise.tagLength)
            do {
                let box = try ChaChaPoly.SealedBox(nonce: try ChaChaPoly.Nonce(data: nonceData()),
                                                   ciphertext: body, tag: tag)
                let plain = try ChaChaPoly.open(box, using: key, authenticating: ad)
                nonce += 1
                return plain
            } catch {
                throw Failure.notAuthenticated
            }
        }
    }

    // MARK: - the symmetric state

    struct Symmetric {
        var ck: Data
        var h: Data
        var cipher = Cipher()

        init() {
            let name = Data(DuckNoise.protocolName.utf8)
            // Longer than 32 bytes, so the initial h is its hash rather than the name padded.
            h = name.count <= 32 ? name + Data(count: 32 - name.count) : Data(SHA256.hash(data: name))
            ck = h
        }

        mutating func mixHash(_ data: Data) {
            h = Data(SHA256.hash(data: h + data))
        }

        mutating func mixKey(_ ikm: Data) {
            let out = DuckNoise.hkdf(chainingKey: ck, ikm: ikm, outputs: 2)
            ck = out[0]
            cipher = Cipher(key: SymmetricKey(data: out[1]), nonce: 0)
        }

        mutating func mixKeyAndHash(_ ikm: Data) {
            let out = DuckNoise.hkdf(chainingKey: ck, ikm: ikm, outputs: 3)
            ck = out[0]
            mixHash(out[1])
            cipher = Cipher(key: SymmetricKey(data: out[2]), nonce: 0)
        }

        mutating func encryptAndHash(_ plaintext: Data) throws -> Data {
            let out = try cipher.seal(plaintext, ad: h)
            mixHash(out)
            return out
        }

        mutating func decryptAndHash(_ ciphertext: Data) throws -> Data {
            let out = try cipher.open(ciphertext, ad: h)
            mixHash(ciphertext)
            return out
        }

        /// The two transport keys: the first sends from the initiator.
        func split() -> (send: Cipher, receive: Cipher) {
            let out = DuckNoise.hkdf(chainingKey: ck, ikm: Data(), outputs: 2)
            return (Cipher(key: SymmetricKey(data: out[0])), Cipher(key: SymmetricKey(data: out[1])))
        }
    }

    /// Noise's HKDF: HMAC-SHA256 keyed by the chaining key, then chained outputs.
    static func hkdf(chainingKey: Data, ikm: Data, outputs: Int) -> [Data] {
        let temp = SymmetricKey(data: Data(HMAC<SHA256>.authenticationCode(for: ikm,
                                                                          using: SymmetricKey(data: chainingKey))))
        var result: [Data] = []
        var previous = Data()
        for index in 1...outputs {
            let block = Data(HMAC<SHA256>.authenticationCode(for: previous + Data([UInt8(index)]), using: temp))
            result.append(block)
            previous = block
        }
        return result
    }

    // MARK: - the handshake, as the phone runs it

    /// The phone's side, from the first message to an open session.
    ///
    /// Three steps, each consuming the one before so a step cannot be repeated:
    /// `begin` gives the first message; `respond(to:)` reads the robot's answer and gives the
    /// confirmation to send; `finish(with:)` reads the robot's confirmation and opens the session.
    public struct Initiator {
        private var symmetric: Symmetric
        private let ephemeral: Curve25519.KeyAgreement.PrivateKey

        /// - Parameter ephemeral: a fixed 32-byte private key, for replaying a recorded transcript
        ///   in a test. Every real connection leaves it nil and gets a fresh one.
        public static func begin(key: Data, robotId: String, ephemeral: Data? = nil) throws
            -> (Initiator, Data) {
            guard key.count == 32 else { throw Failure.malformed }
            var symmetric = Symmetric()
            symmetric.mixHash(prologue(robotId: robotId))
            let e: Curve25519.KeyAgreement.PrivateKey
            if let ephemeral {
                guard let fixed = try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: ephemeral)
                else { throw Failure.malformed }
                e = fixed
            } else {
                e = Curve25519.KeyAgreement.PrivateKey()
            }
            // -> psk, e
            symmetric.mixKeyAndHash(key)
            let publicKey = e.publicKey.rawRepresentation
            symmetric.mixHash(publicKey)
            symmetric.mixKey(publicKey)   // psk handshakes mix e into the key too
            let payload = try symmetric.encryptAndHash(Data())
            return (Initiator(symmetric: symmetric, ephemeral: e), publicKey + payload)
        }

        /// Read the robot's `e, ee` and produce the encrypted client confirmation.
        public func respond(to challenge: Data) throws -> (Confirming, Data) {
            guard challenge.count == 32 + DuckNoise.tagLength else { throw Failure.malformed }
            var symmetric = self.symmetric
            let remote = challenge.prefix(32)
            symmetric.mixHash(remote)
            symmetric.mixKey(remote)
            let theirs: Curve25519.KeyAgreement.PublicKey
            let shared: SharedSecret
            do {
                theirs = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: remote)
                shared = try ephemeral.sharedSecretFromKeyAgreement(with: theirs)
            } catch {
                throw Failure.notAuthenticated
            }
            symmetric.mixKey(shared.withUnsafeBytes { Data($0) })
            let payload = try symmetric.decryptAndHash(challenge.suffix(DuckNoise.tagLength))
            guard payload.isEmpty else { throw Failure.wrongConfirmation }
            var (send, receive) = symmetric.split()
            let confirmation = try send.seal(DuckNoise.clientConfirmation, ad: Data())
            return (Confirming(send: send, receive: receive), confirmation)
        }
    }

    /// Waiting for the robot to confirm it holds the same key.
    public struct Confirming {
        fileprivate var send: Cipher
        fileprivate var receive: Cipher

        public func finish(with ready: Data) throws -> Session {
            var receive = self.receive
            guard try receive.open(ready, ad: Data()) == DuckNoise.robotConfirmation else {
                throw Failure.wrongConfirmation
            }
            return Session(send: send, receive: receive)
        }
    }

    /// An authenticated, encrypted session with independent counters in each direction.
    ///
    /// A failure to open closes it for good, as `duck-auth`'s `Session` does: a replayed or
    /// altered message is not something to skip past.
    public struct Session {
        private var send: Cipher?
        private var receive: Cipher?

        fileprivate init(send: Cipher, receive: Cipher) {
            self.send = send
            self.receive = receive
        }

        public var isOpen: Bool { send != nil && receive != nil }

        public mutating func seal(_ plaintext: Data) throws -> Data {
            guard var cipher = send else { throw Failure.closed }
            guard plaintext.count <= DuckNoise.maxMessage - DuckNoise.tagLength else { throw Failure.tooLarge }
            do {
                let out = try cipher.seal(plaintext, ad: Data())
                send = cipher
                return out
            } catch {
                send = nil; receive = nil
                throw error
            }
        }

        public mutating func open(_ ciphertext: Data) throws -> Data {
            guard var cipher = receive else { throw Failure.closed }
            guard ciphertext.count <= DuckNoise.maxMessage else {
                send = nil; receive = nil
                throw Failure.tooLarge
            }
            do {
                let out = try cipher.open(ciphertext, ad: Data())
                receive = cipher
                return out
            } catch {
                send = nil; receive = nil
                throw error
            }
        }
    }
}
