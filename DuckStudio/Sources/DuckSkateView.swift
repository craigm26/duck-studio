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
struct DuckSkateView: View {
    @StateObject private var model = SkateModel()

    var body: some View {
        ZStack {
            SkateContainer(model: model).ignoresSafeArea()
            VStack(spacing: Theme.spacing(.snug)) {
                if model.run.phase != .ready && !model.run.isFinished {
                    hud
                }
                Spacer(minLength: 0)
                if model.run.phase == .ready || model.run.isFinished {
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
        VStack(spacing: Theme.spacing(.tight)) {
            BillIndicator(fill: model.run.progress)
            HStack {
                Text(DuckSkate.Words.headline(model.run))
                Spacer()
                Text(String(format: "%.1f s", model.run.time))
                    .monospacedDigit()
            }
            .font(.caption.weight(.semibold))
            Text(DuckSkate.Words.detail(model.run))
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(Theme.textPrimary)
        .padding(Theme.spacing(.snug))
        .background(Theme.surfacePrimary, in: shape)
        .overlay(shape.strokeBorder(Theme.separator, lineWidth: SkateMetric.hairlineStroke))
    }

    /// Before a run and after one: which level, how it went, and the buttons.
    private var panel: some View {
        VStack(spacing: Theme.spacing(.snug)) {
            Text(model.run.isFinished ? DuckSkate.Words.result(model.run)
                                      : DuckSkate.Words.headline(model.run))
                .font(.headline.monospacedDigit())
                .foregroundStyle(Theme.textPrimary)
                .multilineTextAlignment(.center)
            Text(model.run.isFinished ? DuckSkate.Words.detail(model.run)
                                      : DuckSkate.Words.controls)
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: Theme.spacing(.standard)) {
                Button { model.choose(model.levelNumber - 1) } label: {
                    Image(systemName: "chevron.left")
                }
                .disabled(model.levelNumber <= 1)
                .accessibilityLabel(Text("Previous level"))
                Text("Level \(model.levelNumber) of \(model.progress.unlocked) open · \(model.progress.total) ★")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Theme.textPrimary)
                Button { model.choose(model.levelNumber + 1) } label: {
                    Image(systemName: "chevron.right")
                }
                .disabled(model.levelNumber >= model.progress.unlocked)
                .accessibilityLabel(Text("Next level"))
            }
            if model.run.isFinished, model.levelNumber < model.progress.unlocked {
                Button("Next level") { model.choose(model.levelNumber + 1); model.start() }
                    .buttonStyle(.primaryActionMoves)
                Button("Again") { model.start() }
                    .buttonStyle(.secondaryActionMoves)
            } else {
                Button(model.run.isFinished ? "Again" : "Skate") { model.start() }
                    .buttonStyle(.primaryActionMoves)
            }
            Text(DuckSkate.Words.honesty)
                .font(.caption2)
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, Theme.spacing(.standard))
        .padding(.vertical, Theme.spacing(.snug))
        .background(Theme.surfacePrimary, in: shape)
        .overlay(shape.strokeBorder(Theme.separator, lineWidth: SkateMetric.hairlineStroke))
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: Theme.radius(SkateMetric.panel), style: .continuous)
    }
}

private enum SkateMetric {
    static let panel = Palette.Radius.card
    static let stick: CGFloat = 140
    static let hairlineStroke = DesignMetric.hairlineStroke
}

@MainActor
final class SkateModel: ObservableObject {
    @AppStorage("duckSkate.progress") private var saved = ""
    @Published private(set) var run: DuckSkate.Run
    @Published private(set) var levelNumber: Int
    @Published var stick = DuckSoccer.Vec2.zero
    /// Bumped when a new level is laid out, so the stage knows to rebuild.
    @Published private(set) var layout = 0
    private(set) var progress = DuckSkate.Progress()
    private var running = false

    init() {
        let progress = DuckSkate.Progress(saved: UserDefaults.standard.string(forKey: "duckSkate.progress") ?? "")
        let start = min(progress.unlocked, DuckSkate.levelCount)
        self.progress = progress
        self.levelNumber = start
        self.run = DuckSkate.Run(level: DuckSkate.level(start))
    }

    func choose(_ n: Int) {
        let n = min(max(n, 1), progress.unlocked)
        guard n != levelNumber || run.isFinished else { return }
        levelNumber = n
        run = DuckSkate.Run(level: DuckSkate.level(n))
        running = false
        layout += 1
    }

    func start() {
        if run.phase != .ready {
            run = DuckSkate.Run(level: DuckSkate.level(levelNumber))
            layout += 1
        }
        stick = .zero
        running = true
    }

