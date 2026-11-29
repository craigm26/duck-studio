import Foundation
import StudioKit

/// URLSession speaking to Pollen's rendezvous for `RendezvousSession`.
///
/// THE STREAM IS CUT AT NEWLINES, NOT INTO LINES. `AsyncBytes.lines` drops
/// blank lines, and a blank line is how server-sent events end a frame, so
/// every frame would run into the next. Each chunk keeps its own newline and
/// `RendezvousLane.Framer` does the cutting.
struct URLSessionRendezvous: RendezvousHTTP {
    let session: URLSession

    func send(_ request: URLRequest) async throws -> (Int, Data) {
        let (data, response) = try await session.data(for: request)
        return ((response as? HTTPURLResponse)?.statusCode ?? 0, data)
    }

    func stream(_ request: URLRequest) async throws -> (Int, AsyncThrowingStream<String, Error>) {
        let (bytes, response) = try await session.bytes(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let text = AsyncThrowingStream<String, Error> { continuation in
            let reader = Task {
                do {
                    var line: [UInt8] = []
                    for try await byte in bytes {
                        line.append(byte)
                        if byte == UInt8(ascii: "\n") {
                            continuation.yield(String(decoding: line, as: UTF8.self))
                            line.removeAll(keepingCapacity: true)
                        }
                    }
                    if !line.isEmpty { continuation.yield(String(decoding: line, as: UTF8.self)) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in reader.cancel() }
        }
        return (status, text)
    }
}

/// One duck's map, over whichever connection reaches it: Bluetooth in the
/// room (the default) or Pollen's rendezvous from anywhere. Connect, poll,
/// explore, stick, export. The kit decides every word and every number.
@MainActor
final class RoomMapStore: ObservableObject {

    enum Link: Equatable {
        case idle, connecting, open
        case failed(String)
    }

    /// The duck's name, which also keys its stickers.
    let name: String
    @Published private(set) var link: Link = .idle
    @Published private(set) var status: RoomMap.Status?
    @Published private(set) var grid: RoomMap.Grid?
    @Published private(set) var exploring = false
    @Published private(set) var working = false
    @Published private(set) var events: [String] = []
    @Published private(set) var laneLog: [String] = []
    @Published private(set) var stickers: [RoomMap.Sticker] = []
    @Published var problem: String?
    /// True when this connection cannot read the map (Bluetooth today): the
    /// screen then says what the duck is doing and leaves the map on the duck.
    @Published private(set) var mapHidden = false

    private var session: DuckCaller?
    private var poller: Task<Void, Never>?
    private var samples: [RoomMap.Sample] = []
    private var lastStatusData: Data?
    private var lastGridData: Data?

    private static let version =
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    private static let build =
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"

    init(name: String) {
        self.name = name
        if let raw = UserDefaults.standard.data(forKey: RoomMap.stickerKey(duck: name)),
           let saved = try? JSONDecoder().decode([RoomMap.Sticker].self, from: raw) {
            stickers = saved
        }
    }

    var phase: RoomMap.Phase? {
        if mapHidden { return RoomMap.phase(mapHidden: exploring) }
        return status.map { RoomMap.Phase.from(status: $0, exploring: exploring) }
    }

    // MARK: - the session

    /// From anywhere: through Pollen's rendezvous, with the Hugging Face sign-in.
    func connectAnywhere(token: String, peerID: String) async {
        guard link != .connecting, link != .open else { return }
        link = .connecting
        problem = nil
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 90
        let fresh = RendezvousSession(token: token, peerID: peerID, version: Self.version,
                                      http: URLSessionRendezvous(session: URLSession(configuration: configuration)))
        do {
            try await fresh.start()
            await attach(fresh)
        } catch {
            link = .failed(Self.words(error))
            await fresh.stop()
        }
        laneLog = await fresh.log
    }

    /// Any connection that is already open: reads the switch, tries the map once.
    func attach(_ caller: DuckCaller) async {
        session = caller
        link = .connecting
        do {
            let mode = try RoomMap.decode(RoomMap.Mode.self,
                                          try await caller.call(RoomMap.Method.mode, params: nil, timeout: nil))
            exploring = mode.autonomous
            mapHidden = false
            link = .open
            await refresh(grid: true)
            startPolling()
        } catch {
            link = .failed(Self.words(error))
            session = nil
        }
        laneLog = await caller.log
    }

    func disconnect() async {
        poller?.cancel()
        poller = nil
        if let session { await session.stop() }
        session = nil
        if link == .open { link = .idle }
    }

    private func startPolling() {
        poller?.cancel()
        poller = Task { [weak self] in
            var tick = 0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: RoomMap.pollNanoseconds)
                guard !Task.isCancelled, let self else { return }
                tick += 1
                await self.refresh(grid: RoomMap.fetchesGrid(onTick: tick))
                if case .failed = self.link { return }
            }
        }
    }

    private func refresh(grid wantGrid: Bool) async {
        guard let session else { return }
        if mapHidden {
            // Only the switch can be read; a tag may have changed it.
            if let raw = try? await session.call(RoomMap.Method.mode, params: nil, timeout: nil),
               let mode = try? RoomMap.decode(RoomMap.Mode.self, raw) {
                exploring = mode.autonomous
            }
            laneLog = await session.log
            return
        }
        do {
            let raw = try await session.call(RoomMap.Method.status, params: nil, timeout: nil)
            let fresh = try RoomMap.decode(RoomMap.Status.self, raw)
            let changes = RoomMap.events(from: status, to: fresh)
            if changes.contains("map erased") { clearStickers() }
            events.append(contentsOf: changes)
            lastStatusData = raw
            samples.append(RoomMap.Sample(at: Date(), status: fresh))
            status = fresh
            if wantGrid {
                let rawGrid = try await session.call(RoomMap.Method.grid, params: RoomMap.gridParams(), timeout: nil)
                grid = try RoomMap.decode(RoomMap.Grid.self, rawGrid)
                lastGridData = rawGrid
            }
        } catch RendezvousLane.LaneError.overBudget {
            // The kit's own brake: skip this poll, the next one goes.
        } catch NearbyDuck.CallError.refused(let method, _, _) where method.hasPrefix("map.") {
            // This connection does not carry the map. The duck keeps it.
            mapHidden = true
            events.append("map not readable on this connection; it stays on the duck")
        } catch RendezvousLane.LaneError.callRefused(let method, _) where method.hasPrefix("map.") {
            mapHidden = true
            events.append("map not readable on this connection; it stays on the duck")
        } catch NearbyDuck.CallError.lost {
            link = .failed(NearbyDuck.CallError.lost.message)
            poller?.cancel()
        } catch let error as RendezvousLane.LaneError {
            switch error {
            case .ended, .peerGone, .signInAgain:
                link = .failed(error.message)
                poller?.cancel()
            default:
                problem = error.message
            }
        } catch {
            problem = Self.words(error)
        }
        laneLog = await session.log
    }

    // MARK: - what the buttons do

    func setExploring(_ on: Bool) async {
        guard let session, !working else { return }
        working = true
        defer { working = false }
        do {
            let answer = try await session.call(RoomMap.Method.autonomous, params: RoomMap.autonomousParams(on: on), timeout: nil)
            if let intent = try? RoomMap.decode(RoomMap.Intent.self, answer), !intent.accepted {
                problem = intent.reason ?? "Your duck said no."
                return
            }
            exploring = on
            events.append(on ? "explore on" : "explore off")
            problem = nil
            await refresh(grid: true)
        } catch {
            problem = Self.words(error)
        }
    }

    func wipe() async {
        guard let session, !working else { return }
        working = true
        defer { working = false }
        do {
            _ = try await session.call(RoomMap.Method.wipe, params: nil, timeout: nil)
            clearStickers()
            events.append("map erased from the app")
            await refresh(grid: true)
        } catch {
            problem = Self.words(error)
        }
    }

    // MARK: - stickers

    func place(_ kind: RoomMap.Sticker.Kind, at point: RoomMap.Point) {
        stickers = RoomMap.place(kind, at: point, in: stickers)
        saveStickers()
    }

    private func clearStickers() {
        stickers = []
        saveStickers()
    }

    private func saveStickers() {
        if let data = try? JSONEncoder().encode(stickers) {
            UserDefaults.standard.set(data, forKey: RoomMap.stickerKey(duck: name))
        }
    }

    // MARK: - export

    /// A zip of the session for whoever is studying it.
    func exportZip() throws -> URL {
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("microduck-map-\(stamp)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let files = RoomMap.exportFiles(lastStatus: lastStatusData, lastGrid: lastGridData, grid: grid,
                                        samples: samples, events: events + ["", "lane log:"] + laneLog,
                                        duck: name, appVersion: "\(Self.version) (\(Self.build))",
                                        at: Date())
        for (name, data) in files { try data.write(to: folder.appendingPathComponent(name)) }
        let zip = FileManager.default.temporaryDirectory.appendingPathComponent("microduck-map-\(stamp).zip")
        try? FileManager.default.removeItem(at: zip)
        var coordinationError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(readingItemAt: folder, options: .forUploading,
                                       error: &coordinationError) { zipped in
            do { try FileManager.default.copyItem(at: zipped, to: zip) } catch { copyError = error }
        }
        if let error = coordinationError ?? copyError { throw error }
        return zip
    }

    private static func words(_ error: Error) -> String {
        (error as? RendezvousLane.LaneError)?.message
            ?? (error as? NearbyDuck.CallError)?.message
            ?? error.localizedDescription
    }
}
