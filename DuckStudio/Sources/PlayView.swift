import SwiftUI
import Combine
import RealityKit
#if os(iOS)
import ARKit
#endif
import DuckKit
import DuckRender
import StudioKit

/// Play: the browser duck's play modes, on the Lab's practice duck.
///
/// THE RULES ARE `PlaySession`'S. This screen forwards taps, the stick and the
/// clock, and draws what the session says: the duck, the see-through ghost,
/// the floor markers and the captions. Every change the duck goes through is
/// a caption line in the box under the picture, because a duck you cannot
/// hear has to be read.
///
/// ON A STAGE OR ON YOUR FLOOR. "Your floor" uses ARKit plane detection, the
/// way Fetch does: the first tap puts the duck down, the rest are floor
/// points. Without a camera (a Mac, an iPad with no world tracking, a person
/// who said no) the venue picker stays on the stage and every mode works there
/// with taps or clicks.
struct PlayView: View {
    @StateObject private var model = PlayModel()
    @StateObject private var listener = DuckListener()
    @EnvironmentObject private var poses: PoseStore
    @State private var typed = ""

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .bottomTrailing) {
                PlayContainer(model: model)
                    .overlay { dragLayer }
                    .accessibilityLabel(Text(PlayWords.pictureLabel))
                if model.isPlaced {
                    JoystickView(side: PlayMetric.stick) { model.session.setStick($0) }
                        .accessibilityHint(Text(PlayWords.stickHint))
                        .padding(Theme.spacing(.snug))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            captionPanel
            controls
        }
        .navigationTitle(PlayWords.title)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            model.attach(poses: poses)
            await model.talk.start()
        }
        .onDisappear { listener.cancel(); model.stopCountdown() }
        .onChange(of: listener.heard) { _, words in
            if listener.listening, !words.isEmpty { model.session.say(PlayWords.hearing(words)) }
        }
        .onChange(of: listener.problem) { _, problem in
            if let problem { model.session.say(problem) }
        }
    }

    // MARK: - the picture

    /// Laser and stage posing are drags; everywhere else taps reach the view.
    @ViewBuilder private var dragLayer: some View {
        if model.isPlaced, model.session.mode == .laser
            || (model.session.mode == .posehand && model.venue == .stage) {
            GeometryReader { _ in
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { model.drag(at: $0.location, translation: $0.translation) }
                        .onEnded { _ in model.dragEnded() })
            }
        }
    }

    // MARK: - captions

    /// THE CAPTIONS SIT UNDER THE PICTURE, NOT ON IT, so the duck is never
    /// behind them. The newest line is large; the two before it stay readable.
    private var captionPanel: some View {
        VStack(alignment: .leading, spacing: Theme.spacing(.hairline)) {
            Text(model.session.headline)
                .font(.title3.weight(.semibold))
                .foregroundStyle(Theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.updatesFrequently)
            ForEach(Array(model.session.captions.dropLast().suffix(2).reversed().enumerated()), id: \.offset) { _, line in
                Text(line)
                    .font(.footnote)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.spacing(.snug))
        .background(Theme.surfacePrimary)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(PlayWords.captionsHeading))
        .accessibilityValue(Text(model.session.headline))
    }

    // MARK: - controls

    private var controls: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.spacing(.tight)) {
                HStack(spacing: Theme.spacing(.tight)) {
                    Picker(PlayWords.modeHeading, selection: Binding(
                        get: { model.session.mode },
                        set: { model.setMode($0) })) {
                        ForEach(PlayMode.allCases) { m in
                            Label(m.label, systemImage: m.symbol).tag(m)
                        }
                    }
                    .pickerStyle(.menu)
                    .frame(minHeight: DesignMetric.minimumTarget)
                    Button(model.session.mode == .talk ? EmpathyWords.driveShortcut : EmpathyWords.talkShortcut) {
                        model.setMode(model.session.mode == .talk ? .help : .talk)
                    }
                    .buttonStyle(.bordered)
                    .frame(minHeight: DesignMetric.minimumTarget)
                    Spacer(minLength: 0)
                    if let label = model.confirmLabel {
                        Button(label) { model.confirm() }
                            .buttonStyle(.primaryAction)
                    }
                    if model.session.mode != .help && model.session.mode != .talk {
                        Button(PlayWords.clear) { model.session.clear() }
                            .buttonStyle(.bordered)
                    }
                }
                modeExtras
                Text(model.session.mode.hint(tap: model.tapWord, ar: model.venue == .ar))
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    VenuePicker(venue: $model.venue)
                    Button(PlayWords.reset) { model.resetDuck() }
                        .buttonStyle(.bordered)
                        .disabled(!model.isPlaced)
                }
                if let notice = model.notice {
                    Text(notice)
                        .font(.caption)
                        .foregroundStyle(Theme.warning)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(PlayWords.practiceNote)
                    .font(.caption2)
                    .foregroundStyle(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(Theme.spacing(.standard))
        }
        .frame(maxHeight: PlayMetric.controlsHeight)
        .background(Theme.backgroundSecondary)
    }

    @ViewBuilder private var modeExtras: some View {
        switch model.session.mode {
        case .plan:
            // THE REAL DUCK'S STEP, SHOWN AND OFF. Only the practice duck has
            // a walk-to-a-spot here; the line says so rather than hiding it.
            VStack(alignment: .leading, spacing: Theme.spacing(.hairline)) {
                Button(PlayWords.realDuckButton) {}
                    .buttonStyle(.bordered)
                    .disabled(true)
                Text(PlayWords.realDuckReason)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .ball:
            Button(PlayWords.drop) { model.session.dropBall() }
                .buttonStyle(.bordered)
        case .posehand where model.venue == .stage:
            Picker(PlayWords.modeHeading, selection: $model.neckAndTilt) {
                Text(PlayWords.turnAndNod).tag(false)
                Text(PlayWords.neckAndTilt).tag(true)
            }
            .pickerStyle(.segmented)
        case .talk:
            talkControls
        default:
            EmptyView()
        }
    }

    private var talkControls: some View {
        VStack(alignment: .leading, spacing: Theme.spacing(.tight)) {
            HStack {
                TextField(PlayWords.field, text: $typed)
                    .textFieldStyle(.roundedBorder)
                    .submitLabel(.go)
                    .onSubmit(send)
                Button(PlayWords.send, action: send)
                    .buttonStyle(.bordered)
                    .disabled(typed.trimmingCharacters(in: .whitespaces).isEmpty)
                MicButton(listener: listener,
                          onStop: { model.stopWord() },
                          onFinal: { model.hear($0, spoken: true) })
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(DuckReacts.practiceExamples, id: \.self) { example in
                        Button(example) { model.hear(example, spoken: false) }
                            .buttonStyle(.bordered)
                    }
                }
            }
            HStack(spacing: Theme.spacing(.tight)) {
                Picker(DuckReacts.levelTitle, selection: Binding(
                    get: { model.talk.reactLevel },
                    set: { model.talk.reactLevel = $0 })) {
                    ForEach(DuckReacts.Level.allCases, id: \.self) { Text($0.words).tag($0) }
                }
                .pickerStyle(.menu)
                Spacer(minLength: 0)
                if model.reacting {
                    Button(PlayWords.cancel) { model.cancelReaction() }
                        .buttonStyle(.bordered)
                }
            }
            if model.needsGo {
                if let request = model.talk.approvalRequest, let approver = PlanApproval.approver {
                    approver.card(for: request) { model.approved($0) }
                } else {
                    Button(PlayWords.go) { model.goReaction() }
                        .buttonStyle(.primaryActionMoves)
                }
            }
            if let approver = PlanApproval.approver { approver.settingsRow() }
        }
        .onChange(of: model.listenRequested) { _, asked in
            guard asked else { return }
            model.listenRequested = false
            model.session.say(PlayWords.listening)
            Task { await listener.start(onStop: { model.stopWord() },
                                        onFinal: { model.hear($0, spoken: true) }) }
        }
    }

    private func send() {
        let said = typed
        typed = ""
        model.hear(said, spoken: false)
    }
}

