import Foundation
import CoreBluetooth
import StudioKit

/// Explore my room's Bluetooth link: find the duck in the room, pair the way
/// Pollen's `btd` asks, and carry JSON-RPC calls. No account, no internet.
///
/// POLLEN'S MEASURED ADVICE, FOLLOWED (`app-path-design.md` §3.3, §3.6, §5.5):
/// scan with NO service filter, because a bonded duck often advertises an empty
/// service list and a filtered scan then never reports it; remember the
/// peripheral after the first connection and retrieve it by identifier; do not
/// wait on the version read, which can hang forever on a link that wanted
/// encryption; write NDJSON in chunks of the negotiated size.
///
/// The bytes and the words are `NearbyDuck`'s and `DuckLink`'s. This owns the radio.
@MainActor
final class NearbyDuckLink: NSObject, ObservableObject, DuckCaller {

    struct Found: Identifiable {
        let id: UUID
        let name: String
        let peripheral: CBPeripheral
    }

    @Published private(set) var stage: NearbyDuck.Stage = .looking
    @Published private(set) var found: [Found] = []
    @Published private(set) var duckName = "your duck"
    @Published private(set) var lines: [String] = []

    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var pipe: CBCharacteristic?
    private var subscribed = false
    private var reassembler = DuckLink.Reassembler()
    private var nextID = 1
    private var pending: [Int: (method: String, wait: CheckedContinuation<Data, Error>)] = [:]
    private var scanTimer: Task<Void, Never>?
    private var readTimer: Task<Void, Never>?
    private var pendingCode: String?

    private static let keychain = "com.duckstudio.nearby-duck"

    var log: [String] { lines }

    private func note(_ line: String) {
        lines.append(line)
        if lines.count > 200 { lines.removeFirst(lines.count - 200) }
    }

    // MARK: - finding the duck

    func start() {
        found = []
        stage = .looking
        if let central {
            centralManagerDidUpdateState(central)
        } else {
            central = CBCentralManager(delegate: self, queue: .main)
        }
    }

    private func remembered() -> [UUID] {
        (UserDefaults.standard.stringArray(forKey: NearbyDuck.rememberedKey) ?? []).compactMap(UUID.init(uuidString:))
    }

    private func remember(_ id: UUID) {
        var ids = UserDefaults.standard.stringArray(forKey: NearbyDuck.rememberedKey) ?? []
        if !ids.contains(id.uuidString) { ids.append(id.uuidString) }
        UserDefaults.standard.set(ids, forKey: NearbyDuck.rememberedKey)
    }

    private func scan() {
        guard let central else { return }
        stage = .looking
        note("scanning, no filter")
        central.scanForPeripherals(withServices: nil, options: nil)
        scanTimer?.cancel()
        scanTimer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(NearbyDuck.scanSeconds * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            self.central?.stopScan()
            if case .looking = self.stage { self.stage = self.found.isEmpty ? .notFound : .choose }
        }
    }

    func connect(_ duck: Found) {
        scanTimer?.cancel()
        central?.stopScan()
        duckName = duck.name
        stage = .connecting
        peripheral = duck.peripheral
        duck.peripheral.delegate = self
        subscribed = false
        pipe = nil
        reassembler = DuckLink.Reassembler()
        note("connecting to \(duck.name)")
        central?.connect(duck.peripheral, options: nil)
    }

    // MARK: - the code

    /// A grown-up typed the duck's code. Tried on this connection if it is
    /// still open, otherwise on a fresh one.
    func use(code: String) {
        guard NearbyDuck.isCode(code) else { return }
        pendingCode = code
        if subscribed, peripheral?.state == .connected {
            Task { await authenticate(with: code) }
        } else if let peripheral {
            connect(Found(id: peripheral.identifier, name: duckName, peripheral: peripheral))
        }
    }

    private func savedCode(for id: UUID) -> String? {
        KeychainSecret.load(service: Self.keychain, account: NearbyDuck.codeAccount(peripheral: id))
    }

    private func authenticate(with code: String) async {
        guard let peripheral else { return }
        do {
            let raw = try await send("system.authenticate", params: NearbyDuck.authenticateParams(code: code),
                                     timeout: NearbyDuck.callTimeout)
            let answer = try RoomMap.decode(NearbyDuck.Authenticated.self, raw)
            if answer.authenticated {
                KeychainSecret.save(code, service: Self.keychain,
                                    account: NearbyDuck.codeAccount(peripheral: peripheral.identifier))
                remember(peripheral.identifier)
                pendingCode = nil
                stage = .connected
                note("connected")
            } else {
                note("code refused, \(answer.attemptsRemaining) left")
                stage = .needCode(triesLeft: answer.attemptsRemaining)
            }
        } catch {
            stage = .failed((error as? NearbyDuck.CallError)?.message ?? error.localizedDescription)
        }
    }

    // MARK: - calls

    func call(_ method: String, params: Data?, timeout: TimeInterval?) async throws -> Data {
        guard stage == .connected else { throw NearbyDuck.CallError.notConnected }
        return try await send(method, params: params, timeout: timeout ?? NearbyDuck.callTimeout)
    }

