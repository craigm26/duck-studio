import SwiftUI
import Combine
import RealityKit
import DuckKit
import DuckRender
import StudioKit

/// Duck skate: the practice duck on its roller skates, down a course in the air.
///
/// A GAME, AND THE SCREEN SAYS SO before the first run. Everything that decides
/// the run - the speed, the corners pushing outward, the jumps, the levels - is
/// `DuckSkate` in StudioKit, played end to end by `swift test`. This file draws
/// it: the course as a ribbon over water, the duck from DuckRender wearing
/// Pollen's roller blades and swizzling with the roller policy's own recording,
/// and a camera that `DuckSkate.chase` places.
///
/// DRESSED LIKE THE MICRODUCK PAGE. Black cards, cream paper, four neons, tall
/// condensed capitals split cyan and pink, square stickers with hard shadows
/// at a slight tilt, scanlines, a ticker and a turning sunburst. The inks and
/// measures are `DuckSkate.Look`; the shouts are `DuckSkate.Hype`. Motion
/// stops (scanlines, ticker, sunburst, bobbing) when Reduce Motion is on.
struct DuckSkateView: View {
    @StateObject private var model = SkateModel()
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        ZStack {
            SkateContainer(model: model).ignoresSafeArea()
            Scanlines(still: still).ignoresSafeArea().allowsHitTesting(false)
            ShoutLayer(shouts: model.shouts, still: still).allowsHitTesting(false)
            if let left = model.countdown {
                CountdownNumber(text: DuckSkate.Words.countdown(left: left), still: still)
                    .allowsHitTesting(false)
            }
            VStack(spacing: Theme.spacing(.snug)) {
                if model.showsPanel {
                    Ticker(text: DuckSkate.Words.ticker, still: still)
                } else {
                    hud.offset(x: model.jolt * SkateMetric.joltPoints * sin(model.clock * 60))
                }
                Spacer(minLength: 0)
                if model.showsPanel {
                    panel
                } else {
                    HStack {
                        Spacer()
                        JoystickView(side: SkateMetric.stick) { model.stick = $0 }
                            .accessibilityHint(Text(DuckSkate.Words.controls))
                    }
                }
            }
            .padding(Theme.spacing(.standard))
        }
        .navigationTitle(DuckSkate.Words.title)
        .navigationBarTitleDisplayMode(.inline)
        .task { Haptic.prepare() }
    }

    /// The strip along the top while skating: where you are and what you have.
    private var hud: some View {
        let run = model.run
        return VStack(alignment: .leading, spacing: SkateMetric.gap) {
            HStack(alignment: .firstTextBaseline) {
                ChromaText(DuckSkate.Words.levelSticker(run), size: SkateMetric.hudTitle)
                Spacer()
                Text(String(format: "%.1f s", run.time))
                    .font(.arcade(SkateMetric.hudTitle))
                    .monospacedDigit()
                    .foregroundStyle(Color(.cream))
            }
            Meter(fill: run.progress, ink: .yellow)
            HStack(spacing: SkateMetric.gap) {
                HStack(spacing: SkateMetric.dotGap) {
                    ForEach(0..<run.level.ducklings, id: \.self) { i in
                        Circle()
                            .fill(i < run.ducklings ? Color(.yellow) : Color.clear)
                            .overlay(Circle().strokeBorder(Color(.yellow), lineWidth: SkateMetric.dotStroke))
                            .frame(width: SkateMetric.dot, height: SkateMetric.dot)
                    }
                }
                .phaseAnimator([1.0, 1.6, 1.0], trigger: run.ducklings) { dots, scale in
                    dots.scaleEffect(scale, anchor: .leading)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(DuckSkate.Words.detail(run)))
                Spacer(minLength: SkateMetric.gap)
                if run.boosting {
                    Text(DuckSkate.Words.turbo)
                        .font(.arcade(SkateMetric.small))
                        .foregroundStyle(Color(.cyan))
                        .phaseAnimator([1.0, 0.25]) { word, alpha in word.opacity(still ? 1 : alpha) }
                }
                Text(DuckSkate.Words.speed.uppercased())
                    .font(.arcade(SkateMetric.small))
                    .foregroundStyle(Color(.cream).opacity(0.7))
                Meter(fill: run.speedShare, ink: run.boosting ? .cyan : .orange)
                    .frame(width: SkateMetric.speedMeter)
            }
        }
        .padding(SkateMetric.pad)
        .sticker(fill: .card, shadow: .orange)
    }

    /// Before a run and after one: which level, how it went, and the buttons.
    private var panel: some View {
        let run = model.run
        return VStack(spacing: SkateMetric.gap * 1.5) {
            if run.isFinished {
                ZStack {
                    Sunburst(ink: .yellow, still: still)
                        .frame(width: SkateMetric.burst, height: SkateMetric.burst)
                        .opacity(0.35)
                    StarRow(stars: run.stars, still: still)
                }
                .frame(height: SkateMetric.starsHeight)
                ChromaText(run.stars == 3 ? DuckSkate.Words.perfect : DuckSkate.Words.nested,
                           size: SkateMetric.title * 0.8)
                Text(DuckSkate.Words.result(run))
                    .font(.arcade(SkateMetric.small * 1.3).monospacedDigit())
                    .foregroundStyle(Color(.yellow))
                Text(DuckSkate.Words.detail(run))
                    .font(.caption)
                    .foregroundStyle(Color(.cream).opacity(0.8))
                    .multilineTextAlignment(.center)
            } else {
                Text(DuckSkate.Words.kicker.uppercased())
                    .font(.arcade(SkateMetric.small))
                    .foregroundStyle(Color(.ink))
                    .padding(.horizontal, SkateMetric.pad)
                    .padding(.vertical, SkateMetric.gap / 2)
                    .sticker(fill: .yellow, tilt: DuckSkate.Look.tilts[0], shadowSize: 3)
                    .bob(still: still)
                ChromaText(DuckSkate.Words.shoutTitle, size: SkateMetric.title)
                Text(DuckSkate.Words.levelSticker(run))
                    .font(.arcade(SkateMetric.hudTitle))
                    .foregroundStyle(Color(.ink))
                    .padding(.horizontal, SkateMetric.pad)
                    .padding(.vertical, SkateMetric.gap / 2)
                    .sticker(fill: .cyan, tilt: DuckSkate.Look.tilts[3], shadowSize: 3)
                Text(DuckSkate.Words.controls)
                    .font(.caption)
                    .foregroundStyle(Color(.cream).opacity(0.8))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: SkateMetric.gap) {
                Button { model.choose(model.levelNumber - 1) } label: { Image(systemName: "chevron.left") }
                    .buttonStyle(ArcadeButton(fill: .yellow, wide: false))
                    .disabled(model.levelNumber <= 1)
                    .accessibilityLabel(Text(DuckSkate.Words.previous))
                Text(DuckSkate.Words.picker(level: model.levelNumber, open: model.progress.unlocked,
                                            stars: model.progress.total))
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(Color(.cream))
                    .frame(maxWidth: .infinity)
                Button { model.choose(model.levelNumber + 1) } label: { Image(systemName: "chevron.right") }
                    .buttonStyle(ArcadeButton(fill: .yellow, wide: false))
                    .disabled(model.levelNumber >= model.progress.unlocked)
                    .accessibilityLabel(Text(DuckSkate.Words.next))
            }
            if run.isFinished, model.levelNumber < model.progress.unlocked {
                Button(DuckSkate.Words.next) { model.choose(model.levelNumber + 1); model.start() }
                    .buttonStyle(ArcadeButton(fill: .orange))
                Button(DuckSkate.Words.again) { model.start() }
                    .buttonStyle(ArcadeButton(fill: .cream))
            } else {
                Button(run.isFinished ? DuckSkate.Words.again : DuckSkate.Words.skate) { model.start() }
                    .buttonStyle(ArcadeButton(fill: .orange))
            }
            Text(DuckSkate.Words.honesty)
                .font(.caption2)
                .foregroundStyle(Color(.cream).opacity(0.6))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(SkateMetric.pad * 1.5)
        .frame(maxWidth: SkateMetric.panelWidth)
        .clipped()
        .sticker(fill: .card, shadow: .orange, tilt: -0.5)
        .transition(still ? .opacity : .move(edge: .bottom).combined(with: .opacity))
    }
}

