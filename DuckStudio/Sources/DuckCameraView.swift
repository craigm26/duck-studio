import SwiftUI
import ImageIO
import StudioKit

/// The duck's head camera, read a few times a second from the robot's own `/frame`.
///
/// THE SECURE GATEWAY FIRST (2026-12). Since daemon 0.19 `/frame` is on the duck's loopback and
/// only `duck-gateway` is on the network. So `start` tries the gateway's media door (9443) first
/// with the saved setup code: if the duck answers there, its camera is live video only, and the
/// pictures come from the session `BridgeLink` holds once the duck is connected (`LiveVideoHost`).
/// Only a duck that refuses 9443 (an older daemon,
/// or Pollen's simulator) gets the old `/frame` stills, and the card says which path it used.
///
/// See `DuckCamera` for the stills. Works the same against a robot on the floor
/// and a duck in Pollen's simulator: only the address differs. Decoded with ImageIO so the same
/// file draws on iOS and macOS.
@MainActor
final class DuckCameraFeed: ObservableObject {
    @Published private(set) var picture: CGImage?
    @Published private(set) var problem: String?
    @Published private(set) var fps: Double = 0
    @Published private(set) var running = false
    /// Which way the camera was reached, or nil before `start` decided.
    @Published private(set) var path: DuckGateway.Path?
    /// Read Duck Cards in each picture. Off by default: the finder costs a pass over every frame.
    @Published var readCards = false {
        didSet { if !readCards { cards = nil; reading = nil; watcher = DuckCards.Watcher() } }
    }
    /// What the camera sees, in `DuckCards.Words`.
    @Published private(set) var cards: String?
    /// The reading behind `cards`, so a row on the table can be held still and used.
    @Published private(set) var reading: DuckCards.Reading?
    /// The last card or row held still long enough to act on (`DuckCards.Watcher`).
    @Published private(set) var cardEvent: DuckCards.Watcher.Event?

    /// Keep the last few pictures as small JPEGs for Dream-1 (`DreamRunModel`). Off unless a run asks;
    /// each run starts an empty window, as Dream Labs' client does per episode.
    var keepsDreamFrames = false {
        didSet { dreamFrames.clear() }
    }
    private var dreamFrames = DreamFrameWindow()

    /// The head camera's newest frames for Dream-1, one per 0.2 s, oldest first.
    func dreamWindow() -> [String] { dreamFrames.frames }

    /// How long since the camera last delivered a picture to the window, or nil before the first.
    func dreamPictureAge() -> TimeInterval? {
        dreamFrames.lastTick.map { ProcessInfo.processInfo.systemUptime - $0 }
    }

    /// While a phone driver steers: its colour around the cut picture, or nil for Dream-1's framing.
    private var driverFill: (red: Double, green: Double, blue: Double)?
    /// How often a still is asked for.
    private var askEvery = DuckCamera.interval

    /// A phone driver is about to steer. Its pictures are cut to the drawn stage's framing
    /// (`BallWalk.Framing`), and stills are asked for at the rate it learned from, so its two
    /// pictures are as far apart as in training. The window starts empty.
    func beginDriverPictures(fill: (red: Double, green: Double, blue: Double)) {
        driverFill = fill
        askEvery = DriverTrial.cameraPeriod
        keepsDreamFrames = true
    }

    func endDriverPictures() {
        keepsDreamFrames = false
        driverFill = nil
        askEvery = DuckCamera.interval
    }