    private func send(_ method: String, params: Data?, timeout: TimeInterval) async throws -> Data {
        guard let peripheral, let pipe, peripheral.state == .connected else { throw NearbyDuck.CallError.notConnected }
        let id = nextID
        nextID += 1
        note("→ \(method)")
        let line = NearbyDuck.request(method: method, params: params, id: id)
        let size = peripheral.maximumWriteValueLength(for: .withResponse)
        let timer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
            self?.timedOut(id)
        }
        defer { timer.cancel() }
        return try await withCheckedThrowingContinuation { wait in
            pending[id] = (method, wait)
            for chunk in DuckLink.chunks(line, mtu: size) {
                peripheral.writeValue(chunk, for: pipe, type: .withResponse)
            }
        }
    }

    private func timedOut(_ id: Int) {
        guard let waiting = pending.removeValue(forKey: id) else { return }
        note("✕ \(waiting.method): no answer")
        waiting.wait.resume(throwing: NearbyDuck.CallError.noAnswer(waiting.method))
    }

    private func failAll(_ error: Error) {
        let waiting = pending
        pending = [:]
        for (_, call) in waiting { call.wait.resume(throwing: error) }
    }

    func stop() async {
        scanTimer?.cancel()
        readTimer?.cancel()
        central?.stopScan()
        if let peripheral { central?.cancelPeripheralConnection(peripheral) }
        failAll(NearbyDuck.CallError.lost)
    }

    private func subscribe() {
        guard let peripheral, let pipe, !subscribed else { return }
        readTimer?.cancel()
        peripheral.setNotifyValue(true, for: pipe)
    }
}

// MARK: - CoreBluetooth

extension NearbyDuckLink: CBCentralManagerDelegate, CBPeripheralDelegate {

    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        MainActor.assumeIsolated {
            switch central.state {
            case .poweredOn:
                let known = central.retrievePeripherals(withIdentifiers: remembered())
                if let first = known.first {
                    note("remembered duck")
                    connect(Found(id: first.identifier, name: first.name ?? "your duck", peripheral: first))
                } else {
                    scan()
                }
            case .poweredOff: stage = .bluetoothOff
            case .unauthorized, .unsupported: stage = .bluetoothNotAllowed
            default: break
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                                    advertisementData: [String: Any], rssi RSSI: NSNumber) {
        MainActor.assumeIsolated {
            let services = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
            let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name ?? ""
            let ours = services.contains(CBUUID(string: DuckLink.serviceUUID)) || DuckLink.looksLikeADuck(name)
            guard ours, !found.contains(where: { $0.id == peripheral.identifier }) else { return }
            found.append(Found(id: peripheral.identifier, name: name.isEmpty ? "Microduck" : name, peripheral: peripheral))
            note("found \(name)")
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        MainActor.assumeIsolated {
            note("connected to the radio")
            peripheral.discoverServices([CBUUID(string: DuckLink.serviceUUID)])
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated {
            stage = .failed(error?.localizedDescription ?? "could not connect")
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated {
            note("disconnected")
            subscribed = false
            failAll(NearbyDuck.CallError.lost)
            if case .needCode = stage { return }
            if stage == .connected || stage == .connecting { stage = .failed(NearbyDuck.CallError.lost.message) }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        MainActor.assumeIsolated {
            guard let service = peripheral.services?.first(where: { $0.uuid == CBUUID(string: DuckLink.serviceUUID) }) else {
                stage = .failed("this is not a Microduck")
                return
            }
            peripheral.discoverCharacteristics([CBUUID(string: DuckLink.rpcUUID)], for: service)
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        MainActor.assumeIsolated {
            guard let rpc = service.characteristics?.first(where: { $0.uuid == CBUUID(string: DuckLink.rpcUUID) }) else {
                stage = .failed("this duck has no pipe to talk on")
                return
            }
            pipe = rpc
            // The read is what makes a phone bond. It may never answer (§5.5),
            // so subscribing goes ahead after a short wait either way.
            peripheral.readValue(for: rpc)
            readTimer = Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(NearbyDuck.readTimeout * 1_000_000_000))
                guard !Task.isCancelled else { return }
                self?.note("version read: no answer, going on")
                self?.subscribe()
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        MainActor.assumeIsolated {
            guard characteristic.isNotifying else {
                stage = .failed(error?.localizedDescription ?? "the duck would not send answers")
                return
            }
            subscribed = true
            note("subscribed")
            let code = pendingCode ?? savedCode(for: peripheral.identifier) ?? NearbyDuck.factoryCode
            Task { await authenticate(with: code) }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        MainActor.assumeIsolated {
            guard let value = characteristic.value else { return }
            if !subscribed {
                // The one-byte version read.
                note("API version \(DuckLink.apiVersion(fromRead: value).map(String.init) ?? "?")")
                subscribe()
                return
            }
            do {
                for line in try reassembler.feed(value) {
                    switch NearbyDuck.line(line) {
                    case .answer(let id, let result):
                        guard let waiting = pending.removeValue(forKey: id) else { continue }
                        note("← \(waiting.method)")
                        waiting.wait.resume(returning: result)
                    case .refusal(let id, let code, let message):
                        guard let waiting = pending.removeValue(forKey: id) else { continue }
                        note("← \(waiting.method) refused: \(message)")
                        waiting.wait.resume(throwing: NearbyDuck.CallError.refused(method: waiting.method, code: code, message: message))
                    case .other:
                        continue
                    }
                }
            } catch {
                note("unreadable bytes from the duck")
                reassembler = DuckLink.Reassembler()
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let error else { return }
        MainActor.assumeIsolated { note("write failed: \(error.localizedDescription)") }
    }
}