private enum SkateMetric {
    static let stick: CGFloat = 140
    static let title: CGFloat = 58
    static let hudTitle: CGFloat = 20
    static let small: CGFloat = 14
    static let gap: CGFloat = 8
    static let pad: CGFloat = 12
    static let dot: CGFloat = 13
    static let dotGap: CGFloat = 5
    static let dotStroke: CGFloat = 2
    static let speedMeter: CGFloat = 84
    static let burst: CGFloat = 240
    static let starsHeight: CGFloat = 70
    static let panelWidth: CGFloat = 460
    static let joltPoints: Double = 7
}

// MARK: - the page's pieces

private extension Color {
    init(_ ink: DuckSkate.Look.Ink) {
        let (r, g, b) = ink.rgb
        self.init(red: r, green: g, blue: b)
    }
}

private extension Font {
    /// The page's headline face is a tall condensed grotesque; SF's compressed
    /// black is the nearest the system has, so nothing is bundled.
    static func arcade(_ size: CGFloat) -> Font { .system(size: size, weight: .black).width(.compressed) }
}

/// A headline split cyan and pink, with a hard black drop: the page's tube.
private struct ChromaText: View {
    let text: String
    let size: CGFloat
    var face: DuckSkate.Look.Ink = .cream

    init(_ text: String, size: CGFloat, face: DuckSkate.Look.Ink = .cream) {
        self.text = text; self.size = size; self.face = face
    }

    var body: some View {
        let split = size * DuckSkate.Look.split, drop = size * DuckSkate.Look.drop
        let word = Text(text).font(.arcade(size))
        ZStack {
            word.foregroundStyle(Color(.ink)).offset(x: drop, y: drop)
            word.foregroundStyle(Color(.cyan)).offset(x: -split)
            word.foregroundStyle(Color(.pink)).offset(x: split)
            word.foregroundStyle(Color(face))
        }
        .lineLimit(1)
        .minimumScaleFactor(0.5)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(text))
    }
}

/// Square card, ink border, hard offset shadow, a slight tilt.
private struct Sticker: ViewModifier {
    let fill: DuckSkate.Look.Ink
    let shadow: DuckSkate.Look.Ink
    let tilt: Double
    let shadowSize: Double

    func body(content: Content) -> some View {
        content
            .background(Color(fill))
            .overlay(Rectangle().strokeBorder(Color(.ink), lineWidth: DuckSkate.Look.border))
            .background(Rectangle().fill(Color(shadow)).offset(x: shadowSize, y: shadowSize))
            .rotationEffect(.degrees(tilt))
    }
}

private extension View {
    func sticker(fill: DuckSkate.Look.Ink, shadow: DuckSkate.Look.Ink = .ink, tilt: Double = 0,
                 shadowSize: Double = DuckSkate.Look.shadow) -> some View {
        modifier(Sticker(fill: fill, shadow: shadow, tilt: tilt, shadowSize: shadowSize))
    }

    /// The page's sticker bob: up and back down, forever.
    func bob(still: Bool) -> some View {
        phaseAnimator([0.0, -1.0]) { view, up in
            view.offset(y: still ? 0 : up * 6)
        } animation: { _ in .easeInOut(duration: 1.4) }
    }
}

/// The page's buttons: a filled block that presses down onto its shadow.
private struct ArcadeButton: ButtonStyle {
    var fill: DuckSkate.Look.Ink
    var wide = true
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        let down = configuration.isPressed ? DuckSkate.Look.shadow : 0
        return configuration.label
            .font(.arcade(wide ? 24 : 18))
            .textCase(.uppercase)
            .foregroundStyle(Color(fill.onIt))
            .padding(.horizontal, wide ? 22 : 12)
            .padding(.vertical, wide ? 10 : 8)
            .frame(maxWidth: wide ? .infinity : nil)
            .background(Color(fill))
            .overlay(Rectangle().strokeBorder(Color(.ink), lineWidth: DuckSkate.Look.border))
            .background(Rectangle().fill(Color(.ink))
                .offset(x: DuckSkate.Look.shadow - down, y: DuckSkate.Look.shadow - down))
            .offset(x: down, y: down)
            .opacity(enabled ? 1 : 0.4)
            .animation(.spring(response: 0.18, dampingFraction: 0.55), value: configuration.isPressed)
    }
}

private struct Meter: View {
    let fill: Double
    let ink: DuckSkate.Look.Ink

    var body: some View {
        GeometryReader { box in
            Rectangle().fill(Color(ink))
                .frame(width: box.size.width * fill)
                .animation(.easeOut(duration: 0.15), value: fill)
        }
        .frame(height: 10)
        .background(Color(.ink))
        .overlay(Rectangle().strokeBorder(Color(.cream).opacity(0.6), lineWidth: 1.5))
    }
}