/// The numbers this screen writes down for itself.
private enum PlayMetric {
    /// The stick, a little smaller than soccer's so it covers less of the duck.
    static let stick: CGFloat = 110
    /// The controls scroll under the captions rather than pushing the picture
    /// off the screen.
    static let controlsHeight: CGFloat = 300
    /// The see-through duck, as `ARDriveStage`'s ghost of a simulation.
    static let ghostOpacity: Float = 0.38
    /// Floor marks: 8 mm wide, 2 mm proud, chalk rather than kerb.
    static let lineWidth: Float = 0.008
    static let lineHeight: Float = 0.002
    static let dotRadius: Float = 0.015
    static let ballRadius: Float = 0.025
}

// MARK: - the model

@MainActor
final class PlayModel: ObservableObject {
    @Published var session = PlaySession()
    @Published var venue: LabVenue = .stage
    @Published var isPlaced = false
    @Published var notice: String?
    @Published var neckAndTilt = false
    @Published var listenRequested = false
    @Published private(set) var needsGo = false
    @Published private(set) var reacting = false

    /// The practice duck's reactions: the same session, gate, countdown and
    /// signed log as "Talk to the practice duck" on Explore my room.
    private(set) var talk = TalkToDuckSession(caller: nil)
    private weak var poses: PoseStore?
    private var bag: Set<AnyCancellable> = []
    private var countdown: Task<Void, Never>?
    private var dragBase = Play.HandInputs()
    private var lastLaserPoint: Play.Point?
    /// Asks the coordinator for a floor point under a point on the picture.
    var floorAt: ((CGPoint) -> Play.Point?)?

