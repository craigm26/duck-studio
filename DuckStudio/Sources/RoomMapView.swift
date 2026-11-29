import SwiftUI
import AuthenticationServices
import StudioKit

/// Explore my room: the duck walks about on its own and draws a map, and a
/// child puts stickers on it.
///
/// THE DUCK DOES THE MAPPING. Pollen's `autod` walks and stops to look, and
/// `mapd` builds and keeps the map on the robot. This screen switches the duck
/// on its own on and off, reads the map through Pollen's rendezvous, and draws
/// it (`RoomMap`, `RendezvousLane`). One big button for a child; the numbers
/// and the export sit under "For grown-ups".
struct RoomMapView: View {
    @EnvironmentObject private var remote: RemoteReachStore
    @Environment(\.webAuthenticationSession) private var webAuthentication
    @State private var chosen: String?

    var body: some View {
        Group {
            if !remote.signedIn {
                signInFirst
            } else if remote.ducks.isEmpty {
                VStack(spacing: 16) {
                    Image(systemName: "bird").font(.system(size: 56)).foregroundStyle(Theme.textSecondary)
                    Text(RoomMap.needDuck).font(.title3.bold()).foregroundStyle(Theme.textPrimary)
                    Button("Look again") { Task { await remote.list() } }
                        .buttonStyle(.primaryAction)
                }
                .padding()
            } else if let duck = remote.ducks.first(where: { $0.peerID == chosen }) ?? remote.ducks.first {
                RoomMapDuckView(duck: duck, others: remote.ducks, chosen: $chosen)
                    .id(duck.peerID)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.backgroundPrimary)
        .navigationTitle(RoomMap.title)
        .task { if remote.signedIn && remote.ducks.isEmpty { await remote.list() } }
    }

    private var signInFirst: some View {
        VStack(spacing: 16) {
            Image(systemName: "map").font(.system(size: 56)).foregroundStyle(Theme.brandPrimary)
            Text(RoomMap.needSignIn).font(.body).foregroundStyle(Theme.textPrimary)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            Button(RemoteReach.signIn) { Task { await remote.signIn(with: webAuthentication) } }
                .buttonStyle(.primaryAction)
                .disabled(remote.busy)
            if let line = remote.line {
                Text(line).font(.caption).foregroundStyle(Theme.warning).multilineTextAlignment(.center)
            }
        }
        .padding(24)
    }
}

/// One duck's map. Its own view so its store lives exactly as long as the duck is chosen.
private struct RoomMapDuckView: View {
    @EnvironmentObject private var remote: RemoteReachStore
    @StateObject private var store: RoomMapStore
    let others: [RemoteReach.Duck]
    @Binding var chosen: String?
    @State private var holding: RoomMap.Sticker.Kind?
    @State private var showLab = false
    @State private var exported: URL?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(duck: RemoteReach.Duck, others: [RemoteReach.Duck], chosen: Binding<String?>) {
        _store = StateObject(wrappedValue: RoomMapStore(duck: duck))
        self.others = others
        _chosen = chosen
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                if others.count > 1 { duckPicker }
                switch store.link {
                case .idle, .connecting:
                    ProgressView("Calling \(store.duck.name)…").padding(.vertical, 40)
                case .failed(let why):
                    failed(why)
                case .open:
                    statusCard
                    mapCard
                    stickerTray
                    goButton
                    if let problem = store.problem {
                        Text(problem).font(.footnote).foregroundStyle(Theme.warning)
                            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    }
                    startOver
                    grownUps
                }
                Text(RoomMap.notOfficial).font(.caption2).foregroundStyle(Theme.textTertiary)
            }
            .padding(16)
        }
        .task {
            if let token = remote.session?.accessToken { await store.connect(token: token) }
        }
        .onDisappear { Task { await store.disconnect() } }
    }

    private var duckPicker: some View {
        Picker("Duck", selection: Binding(get: { chosen ?? store.duck.peerID }, set: { chosen = $0 })) {
            ForEach(others, id: \.peerID) { Text($0.name).tag($0.peerID) }
        }
        .pickerStyle(.segmented)
    }

    private func failed(_ why: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "wifi.exclamationmark").font(.system(size: 48)).foregroundStyle(Theme.warning)
            Text(why).foregroundStyle(Theme.textPrimary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button("Try again") {
                Task { if let token = remote.session?.accessToken { await store.connect(token: token) } }
            }
            .buttonStyle(.primaryAction)
        }
        .padding(.vertical, 24)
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