/// Thin dark lines over everything, rolling slowly down: the tube.
private struct Scanlines: View {
    let still: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: still)) { clock in
            let pitch = DuckSkate.Look.scanPitch
            let roll = still ? 0 : (clock.date.timeIntervalSinceReferenceDate * DuckSkate.Look.scanRoll)
                .truncatingRemainder(dividingBy: pitch)
            Canvas { context, size in
                var y = roll - pitch
                var lines = Path()
                while y < size.height {
                    lines.addRect(CGRect(x: 0, y: y, width: size.width, height: 1))
                    y += pitch
                }
                context.fill(lines, with: .color(Color(.ink).opacity(0.12)))
            }
        }
    }
}

/// The ticker: the page's strip of stars and words, drifting left.
private struct Ticker: View {
    let text: String
    let still: Bool
    @State private var width: CGFloat = 400

    var body: some View {
        TimelineView(.animation(paused: still)) { clock in
            let shift = still ? 0 : CGFloat((clock.date.timeIntervalSinceReferenceDate * 40)
                .truncatingRemainder(dividingBy: Double(max(width, 1))))
            HStack(spacing: 0) {
                ForEach(0..<4, id: \.self) { i in
                    Text(text.uppercased())
                        .font(.arcade(17))
                        .fixedSize()
                        .background(GeometryReader { box in
                            Color.clear.onAppear { if i == 0 { width = box.size.width } }
                        })
                }
            }
            .offset(x: -shift)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(Color(.ink))
        .padding(.vertical, 6)
        .background(Color(.pink))
        .clipped()
        .overlay(Rectangle().strokeBorder(Color(.ink), lineWidth: DuckSkate.Look.border))
        .rotationEffect(.degrees(-1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(text))
    }
}

/// Wedges turning slowly behind something worth celebrating.
private struct Sunburst: View {
    let ink: DuckSkate.Look.Ink
    let still: Bool

    var body: some View {
        TimelineView(.animation(paused: still)) { clock in
            let turn = still ? 0 : clock.date.timeIntervalSinceReferenceDate / DuckSkate.Look.sunburstTurn
            Canvas { context, size in
                let centre = CGPoint(x: size.width / 2, y: size.height / 2)
                let r = max(size.width, size.height)
                let wedges = 16
                var rays = Path()
                for i in 0..<wedges where i % 2 == 0 {
                    let a = (Double(i) / Double(wedges) + turn) * 2 * .pi
                    let b = a + 2 * .pi / Double(wedges)
                    rays.move(to: centre)
                    rays.addLine(to: CGPoint(x: centre.x + r * cos(a), y: centre.y + r * sin(a)))
                    rays.addLine(to: CGPoint(x: centre.x + r * cos(b), y: centre.y + r * sin(b)))
                    rays.closeSubpath()
                }
                context.fill(rays, with: .color(Color(ink)))
            }
        }
        .mask(RadialGradient(colors: [.white, .clear], center: .center, startRadius: 0, endRadius: 120))
        .accessibilityHidden(true)
    }
}

/// Stars that land one at a time, spinning in.
private struct StarRow: View {
    let stars: Int
    let still: Bool
    @State private var shown = 0

    var body: some View {
        HStack(spacing: 14) {
            ForEach(0..<3, id: \.self) { i in
                let on = i < stars
                Image(systemName: on ? "star.fill" : "star")
                    .font(.system(size: 46, weight: .black))
                    .foregroundStyle(on ? Color(.yellow) : Color(.cream).opacity(0.3))
                    .shadow(color: Color(.ink), radius: 0, x: 3, y: 3)
                    .scaleEffect(shown > i ? 1 : 0.05)
                    .rotationEffect(.degrees(shown > i ? DuckSkate.Look.tilts[i] * 3 : -120))
                    .offset(y: i == 1 ? -10 : 0)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(String(repeating: "★", count: stars)))
        .onAppear {
            guard !still else { shown = 3; return }
            for i in 0..<3 {
                withAnimation(.spring(response: 0.4, dampingFraction: 0.45).delay(0.2 + Double(i) * 0.28)) {
                    shown = i + 1
                }
            }
        }
    }
}

/// 3, 2, 1, each slamming in big.
private struct CountdownNumber: View {
    let text: String
    let still: Bool

    var body: some View {
        ZStack {
            ChromaText(text, size: 150, face: .yellow)
                .id(text)
                .transition(still ? .opacity : .scale(scale: 2.2).combined(with: .opacity))
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.5), value: text)
    }
}

/// The shouts, stacked under the HUD, popping in and fading out.
private struct ShoutLayer: View {
    let shouts: [DuckSkate.Shout]
    let still: Bool

    var body: some View {
        VStack(spacing: 10) {
            ForEach(shouts) { shout in
                ChromaText(shout.text, size: shout.big ? 40 : 24, face: shout.ink)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 4)
                    .sticker(fill: .ink, shadow: shout.ink,
                             tilt: DuckSkate.Look.tilts[shout.id % DuckSkate.Look.tilts.count],
                             shadowSize: 4)
                    .transition(still ? .opacity
                                : .asymmetric(insertion: .scale(scale: 0.2).combined(with: .opacity),
                                              removal: .move(edge: .top).combined(with: .opacity)))
            }
        }
        .padding(.top, 150)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(.spring(response: 0.32, dampingFraction: 0.5), value: shouts.map(\.id))
    }
}

// MARK: - the model

@MainActor
final class SkateModel: ObservableObject {
    @AppStorage("duckSkate.progress") private var saved = ""
    @Published private(set) var run: DuckSkate.Run
    @Published private(set) var levelNumber: Int
    @Published var stick = DuckSoccer.Vec2.zero
    /// Bumped when a new level is laid out, so the stage knows to rebuild.
    @Published private(set) var layout = 0
    /// Seconds left before the run starts, while the big numbers count down.
    @Published private(set) var countdown: Double?
    /// What the screen is shouting now, oldest first.
    @Published private(set) var shouts: [DuckSkate.Shout] = []
    /// 1 right after a bump or a splash, falling to 0: the screen's shake.
    @Published private(set) var jolt = 0.0
    /// Seconds since the screen opened, for anything that wobbles.
    private(set) var clock = 0.0
    private(set) var progress = DuckSkate.Progress()
    private var running = false
    private var hype = DuckSkate.Hype()
    private var born: [Int: Double] = [:]

    init() {
        let progress = DuckSkate.Progress(saved: UserDefaults.standard.string(forKey: "duckSkate.progress") ?? "")
        let start = min(progress.unlocked, DuckSkate.levelCount)
        self.progress = progress
        self.levelNumber = start
        self.run = DuckSkate.Run(level: DuckSkate.level(start))
    }

