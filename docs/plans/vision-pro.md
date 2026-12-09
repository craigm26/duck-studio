# Microduck Studio on Apple Vision Pro

Status: preparation, 2026-12-09. Nothing here is built for visionOS yet.

## The two paths, and the order

1. **The iPad app on Vision Pro, as it is.** Vision Pro runs iPad apps in a
   window ("Designed for iPad"). No code, no new build: it is a switch on app
   6806299485 in App Store Connect (Pricing and Availability, Apple Vision Pro).
   It goes with the first production release, not before. Every camera mode
   already refuses with a sentence on a device that cannot do it
   (`CameraAvailability`), and Hands-free is not offered without a TrueDepth
   camera (`HandsFreeFace.isSupported`), so nothing on screen is a dead control.
   Check that in the visionOS simulator before ticking the switch.
2. **A native visionOS slice of the same target.** `supportedDestinations`
   becomes `[iOS, macOS, visionOS]`, the same bundle id and the same app record
   (a platform added to 6806299485, not a new app: the 2027 plan allows no new
   App Store apps, and separate records are the 4.3(a) risk this account has
   already paid for). This is where Vision Pro earns its place: the duck at real
   size in the room, and driving it with your head.

## What visionOS gives an app, and what it does not

- **Head pose: yes.** ARKit's `WorldTrackingProvider` answers a `DeviceAnchor`,
  the head's position and direction. That is `HandsFreeDrive.Reading.turn` and
  `.nod` with no other change.
- **Face expressions: no.** No eyebrows, no jaw for third-party apps. So go and
  stop are a pinch: `HandsFreeDrive.engage(_:at:)` and `askStop()` (added
  2026-12-09, tested in `HandsFreeDriveTests`), with the `Words.Pinch` lines.
  "Stop" said aloud still works through `DuckListener`.
- **ARKit data only inside an open immersive space.** Head pose, planes, hands:
  all stop when the app is only a window. Hands-free and "Your floor" therefore
  live in the immersive space; the window keeps the sticks and a game
  controller, which visionOS supports.
- **No camera frames.** The main camera is enterprise-only. Mimic from the
  camera, Follow me and the setup-code QR scan are not offered on visionOS;
  Room capture becomes `SceneReconstructionProvider` or is not offered.
- **Planes: yes.** `PlaneDetectionProvider` finds the floor, so "Your floor" is
  the duck drawn on the real floor, which is the best thing this device does.

## The native slice, in order

1. **Compile gate.** `python3 scripts/mac_compile_check.py --worktree --platform
   visionos` exists now. Confirm the Mac has the visionOS platform installed
   (`xcodebuild -showsdks`). Then add visionOS to `supportedDestinations` on a
   branch and read the errors. Expect them in the `#else` branches of `#if
   os(iOS)` that were written for the Mac: on visionOS `os(iOS)` and
   `os(macOS)` are both false. Files to look at first: `MacPlatform.swift`,
   `PlayView.swift`, `PoseCaptureView.swift`, `PhoneBench.swift` (AppKit), and
   the twelve `import ARKit` files (iOS ARKit classes do not exist on visionOS).
   StudioKit needs `.visionOS(.v2)` in `platforms`, and `StudioMCP`'s
   `.when(platforms: [.iOS, .macOS])` needs `.visionOS`.
2. **Window first.** The app in a window, sticks and controller only, every
   camera mode refused by `CameraAvailability` with a visionOS dependent.
3. **The duck in the room.** An immersive space: RealityKit + `DuckRender`, the
   floor from `PlaneDetectionProvider`, the same bench and the same
   `DuckDrive` twist.
4. **Hands-free with the head.** A `HandsFreeHead` reader beside
   `HandsFreeFace`: device anchor to `Reading` (brow and jaw at zero), pinch to
   `engage`, pinch again to `askStop`, which calls `stopNow()`. Same
   `rawSticks` slot, same takeover rules.
5. **Stop is always reachable** in the space as well as the window: an
   ornament or attachment carrying `StopPill`, and "stop" by voice.

## Review and privacy, learned from HearAura 1.7.0

HearAura 1.7.0 was rejected under 2.5.1 because App Review could not find the
TrueDepth feature the binary linked. For every sensor this app uses, the review
notes give the exact taps to reach it (see `docs/release/2.0-review-notes.txt`,
step 7), the purpose string names the feature, and the privacy policy says what
is read and that it is not kept. A Vision Pro slice adds world-sensing and
hand-tracking purpose strings (`NSWorldSensingUsageDescription`,
`NSHandsTrackingUsageDescription`) and the same three things for each.

## Budget

Compile checks are free and unlimited. A visionOS build is an upload on the
version train like any other: batch it with the iOS and macOS build of the same
session, one upload per app per session.
