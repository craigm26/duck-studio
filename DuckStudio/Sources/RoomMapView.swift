import SwiftUI
import AuthenticationServices
import StudioKit

/// Explore my room: the duck walks about on its own and learns the room.
///
/// NEARBY FIRST. The default connection is Bluetooth in the room: no account,
/// no internet, nothing leaves the house (`NearbyDuckLink`). Pollen's Bluetooth
/// service switches exploring on and off but does not hand out the map yet, so
/// nearby the duck keeps its map to itself and the screen says what it is
/// doing. Seeing the map from anywhere goes through Pollen's rendezvous on
/// Hugging Face, is behind a grown-ups switch, and says so in one plain
/// sentence before anyone turns it on (`RoomMap.Route.dataLine`).
struct RoomMapView: View {
    @AppStorage("roommap.route") private var routeRaw = RoomMap.Route.nearby.rawValue
    @State private var confirmAnywhere = false

    private var route: RoomMap.Route { RoomMap.Route(rawValue: routeRaw) ?? .nearby }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                switch route {
                case .nearby: NearbyRoomView()
                case .anywhere: AnywhereRoomView()
                }
                routeCard
                Text(RoomMap.notOfficial).font(.caption2).foregroundStyle(Theme.textTertiary)
            }
            .padding(16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.backgroundPrimary)
        .navigationTitle(RoomMap.title)
        .confirmationDialog(RoomMap.Route.anywhere.title, isPresented: $confirmAnywhere, titleVisibility: .visible) {
            Button("Turn on") { routeRaw = RoomMap.Route.anywhere.rawValue }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(RoomMap.Route.anywhere.dataLine)
        }
    }

    /// Where the data goes, always on screen, and the grown-ups switch.
    private var routeCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(route.title, systemImage: route == .nearby ? "house" : "globe")
                .font(.footnote.bold()).foregroundStyle(Theme.textPrimary)
            Text(route.dataLine).font(.footnote).foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if route == .nearby {
                Button(RoomMap.grownUpsAnywhere) { confirmAnywhere = true }
                    .font(.footnote).buttonStyle(.borderless)
            } else {
                Button("Back to nearby only") { routeRaw = RoomMap.Route.nearby.rawValue }
                    .font(.footnote).buttonStyle(.borderless)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Theme.surfacePrimary, in: RoundedRectangle(cornerRadius: 16))
    }
}

// MARK: - nearby, over Bluetooth

private struct NearbyRoomView: View {
    @StateObject private var radio = NearbyDuckLink()
    @StateObject private var holder = StoreHolder()
    @State private var code = ""

    var body: some View {
        Group {
            if radio.stage == .connected, let store = holder.store {
                VStack(spacing: 18) {
                    RoomMapPanel(store: store)
                    if let talk = holder.talk { TalkToDuckCard(session: talk) }
                }
            } else {
                VStack(spacing: 18) {
                    stageCard
                    PracticeTalkCard()
                }
            }
        }
        .onAppear { radio.start() }
        .onDisappear { Task { await holder.store?.disconnect(); await radio.stop() } }
        .onChange(of: radio.stage) { _, stage in
            guard stage == .connected else { return }
            let store = RoomMapStore(name: radio.duckName)
            holder.store = store
            holder.talk = TalkToDuckSession(caller: radio)
            Task { await store.attach(radio) }
        }
    }

    /// The practice duck, while no duck is connected: the same card, reactions only, on the picture.
    private struct PracticeTalkCard: View {
        @State private var session: TalkToDuckSession?

        var body: some View {
            if let session {
                TalkToDuckCard(session: session)
            } else {
                Button(DuckReacts.practiceOpen) { session = TalkToDuckSession(caller: nil, poses: PoseStore().poses) }
                    .font(.callout).buttonStyle(.bordered)
            }
        }
    }