    var showsPanel: Bool { (run.phase == .ready && countdown == nil) || run.isFinished }

    func choose(_ n: Int) {
        let n = min(max(n, 1), progress.unlocked)
        guard n != levelNumber || run.isFinished else { return }
        levelNumber = n
        run = DuckSkate.Run(level: DuckSkate.level(n))
        running = false
        countdown = nil
        layout += 1
    }

    func start() {
        if run.phase != .ready {
            run = DuckSkate.Run(level: DuckSkate.level(levelNumber))
            layout += 1
        }
        stick = .zero
        hype = DuckSkate.Hype()
        shouts = []
        running = false
        countdown = DuckSkate.Look.countdown
        Haptic.behaviourStarted()
    }

    /// One frame. Stick up is faster; stick left is left.
    func advance(dt: Double) -> [DuckSkate.Event] {
        clock += dt
        if jolt > 0 { jolt = max(jolt - dt * 3, 0) }
        prune()
        if let left = countdown {
            let next = left - dt
            if Int((next / (DuckSkate.Look.countdown / 3)).rounded(.up))
                != Int((left / (DuckSkate.Look.countdown / 3)).rounded(.up)) {
                Haptic.stickAtLimit()
            }
            if next <= 0 {
                countdown = nil
                running = true
                say([hype.go()])
            } else {
                countdown = next
            }
        }
        guard running else { return [] }
        let events = run.advance(dt: dt, throttle: stick.x, steer: stick.y)
        say(hype.take(events, run: run))
        for event in events {
            switch event {
            case .picked(.duckling): Haptic.connected()
            case .bumped: Haptic.stickAtLimit(); jolt = 1
            case .splashed: Haptic.fell(); jolt = 1
            case .finished:
                Haptic.finished()
                running = false
                progress.record(run)
                saved = progress.saved
            default: break
            }
        }
        return events
    }

    private func say(_ new: [DuckSkate.Shout]) {
        guard !new.isEmpty else { return }
        for shout in new { born[shout.id] = clock }
        shouts = Array((shouts + new).suffix(3))
    }

    private func prune() {
        let keep = shouts.filter { clock - (born[$0.id] ?? clock) < DuckSkate.Look.shoutSeconds }
        if keep.count != shouts.count {
            shouts = keep
            born = born.filter { id, _ in keep.contains { $0.id == id } }
        }
    }
}

private struct SkateContainer: UIViewRepresentable {
    @ObservedObject var model: SkateModel

    func makeUIView(context: Context) -> ARView {
        let view = ARView(frame: .zero, cameraMode: .nonAR, automaticallyConfigureSession: false)
        context.coordinator.attach(to: view, model: model)
        return view
    }

    func updateUIView(_ view: ARView, context: Context) {
        let layout = model.layout
        guard context.coordinator.built != layout else { return }
        DispatchQueue.main.async { context.coordinator.build(layout) }
    }

    func makeCoordinator() -> SkateCoordinator { SkateCoordinator() }
    static func dismantleUIView(_ view: ARView, coordinator: SkateCoordinator) {
        coordinator.detach()
    }
}

// MARK: - the stage

/// The world, rebuilt for each level, and the per-frame drawing.
@MainActor
final class SkateCoordinator: NSObject {
    private typealias Ink = DuckSkate.Look.Ink
    private weak var view: ARView?
    private weak var model: SkateModel?
    private var updates: (any Cancellable)?
    private(set) var built: Int?
    private var root: AnchorEntity?
    private let camera = PerspectiveCamera()
    private var burst: Entity?
    private var duck: DuckGhostEntity?
    private var things: [Int: Entity] = [:]
    private var clips: [DuckTrajectory.Clip: DuckTrajectory] = [:]
    private var tuck: DuckIntentClip?
    private var phase = 0.0
    private var wheel = 0.0
    private var lastS = 0.0
    private var lastTick: TimeInterval = 0
    private var eye = SIMD3<Float>.zero
    private var look = SIMD3<Float>.zero

    /// Ducklings already caught, in the order they were, trailing the duck.
    private var flock: [Int] = []
    /// Where the duck has been: distance skated, position, heading.
    private var trail: [(odo: Double, at: SIMD3<Float>, heading: Float)] = []
    private var odometer = 0.0
    private var seen: Set<Int> = []
    /// Confetti, splashes and sparks in flight.
    private var bits: [(entity: ModelEntity, velocity: SIMD3<Float>, age: Float, life: Float)] = []
    private var inks: [Ink: UnlitMaterial] = [:]
    private lazy var bitMesh = MeshResource.generateBox(size: 0.022)
    /// Squash on landing and stretch on take-off, each 1 falling to 0.
    private var squash = 0.0
    private var stretch = 0.0
    private var cheering: Double?

    func attach(to view: ARView, model: SkateModel) {
        self.view = view; self.model = model
        updates = view.scene.subscribe(to: SceneEvents.Update.self) { [weak self] _ in
            MainActor.assumeIsolated { self?.frame() }
        }
        build(model.layout)
    }

    func detach() { updates = nil; root = nil; duck = nil; things = [:]; bits = []; view = nil }

    /// Ground (east, north, height) to RealityKit (x, y, -z).
    private func world(_ east: Double, _ north: Double, _ height: Double) -> SIMD3<Float> {
        SIMD3<Float>(Float(east), Float(height), Float(-north))
    }

    private func colour(_ rgb: (Double, Double, Double), _ alpha: CGFloat = 1) -> UIColor {
        UIColor(red: rgb.0, green: rgb.1, blue: rgb.2, alpha: alpha)
    }

    private func colour(_ ink: Ink, _ alpha: CGFloat = 1) -> UIColor { colour(ink.rgb, alpha) }

    /// Flat colour, no shading: the page's printed look, for the neons.
    private func flat(_ ink: Ink) -> UnlitMaterial {
        if let made = inks[ink] { return made }
        let made = UnlitMaterial(color: colour(ink))
        inks[ink] = made
        return made
    }