    var tapWord: String { PlayWords.tapVerb(DeviceWords.current) }

    var confirmLabel: String? { session.confirmLabel(reacting: reacting) }

    func attach(poses: PoseStore) {
        guard self.poses == nil else { return }
        self.poses = poses
        talk = TalkToDuckSession(caller: nil, poses: poses.poses)
        bag = []
        talk.$phase.receive(on: RunLoop.main).sink { [weak self] in self?.phaseChanged($0) }.store(in: &bag)
        talk.$reactionPose.receive(on: RunLoop.main).sink { [weak self] pose in
            guard let self, let pose else { return }
            self.session.react(angles: pose.angles, name: pose.name)
        }.store(in: &bag)
        // Talk's own settings change the published level; repaint on it.
        talk.objectWillChange.receive(on: RunLoop.main).sink { [weak self] in self?.objectWillChange.send() }
            .store(in: &bag)
    }

    func setMode(_ mode: PlayMode) {
        session.setMode(mode, tap: tapWord, ar: venue == .ar)
        dragBase = Play.HandInputs()
        if mode != .talk { cancelReaction(quiet: true) }
    }

    func tap(at point: Play.Point?) { handle(session.tap(at: point, tapWord: tapWord)) }

    func confirm() {
        if reacting { cancelReaction(); return }
        handle(session.confirm())
    }

    func resetDuck() {
        session.resetDuck()
    }

    private func handle(_ action: PlaySession.Action) {
        switch action {
        case .none: break
        case .listen: listenRequested = true
        case .keepPose(let angles):
            guard let poses else { session.say(PlayWords.notKept); return }
            if let kept = poses.keep(named: PlayWords.handPoseName, about: PlayWords.handPoseAbout, angles: angles) {
                session.say(PlayWords.kept(kept.name))
            } else {
                session.say(PlayWords.notKept)
            }
        }
    }

    // MARK: - drags

    func drag(at location: CGPoint, translation: CGSize) {
        switch session.mode {
        case .laser:
            let p = floorAt?(location) ?? lastLaserPoint
            lastLaserPoint = p
            session.laserHold(at: p)
        case .posehand:
            session.setHandInputs(Play.dragInputs(from: dragBase, dx: Double(translation.width),
                                                  dy: Double(translation.height), neckAndTilt: neckAndTilt))
        default: break
        }
    }

    func dragEnded() {
        if session.mode == .laser { session.laserRelease(); lastLaserPoint = nil }
        dragBase = session.hand
    }

    // MARK: - talk