    private var stageCard: some View {
        let words = NearbyDuck.words(radio.stage)
        return VStack(spacing: 16) {
            Image(systemName: words.symbol).font(.system(size: 52, weight: .bold))
                .foregroundStyle(Theme.brandPrimary)
                .symbolEffect(.pulse, isActive: radio.stage == .looking || radio.stage == .connecting)
            Text(words.big).font(.title2.bold()).foregroundStyle(Theme.textPrimary).multilineTextAlignment(.center)
            Text(words.small).font(.callout).foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            switch radio.stage {
            case .choose:
                ForEach(radio.found) { duck in
                    Button { radio.connect(duck) } label: {
                        Label(duck.name, systemImage: "bird").font(.title3.bold()).frame(maxWidth: .infinity, minHeight: 52)
                    }
                    .buttonStyle(.primaryAction)
                }
            case .needCode:
                SecureField(NearbyDuck.codeField, text: $code)
                    .textContentType(.oneTimeCode)
                    #if os(iOS)
                    .keyboardType(.numberPad)
                    #endif
                    .font(.title2.monospacedDigit())
                    .multilineTextAlignment(.center)
                    .padding(12)
                    .background(Theme.surfaceElevated, in: RoundedRectangle(cornerRadius: 12))
                Button(NearbyDuck.codeButton) { radio.use(code: code); code = "" }
                    .buttonStyle(.primaryAction)
                    .disabled(!NearbyDuck.isCode(code))
            case .notFound, .failed, .bluetoothOff:
                Button(NearbyDuck.tryAgain) { radio.start() }.buttonStyle(.primaryAction)
            default:
                EmptyView()
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .background(Theme.surfacePrimary, in: RoundedRectangle(cornerRadius: 20))
    }
}

/// Keeps one store alive across view updates without making it before it is needed.
@MainActor
private final class StoreHolder: ObservableObject {
    @Published var store: RoomMapStore?
    @Published var talk: TalkToDuckSession?
}

// MARK: - from anywhere, through Pollen's rendezvous

private struct AnywhereRoomView: View {
    @EnvironmentObject private var remote: RemoteReachStore
    @Environment(\.webAuthenticationSession) private var webAuthentication
    @State private var chosen: String?

    var body: some View {
        Group {
            if !remote.signedIn {
                VStack(spacing: 14) {
                    Image(systemName: "globe").font(.system(size: 48)).foregroundStyle(Theme.brandPrimary)
                    Text(RoomMap.needSignIn).font(.callout).foregroundStyle(Theme.textPrimary)
                        .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    Button(RemoteReach.signIn) { Task { await remote.signIn(with: webAuthentication) } }
                        .buttonStyle(.primaryAction)
                        .disabled(remote.busy)
                    if let line = remote.line {
                        Text(line).font(.caption).foregroundStyle(Theme.warning).multilineTextAlignment(.center)
                    }
                }
                .padding(20)
            } else if remote.ducks.isEmpty {
                VStack(spacing: 14) {
                    Text(RoomMap.needDuck).font(.title3.bold()).foregroundStyle(Theme.textPrimary)
                    Button("Look again") { Task { await remote.list() } }.buttonStyle(.primaryAction)
                }
                .padding(20)
            } else if let duck = remote.ducks.first(where: { $0.peerID == chosen }) ?? remote.ducks.first {
                VStack(spacing: 18) {
                    if remote.ducks.count > 1 {
                        Picker("Duck", selection: Binding(get: { chosen ?? duck.peerID }, set: { chosen = $0 })) {
                            ForEach(remote.ducks, id: \.peerID) { Text($0.name).tag($0.peerID) }
                        }
                        .pickerStyle(.segmented)
                    }
                    AnywhereDuckView(duck: duck).id(duck.peerID)
                }
            }
        }
        .task { if remote.signedIn && remote.ducks.isEmpty { await remote.list() } }
    }
}

private struct AnywhereDuckView: View {
    @EnvironmentObject private var remote: RemoteReachStore
    @StateObject private var store: RoomMapStore
    let duck: RemoteReach.Duck

    init(duck: RemoteReach.Duck) {
        self.duck = duck
        _store = StateObject(wrappedValue: RoomMapStore(name: duck.name))
    }

    var body: some View {
        RoomMapPanel(store: store)
            .task { await connect() }
            .onDisappear { Task { await store.disconnect() } }
    }

    private func connect() async {
        if let token = remote.session?.accessToken { await store.connectAnywhere(token: token, peerID: duck.peerID) }
    }
}

// MARK: - the panel, for either connection

private struct RoomMapPanel: View {
    @ObservedObject var store: RoomMapStore
    @State private var holding: RoomMap.Sticker.Kind?
    @State private var showLab = false
    @State private var exported: URL?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 18) {
            switch store.link {
            case .idle, .connecting:
                ProgressView("Calling \(store.name)…").padding(.vertical, 40)
            case .failed(let why):
                VStack(spacing: 14) {
                    Image(systemName: "exclamationmark.triangle").font(.system(size: 44)).foregroundStyle(Theme.warning)
                    Text(why).foregroundStyle(Theme.textPrimary).multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 24)
            case .open:
                statusCard
                if store.mapHidden {
                    mapOnDuckCard
                } else {
                    mapCard
                    stickerTray
                }
                goButton
                if let problem = store.problem {
                    Text(problem).font(.footnote).foregroundStyle(Theme.warning)
                        .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                }
                if !store.mapHidden { startOver }
                grownUps
            }
        }
    }