    func build(_ layout: Int) {
        guard let view, let model, built != layout else { return }
        built = layout
        if let root { view.scene.removeAnchor(root) }
        things = [:]; flock = []; trail = []; seen = []; bits = []
        odometer = 0; squash = 0; stretch = 0; cheering = nil
        let run = model.run
        let level = run.level
        let theme = level.world
        let anchor = AnchorEntity(world: .zero)
        root = anchor
        view.environment.background = .color(colour(theme.sky))

        let key = DirectionalLight()
        key.light.intensity = 3000
        key.look(at: .zero, from: SIMD3<Float>(2, 6, 3), relativeTo: nil)
        anchor.addChild(key)
        let fill = DirectionalLight()
        fill.light.intensity = 1200
        fill.look(at: .zero, from: SIMD3<Float>(-3, 3, -2), relativeTo: nil)
        anchor.addChild(fill)
        anchor.addChild(camera)
        addSunburst(theme)

        addCourse(run.track, theme: theme, to: anchor)
        addThings(level, track: run.track, to: anchor)

        let skater = DuckGhostEntity(variant: .rollers)
        anchor.addChild(skater)
        duck = skater
        if clips.isEmpty {
            for clip in [DuckTrajectory.Clip.skate, .skateFast, .skateStand] {
                clips[clip] = try? DuckTrajectory.bundled(clip)
            }
            tuck = (try? DuckIntentClip.bundled())?["roller_crouch"]
        }
        phase = 0; wheel = 0; lastS = 0
        view.scene.addAnchor(anchor)
        placeCamera(run, snap: true, jolt: 0, now: 0)
        drawDuck(run, dt: 0, now: 0)
    }

    /// The page's sunburst, far behind everything and riding with the camera.
    private func addSunburst(_ theme: DuckSkate.World) {
        burst?.removeFromParent()
        var rays = Quads()
        let wedges = 20, reach: Float = 260
        for i in 0..<wedges where i % 2 == 0 {
            let a = Float(i) / Float(wedges) * 2 * .pi
            let b = a + 2 * .pi / Float(wedges)
            rays.add(.zero, SIMD3(reach * cos(a), reach * sin(a), 0),
                     SIMD3(reach * cos(b), reach * sin(b), 0), SIMD3(reach * cos(b), reach * sin(b), 0))
        }
        let sky = theme.sky, band = theme.band
        let mix = 0.22
        let tint = UIColor(red: sky.0 + (band.0 - sky.0) * mix, green: sky.1 + (band.1 - sky.1) * mix,
                           blue: sky.2 + (band.2 - sky.2) * mix, alpha: 1)
        let entity = rays.entity(UnlitMaterial(color: tint))
        entity.position = SIMD3(0, 8, -150)
        camera.addChild(entity)
        burst = entity
    }

    // MARK: - the course