    func hear(_ text: String, spoken: Bool) {
        let said = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !said.isEmpty else { return }
        if session.mode != .talk { setMode(.talk) }
        session.say(spoken ? PlayWords.heard(said) : PlayWords.typed(said))
        if talk.reactLevel == .off { session.say(PlayWords.reactionsOff); return }
        cancelReaction(quiet: true)
        // A fresh run each sentence, so the practice duck's repeat rule is
        // about this sentence and the last, as on the card.
        if case .over = talk.phase { talk.newRun() }
        Task { await talk.say(said) }
    }

    private func phaseChanged(_ phase: TalkToDuckSession.Phase) {
        switch phase {
        case .preview(let line, let tap):
            reacting = true
            needsGo = tap
            if tap { session.say(PlayWords.waitsForGo(line)) } else { count(line) }
        case .said(let line):
            reacting = false; needsGo = false
            session.say(line)
        case .running(let line):
            session.say(line)
        case .over:
            reacting = false; needsGo = false
            session.say(TalkToDuck.runOver)
            talk.newRun()
        case .idle, .thinking:
            if case .idle = phase { reacting = false; needsGo = false }
        }
    }

    /// One caption a second while Talk's own countdown runs, so the count is
    /// something you can read.
    private func count(_ line: String) {
        countdown?.cancel()
        let total = Int(TellGoCard.countdownSeconds.rounded())
        countdown = Task { [weak self] in
            for left in stride(from: total, to: 0, by: -1) {
                guard !Task.isCancelled, let self, self.reacting else { return }
                self.session.say(PlayWords.countdown(left, line))
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    func goReaction() {
        needsGo = false
        Task { await talk.go() }
    }

    func cancelReaction(quiet: Bool = false) {
        guard reacting else { return }
        countdown?.cancel()
        talk.cancel()
        reacting = false; needsGo = false
        if !quiet { session.say(PlayWords.cancelled) }
    }

    func stopCountdown() { countdown?.cancel() }

    /// The approver's card answered: a receipt runs the step, nil cancels it.
    func approved(_ receipt: PlanApprovalReceipt?) {
        needsGo = false
        guard let receipt else { cancelReaction(); return }
        Task { await talk.approved(receipt) }
    }

    /// A stop word: cancel the waiting step, and tell an approver that keeps a hold.
    func stopWord() {
        cancelReaction()
        PlanApproval.approver?.stop(reason: "stop_word")
    }

    // MARK: - the clock

    func tick(dt: Double) { session.advance(dt: dt) }

    func placed(onFloor: Bool) {
        isPlaced = true
        notice = nil
        session.resetDuck(saying: onFloor ? PlayWords.onYourFloor : PlayWords.onTheStage)
    }
}

// MARK: - the view

private struct PlayContainer: UIViewRepresentable {
    @ObservedObject var model: PlayModel

    func makeUIView(context: Context) -> ARView {
        let view = ARView(frame: .zero, cameraMode: .nonAR, automaticallyConfigureSession: false)
        context.coordinator.attach(to: view, model: model)
        return view
    }

    func updateUIView(_ view: ARView, context: Context) {
        let venue = model.venue
        let coordinator = context.coordinator
        guard coordinator.needsRebuild(venue: venue) else { return }
        DispatchQueue.main.async { coordinator.ensure(venue: venue) }
    }

    func makeCoordinator() -> PlayCoordinator { PlayCoordinator() }
    static func dismantleUIView(_ view: ARView, coordinator: PlayCoordinator) {
        view.session.pause()
        coordinator.detach()
    }
}

@MainActor
final class PlayCoordinator: NSObject {
    private weak var view: ARView?
    private weak var model: PlayModel?
    private var updates: (any Cancellable)?
    private var stage: LabStage?
    private var built: LabVenue?
    private var anchor: AnchorEntity?
    private var duck: DuckGhostEntity?
    private var ghost: DuckGhostEntity?
    private var ball: ModelEntity?
    private var marks = Entity()
    private var drawn: [PlaySession.Marker] = []
    private var walk: DuckTrajectory?
    private var stand: DuckTrajectory?
    private var kicks: [String: DuckIntentClip] = [:]
    private var phase = 0.0
    private var ghostPhase = 0.0
    private var lastTick: TimeInterval = 0
    /// The phone's pose when posing began, for "Pose with your hands" in AR.
    private var poseBase: (Play.Quat, Double)?

    func attach(to view: ARView, model: PlayModel) {
        self.view = view; self.model = model
        walk = try? DuckTrajectory.bundled(.walk)
        stand = try? DuckTrajectory.bundled(.stand)
        let clips = (try? DuckIntentClip.bundled()) ?? [:]
        kicks = clips.filter { $0.key == Play.Foot.left.rawValue || $0.key == Play.Foot.right.rawValue }
        view.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tap)))
        model.floorAt = { [weak self] point in self?.floor(at: point) }
        updates = view.scene.subscribe(to: SceneEvents.Update.self) { [weak self] _ in
            MainActor.assumeIsolated { self?.frame() }
        }
    }

