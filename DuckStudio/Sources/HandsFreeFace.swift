import SwiftUI
import StudioKit
#if os(iOS)
import ARKit
import Vision
#endif

/// The front TrueDepth camera, read for `HandsFreeDrive`: where the head points, how far the
/// brows are up, how far the jaw is open. Nothing else.
///
/// IT READS AND THE KIT DECIDES. This file turns an `ARFaceAnchor` into a `HandsFreeDrive.Reading`
/// and hands it over; every threshold, the dead zone, engage and stop are `HandsFreeDrive`'s, under
/// `swift test`. What comes back is a pair of sticks for DriveView's `rawSticks`, and a stop for
/// DriveView's one Stop path.
///
/// NOTHING IS RECORDED. ARKit hands over a face mesh and blend shapes each frame; four numbers are
/// taken from them and the frame is dropped. No image is kept, written or sent.
///
/// THE CAMERA IS SHARED, so this is never on while "Your floor" is: DriveView turns it off on a
/// venue change, and the chip is not offered on that venue.
@MainActor
final class HandsFreeFace: NSObject, ObservableObject {

    @Published private(set) var sticks: DuckDrive.Sticks = .centred
    @Published private(set) var phase: HandsFreeDrive.Phase = .off
    /// The status line, from the kit, or nil when off.
    @Published private(set) var line: String?
    /// Why it cannot start here, from the kit, or nil.
    @Published private(set) var refusal: String?

    /// Whether the front camera sees a hand right now, for the teaching sheet.
    @Published private(set) var handSeen = false
    /// Whether a stop sign has been taught on this device.
    @Published private(set) var hasStopSign = false
    /// Why the taught stop sign is not being watched for, or nil.
    @Published private(set) var signNote: String?
    /// True while the teaching sheet is up: the face does not drive, and no sign stops anything.
    @Published private(set) var teaching = false

    /// Called when the face asks for Stop. DriveView sends it down the one Stop path.
    var onStop: (() -> Void)?

    private var drive = HandsFreeDrive()

    // MARK: the taught stop sign (`Signs`), read from the same camera frames

    private var book: Signs.Book? = SignBookFile.load()
    private var watch: Signs.Watch?
    /// The frames of the take being recorded, or nil when not recording.
    private var recording: [Signs.Frame]?
    #if os(iOS)
    private let hands = HandReader()
    #endif
    private var lastHandTime = -Double.infinity
    /// How the device was held when `rewatch()` last ran.
    private var watchedView: String?

    override init() {
        super.init()
        hasStopSign = book?.commands.contains(.stop) == true && book?.isCurrent == true
    }

    /// Whether this device has the camera hands-free needs.
    static var isSupported: Bool {
        #if os(iOS)
        return ARFaceTrackingConfiguration.isSupported
        #else
        return false
        #endif
    }

    #if os(iOS)
    private var session: ARSession?
    #endif

    var isOn: Bool { phase != .off }

    func turnOn(duck: DuckIdentity.Kind) {
        guard !isOn else { return }
        #if os(iOS)
        guard Self.isSupported else {
            refusal = HandsFreeDrive.Words.notOnThisDevice
            return
        }
        if let blocked = CameraDoor.availability.refusal(for: .handsFree) {
            refusal = blocked
            return
        }
        refusal = nil
        drive.turnOn(duck: duck)
        publish(event: nil, sticks: .centred)
        rewatch()
        let session = ARSession()
        session.delegate = self
        let config = ARFaceTrackingConfiguration()
        config.maximumNumberOfTrackedFaces = 1
        session.run(config, options: [.resetTracking, .removeExistingAnchors])
        self.session = session
        #else
        refusal = HandsFreeDrive.Words.notOnThisDevice
        #endif
    }

    func turnOff() {
        #if os(iOS)
        session?.pause()
        session?.delegate = nil
        session = nil
        #endif
        drive.turnOff()
        publish(event: nil, sticks: .centred)
        watch = nil
        recording = nil
        teaching = false
        handSeen = false
        signNote = nil
    }

    /// Stop came from elsewhere (the disc, a heard "stop", a takeover): back to waiting for the
    /// eyebrows, camera still on.
    func pause() {
        guard isOn else { return }
        drive.pause()
        watch?.reset()
        publish(event: nil, sticks: .centred)
    }

    // MARK: teaching the stop sign

    /// The teaching sheet opened: the face stops driving until it closes.
    func beginTeaching() {
        guard isOn else { return }
        drive.pause()
        publish(event: nil, sticks: .centred)
        teaching = true
    }

