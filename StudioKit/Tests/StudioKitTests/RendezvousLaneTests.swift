import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import StudioKit

/// A rendezvous that behaves like Pollen's `reachy_mini_central` as their own
/// client describes it: the stream first, `welcome` on it, `startSession`
/// answered in the POST body, replies to `rpc` on the stream.
final class FakeRendezvous: RendezvousHTTP, @unchecked Sendable {
    private let lock = NSLock()
    private var stream: AsyncThrowingStream<String, Error>.Continuation?
    private(set) var posts: [[String: Any]] = []
    private(set) var requests: [URLRequest] = []
    var streamStatus = 200
    var sayWelcome = true
    var startAnswer: [String: Any] = ["type": "sessionStarted", "sessionId": "sess-1"]
    var postStatus = 200
    /// method → result (or ["error": message]); nil means the duck never answers.
    var answers: [String: Any] = [:]
    var splitFrames = false
    var crlf = false

    func emit(_ object: [String: Any]) {
        let json = String(decoding: try! JSONSerialization.data(withJSONObject: object), as: UTF8.self)
        let nl = crlf ? "\r\n" : "\n"
        let frame = ": ping\(nl)\(nl)event: message\(nl)data: \(json)\(nl)\(nl)"
        lock.lock(); let s = stream; lock.unlock()
        if splitFrames {
            let mid = frame.index(frame.startIndex, offsetBy: frame.count / 2)
            s?.yield(String(frame[..<mid])); s?.yield(String(frame[mid...]))
        } else {
            s?.yield(frame)
        }
    }

    func close() { lock.lock(); let s = stream; lock.unlock(); s?.finish() }

    func stream(_ request: URLRequest) async throws -> (Int, AsyncThrowingStream<String, Error>) {
        lock.lock(); requests.append(request); lock.unlock()
        let (s, c) = AsyncThrowingStream<String, Error>.makeStream()
        lock.lock(); stream = c; lock.unlock()
        if sayWelcome {
            Task { try? await Task.sleep(nanoseconds: 5_000_000); self.emit(["type": "welcome", "peerId": "me-123456789"]) }
        }
        return (streamStatus, s)
    }

    func send(_ request: URLRequest) async throws -> (Int, Data) {
        let body = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as! [String: Any]
        lock.lock(); posts.append(body); requests.append(request); lock.unlock()
        guard postStatus == 200 else { return (postStatus, Data()) }
        switch body["type"] as? String {
        case "startSession":
            return (200, try JSONSerialization.data(withJSONObject: startAnswer))
        case "peer":
            let rpc = body["rpc"] as! [String: Any]
            let id = rpc["id"] as! Int
            if let answer = answers[rpc["method"] as! String] {
                Task {
                    try? await Task.sleep(nanoseconds: 2_000_000)
                    var reply: [String: Any] = ["jsonrpc": "2.0", "id": id]
                    if let refusal = (answer as? [String: Any])?["error"] { reply["error"] = ["code": -32000, "message": refusal] }
                    else { reply["result"] = answer }
                    self.emit(["type": "peer", "sessionId": "sess-1", "rpc": reply])
                }
            }
            return (200, Data("{}".utf8))
        default:
            return (200, Data("{}".utf8))
        }
    }
}

final class RendezvousLaneTests: XCTestCase {

    private func session(_ fake: FakeRendezvous, timeout: TimeInterval = 2) -> RendezvousSession {
        RendezvousSession(token: "tok", peerID: "duck-peer", version: "2.0", http: fake, callTimeout: timeout)
    }

    // MARK: - the order Pollen's client keeps

    func testTheStreamOpensFirstThenTheAppNamesItselfThenTheSessionStarts() async throws {
        let fake = FakeRendezvous()
        let s = session(fake)
        try await s.start()
        let open = await s.isOpen
        XCTAssertTrue(open)
        XCTAssertEqual(fake.requests.first?.url?.path, "/events", "POST before the stream is a 400")
        XCTAssertEqual(fake.posts.map { $0["type"] as? String }, ["setPeerStatus", "startSession"])
        XCTAssertEqual(fake.posts[0]["roles"] as? [String], ["listener"])
        XCTAssertEqual((fake.posts[0]["meta"] as? [String: Any])?["name"] as? String, "Microduck Studio")
        XCTAssertEqual(fake.posts[1]["peerId"] as? String, "duck-peer")
    }

