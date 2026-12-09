import SwiftUI
import StudioKit
#if os(iOS)
import ARKit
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

    /// Called when the face asks for Stop. DriveView sends it down the one Stop path.
    var onStop: (() -> Void)?

    private var drive = HandsFreeDrive()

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
    }

    /// Stop came from elsewhere (the disc, a heard "stop", a takeover): back to waiting for the
    /// eyebrows, camera still on.
    func pause() {
        guard isOn else { return }
        drive.pause()
        publish(event: nil, sticks: .centred)
    }

    fileprivate func take(_ reading: HandsFreeDrive.Reading?) {
        guard isOn else { return }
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
        Task { @MainActor in self.take(reading) }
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
