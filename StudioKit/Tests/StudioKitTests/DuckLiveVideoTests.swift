import XCTest
@testable import StudioKit

/// A live session against a scripted `mediad` and a scripted WebRTC stack. The real stack is
/// exercised on a Mac by `scripts/live_video_check.py`.
final class DuckLiveVideoTests: XCTestCase {

    /// Answers as webrtcsink's signalling server does.
    private actor Robot: DuckSignaller {
        var sent: [[String: Any]] = []
        private var queue: [DuckSignalling.Inbound?] = [.welcome(peerId: "me")]
        private var parked: CheckedContinuation<DuckSignalling.Inbound?, Never>?
        private let producers: [DuckSignalling.Producer]
        private(set) var closed = false

        init(producers: [DuckSignalling.Producer] = [.init(id: "p1", name: "Ducky", release: "0.25.1")]) {
            self.producers = producers
        }

        func say(_ message: DuckSignalling.Inbound?) {
            if let parked { self.parked = nil; parked.resume(returning: message) } else { queue.append(message) }
        }

        func send(_ message: Data) async throws {
            let top = try XCTUnwrap(JSONSerialization.jsonObject(with: message) as? [String: Any])
            sent.append(top)
            switch top["type"] as? String {
            case "list": say(.producers(producers))
            case "startSession":
                say(.sessionStarted(sessionId: "s1", peerId: "p1"))
                say(.sdp(sessionId: "s1", type: "offer", sdp: "the offer"))
                say(.ice(sessionId: "someone else", candidate: "not ours", sdpMLineIndex: 0))
                say(.ice(sessionId: "s1", candidate: "robot candidate", sdpMLineIndex: 1))
            default: break
            }
        }

        func next() async throws -> DuckSignalling.Inbound? {
            if !queue.isEmpty { return queue.removeFirst() }
            if closed { return nil }
            return await withCheckedContinuation { parked = $0 }
        }

        func close() { closed = true; parked?.resume(returning: nil); parked = nil }
        func types() -> [String] { sent.compactMap { $0["type"] as? String } }
        func answer() -> String? {
            sent.compactMap { ($0["sdp"] as? [String: Any])?["sdp"] as? String }.first
        }
        func candidates() -> [String] {
            sent.compactMap { ($0["ice"] as? [String: Any])?["candidate"] as? String }
        }
    }

    private final class Stack: DuckPeerConnection, @unchecked Sendable {
        private let lock = NSLock()
        private var carry: AsyncStream<DuckLiveVideo.Event>.Continuation!
        private let stream: AsyncStream<DuckLiveVideo.Event>
        private var log: [String] = []
        let opensControl: Bool

        init(opensControl: Bool = true) {
            self.opensControl = opensControl
            var c: AsyncStream<DuckLiveVideo.Event>.Continuation!
            stream = AsyncStream { c = $0 }
            carry = c
        }

        private func note(_ s: String) { lock.lock(); log.append(s); lock.unlock() }
        var said: [String] { lock.lock(); defer { lock.unlock() }; return log }
        func report(_ event: DuckLiveVideo.Event) { carry.yield(event) }

