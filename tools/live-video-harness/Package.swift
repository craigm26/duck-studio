// swift-tools-version:5.9
import PackageDescription

// macOS only. `scripts/live_video_check.py` copies the app's LiveVideoHost.swift in beside main.swift
// and duck-live.html beside the binary, so what runs is the app's own code.
let package = Package(
    name: "LiveVideoHarness",
    platforms: [.macOS(.v14)],
    dependencies: [.package(path: "../../StudioKit")],
    targets: [.executableTarget(name: "LiveVideoHarness", dependencies: ["StudioKit"])]
)