    /// The ribbon, its edge stripes, kerbs, speed bands, the water under it,
    /// and the nest at the end. Built as four meshes, not one entity a metre.
    private func addCourse(_ track: DuckSkate.Track, theme: DuckSkate.World, to anchor: AnchorEntity) {
        var top = Quads(), edge = Quads(), bands = Quads(), sides = Quads()
        let samples = track.samples
        let thick = 0.1
        for i in 0..<(samples.count - 1) {
            let a = samples[i], b = samples[i + 1]
            guard a.floor else { continue }
            let al = a.point(x: a.halfWidth), ar = a.point(x: -a.halfWidth)
            let bl = b.point(x: b.halfWidth), br = b.point(x: -b.halfWidth)
            top.add(world(ar.east, ar.north, ar.height), world(br.east, br.north, br.height),
                    world(bl.east, bl.north, bl.height), world(al.east, al.north, al.height))
            // Edge stripes, a hand's width in from each side.
            for side in [1.0, -1.0] {
                let ao = a.point(x: side * a.halfWidth), ai = a.point(x: side * (a.halfWidth - 0.07))
                let bo = b.point(x: side * b.halfWidth), bi = b.point(x: side * (b.halfWidth - 0.07))
                let lift = 0.002
                let quad = [world(ai.east, ai.north, ai.height + lift), world(bi.east, bi.north, bi.height + lift),
                            world(bo.east, bo.north, bo.height + lift), world(ao.east, ao.north, ao.height + lift)]
                if side > 0 { edge.add(quad[3], quad[2], quad[1], quad[0]) } else { edge.add(quad[0], quad[1], quad[2], quad[3]) }
                // The slab's side, in ink: the course's hard shadow, like a card on the page.
                let up = side > 0 ? al : ar, upB = side > 0 ? bl : br
                let walls = [world(up.east, up.north, up.height), world(upB.east, upB.north, upB.height),
                             world(upB.east, upB.north, upB.height - thick), world(up.east, up.north, up.height - thick)]
                if side > 0 { sides.add(walls[3], walls[2], walls[1], walls[0]) } else { sides.add(walls[0], walls[1], walls[2], walls[3]) }
                if a.kerbs {
                    let rail = [world(up.east, up.north, up.height), world(upB.east, upB.north, upB.height),
                                world(upB.east, upB.north, upB.height + 0.05), world(up.east, up.north, up.height + 0.05)]
                    edge.add(rail[0], rail[1], rail[2], rail[3])
                    edge.add(rail[3], rail[2], rail[1], rail[0])
                }
            }
            // A band across the course every two metres: what makes speed visible.
            if Int(a.s) != Int(b.s), Int(b.s) % 2 == 0 {
                let l = b.point(x: b.halfWidth - 0.07), r = b.point(x: -(b.halfWidth - 0.07))
                let n = track.at(b.s + 0.14)
                let l2 = n.point(x: n.halfWidth - 0.07), r2 = n.point(x: -(n.halfWidth - 0.07))
                bands.add(world(r.east, r.north, r.height + 0.002), world(r2.east, r2.north, r2.height + 0.002),
                          world(l2.east, l2.north, l2.height + 0.002), world(l.east, l.north, l.height + 0.002))
            }
        }
        let inks = theme.inks
        anchor.addChild(top.entity(SimpleMaterial(color: colour(inks.surface), roughness: 0.7, isMetallic: false)))
        anchor.addChild(edge.entity(flat(inks.edge)))
        anchor.addChild(bands.entity(flat(inks.band)))
        anchor.addChild(sides.entity(flat(.ink)))

        // Water (or bath, or counter) under everything, flat like print.
        let easts = samples.map(\.east), norths = samples.map(\.north), heights = samples.map(\.height)
        let low = (heights.min() ?? 0) - 1.6
        let cx = ((easts.min() ?? 0) + (easts.max() ?? 0)) / 2
        let cn = ((norths.min() ?? 0) + (norths.max() ?? 0)) / 2
        let span = Float(max((easts.max() ?? 0) - (easts.min() ?? 0), (norths.max() ?? 0) - (norths.min() ?? 0)) + 60)
        let water = ModelEntity(mesh: .generatePlane(width: span, depth: span), materials: [flat(inks.below)])
        water.position = world(cx, cn, low)
        anchor.addChild(water)
        // Scenery floating on it, scattered the same way every time.
        for i in 0..<40 {
            let k = Double(i)
            let r = 3 + (k * 7.31).truncatingRemainder(dividingBy: 14)
            let angle = k * 2.399
            let s = samples[min(Int(Double(samples.count - 1) * (k / 40)), samples.count - 1)]
            let spot = world(s.east + cos(angle) * r, s.north + sin(angle) * r, low + 0.01)
            let piece = decoration(theme, index: i, at: spot)
            piece.name = "float"
            anchor.addChild(piece)
        }

        // The nest at the finish, under a pink banner on cyan posts.
        let end = track.at(track.length)
        let nest = Entity()
        for i in 0..<12 {
            let a = Double(i) / 12 * 2 * .pi
            let twig = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(0.16, 0.05, 0.05), cornerRadius: 0.02),
                                   materials: [SimpleMaterial(color: colour(.burnt), roughness: 0.9, isMetallic: false)])
            twig.position = SIMD3<Float>(Float(cos(a) * 0.3), 0.03, Float(sin(a) * 0.3))
            twig.orientation = simd_quatf(angle: Float(-a + .pi / 2), axis: SIMD3<Float>(0, 1, 0))
            nest.addChild(twig)
        }
        for side in [-1.0, 1.0] {
            let post = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(0.06, 0.7, 0.06)), materials: [flat(.cyan)])
            post.position = SIMD3<Float>(0, 0.35, Float(side * (end.halfWidth + 0.05)))
            nest.addChild(post)
        }
        let banner = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(0.05, 0.16, Float(end.halfWidth * 2 + 0.17))),
                                 materials: [flat(.pink)])
        banner.position = SIMD3<Float>(0, 0.7, 0)
        nest.addChild(banner)
        nest.position = world(end.east, end.north, end.height)
        nest.orientation = simd_quatf(angle: Float(end.heading), axis: SIMD3<Float>(0, 1, 0))
        anchor.addChild(nest)
    }

    /// Floating scenery, in the page's inks: sticker-bright pads, bubbles, buns.
    private func decoration(_ theme: DuckSkate.World, index: Int, at spot: SIMD3<Float>) -> Entity {
        let pop: [Ink] = [.yellow, .pink, .cyan, .orange, .lilac]
        switch theme {
        case .pond, .moonlight:
            let pad = ModelEntity(mesh: .generatePlane(width: 0.7, depth: 0.7, cornerRadius: 0.35),
                                  materials: [flat(pop[index % pop.count])])
            pad.position = spot
            return pad
        case .bathtub:
            let bubble = ModelEntity(mesh: .generateSphere(radius: 0.15 + Float(index % 3) * 0.08),
                                     materials: [SimpleMaterial(color: index % 4 == 0 ? colour(.pink) : colour(.cream),
                                                                roughness: 0.1, isMetallic: false)])
            bubble.position = spot
            return bubble
        case .bakery:
            let loaf = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(0.8, 0.35, 0.45), cornerRadius: 0.15),
                                   materials: [SimpleMaterial(color: index % 3 == 0 ? colour(.pink) : colour(.orange),
                                                              roughness: 0.8, isMetallic: false)])
            loaf.position = spot + SIMD3<Float>(0, 0.17, 0)
            return loaf
        }
    }

    // MARK: - things on the course

    private func addThings(_ level: DuckSkate.Level, track: DuckSkate.Track, to anchor: AnchorEntity) {
        for thing in level.things {
            let entity = model(of: thing.kind)
            let here = track.at(thing.s)
            let p = here.point(x: thing.x)
            entity.position = world(p.east, p.north, p.height)
            entity.orientation = simd_quatf(angle: Float(here.heading), axis: SIMD3<Float>(0, 1, 0))
            anchor.addChild(entity)
            things[thing.id] = entity
        }
    }

    private func model(of kind: DuckSkate.ThingKind) -> Entity {
        func ball(_ r: Float, _ c: UIColor, _ at: SIMD3<Float>) -> ModelEntity {
            let e = ModelEntity(mesh: .generateSphere(radius: r),
                                materials: [SimpleMaterial(color: c, roughness: 0.5, isMetallic: false)])
            e.position = at
            return e
        }
        let orange = colour(.orange)
        let root = Entity()
        // Everything that moves on its own hangs off one child, so the frame
        // can bob and spin it without touching where the thing stands.
        let body = Entity()
        body.name = "\(kind)"
        root.addChild(body)
        switch kind {
        case .crumb:
            let crumb = ModelEntity(mesh: .generateBox(size: 0.05, cornerRadius: 0.012), materials: [flat(.yellow)])
            crumb.position.y = 0.07
            body.addChild(crumb)
        case .duckling:
            let yellow = colour(.yellow)
            body.addChild(ball(0.05, yellow, SIMD3(0, 0.05, 0)))
            body.addChild(ball(0.035, yellow, SIMD3(0.035, 0.11, 0)))
            let beak = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(0.03, 0.012, 0.02)),
                                   materials: [SimpleMaterial(color: orange, roughness: 0.5, isMetallic: false)])
            beak.position = SIMD3(0.075, 0.11, 0)
            body.addChild(beak)
            for eye in [-0.018, 0.018] as [Float] {
                let dot = ModelEntity(mesh: .generateSphere(radius: 0.007), materials: [flat(.ink)])
                dot.position = SIMD3(0.06, 0.125, eye)
                body.addChild(dot)
            }
        case .lilyPad:
            let pad = ModelEntity(mesh: .generatePlane(width: 0.34, depth: 0.34, cornerRadius: 0.17),
                                  materials: [flat(.cyan)])
            pad.position.y = 0.004
            body.addChild(pad)
            body.addChild(ball(0.045, colour(.pink), SIMD3(0, 0.035, 0)))
        case .puddle:
            let puddle = ModelEntity(mesh: .generatePlane(width: 0.6, depth: 0.5, cornerRadius: 0.24),
                                     materials: [SimpleMaterial(color: colour(.lilac, 0.85), roughness: 0.05, isMetallic: false)])
            puddle.position.y = 0.003
            body.addChild(puddle)
        case .reeds:
            for i in 0..<5 {
                let a = Float(i) * 1.26
                let stem = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(0.016, 0.32, 0.016)),
                                       materials: [SimpleMaterial(color: UIColor(red: 0.3, green: 0.6, blue: 0.25, alpha: 1),
                                                                  roughness: 0.8, isMetallic: false)])
                stem.position = SIMD3(cos(a) * 0.06, 0.16, sin(a) * 0.06)
                body.addChild(stem)
                let head = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(0.032, 0.08, 0.032), cornerRadius: 0.01),
                                       materials: [flat(.orange)])
                head.position = SIMD3(cos(a) * 0.06, 0.34, sin(a) * 0.06)
                body.addChild(head)
            }
        case .goose:
            let white = colour(.cream)
            let torso = ball(0.09, white, SIMD3(0, 0.12, 0))
            torso.scale = SIMD3(1.4, 0.9, 1)
            body.addChild(torso)
            let neck = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(0.03, 0.16, 0.03), cornerRadius: 0.012),
                                   materials: [SimpleMaterial(color: white, roughness: 0.6, isMetallic: false)])
            neck.position = SIMD3(0.09, 0.24, 0)
            body.addChild(neck)
            body.addChild(ball(0.04, white, SIMD3(0.1, 0.33, 0)))
            let beak = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(0.06, 0.018, 0.025)),
                                   materials: [SimpleMaterial(color: orange, roughness: 0.5, isMetallic: false)])
            beak.position = SIMD3(0.15, 0.33, 0)
            body.addChild(beak)
            for eye in [-0.02, 0.02] as [Float] {
                let dot = ModelEntity(mesh: .generateSphere(radius: 0.008), materials: [flat(.ink)])
                dot.position = SIMD3(0.125, 0.345, eye)
                body.addChild(dot)
            }
            for leg in [-0.03, 0.03] as [Float] {
                let l = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(0.012, 0.06, 0.012)),
                                    materials: [SimpleMaterial(color: orange, roughness: 0.5, isMetallic: false)])
                l.position = SIMD3(0, 0.03, leg)
                body.addChild(l)
            }
        }
        return root
    }

    // MARK: - every frame

    private func frame() {
        guard let model, root != nil else { return }
        let now = CACurrentMediaTime()
        let dt = lastTick > 0 ? min(now - lastTick, 0.1) : 0
        lastTick = now
        let events = model.advance(dt: dt)
        let run = model.run
        let t = Float(now.truncatingRemainder(dividingBy: 10_000))

        celebrate(events, run: run)
        animateThings(run, t: t)
        drawDuck(run, dt: dt, now: now)
        followTheDuck(run, t: t)
        fly(Float(dt))
        burst?.orientation = simd_quatf(angle: t * 2 * .pi / Float(DuckSkate.Look.sunburstTurn),
                                         axis: SIMD3<Float>(0, 0, 1))
        placeCamera(run, snap: false, jolt: model.jolt, now: now)
    }

    /// Bobbing, spinning, hopping and waddling, for everything still out there.
    private func animateThings(_ run: DuckSkate.Run, t: Float) {
        for thing in run.level.things {
            guard let entity = things[thing.id], !flock.contains(thing.id) else { continue }
            entity.isEnabled = !run.taken.contains(thing.id) || thing.kind == .duckling
            if thing.sway != 0 {
                let here = run.track.at(thing.s)
                let p = here.point(x: thing.x(at: run.time))
                entity.position = world(p.east, p.north, p.height)
            }
            guard let body = entity.children.first else { continue }
            let k = Float(thing.id)
            switch thing.kind {
            case .crumb:
                body.position.y = 0.02 * sin(t * 4 + k)
                body.orientation = simd_quatf(angle: t * 3, axis: SIMD3<Float>(0, 1, 0))
            case .duckling:
                body.position.y = 0.05 * abs(sin(t * 5 + k))
                body.orientation = simd_quatf(angle: 0.4 * sin(t * 2 + k), axis: SIMD3<Float>(0, 1, 0))
            case .lilyPad:
                let s = 1 + 0.12 * sin(t * 6 + k)
                body.scale = SIMD3(s, 1, s)
            case .goose:
                body.orientation = simd_quatf(angle: 0.22 * sin(t * 7 + k), axis: SIMD3<Float>(1, 0, 0))
            case .reeds:
                body.orientation = simd_quatf(angle: 0.06 * sin(t * 1.7 + k), axis: SIMD3<Float>(1, 0, 0))
            case .puddle: break
            }
            // Newly picked: confetti, and a caught duckling joins the line.
            if run.taken.contains(thing.id), !seen.contains(thing.id) {
                seen.insert(thing.id)
                let at = entity.position(relativeTo: nil) + SIMD3(0, 0.08, 0)
                switch thing.kind {
                case .crumb: spray(at: at, inks: [.yellow, .orange], count: 6, speed: 0.9)
                case .duckling:
                    spray(at: at, inks: [.pink, .yellow, .cyan, .cream], count: 18, speed: 1.4)
                    flock.append(thing.id)
                case .lilyPad: spray(at: at, inks: [.cyan, .pink], count: 12, speed: 1.2)
                default: break
                }
            }
        }
    }

    /// Caught ducklings skate along behind, each a little further back, hopping.
    private func followTheDuck(_ run: DuckSkate.Run, t: Float) {
        guard let duck, !flock.isEmpty else { return }
        for (k, id) in flock.enumerated() {
            guard let entity = things[id] else { continue }
            entity.isEnabled = true
            let back = odometer - 0.24 * Double(k + 1)
            let spot = trail.last(where: { $0.odo <= back }) ?? trail.first
            let target = spot?.at ?? duck.position
            entity.position += (target - entity.position) * 0.35
            entity.orientation = simd_quatf(angle: spot?.heading ?? 0, axis: SIMD3<Float>(0, 1, 0))
            entity.children.first?.position.y = 0.04 * abs(sin(t * 9 + Float(k)))
        }
    }

    private func celebrate(_ events: [DuckSkate.Event], run: DuckSkate.Run) {
        guard let duck else { return }
        let feet = duck.position
        for event in events {
            switch event {
            case .jumped: stretch = 1
            case .landed:
                squash = 1
                spray(at: feet, inks: [.cream, .paper], count: 8, speed: 0.6)
            case .bumped: spray(at: feet + SIMD3(0, 0.12, 0), inks: [.orange, .yellow], count: 10, speed: 1.1)
            case .splashed: spray(at: feet, inks: [.cyan, .cream], count: 22, speed: 1.6)
            case .backOn: trail = []
            case .finished:
                cheering = 0
                spray(at: feet + SIMD3(0, 0.3, 0), inks: [.pink, .yellow, .cyan, .orange, .lilac], count: 50, speed: 2)
            default: break
            }
        }
        // Sparks off the wheels on a lily-pad boost.
        if run.boosting, bits.count < 160 {
            spray(at: feet + SIMD3(0, 0.02, 0), inks: [.cyan], count: 1, speed: 0.4, life: 0.4)
        }
    }

    /// Little flat-coloured cubes thrown up and falling, gone in under a second.
    private func spray(at spot: SIMD3<Float>, inks: [Ink], count: Int, speed: Float, life: Float = 0.9) {
        guard let root, bits.count < 220 else { return }
        for i in 0..<count {
            let a = Float(i) * 2.399 + Float(bits.count)
            let up = 0.6 + 0.4 * abs(sin(Float(i) * 1.7))
            let v = SIMD3<Float>(cos(a) * speed * 0.6, up * speed * 1.3, sin(a) * speed * 0.6)
            let bit = ModelEntity(mesh: bitMesh, materials: [flat(inks[i % inks.count])])
            bit.position = spot
            root.addChild(bit)
            bits.append((bit, v, 0, life))
        }
    }

    private func fly(_ dt: Float) {
        guard !bits.isEmpty else { return }
        var kept: [(entity: ModelEntity, velocity: SIMD3<Float>, age: Float, life: Float)] = []
        kept.reserveCapacity(bits.count)
        for var bit in bits {
            bit.age += dt
            guard bit.age < bit.life else { bit.entity.removeFromParent(); continue }
            bit.velocity.y -= 4 * dt
            bit.entity.position += bit.velocity * dt
            bit.entity.scale = SIMD3(repeating: max(1 - bit.age / bit.life, 0.05))
            bit.entity.orientation = simd_quatf(angle: bit.age * 9, axis: simd_normalize(SIMD3<Float>(1, 1, 0)))
            kept.append(bit)
        }
        bits = kept
    }

    private func drawDuck(_ run: DuckSkate.Run, dt: Double, now: TimeInterval) {
        guard let duck else { return }
        let pose = run.pose
        let travelled = max(run.s - lastS, 0)
        lastS = run.s
        wheel += travelled / 0.015
        odometer += travelled
        // The recorded swizzle, sped up: the real glide is 0.45 m/s and this
        // duck goes ten times that, so the legs would blur at true pace.
        let fast = run.speed > 3.4
        let airborne: Bool
        switch run.phase {
        case .airborne, .falling: airborne = true
        default: airborne = false
        }
        if airborne, let tuck {
            duck.apply(jointAngles: tuck.pose(at: tuck.duration * 0.5).jointAngles, wheelSpin: wheel)
        } else if let clip = clips[fast ? .skateFast : .skate], run.phase != .ready, !run.isFinished {
            let clipSpeed = max(abs(clip.deltaX) / clip.duration, 0.05)
            phase += travelled / (clipSpeed * 8)
            duck.apply(jointAngles: clip.pose(at: phase).jointAngles, wheelSpin: wheel)
        } else if let standing = clips[.skateStand] {
            duck.apply(jointAngles: standing.pose(at: now.truncatingRemainder(dividingBy: 1000)).jointAngles,
                       wheelSpin: wheel)
        }
        var hop = 0.0, spin = 0.0
        if var t = cheering {
            t += dt
            cheering = t
            // A happy hop and a full turn in the nest.
            if t < 1.6 { hop = 0.1 * abs(sin(t * 6)) }
            spin = min(t, 0.8) / 0.8 * 2 * .pi
        }
        duck.position = world(pose.east, pose.north, pose.height + hop)
        var turn = simd_quatf(angle: Float(pose.heading + spin), axis: SIMD3<Float>(0, 1, 0))
            * simd_quatf(angle: Float(pose.lean), axis: SIMD3<Float>(1, 0, 0))
        if case .falling(let t) = run.phase {
            turn = turn * simd_quatf(angle: Float(t * 5), axis: SIMD3<Float>(0, 0, 1))
        }
        duck.orientation = turn
        // Squash and stretch: wide and low on landing, tall and thin leaving the lip.
        squash = max(squash - dt * 5, 0)
        stretch = max(stretch - dt * 4, 0)
        let wide = Float(1 + 0.16 * squash - 0.08 * stretch)
        let tall = Float(1 - 0.22 * squash + 0.14 * stretch)
        duck.scale = SIMD3(wide, tall, wide)
        if travelled > 0 || trail.isEmpty {
            trail.append((odometer, duck.position, Float(pose.heading)))
            if trail.count > 400 { trail.removeFirst(trail.count - 400) }
        }
    }

    private func placeCamera(_ run: DuckSkate.Run, snap: Bool, jolt: Double, now: TimeInterval) {
        let cam = DuckSkate.chase(run)
        let wantEye = world(cam.eye.0, cam.eye.1, cam.eye.2)
        let wantLook = world(cam.look.0, cam.look.1, cam.look.2)
        let k: Float = snap ? 1 : 0.12
        eye += (wantEye - eye) * k
        look += (wantLook - look) * k
        // A shake on a bump or a splash, gone in a third of a second.
        let shake = SIMD3<Float>(Float(sin(now * 53)), Float(cos(now * 47)), 0) * Float(0.035 * jolt)
        camera.position = eye + shake
        camera.look(at: look, from: eye + shake, relativeTo: nil)
    }
}