    /// Record one take until `finishTake()`.
    func startTake() {
        guard teaching else { return }
        recording = []
    }

    /// The frames since `startTake()`.
    func finishTake() -> [Signs.Frame] {
        defer { recording = nil }
        return recording ?? []
    }

    /// Keep a finished enrolment as this device's stop sign.
    func keep(_ enrolment: Signs.Enrolment) {
        guard enrolment.isDone else { return }
        var next = Signs.Book(view: Self.currentView())
        if let old = book, old.isCurrent, old.view == next.view {
            next = old
        }
        enrolment.save(into: &next)
        book = next
        SignBookFile.save(next)
        hasStopSign = true
    }

    func forgetStopSign() {
        book = nil
        SignBookFile.save(nil)
        hasStopSign = false
        rewatch()
    }

    /// The teaching sheet closed: back to waiting for the eyebrows, watching for the sign.
    func endTeaching() {
        teaching = false
        recording = nil
        rewatch()
    }

    /// Watch for the taught sign if there is one and the device is held the way it was taught.
    private func rewatch() {
        guard isOn, let book, book.isCurrent, !book.commands.isEmpty else {
            watch = nil
            signNote = nil
            watchedView = nil
            return
        }
        let view = Self.currentView()
        watchedView = view
        watch = Signs.Watch(book: book, view: view)
        signNote = watch == nil ? Signs.Words.otherWay : nil
    }

    /// How the device is held, as the sign book stores it.
    static func currentView() -> String {
        #if os(iOS)
        let scene = UIApplication.shared.connectedScenes.lazy
            .compactMap { $0 as? UIWindowScene }.first
        switch scene?.interfaceOrientation {
        case .portrait?: return "portrait"
        case .portraitUpsideDown?: return "portraitUpsideDown"
        case .landscapeLeft?: return "landscapeLeft"
        case .landscapeRight?: return "landscapeRight"
        default: return "unknown"
        }
        #else
        return "unknown"
        #endif
    }

    /// One frame of hands, from the hand reader.
    fileprivate func see(_ frame: Signs.Frame) {
        guard isOn else { return }
        if handSeen != frame.hasHand { handSeen = frame.hasHand }
        if recording != nil {
            recording?.append(frame)
            return
        }
        guard !teaching, watch != nil else { return }
        if watch?.see(frame) == .stop, let event = drive.askStop() {
            onStop?()
            publish(event: event, sticks: .centred)
            line = Signs.Words.stoppedBySign
        }
    }

    fileprivate func take(_ reading: HandsFreeDrive.Reading?) {
        guard isOn, !teaching else { return }
        let out = drive.read(reading, at: Date())
        if out.event == .stopAsked { onStop?() }
        publish(event: out.event, sticks: out.sticks)
    }

    private func publish(event: HandsFreeDrive.Event?, sticks: DuckDrive.Sticks) {
        if self.sticks != sticks { self.sticks = sticks }
        if phase != drive.phase { phase = drive.phase }
        // A LINE ONLY CHANGES ON A PHASE CHANGE OR AN EVENT, so the waiting line stays "stopped"
        // after a stop until the next engage, rather than flicking back to the plain prompt.
        if event != nil || line == nil || drive.phase == .off || drive.phase == .driving {
            let next = HandsFreeDrive.Words.line(drive.phase, after: event)
            if line != next { line = next }
        }
    }
}

#if os(iOS)
extension HandsFreeFace: ARSessionDelegate {

    nonisolated func session(_ session: ARSession, didUpdate frame: ARFrame) {
        let reading = frame.anchors.lazy
            .compactMap { $0 as? ARFaceAnchor }
            .first { $0.isTracked }
            .map { Self.reading(from: $0, cameraAt: frame.camera.transform.columns.3) }
        let image = frame.capturedImage
        let time = frame.timestamp
        Task { @MainActor in
            self.take(reading)
            self.offerHands(image, at: time)
        }
    }

    /// Hands are read about fifteen times a second, and only while a sign is taught or being
    /// taught; a frame that arrives while the last one is still being read is skipped.
    private func offerHands(_ image: CVPixelBuffer, at time: TimeInterval) {
        guard isOn, time - lastHandTime >= 1.0 / 15 else { return }
        // Turned since the last look: watch again, or say why not.
        if hasStopSign, !teaching, watchedView != Self.currentView() { rewatch() }
        guard teaching || watch != nil else { return }
        lastHandTime = time
        hands.read(image, at: time) { [weak self] frame in
            Task { @MainActor in self?.see(frame) }
        }
    }