    func detach() {
        updates = nil; stage = nil; duck = nil; ghost = nil; ball = nil; anchor = nil; view = nil
        model?.floorAt = nil
    }

    func needsRebuild(venue: LabVenue) -> Bool { built != venue }

    func ensure(venue: LabVenue) {
        guard built != venue, let view, let model else { return }
        // The camera door is asked right above `session.run`, as in Fetch.
        if venue == .ar, let refusal = CameraDoor.availability.refusal(for: .venue) {
            model.notice = refusal
            return
        }
        built = venue
        stage?.dismantle(); stage = nil
        if let anchor { view.scene.removeAnchor(anchor) }
        anchor = nil; duck = nil; ghost = nil; ball = nil; drawn = []
        marks = Entity()
        model.isPlaced = false

        switch venue {
        case .stage:
            let stage = LabStage(in: view, theme: .meadow, extent: 8, distance: 1.8)
            self.stage = stage
            build(on: stage.root)
            model.placed(onFloor: false)
            lastTick = CACurrentMediaTime()
        case .ar:
            view.cameraMode = .ar
            view.environment.background = .cameraFeed()
            guard ARWorldTrackingConfiguration.isSupported else {
                model.notice = CameraAvailability(usageDescriptionIsDeclared: true, permission: .authorized,
                                                  deviceSupportsWorldTracking: false).refusal(for: .venue)
                return
            }
            let config = ARWorldTrackingConfiguration()
            config.planeDetection = [.horizontal]
            view.session.run(config)
            model.notice = PlayWords.placeFirst
        }
    }

    private func build(on root: Entity) {
        let duck = DuckGhostEntity()
        root.addChild(duck)
        let ghost = DuckGhostEntity()
        seeThrough(ghost)
        ghost.isEnabled = false
        root.addChild(ghost)
        let ball = ModelEntity(mesh: .generateSphere(radius: PlayMetric.ballRadius),
                               materials: [UnlitMaterial(color: Theme.stage(.actionPrimary, .light))])
        ball.isEnabled = false
        root.addChild(ball)
        root.addChild(marks)
        self.duck = duck; self.ghost = ghost; self.ball = ball
        anchor = root as? AnchorEntity
    }