    private var task: Task<Void, Never>?
    private var finder: DuckCards.Finder?
    private var watcher = DuckCards.Watcher()
    private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = DuckCamera.timeout
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: c)
    }()

    /// `robot` is the app's link: when it has a live session with this duck, its video is the picture.
    func start(_ address: DuckCamera.Address, robot: BridgeLink? = nil) {
        stop()
        if let robot, robot.live != nil, robot.host == address.host {
            running = true
            problem = nil
            path = .gateway(.media)
            watch(robot.liveHost)
            return
        }
        guard let url = address.frameURL else { problem = DuckCamera.Words.notAnAddress; return }
        running = true
        problem = nil
        path = nil
        task = Task { [weak self] in
            if let secure = await Self.tryGateway(host: address.host) {
                guard let self, !Task.isCancelled else { return }
                self.path = .gateway(.media)
                self.problem = secure
                return
            }
            if Task.isCancelled { return }
            self?.path = .direct
            var stamps: [Date] = []
            while !Task.isCancelled {
                let began = Date()
                let next: (CGImage?, String?)
                guard let session = self?.session else { return }
                do {
                    let (data, response) = try await session.data(from: url)
                    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                    switch DuckCamera.read(status: status, body: data) {
                    case .picture(let png):
                        next = (Self.decode(png), nil)
                    case .notCapturing(let said):
                        next = (nil, said)
                    case .notACamera(let code):
                        next = (nil, DuckCamera.Words.notACamera(code))
                    }
                } catch {
                    if Task.isCancelled { return }
                    next = (nil, DuckCamera.Words.unreachable(address.said))
                }
                guard let self else { return }
                if let image = next.0 {
                    self.take(image)
                    stamps.append(Date())
                    stamps = stamps.filter { Date().timeIntervalSince($0) < 3 }
                    self.fps = Double(stamps.count) / 3
                } else {
                    self.problem = next.1
                    self.fps = 0
                }
                let spent = Date().timeIntervalSince(began)
                // A camera that is not there is asked again every two seconds, not four times one.
                let wait = next.0 == nil ? 2.0 : max(self.askEvery - spent, 0.02)
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            }
        }
    }

    /// One new picture, from either path.
    private func take(_ image: CGImage) {
        picture = image
        problem = nil
        if readCards { read(image) }
        if keepsDreamFrames,
           let jpeg = driverFill.map({ Self.driverJPEG(image, fill: $0) }) ?? Self.dreamJPEG(image) {
            dreamFrames.add(jpeg, at: ProcessInfo.processInfo.systemUptime)
        }
    }

    /// How long without a new picture before the last one is taken down. Somebody steering by a
    /// frozen picture is steering blind.
    private static let stall: TimeInterval = 3

    /// The live session's pictures, taken no faster than the stills are asked for.
    private func watch(_ host: LiveVideoHost) {
        var stamps: [Date] = []
        var last = Date()
        let pictures = host.pictures()
        let clock = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard let self, !Task.isCancelled else { return }
                if Date().timeIntervalSince(last) > Self.stall {
                    self.picture = nil
                    self.fps = 0
                    self.problem = DuckLiveVideo.Words.stalled
                }
            }
        }
        task = Task { [weak self] in
            await withTaskCancellationHandler {
                for await image in pictures {
                    guard let self, !Task.isCancelled else { break }
                    let now = Date()
                    let period = self.driverFill == nil ? 0 : self.askEvery
                    if now.timeIntervalSince(last) < period - 0.02, !stamps.isEmpty { continue }
                    last = now
                    self.take(image)
                    stamps = (stamps + [now]).filter { now.timeIntervalSince($0) < 3 }
                    self.fps = Double(stamps.count) / 3
                }
            } onCancel: { clock.cancel() }
            clock.cancel()
            guard let self, !Task.isCancelled else { return }
            self.picture = nil
            self.fps = 0
            self.problem = DuckLiveVideo.Words.connectionFailed
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        running = false
        fps = 0
        path = nil
    }

    /// Try the duck's secure gateway. Nil when the duck refuses its media port (no gateway: use
    /// `/frame`); otherwise the sentence to show, which never falls back to the old path.
    nonisolated static func tryGateway(host: String) async -> String? {
        let stream: GatewayStream
        do { stream = try await GatewayStream.connect(host: host, port: DuckGateway.mediaPort, timeout: 3) }
        catch { return nil }
        guard let code = KeychainDuckSetupCodeStore.current else {
            stream.close()
            return DuckGateway.Words.needsCode
        }
        do {
            let tunnel = try await DuckGatewayTunnel.open(over: stream, door: .media, code: code)
            let signaller = try await DuckGatewaySignaller.open(tunnel)
            var producer: DuckSignalling.Producer?
            for _ in 0..<4 {
                guard let message = try await signaller.next() else { break }
                if case .welcome = message { try await signaller.send(DuckSignalling.list()) }
                if case .producers(let list) = message { producer = list.first; break }
            }
            await signaller.close()
            let answered = DuckGateway.Words.cameraAnswered(name: producer?.name, release: producer?.release)
            return answered + " " + DuckLiveVideo.Words.connectForVideo
        } catch let failure as DuckGateway.Failure {
            return failure.said
        } catch {
            return DuckGateway.Words.closed
        }
    }

    /// The cards in one picture. StudioKit reads; this only hands it the picture and keeps the
    /// answer (`DuckCards`: the same rules as the duck's own reader, held to one set of vectors).
    ///
    /// WITH THE CLASS'S DECK, NOT THE STARTER: a Your card means what the class saved for it, in
    /// the deck file `DuckCardsStore` keeps.
    private func read(_ image: CGImage) {
        guard let deck = DuckCardsStore.shared.deck, let grey = DuckCards.grey(image) else { return }
        let finder = self.finder ?? DuckCards.Finder()
        self.finder = finder
        let found = finder.find(grey: grey.bytes, width: grey.width, height: grey.height)
        let reading = DuckCards.reading(found, deck: deck)
        self.reading = reading
        cards = DuckCards.Words.sees(reading)
        if let event = watcher.feed(reading.program, at: Date().timeIntervalSinceReferenceDate) {
            cardEvent = event
        }
    }

    /// One picture as Dream-1 is sent it: faces blurred (`DreamFaceBlur`), 320 by 176, JPEG, base64.
    /// The size Dream Labs says uploads fastest. Nil, and the frame is not sent, if blurring failed.
    nonisolated static func dreamJPEG(_ image: CGImage) -> String? {
        guard let image = DreamFaceBlur.scrubbed(image) else { return nil }
        let width = 320, height = 176
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return encoded(context)
    }

    /// One picture as a phone driver is shown it: faces blurred as for Dream-1, then cut to the drawn
    /// stage's framing by the kit, on `fill`. Never stretched: see `BallWalk.Framing`.
    nonisolated static func driverJPEG(_ image: CGImage, fill: (red: Double, green: Double, blue: Double)) -> String? {
        guard let image = DreamFaceBlur.scrubbed(image) else { return nil }
        let plan = BallWalk.Framing.real(width: image.width, height: image.height)
        let source = CGRect(x: plan.source.x, y: plan.source.y, width: plan.source.width, height: plan.source.height)
        let target = CGRect(x: plan.target.x, y: plan.target.y, width: plan.target.width, height: plan.target.height)
        guard let cut = image.cropping(to: source),
              let context = CGContext(data: nil, width: DriverPrep.pictureWidth, height: DriverPrep.pictureHeight,
                                      bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.setFillColor(red: fill.red, green: fill.green, blue: fill.blue, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: DriverPrep.pictureWidth, height: DriverPrep.pictureHeight))
        context.interpolationQuality = .medium
        context.draw(cut, in: target)
        return encoded(context)
    }

    /// A drawn picture as the JPEG both of those send, base64.
    private nonisolated static func encoded(_ context: CGContext) -> String? {
        guard let small = context.makeImage() else { return nil }
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out, "public.jpeg" as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, small,
                                   [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return (out as Data).base64EncodedString()
    }

    nonisolated static func decode(_ png: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(png as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }
}

/// A camera card: the address, the picture, and the robot's own live-video page one tap away.
///
/// AND THE CARDS IN THE PICTURE, WHEN IT IS READING THEM. A row or a card the camera reads can be
/// held still and opened in the plan editor, a row can be saved as a Your card, and the class deck
/// the cards are read with is one tap away (`DuckCardsSheet`).
struct DuckCameraCard: View {
    /// Typed or remembered address; seeded from the bridge's host when there is one.
    @Binding var address: String
    /// The link to a real duck, handed to the plan editor so a row read here can run on it.
    var robot: BridgeLink? = nil
    /// The models chosen in Settings, handed to the plan editor.
    var models: EndpointStore? = nil
    /// Hands the duck over from the sticks before a plan drives it.
    var stopDriving: (() async -> Void)? = nil
    @StateObject private var feed = DuckCameraFeed()
    @StateObject private var dreamModel = DreamRunModel()
    @StateObject private var dreamRecorder = DreamRecorder()
    /// What the card has opened: cards held still, or the class deck.
    @State private var opened: DuckCardsOpening?

    private var parsed: DuckCamera.Address? { DuckCamera.Address(address) }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spacing(.tight)) {
            if let picture = feed.picture, feed.running {
                Image(decorative: picture, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: 360)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(alignment: .bottomTrailing) {
                        Text(DuckCamera.Words.rate(feed.fps))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(Theme.textPrimary)
                            .padding(.horizontal, 6).padding(.vertical, 3)
                            .background(Theme.surfacePrimary, in: Capsule())
                            .padding(6)
                    }
                    .accessibilityLabel(Text(DuckCamera.Words.pictureLabel))
            }
            if feed.running {
                Toggle(DuckCards.Words.toggle, isOn: $feed.readCards)
                    .font(.footnote)
                    .tint(Theme.actionInk)
                if feed.readCards, let line = feed.cards {
                    Text(line)
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if feed.readCards { cardButtons }
                if let robot, robot.isConnected {
                    DreamPanel(peer: robot.peer, source: feed,
                               bridgeAnswersDream: robot.greeting?.answersDream == true,
                               stopDriving: stopDriving, model: dreamModel, recorder: dreamRecorder,
                               hasPicture: feed.picture != nil)
                }
            }
            TextField(DuckCamera.Words.addressPlaceholder, text: $address)
#if os(iOS)
                .textInputAutocapitalization(.never)
                .keyboardType(.URL)
#endif
                .autocorrectionDisabled()
                .frame(minHeight: DesignMetric.minimumTarget)
                .onSubmit { if feed.running, let parsed { feed.start(parsed, robot: robot) } }
            HStack {
                Button(feed.running ? DuckCamera.Words.stop : DuckCamera.Words.start) {
                    if feed.running { feed.stop() } else if let parsed { feed.start(parsed, robot: robot) }
                }
                .buttonStyle(.primaryAction)
                .disabled(!feed.running && parsed == nil)
                Spacer()
                if feed.path != .gateway(.media), let console = parsed?.consoleURL {
                    Link(destination: console) {
                        Label(DuckCamera.Words.liveVideo, systemImage: "safari")
                            .font(.footnote)
                    }
                    .tint(Theme.actionInk)
                }
            }
            if let path = feed.path {
                Label(path.said, systemImage: path.symbol)
                    .font(.caption).foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !address.isEmpty, parsed == nil {
                Text(DuckCamera.Words.notAnAddress)
                    .font(.caption).foregroundStyle(Theme.warning)
            } else if let problem = feed.problem {
                Text(problem)
                    .font(.caption).foregroundStyle(Theme.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // THE CLASS DECK DOES NOT NEED A CAMERA. Sharing it or forgetting a card is something a
            // teacher does at a desk, so the door is here whether or not a duck is in view. Nor do
            // the packs: a challenge is laid and played on the board, and takes the camera's row
            // only when there is one.
            HStack(spacing: Theme.spacing(.standard)) {
                Button {
                    opened = DuckCardsOpening(kind: .deck, held: nil)
                } label: {
                    Label(DuckCards.Words.classDeck, systemImage: "rectangle.stack")
                }
                Button {
                    opened = DuckCardsOpening(kind: .packs, held: nil)
                } label: {
                    Label(DuckPacks.Words.packs, systemImage: "square.grid.3x3")
                }
            }
            .buttonStyle(.borderless)
            .font(.footnote)
            .tint(Theme.actionInk)
            .frame(minHeight: DesignMetric.minimumTarget)
        }
        .onDisappear {
            feed.stop()
            dreamModel.stop()
            dreamRecorder.stop()
        }
        .sheet(item: $opened) { opening in
            Group {
            DuckCardsSheet(opening: opening, robot: robot, models: models, stopDriving: stopDriving, camera: feed)
            }
            .stopPill()
        }
    }

    /// What can be done with what the camera reads: hold it still for the plan editor, or to save
    /// a row as a Your card. Offered only for a reading the kit says can be used
    /// (`DuckCards.usable`, `DuckCards.savable`); a row with no End is not finished yet.
    @ViewBuilder private var cardButtons: some View {
        if let reading = feed.reading, DuckCards.usable(reading) {
            Button {
                opened = DuckCardsOpening(kind: .plan, held: reading)
            } label: {
                Label(DuckCards.Words.openInPlanEditor, systemImage: PlanEditorWords.studioRowSymbol)
            }
            .buttonStyle(.primaryAction)
        }
        if let reading = feed.reading, DuckCards.savable(reading) {
            Button {
                opened = DuckCardsOpening(kind: .save, held: reading)
            } label: {
                Label(DuckCards.Words.saveAsCard, systemImage: "square.and.arrow.down")
            }
            .buttonStyle(.borderless)
            .font(.footnote)
            .tint(Theme.actionInk)
            .frame(minHeight: DesignMetric.minimumTarget)
        }
    }
}