    /// One frame. Stick up is faster; stick left is left.
    func advance(dt: Double) -> [DuckSkate.Event] {
        guard running else { return [] }
        let events = run.advance(dt: dt, throttle: stick.x, steer: stick.y)
        for event in events {
            switch event {
            case .picked(.duckling): Haptic.connected()
            case .bumped: Haptic.stickAtLimit()
            case .splashed: Haptic.fell()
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

/// The world, rebuilt for each level, and the per-frame drawing.
@MainActor
final class SkateCoordinator: NSObject {
    private weak var view: ARView?
    private weak var model: SkateModel?
    private var updates: (any Cancellable)?
    private(set) var built: Int?
    private var root: AnchorEntity?
    private let camera = PerspectiveCamera()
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

    func attach(to view: ARView, model: SkateModel) {
        self.view = view; self.model = model
        updates = view.scene.subscribe(to: SceneEvents.Update.self) { [weak self] _ in
            MainActor.assumeIsolated { self?.frame() }
        }
        build(model.layout)
    }

    func detach() { updates = nil; root = nil; duck = nil; things = [:]; view = nil }

    /// Ground (east, north, height) to RealityKit (x, y, -z).
    private func world(_ east: Double, _ north: Double, _ height: Double) -> SIMD3<Float> {
        SIMD3<Float>(Float(east), Float(height), Float(-north))
    }

    private func colour(_ rgb: (Double, Double, Double), _ alpha: CGFloat = 1) -> UIColor {
        UIColor(red: rgb.0, green: rgb.1, blue: rgb.2, alpha: alpha)
    }

    func build(_ layout: Int) {
        guard let view, let model, built != layout else { return }
        built = layout
        if let root { view.scene.removeAnchor(root) }
        things = [:]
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
        placeCamera(run, snap: true)
        drawDuck(run, dt: 0)
    }

    // MARK: - the course

    /// The ribbon, its edge stripes, kerbs, speed bands, the water under it,
    /// and the nest at the end. Built as four meshes, not one entity a metre.
    private func addCourse(_ track: DuckSkate.Track, theme: DuckSkate.World, to anchor: AnchorEntity) {
        var top = Quads(), edge = Quads(), bands = Quads(), sides = Quads()
        let samples = track.samples
        let thick = 0.08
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
                // The slab's side, so the course reads as a thing in the air.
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
            // A band across the course every metre: what makes speed visible.
            if Int(a.s) != Int(b.s), Int(b.s) % 2 == 0 {
                let l = b.point(x: b.halfWidth - 0.07), r = b.point(x: -(b.halfWidth - 0.07))
                let n = track.at(b.s + 0.12)
                let l2 = n.point(x: n.halfWidth - 0.07), r2 = n.point(x: -(n.halfWidth - 0.07))
                bands.add(world(r.east, r.north, r.height + 0.002), world(r2.east, r2.north, r2.height + 0.002),
                          world(l2.east, l2.north, l2.height + 0.002), world(l.east, l.north, l.height + 0.002))
            }
        }
        let surface = colour(theme.surface)
        anchor.addChild(top.entity(SimpleMaterial(color: surface, roughness: 0.6, isMetallic: false)))
        anchor.addChild(edge.entity(SimpleMaterial(color: colour(theme.edge), roughness: 0.5, isMetallic: false)))
        anchor.addChild(bands.entity(SimpleMaterial(color: surface.withAlphaComponent(1).blended(0.12),
                                                    roughness: 0.6, isMetallic: false)))
        anchor.addChild(sides.entity(SimpleMaterial(color: surface.blended(0.3), roughness: 0.8, isMetallic: false)))

        // Water (or bath, or counter) under everything.
        let easts = samples.map(\.east), norths = samples.map(\.north), heights = samples.map(\.height)
        let low = (heights.min() ?? 0) - 1.6
        let cx = ((easts.min() ?? 0) + (easts.max() ?? 0)) / 2
        let cn = ((norths.min() ?? 0) + (norths.max() ?? 0)) / 2
        let span = Float(max((easts.max() ?? 0) - (easts.min() ?? 0), (norths.max() ?? 0) - (norths.min() ?? 0)) + 60)
        let water = ModelEntity(mesh: .generatePlane(width: span, depth: span),
                                materials: [SimpleMaterial(color: colour(theme.below), roughness: 0.2, isMetallic: false)])
        water.position = world(cx, cn, low)
        anchor.addChild(water)
        // Scenery floating on it, scattered the same way every time.
        for i in 0..<40 {
            let k = Double(i)
            let r = 3 + (k * 7.31).truncatingRemainder(dividingBy: 14)
            let angle = k * 2.399
            let s = samples[min(Int(Double(samples.count - 1) * (k / 40)), samples.count - 1)]
            let spot = world(s.east + cos(angle) * r, s.north + sin(angle) * r, low + 0.01)
            anchor.addChild(decoration(theme, index: i, at: spot))
        }

        // The nest at the finish.
        let end = track.at(track.length)
        let nest = Entity()
        for i in 0..<12 {
            let a = Double(i) / 12 * 2 * .pi
            let twig = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(0.16, 0.05, 0.05), cornerRadius: 0.02),
                                   materials: [SimpleMaterial(color: UIColor(red: 0.55, green: 0.36, blue: 0.2, alpha: 1),
                                                              roughness: 0.9, isMetallic: false)])
            twig.position = SIMD3<Float>(Float(cos(a) * 0.3), 0.03, Float(sin(a) * 0.3))
            twig.orientation = simd_quatf(angle: Float(-a + .pi / 2), axis: SIMD3<Float>(0, 1, 0))
            nest.addChild(twig)
        }
        for side in [-1.0, 1.0] {
            let post = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(0.05, 0.7, 0.05)),
                                   materials: [SimpleMaterial(color: colour(theme.edge), roughness: 0.5, isMetallic: false)])
            post.position = SIMD3<Float>(0, 0.35, Float(side * (end.halfWidth + 0.05)))
            nest.addChild(post)
        }
        let banner = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(0.05, 0.12, Float(end.halfWidth * 2 + 0.15))),
                                 materials: [SimpleMaterial(color: .white, roughness: 0.5, isMetallic: false)])
        banner.position = SIMD3<Float>(0, 0.7, 0)
        nest.addChild(banner)
        let finish = end
        nest.position = world(finish.east, finish.north, finish.height)
        nest.orientation = simd_quatf(angle: Float(finish.heading), axis: SIMD3<Float>(0, 1, 0))
        anchor.addChild(nest)
    }

    private func decoration(_ theme: DuckSkate.World, index: Int, at spot: SIMD3<Float>) -> Entity {
        switch theme {
        case .pond, .moonlight:
            let pad = ModelEntity(mesh: .generatePlane(width: 0.7, depth: 0.7, cornerRadius: 0.35),
                                  materials: [SimpleMaterial(color: UIColor(red: 0.25, green: 0.6, blue: 0.3, alpha: 1),
                                                             roughness: 0.7, isMetallic: false)])
            pad.position = spot
            return pad
        case .bathtub:
            let bubble = ModelEntity(mesh: .generateSphere(radius: 0.15 + Float(index % 3) * 0.08),
                                     materials: [SimpleMaterial(color: UIColor(white: 1, alpha: 0.8), roughness: 0.1, isMetallic: false)])
            bubble.position = spot
            return bubble
        case .bakery:
            let loaf = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(0.8, 0.35, 0.45), cornerRadius: 0.15),
                                   materials: [SimpleMaterial(color: UIColor(red: 0.8, green: 0.55, blue: 0.3, alpha: 1),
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
        let orange = UIColor(red: 0.98, green: 0.55, blue: 0.1, alpha: 1)
        let root = Entity()
        switch kind {
        case .crumb:
            let crumb = ModelEntity(mesh: .generateBox(size: 0.045, cornerRadius: 0.012),
                                    materials: [SimpleMaterial(color: UIColor(red: 0.86, green: 0.66, blue: 0.38, alpha: 1),
                                                               roughness: 0.9, isMetallic: false)])
            crumb.position.y = 0.06
            crumb.name = "spin"
            root.addChild(crumb)
        case .duckling:
            let yellow = UIColor(red: 1, green: 0.86, blue: 0.2, alpha: 1)
            root.addChild(ball(0.05, yellow, SIMD3(0, 0.05, 0)))
            root.addChild(ball(0.035, yellow, SIMD3(0.035, 0.11, 0)))
            let beak = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(0.03, 0.012, 0.02)),
                                   materials: [SimpleMaterial(color: orange, roughness: 0.5, isMetallic: false)])
            beak.position = SIMD3(0.075, 0.11, 0)
            root.addChild(beak)
        case .lilyPad:
            root.addChild(ModelEntity(mesh: .generatePlane(width: 0.34, depth: 0.34, cornerRadius: 0.17),
                                      materials: [SimpleMaterial(color: UIColor(red: 0.3, green: 0.75, blue: 0.35, alpha: 1),
                                                                 roughness: 0.6, isMetallic: false)]))
            root.children.first?.position.y = 0.004
            root.addChild(ball(0.04, UIColor(red: 1, green: 0.55, blue: 0.75, alpha: 1), SIMD3(0, 0.03, 0)))
        case .puddle:
            let puddle = ModelEntity(mesh: .generatePlane(width: 0.6, depth: 0.5, cornerRadius: 0.24),
                                     materials: [SimpleMaterial(color: UIColor(red: 0.35, green: 0.6, blue: 0.85, alpha: 0.85),
                                                                roughness: 0.05, isMetallic: false)])
            puddle.position.y = 0.003
            root.addChild(puddle)
        case .reeds:
            for i in 0..<5 {
                let a = Float(i) * 1.26
                let stem = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(0.015, 0.32, 0.015)),
                                       materials: [SimpleMaterial(color: UIColor(red: 0.3, green: 0.55, blue: 0.2, alpha: 1),
                                                                  roughness: 0.8, isMetallic: false)])
                stem.position = SIMD3(cos(a) * 0.06, 0.16, sin(a) * 0.06)
                root.addChild(stem)
                let head = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(0.03, 0.08, 0.03), cornerRadius: 0.01),
                                       materials: [SimpleMaterial(color: UIColor(red: 0.45, green: 0.28, blue: 0.15, alpha: 1),
                                                                  roughness: 0.9, isMetallic: false)])
                head.position = SIMD3(cos(a) * 0.06, 0.34, sin(a) * 0.06)
                root.addChild(head)
            }
        case .goose:
            let white = UIColor(white: 0.97, alpha: 1)
            let body = ball(0.09, white, SIMD3(0, 0.12, 0))
            body.scale = SIMD3(1.4, 0.9, 1)
            root.addChild(body)
            let neck = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(0.03, 0.16, 0.03), cornerRadius: 0.012),
                                   materials: [SimpleMaterial(color: white, roughness: 0.6, isMetallic: false)])
            neck.position = SIMD3(0.09, 0.24, 0)
            root.addChild(neck)
            root.addChild(ball(0.04, white, SIMD3(0.1, 0.33, 0)))
            let beak = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(0.06, 0.018, 0.025)),
                                   materials: [SimpleMaterial(color: orange, roughness: 0.5, isMetallic: false)])
            beak.position = SIMD3(0.15, 0.33, 0)
            root.addChild(beak)
            for leg in [-0.03, 0.03] as [Float] {
                let l = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(0.012, 0.06, 0.012)),
                                    materials: [SimpleMaterial(color: orange, roughness: 0.5, isMetallic: false)])
                l.position = SIMD3(0, 0.03, leg)
                root.addChild(l)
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
        _ = model.advance(dt: dt)
        let run = model.run

        for thing in run.level.things {
            guard let entity = things[thing.id] else { continue }
            entity.isEnabled = !run.taken.contains(thing.id)
            if thing.sway != 0 {
                let here = run.track.at(thing.s)
                let p = here.point(x: thing.x(at: run.time))
                entity.position = world(p.east, p.north, p.height)
            }
            if let spin = entity.children.first(where: { $0.name == "spin" }) {
                spin.orientation = simd_quatf(angle: Float(now * 2), axis: SIMD3<Float>(0, 1, 0))
            }
        }
        drawDuck(run, dt: dt)
        placeCamera(run, snap: false)
    }

    private func drawDuck(_ run: DuckSkate.Run, dt: Double) {
        guard let duck else { return }
        let pose = run.pose
        let travelled = max(run.s - lastS, 0)
        lastS = run.s
        wheel += travelled / 0.015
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
        } else if let clip = clips[fast ? .skateFast : .skate], run.phase != .ready {
            let clipSpeed = max(abs(clip.deltaX) / clip.duration, 0.05)
            phase += travelled / (clipSpeed * 8)
            duck.apply(jointAngles: clip.pose(at: phase).jointAngles, wheelSpin: wheel)
        } else if let still = clips[.skateStand] {
            duck.apply(jointAngles: still.pose(at: CACurrentMediaTime().truncatingRemainder(dividingBy: 1000)).jointAngles,
                       wheelSpin: wheel)
        }
        duck.position = world(pose.east, pose.north, pose.height)
        var turn = simd_quatf(angle: Float(pose.heading), axis: SIMD3<Float>(0, 1, 0))
            * simd_quatf(angle: Float(pose.lean), axis: SIMD3<Float>(1, 0, 0))
        if case .falling(let t) = run.phase {
            turn = turn * simd_quatf(angle: Float(t * 5), axis: SIMD3<Float>(0, 0, 1))
        }
        duck.orientation = turn
    }

    private func placeCamera(_ run: DuckSkate.Run, snap: Bool) {
        let cam = DuckSkate.chase(run)
        let wantEye = world(cam.eye.0, cam.eye.1, cam.eye.2)
        let wantLook = world(cam.look.0, cam.look.1, cam.look.2)
        let k: Float = snap ? 1 : 0.12
        eye += (wantEye - eye) * k
        look += (wantLook - look) * k
        camera.position = eye
        camera.look(at: look, from: eye, relativeTo: nil)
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
        let n = simd_normalize(simd_cross(b - a, d - a))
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

private extension UIColor {
    /// The same colour a little darker, for the side of the slab and the bands.
    func blended(_ amount: CGFloat) -> UIColor {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        return UIColor(red: r * (1 - amount), green: g * (1 - amount), blue: b * (1 - amount), alpha: a)
    }
}