    func testEveryRequestCarriesTheBearerAndTheUserAgentPollenAskedFor() async throws {
        let fake = FakeRendezvous()
        try await session(fake).start()
        for request in fake.requests {
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer tok")
            XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), RemoteReach.userAgent(version: "2.0"))
        }
        XCTAssertEqual(fake.requests.first?.value(forHTTPHeaderField: "Accept"), "text/event-stream")
    }

    func testACallIsAPeerEnvelopeWithAnRpcKeyAndItsReplyComesOffTheStream() async throws {
        let fake = FakeRendezvous()
        fake.answers["map.status"] = ["state": ["keyframes": 7, "collecting": true]]
        let s = session(fake)
        try await s.start()
        let data = try await s.call("map.status")
        let status = try RoomMap.decode(RoomMap.Status.self, data)
        XCTAssertEqual(status.state.keyframes, 7)
        let sent = try XCTUnwrap(fake.posts.last)
        XCTAssertEqual(sent["type"] as? String, "peer")
        XCTAssertEqual(sent["sessionId"] as? String, "sess-1")
        let rpc = try XCTUnwrap(sent["rpc"] as? [String: Any])
        XCTAssertEqual(rpc["jsonrpc"] as? String, "2.0")
        XCTAssertEqual(rpc["method"] as? String, "map.status")
        XCTAssertNotNil(rpc["params"] as? [String: Any], "params is an object, {} when there are none")
    }

    func testParamsArriveAsTheObjectTheRobotParses() async throws {
        let fake = FakeRendezvous()
        fake.answers["map.grid"] = ["res_m": 0.1, "width": 0, "height": 0, "cells": ""]
        let s = session(fake)
        try await s.start()
        _ = try await s.call("map.grid", params: RoomMap.gridParams())
        let rpc = try XCTUnwrap(fake.posts.last?["rpc"] as? [String: Any])
        XCTAssertEqual((rpc["params"] as? [String: Any])?["res_m"] as? Double, 0.1)
    }

    func testFramesSplitAcrossReadsAndCRLFLineEndsStillArrive() async throws {
        let fake = FakeRendezvous()
        fake.splitFrames = true
        fake.crlf = true
        fake.answers["robot.mode"] = ["mode": "walk", "autonomous": true]
        let s = session(fake)
        try await s.start()
        let mode = try RoomMap.decode(RoomMap.Mode.self, try await s.call("robot.mode"))
        XCTAssertTrue(mode.autonomous)
    }

    func testANullResultIsAnAnswerNotASilence() async throws {
        let fake = FakeRendezvous()
        fake.answers["robot.autonomous"] = NSNull()
        let s = session(fake)
        try await s.start()
        let data = try await s.call("robot.autonomous", params: RoomMap.autonomousParams(on: true))
        XCTAssertEqual(String(decoding: data, as: UTF8.self), "null")
    }

    // MARK: - the refusals, each in its own words

    func testARobotRefusalNamesTheMethod() async throws {
        let fake = FakeRendezvous()
        fake.answers["map.wipe"] = ["error": "not routed"]
        let s = session(fake)
        try await s.start()
        do {
            _ = try await s.call("map.wipe")
            XCTFail("a refusal must throw")
        } catch let e as RendezvousLane.LaneError {
            XCTAssertEqual(e, .callRefused(method: "map.wipe", message: "not routed"))
            XCTAssertTrue(e.message.contains("map.wipe"))
        }
    }

    func testAnUnansweredCallTimesOutByName() async throws {
        let fake = FakeRendezvous()
        let s = session(fake, timeout: 0.1)
        try await s.start()
        do {
            _ = try await s.call("map.status")
            XCTFail("no answer must throw")
        } catch let e as RendezvousLane.LaneError {
            XCTAssertEqual(e, .noAnswer("map.status"))
        }
    }

    func testABusyDuckSaysWhoHasIt() async {
        let fake = FakeRendezvous()
        fake.startAnswer = ["type": "sessionRejected", "activeApp": "microduck-console"]
        do {
            try await session(fake).start()
            XCTFail("a rejected session must throw")
        } catch let e as RendezvousLane.LaneError {
            XCTAssertEqual(e, .busy("microduck-console"))
            XCTAssertTrue(e.message.contains("microduck-console"))
        } catch { XCTFail("\(error)") }
    }

    func testA401StreamIsTheSignInAndNothingElse() async {
        let fake = FakeRendezvous()
        fake.streamStatus = 401
        do {
            try await session(fake).start()
            XCTFail()
        } catch let e as RendezvousLane.LaneError {
            XCTAssertEqual(e, .signInAgain)
        } catch { XCTFail("\(error)") }
    }

    func testNoWelcomeIsReportedRatherThanHangingForever() async {
        let fake = FakeRendezvous()
        fake.sayWelcome = false
        do {
            try await session(fake).start(welcomeTimeout: 0.1)
            XCTFail()
        } catch let e as RendezvousLane.LaneError {
            XCTAssertEqual(e, .noWelcome)
        } catch { XCTFail("\(error)") }
    }

    func testPostStatusesReadTheWayTheirClientReadsThem() {
        XCTAssertNoThrow(try RendezvousLane.check(status: 200))
        XCTAssertThrowsError(try RendezvousLane.check(status: 400)) { XCTAssertEqual($0 as? RendezvousLane.LaneError, .peerGone) }
        XCTAssertThrowsError(try RendezvousLane.check(status: 401)) { XCTAssertEqual($0 as? RendezvousLane.LaneError, .signInAgain) }
        XCTAssertThrowsError(try RendezvousLane.check(status: 429)) { XCTAssertEqual($0 as? RendezvousLane.LaneError, .rateLimited) }
    }

    func testAClosedStreamEndsTheSessionAndFailsWhatWasWaiting() async throws {
        let fake = FakeRendezvous()
        let s = session(fake, timeout: 5)
        try await s.start()
        let waiting = Task { try await s.call("map.status") }
        try await Task.sleep(nanoseconds: 20_000_000)
        fake.close()
        do {
            _ = try await waiting.value
            XCTFail()
        } catch let e as RendezvousLane.LaneError {
            guard case .ended = e else { return XCTFail("\(e)") }
        }
        let open = await s.isOpen
        XCTAssertFalse(open)
    }

    func testStopSendsEndSession() async throws {
        let fake = FakeRendezvous()
        let s = session(fake)
        try await s.start()
        await s.stop()
        XCTAssertEqual(fake.posts.last?["type"] as? String, "endSession")
        XCTAssertEqual(fake.posts.last?["sessionId"] as? String, "sess-1")
    }

    // MARK: - pieces

    func testSDPAndICEAndIdlessNotificationsAreIgnoredNotErrors() {
        XCTAssertEqual(RendezvousLane.inbound(#"{"type":"peer","sessionId":"s","sdp":{"type":"offer"}}"#), .ignored)
        XCTAssertEqual(RendezvousLane.inbound(#"{"type":"peer","sessionId":"s","rpc":{"jsonrpc":"2.0","method":"map.state","params":{}}}"#), .ignored)
        XCTAssertEqual(RendezvousLane.inbound("not json"), .ignored)
    }

    func testTheBudgetRefusesWellBeforeTheServiceWould() {
        XCTAssertLessThanOrEqual(RendezvousLane.callsPerMinute * 4, 1200)
        var budget = RendezvousLane.Budget(limit: 3, window: 60)
        let t = Date(timeIntervalSince1970: 0)
        XCTAssertTrue(budget.take(at: t))
        XCTAssertTrue(budget.take(at: t))
        XCTAssertTrue(budget.take(at: t))
        XCTAssertFalse(budget.take(at: t.addingTimeInterval(59)))
        XCTAssertTrue(budget.take(at: t.addingTimeInterval(60)))
    }

    func testThePollingRateIsAThirtiethOfTheLimit() {
        let perMinute = 60 / RoomMap.statusEvery + 60 / RoomMap.gridEvery
        XCTAssertLessThanOrEqual(perMinute, 40)
    }

    func testNoEmDashesInWhatAPersonReads() {
        let lines = [RendezvousLane.LaneError.signInAgain, .peerGone, .rateLimited, .busy(nil), .noWelcome,
                     .overBudget, .noAnswer("x")].map(\.message)
        for line in lines { XCTAssertFalse(line.contains("\u{2014}"), line) }
    }
}