/// Quads gathered into one mesh. RealityKit draws one entity with ten
/// thousand triangles far faster than ten thousand entities.
private struct Quads {
    var positions: [SIMD3<Float>] = []
    var normals: [SIMD3<Float>] = []
    var indices: [UInt32] = []

    mutating func add(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, _ d: SIMD3<Float>) {
        // BOTH FACES, because RealityKit culls back faces and which way a quad
        // faces depends on which side of the course it is on. Twice the
        // triangles is cheap; a course with invisible stretches is not.
        let n = simd_normalize(simd_cross(b - a, c - a))
        let base = UInt32(positions.count)
        positions += [a, b, c, d, a, b, c, d]
        normals += [n, n, n, n, -n, -n, -n, -n]
        indices += [base, base + 1, base + 2, base, base + 2, base + 3,
                    base + 4, base + 6, base + 5, base + 4, base + 7, base + 6]
    }

    func entity(_ material: some RealityKit.Material) -> Entity {
        guard !positions.isEmpty else { return Entity() }
        var descriptor = MeshDescriptor(name: "course")
        descriptor.positions = MeshBuffers.Positions(positions)
        descriptor.normals = MeshBuffers.Normals(normals)
        descriptor.primitives = .triangles(indices)
        guard let mesh = try? MeshResource.generate(from: [descriptor]) else { return Entity() }
        return ModelEntity(mesh: mesh, materials: [material])
    }
}
