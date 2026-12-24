import AppKit
import ImageIO
import StudioKit
import SwiftUI
import WebKit

// The app's live session (`DuckLiveVideo` over `LiveVideoHost` and duck-live.html) in real WebKit,
// against a stand-in duck in a second web view: H.264 video, a `control` channel the duck opens, and
// a camera mounted a quarter turn off. What it does not cover: Pollen's mediad, its encoder, and Wi-Fi.

// MARK: what LiveVideoHost.swift takes from the rest of the app

typealias UIView = NSView

@MainActor protocol UIViewRepresentable: NSViewRepresentable where NSViewType == NSView {
    func makeUIView(context: Context) -> NSView
    func updateUIView(_ uiView: NSView, context: Context)
}
extension UIViewRepresentable {
    func makeNSView(context: Context) -> NSView { makeUIView(context: context) }
    func updateNSView(_ view: NSView, context: Context) { updateUIView(view, context: context) }
}
enum DuckCameraFeed {
    static func decode(_ data: Data) -> CGImage? {
        CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
    }
}

// MARK: the stand-in duck

let duckPage = """
<!doctype html><canvas id=c width=640 height=360></canvas><script>
const tell = (m) => window.webkit.messageHandlers.duck.postMessage(JSON.stringify(m));
let pc, dc, n = 0; const moves = [];
const c = document.getElementById('c'), g = c.getContext('2d');
const draw = () => { g.fillStyle = '#0000ff'; g.fillRect(0, 0, 640, 360);
  g.fillStyle = '#ff0000'; g.fillRect(0, 0, 200, 120);
  g.fillStyle = (n++ % 2) ? '#fff' : '#000'; g.fillRect(600, 320, 40, 40); };
setInterval(draw, 50);
async function offer() {
  pc = new RTCPeerConnection();
  pc.onicecandidate = (e) => { if (e.candidate && e.candidate.candidate)
    tell({ ice: e.candidate.candidate, index: e.candidate.sdpMLineIndex }); };
  const stream = c.captureStream(20);
  const t = pc.addTransceiver(stream.getVideoTracks()[0], { direction: 'sendonly', streams: [stream] });
  const h264 = RTCRtpSender.getCapabilities('video').codecs.filter((k) => k.mimeType === 'video/H264');
  if (h264.length) t.setCodecPreferences(h264);
  dc = pc.createDataChannel('control', { ordered: true });
  dc.onmessage = (e) => { const m = JSON.parse(e.data);
    if (m.method === 'robot.move') moves.push(m.params);
    if (m.id === undefined) return;
    const result = m.method === 'media.video' ? { width: 640, height: 360, rotate: 90 } : { ok: true };
    dc.send(JSON.stringify({ jsonrpc: '2.0', id: m.id, result })); };
  await pc.setLocalDescription(await pc.createOffer());
  return pc.localDescription.sdp;
}
async function answered(sdp) { await pc.setRemoteDescription({ type: 'answer', sdp }); return true; }
async function candidate(candidate, index) { await pc.addIceCandidate({ candidate, sdpMLineIndex: index }); return true; }
</script>
"""

@MainActor final class StandInDuck: NSObject, WKScriptMessageHandler, WKNavigationDelegate, DuckSignaller {
    let view: WKWebView
    private var queue: [DuckSignalling.Inbound?] = [.welcome(peerId: "studio")]
    private var parked: CheckedContinuation<DuckSignalling.Inbound?, Never>?
    private var ready: CheckedContinuation<Void, Never>?

    override init() {
        let configuration = WKWebViewConfiguration()
        // A robot offers its real address. WebKit would hide this one behind an mDNS name.
        let hide = NSSelectorFromString("_setICECandidateFilteringEnabled:")
        if configuration.preferences.responds(to: hide) {
            typealias Setter = @convention(c) (NSObject, Selector, Bool) -> Void
            unsafeBitCast(configuration.preferences.method(for: hide), to: Setter.self)(configuration.preferences, hide, false)
        }
        view = WKWebView(frame: NSRect(x: 0, y: 0, width: 640, height: 360), configuration: configuration)
        super.init()
        configuration.userContentController.add(self, name: "duck")
        view.navigationDelegate = self
    }

    func load() async {
        await withCheckedContinuation { ready = $0; view.loadHTMLString(duckPage, baseURL: nil) }
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { ready?.resume(); ready = nil }

    func say(_ message: DuckSignalling.Inbound?) {
        if let parked { self.parked = nil; parked.resume(returning: message) } else { queue.append(message) }
    }
    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let text = message.body as? String,
              let top = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
              let ice = top["ice"] as? String else { return }
        say(.ice(sessionId: "s", candidate: ice, sdpMLineIndex: top["index"] as? Int ?? 0))
    }
    func js(_ script: String, _ arguments: [String: Any] = [:]) async throws -> Any? {
        try await view.callAsyncJavaScript(script, arguments: arguments, contentWorld: .page)
    }