    private var mapOnDuckCard: some View {
        VStack(spacing: 10) {
            Image(systemName: "brain.head.profile").font(.system(size: 44)).foregroundStyle(Theme.actionTeal)
            Text(RoomMap.mapOnDuck).font(.callout).foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .background(Theme.surfaceElevated, in: RoundedRectangle(cornerRadius: 20))
    }

    // MARK: - for a child

    private var statusCard: some View {
        let words = RoomMap.words(store.phase ?? .resting)
        let lively = store.phase == .exploring(looking: true) || store.phase == .exploring(looking: false)
        return HStack(spacing: 14) {
            Image(systemName: words.symbol)
                .font(.system(size: 40, weight: .bold))
                .foregroundStyle(Theme.brandPrimary)
                .symbolEffect(.pulse, isActive: lively && !reduceMotion)
                .frame(width: 56)
            VStack(alignment: .leading, spacing: 4) {
                Text(words.big).font(.title2.bold()).foregroundStyle(Theme.textPrimary)
                Text(words.small).font(.callout).foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(Theme.surfacePrimary, in: RoundedRectangle(cornerRadius: 20))
        .accessibilityElement(children: .combine)
    }

    private var mapCard: some View {
        GeometryReader { geo in
            let drawing = store.grid.flatMap {
                RoomMap.drawing($0, width: Double(geo.size.width), height: Double(geo.size.height))
            }
            ZStack {
                RoundedRectangle(cornerRadius: 20).fill(Theme.surfaceElevated)
                if let drawing, !(store.grid?.isEmpty ?? true) {
                    Canvas { context, _ in
                        for box in drawing.floor {
                            context.fill(Path(CGRect(x: box.x, y: box.y, width: box.w, height: box.h)),
                                         with: .color(Theme.backgroundPrimary))
                        }
                        for box in drawing.walls {
                            context.fill(Path(CGRect(x: box.x, y: box.y, width: box.w, height: box.h)),
                                         with: .color(Theme.actionInk))
                        }
                        for stop in drawing.stops {
                            context.fill(Path(ellipseIn: CGRect(x: stop.x - 2, y: stop.y - 2, width: 4, height: 4)),
                                         with: .color(Theme.actionTeal))
                        }
                    }
                    ForEach(store.stickers) { sticker in
                        let at = drawing.viewPoint(RoomMap.Point(x: sticker.x, y: sticker.y))
                        stickerBadge(sticker.kind, size: 34).position(x: at.x, y: at.y)
                    }
                    if let duck = drawing.duck {
                        Image(systemName: "location.north.circle.fill")
                            .font(.system(size: 30))
                            .foregroundStyle(Theme.onFill, Theme.actionPrimary)
                            .rotationEffect(.radians(drawing.duckTurn))
                            .position(x: duck.x, y: duck.y)
                            .animation(reduceMotion ? nil : Theme.spring, value: duck)
                    }
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: "scribble.variable").font(.system(size: 40))
                        Text(RoomMap.emptyMap).font(.callout).multilineTextAlignment(.center)
                    }
                    .foregroundStyle(Theme.textSecondary)
                    .padding()
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(coordinateSpace: .local) { location in
                guard let kind = holding, let drawing else { return }
                store.place(kind, at: drawing.mapPoint(RoomMap.Point(x: Double(location.x), y: Double(location.y))))
                holding = nil
            }
        }
        .frame(height: 360)
        .accessibilityLabel("Your duck's map")
    }

    private func stickerBadge(_ kind: RoomMap.Sticker.Kind, size: CGFloat) -> some View {
        Image(systemName: kind.symbol)
            .font(.system(size: size * 0.5, weight: .bold))
            .foregroundStyle(Theme.actionInk)
            .frame(width: size, height: size)
            .background(Circle().fill(Theme.actionYellow))
            .overlay(Circle().stroke(Theme.actionInk, lineWidth: 2))
    }

    private var stickerTray: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(RoomMap.stickerHint).font(.footnote).foregroundStyle(Theme.textSecondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(RoomMap.Sticker.Kind.allCases, id: \.self) { kind in
                        Button {
                            holding = holding == kind ? nil : kind
                        } label: {
                            VStack(spacing: 4) {
                                stickerBadge(kind, size: 52)
                                    .scaleEffect(holding == kind ? 1.15 : 1)
                                    .animation(reduceMotion ? nil : Theme.spring, value: holding)
                                Text(kind.name).font(.caption.bold()).foregroundStyle(Theme.textPrimary)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(kind.name) sticker")
                        .accessibilityAddTraits(holding == kind ? .isSelected : [])
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    private var goButton: some View {
        Button {
            Task { await store.setExploring(!store.exploring) }
        } label: {
            Label(store.exploring ? RoomMap.stopButton : RoomMap.goButton,
                  systemImage: store.exploring ? "stop.fill" : "figure.walk")
                .font(.title2.bold())
                .frame(maxWidth: .infinity, minHeight: 64)
        }
        .buttonStyle(.primaryAction)
        .disabled(store.working)
    }

    private var startOver: some View {
        VStack(spacing: 4) {
            Text(RoomMap.startOverButton)
                .font(.callout.bold()).foregroundStyle(Theme.critical)
                .padding(.horizontal, 18).padding(.vertical, 10)
                .background(Capsule().stroke(Theme.critical, lineWidth: 1.5))
                .onLongPressGesture(minimumDuration: 2) { Task { await store.wipe() } }
                .accessibilityAddTraits(.isButton)
                .accessibilityHint(RoomMap.startOverHint)
            Text(RoomMap.startOverHint).font(.caption2).foregroundStyle(Theme.textTertiary)
                .multilineTextAlignment(.center)
        }
    }

    // MARK: - for grown-ups

    private var grownUps: some View {
        DisclosureGroup(isExpanded: $showLab) {
            VStack(alignment: .leading, spacing: 10) {
                Text(RoomMap.noVideo).font(.footnote).foregroundStyle(Theme.textSecondary)
                if let status = store.status {
                    labLine("stops in the map", "\(status.state.keyframes)")
                    labLine("not yet placed", "\(status.islandKeyframes)")
                    labLine("loop closures", "\(status.loops)")
                    labLine("relocalizations", "\(status.relocalizations)")
                    labLine("lost", status.state.lost ?? "no")
                    labLine("looking now", status.state.collecting ? "yes" : "no")
                    if let pose = status.state.pose {
                        labLine("pose", String(format: "%.2f m, %.2f m, %.2f rad", pose.x, pose.y, pose.yaw))
                    }
                    if let why = status.unavailable { labLine("not mapping", why) }
                    labLine("map file", status.path)
                }
                if !store.events.isEmpty {
                    Text("What happened").font(.footnote.bold()).foregroundStyle(Theme.textPrimary)
                    ForEach(Array(store.events.suffix(12).enumerated()), id: \.offset) { _, line in
                        Text(line).font(.caption.monospaced()).foregroundStyle(Theme.textSecondary)
                    }
                }
                Button("Export this session") {
                    exported = try? store.exportZip()
                }
                .buttonStyle(.primaryAction)
                if let exported {
                    ShareLink(item: exported) {
                        Label("Share \(exported.lastPathComponent)", systemImage: "square.and.arrow.up")
                    }
                }
                DisclosureGroup("Connection log") {
                    ForEach(Array(store.laneLog.suffix(30).enumerated()), id: \.offset) { _, line in
                        Text(line).font(.caption2.monospaced()).foregroundStyle(Theme.textSecondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .font(.footnote)
            }
            .padding(.top, 8)
        } label: {
            Label("For grown-ups: Lab view", systemImage: "chart.xyaxis.line")
                .font(.callout.bold()).foregroundStyle(Theme.textPrimary)
        }
        .padding(16)
        .background(Theme.surfacePrimary, in: RoundedRectangle(cornerRadius: 16))
    }

    private func labLine(_ name: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(name).font(.caption).foregroundStyle(Theme.textSecondary)
            Spacer()
            Text(value).font(.caption.monospacedDigit()).foregroundStyle(Theme.textPrimary)
                .multilineTextAlignment(.trailing)
        }
    }
}
