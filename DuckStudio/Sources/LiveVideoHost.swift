import SwiftUI
import WebKit
import ImageIO
import StudioKit

/// The WebRTC stack behind `DuckLiveVideo`: WebKit's own, in a page this app ships.
///
/// WHY A WEB VIEW. iOS and macOS have no public WebRTC API, and the usual answer is a large
/// third-party binary. WebKit already contains a WebRTC stack and is updated with the system.
/// The page (`duck-live.html`) holds the peer connection and nothing else: signalling goes through
/// the encrypted gateway in Swift, and the page never opens a socket or loads anything.
///
/// IT IS IN THE VIEW HIERARCHY for `PhoneBenchHost`'s reason: a web view that is in no window has
/// its process suspended, and the channel that steers the duck lives in that process.
@MainActor
final class LiveVideoHost: NSObject, ObservableObject {

    /// The 1×1 `LiveVideoHostView` puts in the window.
    let container: UIView = {
        let view = UIView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
#if os(iOS)
        view.isUserInteractionEnabled = false
#endif
        return view
    }()

    private var webView: WKWebView?
    private var loaded: CheckedContinuation<Void, Error>?
    private var events: AsyncStream<DuckLiveVideo.Event>.Continuation?
    private var asking: Task<Void, Never>?
    private var watchers: [UUID: AsyncStream<CGImage>.Continuation] = [:]
    private(set) var isLive = false