        func events() -> AsyncStream<DuckLiveVideo.Event> { stream }
        func start() async throws { note("start") }
        func answer(offer: String) async throws -> String {
            note("answer \(offer)")
            report(.candidate("our candidate", sdpMLineIndex: 0))
            return "the answer"
        }
        func add(candidate: String, sdpMLineIndex: Int) async throws {
            note("add \(candidate) \(sdpMLineIndex)")
            if opensControl { report(.controlOpen) }
        }
        func send(line: Data, droppable: Bool) async throws {
            note("send \(droppable)")
            let top = try JSONSerialization.jsonObject(with: line) as? [String: Any]
            if let id = top?["id"] as? Int {
                report(.line(Data(#"{"jsonrpc":"2.0","id":\#(id),"result":{}}"#.utf8)))
            }
        }
        func close() { note("close"); carry.finish() }
    }

    private func opened(_ robot: Robot, _ stack: Stack) async throws -> DuckLiveVideo {
        let live = DuckLiveVideo(name: "duck-1a2b", signaller: robot, connection: stack)
        Task { await live.peer.read() }
        try await live.open(timeout: 5)
        return live
    }

    func testTheSessionOpensInPollensOrderAndTheControlChannelIsAPeer() async throws {
        let robot = Robot(), stack = Stack()
        let live = try await opened(robot, stack)
        XCTAssertEqual(stack.said.prefix(3), ["start", "answer the offer", "add robot candidate 1"],
                       "another session's candidate was added")
        let types = await robot.types()
        XCTAssertEqual(types.prefix(2), ["list", "startSession"])
        let answer = await robot.answer()
        XCTAssertEqual(answer, "the answer")
        let candidates = await robot.candidates()
        XCTAssertEqual(candidates, ["our candidate"])
        let name = await live.producer?.name
        XCTAssertEqual(name, "Ducky")

        XCTAssertEqual(live.peer.transportKind, .webRTC)
        let reply = try await live.peer.call(.stop)
        XCTAssertNil(reply.failure)
        try await live.peer.notify(.move(.init(vx: 0.1, vy: 0, vyaw: 0)))
        XCTAssertEqual(stack.said.suffix(2), ["send false", "send true"])
        await live.close()
    }

    func testStateArrivesThroughThePeer() async throws {
        let robot = Robot(), stack = Stack()
        let live = DuckLiveVideo(name: "d", signaller: robot, connection: stack)
        Task { await live.peer.read() }
        try await live.open(timeout: 5)
        stack.report(.line(Data(#"{"jsonrpc":"2.0","method":"media.unknown","params":{}}"#.utf8)))
        _ = try await live.peer.call(.stop)
        let others = await live.peer.traffic.otherNotifications
        XCTAssertEqual(others, 1, "a line off the channel was not framed for the peer")
        await live.close()
    }

    func testNoProducerIsACameraThatHasNotStarted() async throws {
        let robot = Robot(producers: []), stack = Stack()
        do { _ = try await opened(robot, stack); XCTFail("opened with nothing to show") }
        catch { XCTAssertEqual(error as? DuckLiveVideo.Failure, .noCamera) }
        XCTAssertEqual(stack.said.last, "close")
    }

    func testAChannelThatNeverOpensTimesOut() async throws {
        let robot = Robot(), stack = Stack(opensControl: false)
        let live = DuckLiveVideo(name: "d", signaller: robot, connection: stack)
        do { try await live.open(timeout: 0.2); XCTFail("opened without a control channel") }
        catch { XCTAssertEqual(error as? DuckLiveVideo.Failure, .timedOut) }
        XCTAssertEqual(stack.said.last, "close")
    }

    /// Every way a session can end must end the peer, or a drive loop keeps sending to nothing.
    func testAnyEndOfTheSessionEndsThePeer() async throws {
        let ends: [(DuckLiveVideo.Failure, (Robot, Stack) async -> Void)] = [
            (.endedByTheDuck, { robot, _ in await robot.say(.endSession(sessionId: "s1")) }),
            (.endedByTheDuck, { robot, _ in await robot.say(nil) }),
            (.connectionFailed, { _, stack in stack.report(.controlClosed) }),
            (.connectionFailed, { _, stack in stack.report(.failed) }),
        ]
        for (why, end) in ends {
            let robot = Robot(), stack = Stack()
            let live = try await opened(robot, stack)
            let states = live.peer.states()
            await end(robot, stack)
            for await _ in states {}
            let ended = await live.ended
            XCTAssertEqual(ended, why)
            do {
                try await live.peer.notify(.move(.still))
                XCTFail("a twist was accepted after \(why)")
            } catch { XCTAssertEqual(error as? LinePeer.LinkEnded, .theFarEndStopped) }
        }
    }

    /// Only what the next message replaces. A stop, a zero twist or a request must always go.
    func testOnlyAMovingTwistOrAHeadPoseMayBeDropped() throws {
        func may(_ call: DuckCall, id: Int?) throws -> Bool { DuckLiveVideo.mayDrop(try call.line(id: id)) }
        XCTAssertTrue(try may(.move(.init(vx: 0, vy: 0, vyaw: 0.5)), id: nil))
        XCTAssertFalse(try may(.move(.still), id: nil))
        XCTAssertFalse(DuckLiveVideo.mayDrop(Data(
            #"{"jsonrpc":"2.0","id":4,"method":"robot.move","params":{"vx":0.1,"vy":0,"vyaw":0}}"#.utf8)),
            "somebody is waiting for that answer")
        XCTAssertFalse(try may(.stop, id: 5))
        XCTAssertFalse(DuckLiveVideo.mayDrop(Data("not json".utf8)))
    }

    func testTheWordsDoNotCallTheDeadmanAnEmergencyStop() {
        XCTAssertTrue(DuckLiveVideo.Words.deadman.contains("not an emergency stop"))
        for failure in [DuckLiveVideo.Failure.connectionFailed, .endedByTheDuck] {
            XCTAssertTrue(failure.said.contains("sticks are off"))
        }
    }
}