    /// The plan's duck, see-through. iOS 18 and macOS 15 fade the whole
    /// entity; before that every part gets a translucent unlit material.
    private func seeThrough(_ entity: Entity) {
        if #available(iOS 18.0, macOS 15.0, *) {
            entity.components.set(OpacityComponent(opacity: PlayMetric.ghostOpacity))
            return
        }
        var material = UnlitMaterial(color: Theme.stage(.actionLavender, .light))
        material.blending = .transparent(opacity: .init(floatLiteral: PlayMetric.ghostOpacity))
        func walk(_ e: Entity) {
            if let model = e as? ModelEntity, var m = model.model {
                m.materials = m.materials.map { _ in material }
                model.model = m
            }
            e.children.forEach(walk)
        }
        walk(entity)
    }

    // MARK: - input

    /// A floor point under a point on the picture, in the session's frame.
    func floor(at point: CGPoint) -> Play.Point? {
        guard let view, let anchor else { return nil }
        #if os(macOS)
        // SwiftUI counts down from the top; an unflipped NSView counts up.
        let point = view.isFlipped ? point : CGPoint(x: point.x, y: view.bounds.height - point.y)
        #endif
        let world: SIMD3<Float>
        if built == .stage {
            guard let w = LabStage.groundPoint(at: point, in: view) else { return nil }
            world = w
        } else {
            let hits = view.raycast(from: point, allowing: .existingPlaneGeometry, alignment: .horizontal)
            let fallback = view.raycast(from: point, allowing: .estimatedPlane, alignment: .horizontal)
            guard let hit = hits.first ?? fallback.first else { return nil }
            world = SIMD3<Float>(hit.worldTransform.columns.3.x, hit.worldTransform.columns.3.y,
                                 hit.worldTransform.columns.3.z)
        }
        let local = anchor.convert(position: world, from: nil)
        return Play.floorPoint(localX: Double(local.x), localZ: Double(local.z))
    }

    @objc private func tap(_ gesture: UITapGestureRecognizer) {
        guard let view, let model else { return }
        let point = gesture.location(in: view)
        if built == .ar, anchor == nil {
            let hits = view.raycast(from: point, allowing: .existingPlaneGeometry, alignment: .horizontal)
            let fallback = view.raycast(from: point, allowing: .estimatedPlane, alignment: .horizontal)
            guard let hit = hits.first ?? fallback.first else {
                model.notice = PlayWords.noFloor
                return
            }
            // Yawed to the camera, so ahead on the stick is away from you.
            let root = AnchorEntity(world: hit.worldTransform)
            view.scene.addAnchor(root)
            build(on: root)
            anchor = root
            model.placed(onFloor: true)
            lastTick = CACurrentMediaTime()
            return
        }
        guard model.isPlaced else { return }
        // The tap path already speaks the view's own coordinates, so it skips
        // `floor(at:)`'s SwiftUI flip.
        model.tap(at: floorFromView(point))
    }

    private func floorFromView(_ point: CGPoint) -> Play.Point? {
        guard let view, let anchor else { return nil }
        if built == .stage {
            guard let w = LabStage.groundPoint(at: point, in: view) else { return nil }
            let local = anchor.convert(position: w, from: nil)
            return Play.floorPoint(localX: Double(local.x), localZ: Double(local.z))
        }
        let hits = view.raycast(from: point, allowing: .existingPlaneGeometry, alignment: .horizontal)
        let fallback = view.raycast(from: point, allowing: .estimatedPlane, alignment: .horizontal)
        guard let hit = hits.first ?? fallback.first else { return nil }
        let world = SIMD3<Float>(hit.worldTransform.columns.3.x, hit.worldTransform.columns.3.y,
                                 hit.worldTransform.columns.3.z)
        let local = anchor.convert(position: world, from: nil)
        return Play.floorPoint(localX: Double(local.x), localZ: Double(local.z))
    }

    // MARK: - each frame

    private func frame() {
        guard let model, model.isPlaced, let duck else { return }
        let now = CACurrentMediaTime()
        let dt = lastTick > 0 ? min(now - lastTick, 0.25) : 0
        lastTick = now

        if built == .ar, model.session.mode == .posehand { followPhone(model) } else { poseBase = nil }
        model.tick(dt: dt)
        let s = model.session

        // The duck.
        let position = place(s.duck)
        duck.position = position
        duck.orientation = yaw(s.duck.yaw)
        if let d = s.doing {
            let t = s.now - d.started
            switch d.kind {
            case .kick(let foot):
                if let clip = kicks[foot.rawValue] { duck.apply(jointAngles: clip.pose(at: t).jointAngles) }
            case .pose:
                if let angles = d.poseAngles(at: t) { duck.apply(jointAngles: angles) }
            }
        } else if s.isWalking, let walk {
            let clipSpeed = max(walk.deltaX / (Double(walk.frames.count) / walk.hz), 0.01)
            phase += max(abs(s.command.vx), 0.05) * dt / clipSpeed
            duck.apply(jointAngles: walk.pose(at: phase).jointAngles)
        } else if let stand {
            duck.apply(jointAngles: stand.pose(at: now.truncatingRemainder(dividingBy: 1000)).jointAngles)
        }
        stage?.follow(position)

        // The see-through duck.
        if let ghost {
            if let g = s.ghost {
                ghost.isEnabled = true
                ghost.position = place(g.pose)
                ghost.orientation = yaw(g.pose.yaw)
                if let angles = g.angles {
                    ghost.apply(jointAngles: angles)
                } else if let walk {
                    ghostPhase += dt
                    ghost.apply(jointAngles: walk.pose(at: ghostPhase).jointAngles)
                }
            } else {
                ghost.isEnabled = false
            }
        }

        // The ball.
        if let ball {
            if let b = s.ball {
                ball.isEnabled = true
                ball.position = place(Play.Pose(x: b.position.x, y: b.position.y)) + SIMD3<Float>(0, PlayMetric.ballRadius, 0)
            } else {
                ball.isEnabled = false
            }
        }

        // The floor marks, rebuilt only when they change.
        let wanted = s.markers
        if wanted != drawn { redraw(wanted) }
    }

    private func followPhone(_ model: PlayModel) {
        guard let view else { return }
        let t = view.cameraTransform
        let q = Play.Quat(x: Double(t.rotation.imag.x), y: Double(t.rotation.imag.y),
                          z: Double(t.rotation.imag.z), w: Double(t.rotation.real))
        let height = Double(t.translation.y)
        guard let base = poseBase else { poseBase = (q, height); return }
        model.session.setHandInputs(Play.handInputs(now: q, height: height, base: base.0, baseHeight: base.1))
    }

    private func place(_ p: Play.Pose) -> SIMD3<Float> {
        let l = Play.local(p.point)
        return SIMD3<Float>(Float(l.x), 0, Float(l.z))
    }

    private func yaw(_ a: Double) -> simd_quatf {
        simd_quatf(angle: Float(a), axis: SIMD3<Float>(0, 1, 0))
    }

    private func redraw(_ wanted: [PlaySession.Marker]) {
        drawn = wanted
        for child in Array(marks.children) { child.removeFromParent() }
        for m in wanted {
            switch m {
            case .line(let a, let b, let ink):
                marks.addChild(segment(a, b, ink: ink))
            case .ring(let c, let r, let ink):
                let n = 20
                for i in 0..<n {
                    let a0 = 2 * Double.pi * Double(i) / Double(n), a1 = 2 * Double.pi * Double(i + 1) / Double(n)
                    marks.addChild(segment(Play.Point(c.x + r * cos(a0), c.y + r * sin(a0)),
                                           Play.Point(c.x + r * cos(a1), c.y + r * sin(a1)), ink: ink))
                }
            case .dot(let p, let ink):
                let dot = ModelEntity(mesh: .generateSphere(radius: PlayMetric.dotRadius),
                                      materials: [UnlitMaterial(color: colour(ink))])
                dot.position = place(Play.Pose(x: p.x, y: p.y)) + SIMD3<Float>(0, PlayMetric.dotRadius, 0)
                marks.addChild(dot)
            }
        }
    }

    private func segment(_ a: Play.Point, _ b: Play.Point, ink: PlaySession.Marker.Ink) -> ModelEntity {
        let pa = place(Play.Pose(x: a.x, y: a.y)), pb = place(Play.Pose(x: b.x, y: b.y))
        let length = max(simd_distance(pa, pb), 0.001)
        let bar = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(length, PlayMetric.lineHeight, PlayMetric.lineWidth)),
                              materials: [UnlitMaterial(color: colour(ink))])
        bar.position = (pa + pb) / 2 + SIMD3<Float>(0, PlayMetric.lineHeight / 2, 0)
        let d = pb - pa
        bar.orientation = simd_quatf(angle: atan2(-d.z, d.x), axis: SIMD3<Float>(0, 1, 0))
        return bar
    }

    private func colour(_ ink: PlaySession.Marker.Ink) -> UIColor {
        switch ink {
        case .spot, .raceNext: return Theme.stage(.actionYellow, .light)
        case .plan: return Theme.stage(.actionLavender, .light)
        case .safe: return Theme.stage(.success, .light)
        case .safeHit: return Theme.stage(.critical, .light)
        case .laser: return Theme.stage(.stop, .light)
        case .race: return Theme.stage(.actionTeal, .light)
        }
    }
}