    func send(_ message: Data) async throws {
        guard let top = try JSONSerialization.jsonObject(with: message) as? [String: Any] else { return }
        switch top["type"] as? String {
        case "list": say(.producers([.init(id: "p", name: "stand-in")]))
        case "startSession":
            say(.sessionStarted(sessionId: "s", peerId: "p"))
            let sdp = try await js("return await offer();") as? String ?? ""
            print("offer has H.264:", sdp.contains("H264"))
            say(.sdp(sessionId: "s", type: "offer", sdp: sdp))
        case "peer":
            if let sdp = (top["sdp"] as? [String: Any])?["sdp"] as? String {
                print("answer keeps H.264:", sdp.contains("H264"))
                _ = try await js("return await answered(sdp);", ["sdp": sdp])
            } else if let ice = top["ice"] as? [String: Any], let candidate = ice["candidate"] as? String {
                _ = try? await js("return await candidate(c, i);", ["c": candidate, "i": ice["sdpMLineIndex"] as? Int ?? 0])
            }
        default: break
        }
    }
    func next() async throws -> DuckSignalling.Inbound? {
        if !queue.isEmpty { return queue.removeFirst() }
        return await withCheckedContinuation { parked = $0 }
    }
    func close() async { say(nil) }
}

// MARK: the run

@MainActor var failures = 0
@MainActor func check(_ what: String, _ ok: Bool) { print(ok ? "PASS" : "FAIL", what); if !ok { failures += 1 } }

func colour(_ image: CGImage, _ fx: Double, _ fy: Double) -> (Int, Int, Int) {
    var px = [UInt8](repeating: 0, count: 4)
    let g = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    let x = fx * Double(image.width), y = (1 - fy) * Double(image.height)
    g.draw(image, in: CGRect(x: -x, y: -y, width: Double(image.width), height: Double(image.height)))
    return (Int(px[0]), Int(px[1]), Int(px[2]))
}

@MainActor func run() async {
    let host = LiveVideoHost(), duck = StandInDuck()
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 400), styleMask: [.titled],
                          backing: .buffered, defer: false)
    window.contentView?.addSubview(duck.view)
    window.contentView?.addSubview(host.container)
    window.orderFrontRegardless()
    await duck.load()
    // Drawn from here, because WebKit slows the timers of a page on a Mac with no screen.
    let drawing = Task { @MainActor in
        while !Task.isCancelled {
            _ = try? await duck.js("draw(); return true;")
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
    }
    defer { drawing.cancel() }

    let live = DuckLiveVideo(name: "stand-in", signaller: duck, connection: host.connection())
    let states = live.peer.states()
    Task { await live.peer.read() }
    let began = Date()
    do { try await live.open() } catch { check("session opened (\(error))", false); return }
    print(String(format: "control channel open after %.2f s", Date().timeIntervalSince(began)))
    check("session opened", true)

    var got: [CGImage] = []
    let pictures = host.pictures()
    let collect = Task { @MainActor in for await p in pictures { got.append(p) } }
    try? await Task.sleep(nanoseconds: 4_000_000_000)
    let stats = """
        const out = {}; (await pc.getStats()).forEach((s) => {
          if (s.type === "outbound-rtp" && s.kind === "video") { out.sent = s.framesEncoded; } });
        return JSON.stringify(out);
        """
    print("the stand-in encoded:", (try? await duck.js(stats)) as? String ?? "?")
    print("pictures in 4 s:", got.count, got.last.map { "\($0.width)x\($0.height)" } ?? "")
    check("pictures arrive (at least 5 a second)", got.count >= 20)
    if let last = got.last {
        check("the picture is upright", last.height > last.width)
        let topRight = colour(last, 0.9, 0.1), topLeft = colour(last, 0.1, 0.1)
        print("top right", topRight, "top left", topLeft)
        check("turned the right way", topRight.0 > 150 && topRight.2 < 100 && topLeft.2 > 150 && topLeft.0 < 100)
    }

    let asked = Date()
    let reply = try? await live.peer.call(.stop)
    print(String(format: "robot.stop answered in %.0f ms", Date().timeIntervalSince(asked) * 1000))
    check("robot.stop is answered", reply != nil && reply?.failure == nil)
    let driving = Date()
    for _ in 0..<40 {
        try? await live.peer.notify(.move(.init(vx: 0.1, vy: 0, vyaw: 0)))
        try? await Task.sleep(nanoseconds: 50_000_000)
    }
    print(String(format: "40 twists at 20 Hz took %.2f s", Date().timeIntervalSince(driving)))
    try? await Task.sleep(nanoseconds: 200_000_000)
    let moves = (try? await duck.js("return moves.length;")) as? Int ?? 0
    print("twists the duck heard:", moves, "of 40")
    check("twists arrive", moves >= 38)

    _ = try? await duck.js("pc.close(); return true;")
    let ended = Date()
    await withTaskGroup(of: Bool.self) { group in
        group.addTask { for await _ in states {}; return true }
        group.addTask { try? await Task.sleep(nanoseconds: 20_000_000_000); return false }
        let ok = await group.next() ?? false
        group.cancelAll()
        print(String(format: "end noticed after %.1f s", Date().timeIntervalSince(ended)))
        check("the duck going away ends the link", ok)
    }
    collect.cancel()
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
Task { @MainActor in
    await run()
    print(failures == 0 ? "LIVE VIDEO: ok" : "LIVE VIDEO: \(failures) failed")
    exit(failures == 0 ? 0 : 1)
}
DispatchQueue.main.asyncAfter(deadline: .now() + 60) { print("LIVE VIDEO: timed out"); exit(2) }
app.run()