    /// The pictures as they arrive, newest only, for as long as the session lasts.
    func pictures() -> AsyncStream<CGImage> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            guard isLive else { continuation.finish(); return }
            let id = UUID()
            watchers[id] = continuation
            ask()
            continuation.onTermination = { [weak self] _ in
                Task { @MainActor in self?.watchers[id] = nil }
            }
        }
    }

    /// Ten pictures a second at most, and only while something is watching. ASKED FROM HERE, because
    /// WebKit slows a hidden page's own timers.
    private func ask() {
        guard asking == nil else { return }
        asking = Task { [weak self] in
            while !Task.isCancelled {
                let began = Date()
                guard let self, self.isLive, !self.watchers.isEmpty else { break }
                if let text = try? await self.run("return await livePicture();") as? String,
                   let jpeg = Data(base64Encoded: text), let picture = DuckCameraFeed.decode(jpeg) {
                    self.watchers.values.forEach { $0.yield(picture) }
                }
                let rest = max(0.1 - Date().timeIntervalSince(began), 0.01)
                try? await Task.sleep(nanoseconds: UInt64(rest * 1_000_000_000))
            }
            // A cancelled loop has already been replaced or dropped by `shutDown`.
            if !Task.isCancelled { self?.asking = nil }
        }
    }

    /// A fresh connection for one session. One at a time: an earlier one is closed.
    func connection() -> any DuckPeerConnection {
        shutDown()
        var carry: AsyncStream<DuckLiveVideo.Event>.Continuation!
        let stream = AsyncStream<DuckLiveVideo.Event> { carry = $0 }
        events = carry
        return Connection(host: self, stream: stream)
    }

    enum PageFailure: Error { case missing, gone }

    fileprivate func start() async throws {
        guard let page = Bundle.main.url(forResource: "duck-live", withExtension: "html") else {
            throw PageFailure.missing
        }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.mediaTypesRequiringUserActionForPlayback = []
#if os(iOS)
        configuration.allowsInlineMediaPlayback = true
#endif
        configuration.userContentController.addScriptMessageHandler(WeakHandler(self), contentWorld: .page,
                                                                    name: "live")
        let view = WKWebView(frame: container.bounds, configuration: configuration)
        view.navigationDelegate = self
        container.addSubview(view)
        webView = view
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            loaded = continuation
            view.loadFileURL(page, allowingReadAccessTo: page)
        }
        _ = try await run("liveStart(); return true;")
        isLive = true
    }

    @discardableResult
    fileprivate func run(_ script: String, _ arguments: [String: Any] = [:]) async throws -> Any? {
        guard let webView else { throw PageFailure.gone }
        return try await webView.callAsyncJavaScript(script, arguments: arguments, contentWorld: .page)
    }

    /// Drop the page. The peer connection goes with it.
    fileprivate func shutDown() {
        isLive = false
        asking?.cancel(); asking = nil
        loaded?.resume(throwing: PageFailure.gone); loaded = nil
        events?.finish(); events = nil
        watchers.values.forEach { $0.finish() }
        watchers = [:]
        guard let webView else { return }
        self.webView = nil
        webView.navigationDelegate = nil
        webView.configuration.userContentController.removeAllScriptMessageHandlers()
        // Closed by name first, so the duck hears it now and not when WebKit frees the page.
        webView.evaluateJavaScript("liveClose(); true") { _, _ in webView.removeFromSuperview() }
    }

    fileprivate func heard(_ body: Any, from sender: WKWebView?) {
        guard sender === webView, let message = body as? [String: Any],
              let kind = message["kind"] as? String else { return }
        switch kind {
        case "candidate":
            guard let candidate = message["candidate"] as? String else { return }
            events?.yield(.candidate(candidate, sdpMLineIndex: (message["index"] as? NSNumber)?.intValue ?? 0))
        case "open": events?.yield(.controlOpen)
        case "closed": events?.yield(.controlClosed)
        case "failed": events?.yield(.failed)
        case "line":
            if let line = message["line"] as? String { events?.yield(.line(Data(line.utf8))) }
        default: return
        }
    }

    /// One session's hold on the page. After a newer session starts, this one can do nothing.
    private final class Connection: DuckPeerConnection, @unchecked Sendable {
        private let host: LiveVideoHost
        private let stream: AsyncStream<DuckLiveVideo.Event>
        /// Main actor only.
        private var view: WKWebView?
        private var closed = false

        init(host: LiveVideoHost, stream: AsyncStream<DuckLiveVideo.Event>) {
            self.host = host
            self.stream = stream
        }

        func events() -> AsyncStream<DuckLiveVideo.Event> { stream }

        @MainActor func start() async throws {
            guard !closed else { throw PageFailure.gone }
            try await host.start()
            view = host.webView
        }

        @MainActor private func run(_ script: String, _ arguments: [String: Any]) async throws -> Any? {
            guard !closed, let view, view === host.webView else { throw PageFailure.gone }
            return try await host.run(script, arguments)
        }

        @MainActor func answer(offer: String) async throws -> String {
            guard let sdp = try await run("return await liveAnswer(sdp);", ["sdp": offer]) as? String else {
                throw PageFailure.gone
            }
            return sdp
        }

        @MainActor func add(candidate: String, sdpMLineIndex: Int) async throws {
            _ = try await run("return await liveCandidate(candidate, index);",
                              ["candidate": candidate, "index": sdpMLineIndex])
        }

        @MainActor func send(line: Data, droppable: Bool) async throws {
            let text = String(decoding: line, as: UTF8.self).trimmingCharacters(in: .newlines)
            _ = try await run("return liveSend(line, droppable);", ["line": text, "droppable": droppable])
        }

        func close() {
            Task { @MainActor in
                guard !self.closed else { return }
                self.closed = true
                if let view = self.view, view === self.host.webView { self.host.shutDown() }
            }
        }
    }

    /// `WKUserContentController` keeps its handler alive; this keeps it from keeping the host.
    private final class WeakHandler: NSObject, WKScriptMessageHandlerWithReply {
        private weak var host: LiveVideoHost?
        init(_ host: LiveVideoHost) { self.host = host }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage,
                                   replyHandler: @escaping (Any?, String?) -> Void) {
            host?.heard(message.body, from: message.webView)
            replyHandler(true, nil)
        }
    }
}

extension LiveVideoHost: WKNavigationDelegate {
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loaded?.resume(); loaded = nil
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        loaded?.resume(throwing: error); loaded = nil
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                 withError error: Error) {
        loaded?.resume(throwing: error); loaded = nil
    }

    /// iOS can end a web view's process at any time. The channel is gone with it, so say so.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        events?.yield(.failed)
    }
}

/// Puts the page's 1×1 in the window, beside the phone bench's.
struct LiveVideoHostView: UIViewRepresentable {
    let host: LiveVideoHost
    func makeUIView(context: Context) -> UIView { host.container }
    func updateUIView(_ uiView: UIView, context: Context) {}
}