    nonisolated func session(_ session: ARSession, didFailWithError error: Error) {
        Task { @MainActor in self.take(nil) }
    }

    /// The face anchor as the kit's four numbers.
    ///
    /// WHERE THE CAMERA IS, SEEN FROM THE FACE, which is the same answer in portrait and landscape.
    /// ARKit's face frame has +x toward the face's own left (the viewer's right), +y up and +z out
    /// of the face. A head turned to its own right sees the camera off to its left (+x); a chin
    /// tipped down sees it above (+y). Both transforms are in world space, so the camera's world
    /// position, taken into the face's frame, is the answer.
    nonisolated static func reading(from face: ARFaceAnchor,
                                    cameraAt position: SIMD4<Float>) -> HandsFreeDrive.Reading {
        let camera = simd_inverse(face.transform) * position
        let turn = Double(atan2(camera.x, camera.z))
        let nod = Double(atan2(camera.y, camera.z))
        let brow = face.blendShapes[.browInnerUp]?.doubleValue ?? 0
        let jaw = face.blendShapes[.jawOpen]?.doubleValue ?? 0
        return HandsFreeDrive.Reading(turn: turn, nod: nod, browRaise: brow, jawOpen: jaw)
    }
}
#endif

#if os(iOS)
/// Apple's Vision hand pose, off the main thread: a camera frame in, `Signs.Frame` out.
///
/// The picture is read and let go; only the 21 joint positions of each hand travel on.
private final class HandReader: @unchecked Sendable {
    private let queue = DispatchQueue(label: "duckstudio.hands", qos: .userInitiated)
    private let lock = NSLock()
    private var busy = false

    /// Vision's joints in `Signs`' order (MediaPipe's): wrist, thumb, then each finger from the
    /// knuckle out.
    private static let order: [VNHumanHandPoseObservation.JointName] = [
        .wrist,
        .thumbCMC, .thumbMP, .thumbIP, .thumbTip,
        .indexMCP, .indexPIP, .indexDIP, .indexTip,
        .middleMCP, .middlePIP, .middleDIP, .middleTip,
        .ringMCP, .ringPIP, .ringDIP, .ringTip,
        .littleMCP, .littlePIP, .littleDIP, .littleTip,
    ]

    func read(_ image: CVPixelBuffer, at time: TimeInterval,
              done: @escaping @Sendable (Signs.Frame) -> Void) {
        lock.lock()
        guard !busy else { lock.unlock(); return }
        busy = true
        lock.unlock()
        queue.async { [self] in
            defer { lock.lock(); busy = false; lock.unlock() }
            let request = VNDetectHumanHandPoseRequest()
            request.maximumHandCount = 2
            // THE CAMERA'S OWN ORIENTATION, ALWAYS. Teaching and watching read the picture the
            // same way, and the sign book records how the device was held, so a sign is only
            // matched against takes made the same way up.
            let handler = VNImageRequestHandler(cvPixelBuffer: image, orientation: .up)
            var left: Signs.Hand?
            var right: Signs.Hand?
            if (try? handler.perform([request])) != nil {
                for hand in request.results ?? [] {
                    guard let found = try? hand.recognizedPoints(.all) else { continue }
                    let points: [SIMD2<Double>?] = Self.order.map { name in
                        guard let p = found[name], p.confidence > 0.3 else { return nil }
                        return SIMD2(Double(p.location.x), Double(p.location.y))
                    }
                    let shaped = Signs.Hand(points: points)
                    let wristX = points[0]?.x ?? 0.5
                    switch hand.chirality {
                    case .left: if left == nil { left = shaped } else { right = shaped }
                    case .right: if right == nil { right = shaped } else { left = shaped }
                    default: if wristX < 0.5, left == nil { left = shaped } else { right = shaped }
                    }
                }
            }
            done(Signs.Frame(time: time, left: left, right: right))
        }
    }
}

#endif

/// The taught signs on this device: one small JSON file in Application Support.
private enum SignBookFile {
    static var url: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SignBook.json")
    }

    static func load() -> Signs.Book? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Signs.Book.self, from: data)
    }

    static func save(_ book: Signs.Book?) {
        guard let book else {
            try? FileManager.default.removeItem(at: url)
            return
        }
        guard let data = try? JSONEncoder().encode(book) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}
