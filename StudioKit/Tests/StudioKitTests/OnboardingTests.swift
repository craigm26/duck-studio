import XCTest
import DuckKit
@testable import StudioKit

final class OnboardingTests: XCTestCase {

    func testPageOneAsksAboutTheDuckAndSaysWhoseAppThisIsNot() {
        let first = Onboarding.pages[0]
        XCTAssertEqual(first.id, .haveDuck)
        XCTAssertEqual(first.title, "Do you have a Microduck with you?")
        XCTAssertEqual(first.choices.map(\.label), ["Yes, it's here and on my Wi-Fi",
                                                    "It's here, but not on Wi-Fi yet",
                                                    "Not yet, let me practise"])
        XCTAssertEqual(Onboarding.next(from: .haveDuck, choosing: .yesItsHere), .page(.find))
        XCTAssertEqual(Onboarding.next(from: .haveDuck, choosing: .hereNotOnWifi), .page(.wifiHelp))
        XCTAssertEqual(first.smallPrint,
                       "Microduck Studio is a companion app, not Pollen's official app.")
        XCTAssertFalse(Onboarding.companionLine.lowercased().contains("unofficial"),
                       "a plain negation of official, as Provenance says")
    }

    func testThePagesAreInTheOrderOfThePlan() {
        XCTAssertEqual(Onboarding.pages.map(\.id), Onboarding.PageID.allCases)
        XCTAssertEqual(Onboarding.page(.wifi).title, "Is your duck on your Wi-Fi?")
        XCTAssertEqual(Onboarding.page(.find).title, "Let Studio find your duck on this network")
        XCTAssertEqual(Onboarding.page(.standUp).choices.map(\.label), ["Stand up"])
    }

    func testEveryPageHasExactlyOneProminentButtonAndEveryChoiceGoesSomewhere() {
        for page in Onboarding.pages {
            XCTAssertEqual(page.choices.filter(\.prominent).count, 1, page.id.rawValue)
            for choice in page.choices {
                XCTAssertNotEqual(Onboarding.next(from: page.id, choosing: choice.id), .page(page.id),
                                  "\(page.id).\(choice.id) goes nowhere")
            }
        }
    }

    func testNotYetGoesStraightToThePracticeDuck() {
        XCTAssertEqual(Onboarding.next(from: .haveDuck, choosing: .notYet),
                       .controller(onPracticeDuck: true))
        XCTAssertEqual(Onboarding.next(from: .find, choosing: .practiceInstead),
                       .controller(onPracticeDuck: true))
    }

    func testWifiHelpPointsAtPollensAppAndDoesNotRebuildIt() {
        XCTAssertEqual(Onboarding.next(from: .wifi, choosing: .notOnWifi), .page(.wifiHelp))
        let help = Onboarding.page(.wifiHelp)
        XCTAssertTrue(help.body?.contains("Pollen's Microduck app does Wi-Fi, updates and sign-in") == true)
        XCTAssertEqual(help.choices.map(\.label), ["Open Pollen's app", "I've done that"])
        XCTAssertEqual(Onboarding.next(from: .wifiHelp, choosing: .openPollensApp), .openPollensApp)
        XCTAssertEqual(Onboarding.next(from: .wifiHelp, choosing: .doneThat), .page(.find))
    }

    func testAddYourDuckReentersAtTheWifiPage() {
        XCTAssertEqual(Onboarding.addYourDuckStart, .wifi)
    }

    func testTheRealDuckEndsOnTheControllerOnTheRealDuck() {
        XCTAssertEqual(Onboarding.next(from: .sayHi, choosing: .notMine), .page(.find))
        XCTAssertEqual(Onboarding.next(from: .standUp, choosing: .standUp),
                       .controller(onPracticeDuck: false))
    }

    /// The happy path, walked through `next`, really ends on the real duck.
    /// It is four taps, the plan's exit check, and the two safety presses are still in it: the
    /// nod asks whether this duck is yours, and Stand up is its own press.
    func testTheHappyPathIsFourTaps() {
        var at: Onboarding.Destination = .page(.haveDuck)
        for (page, choice) in Onboarding.tapsToStand {
            XCTAssertEqual(at, .page(page))
            at = Onboarding.next(from: page, choosing: choice)
        }
        XCTAssertEqual(at, .controller(onPracticeDuck: false))
        XCTAssertEqual(Onboarding.tapsToStand.count, 4)
        XCTAssertLessThanOrEqual(Onboarding.tapsToStand.count, 4)
        XCTAssertTrue(Onboarding.tapsToStand.contains { $0.0 == .sayHi && $0.1 == .nodded })
        XCTAssertTrue(Onboarding.tapsToStand.contains { $0.0 == .standUp && $0.1 == .standUp })
    }

    func testDiscoveryTriesBluetoothFirstAndTypingLastAndFlagsBluetoothUnverified() {
        XCTAssertEqual(Onboarding.Discovery.allCases, [.bluetooth, .bonjour, .code, .typed])
        XCTAssertEqual(Onboarding.Discovery.typed.label, "Type it")
        XCTAssertFalse(Onboarding.Discovery.bluetooth.verified)
    }

    func testARefusalIsTheRobotsReasonInPlainWords() {
        XCTAssertEqual(Onboarding.standRefused(because: "it is busy."),
                       "Your duck did not stand up: it is busy.")
        XCTAssertEqual(Onboarding.standRefused(because: "  "), "Your duck did not stand up.")
        XCTAssertEqual(Onboarding.sittingRefusal,
                       "Your duck is sitting; it can only stand up from here.")
    }

    func testCoachMarksAndTheSiriTip() {
        XCTAssertEqual(Onboarding.coachMarks,
                       ["Press Stand", "Push the stick a little", "Tap the red disc any time to stop"])
        XCTAssertEqual(Onboarding.siriTip, "Say: Duck Studio, stop the duck.")
    }

    /// The app cannot place a Control or set the Action button, so the card
    /// shows steps and never says it did them.
    func testMakeItYoursNeverClaimsToHaveDoneIt() {
        XCTAssertEqual(Onboarding.makeItYoursSteps.count, 3)
        for step in Onboarding.makeItYoursSteps {
            for claim in ["added", "is now", "done", "we set", "we put"] {
                XCTAssertFalse(step.lowercased().contains(claim), step)
            }
        }
    }

    func testReturningLaunchesWaitBrieflyAndNeverSwitchByThemselves() {
        XCTAssertEqual(Onboarding.reconnectWait, 1.5)
        XCTAssertEqual(Onboarding.practiceDuck, "Practice duck")
        XCTAssertEqual(Onboarding.reconnect, "Reconnect")
    }

    func testItIsForAFreshInstallOnly() {
        XCTAssertTrue(Onboarding.shouldShow(seenFirstRunVersion: nil))
        XCTAssertFalse(Onboarding.shouldShow(seenFirstRunVersion: FirstRun.currentVersion))
        XCTAssertFalse(Onboarding.shouldShow(seenFirstRunVersion: 1))
    }

    /// Onboarding never mentions benches, models, Hugging Face, detail levels,
    /// MuJoCo, deadman or policy.
    func testItNeverTalksShop() {
        let banned = ["bench", "model", "hugging face", "detail", "mujoco", "deadman", "policy",
                      "policies", "simple", "everything"]
        for line in Onboarding.allWords {
            let lower = line.lowercased()
            for word in banned {
                XCTAssertFalse(lower.contains(word), "\"\(line)\" says \(word)")
            }
        }
    }

    func testEverySentenceIsNonEmptyAndHasNoEmDash() {
        for line in Onboarding.allWords {
            XCTAssertFalse(line.isEmpty)
            XCTAssertFalse(line.contains("\u{2014}"), line)
        }
    }

    /// Build 93: the stick mark first, then the Stop mark, each once, only in Drive.
    func testCoachMarksShowOneAtATimeInDriveAndGoForGood() {
        var marks = Onboarding.CoachMarks()
        XCTAssertEqual(marks.showing(in: .drive), .stick)
        XCTAssertNil(marks.showing(in: .tell))
        XCTAssertNil(marks.showing(in: .auto))
        marks.did(.stick)
        XCTAssertEqual(marks.showing(in: .drive), .stop)
        XCTAssertEqual(marks.showing(in: .drive)?.says, "Tap the red disc any time to stop")
        marks.did(.stop)
        XCTAssertNil(marks.showing(in: .drive))
        // Kept as a bit set and read back the same.
        XCTAssertNil(Onboarding.CoachMarks(done: marks.done).showing(in: .drive))
        // A Stop pressed before any drive still counts.
        var early = Onboarding.CoachMarks()
        early.did(.stop)
        XCTAssertEqual(early.showing(in: .drive), .stick)
        early.did(.stick)
        XCTAssertNil(early.showing(in: .drive))
        XCTAssertEqual(Onboarding.CoachMarks.Mark.stick.says, "Push the stick a little")
        XCTAssertEqual(Onboarding.CoachMarks.Mark.stop.symbol, "stop.circle")
    }

    // MARK: - the nod (W8)

    /// A duck you can see answer: the page asks for a nod, not a quack.
    func testTheSayHiPageAsksForANodAndOffersNo() {
        let hi = Onboarding.page(.sayHi)
        XCTAssertEqual(hi.body, "Studio just asked your duck to nod.")
        XCTAssertEqual(Onboarding.didItNod, "Did your duck just nod?")
        XCTAssertEqual(Onboarding.nothingMoved, "Nothing moved? Tap No and try again.")
        XCTAssertEqual(hi.choices.map(\.label), ["Yes", "No", "That's not mine"])
        XCTAssertEqual(hi.choices.filter(\.prominent).map(\.id), [.nodded])
        XCTAssertFalse(Onboarding.allWords.contains { $0.lowercased().contains("quack") })
    }

    /// No never assumes the nod happened: it asks again and never reaches Stand up.
    func testNoAsksAgainAndNeverStandsTheDuck() {
        XCTAssertEqual(Onboarding.next(from: .sayHi, choosing: .didNotNod), .askAgain)
        XCTAssertEqual(Onboarding.next(from: .sayHi, choosing: .nodded), .page(.standUp))
        XCTAssertFalse(Onboarding.tapsToStand.contains { $0.1 == .didNotNod })
        XCTAssertEqual(Onboarding.askedAgain, "Studio asked again. Did your duck nod this time?")
    }

    func testTheNodIsOnlyANameTheDuckReported() {
        XCTAssertEqual(Onboarding.nodSkill(in: ["kick_left", "yes"]), "yes")
        XCTAssertEqual(Onboarding.nodSkill(in: ["nod", "yes"]), "nod")
        XCTAssertNil(Onboarding.nodSkill(in: ["kick_left", "sit_toggle"]))
        XCTAssertNil(Onboarding.nodSkill(in: []))
    }

    /// A duck that reports a nod gets robot.do with it and robot.sound greet, and nothing that
    /// stands, relaxes or moves it otherwise.
    func testSayHiSendsTheNodAndTheHelloSound() async {
        let duck = HiDuck(skills: #"{"skills":[{"name":"yes"},{"name":"kick_left"}],"built_in":["sit_toggle"]}"#)
        let said = await Onboarding.sayHi(on: duck)
        XCTAssertEqual(said, .nodAsked("yes"))
        XCTAssertFalse(said.showsNothingMoved)
        XCTAssertEqual(duck.sent, [.skills, .doSkill("yes"), .sound(.greet)])
        XCTAssertFalse(duck.sent.contains(.relax))
        XCTAssertFalse(duck.sent.contains(.initPose))
        XCTAssertFalse(duck.sent.contains(.enable))
    }

    /// No nod on this duck: the hello sound alone, and the page says to look.
    func testNoNodFallsBackToTheSoundAndSaysNothingMoved() async {
        let duck = HiDuck(skills: #"{"skills":[{"name":"kick_left"}]}"#)
        let said = await Onboarding.sayHi(on: duck)
        XCTAssertEqual(said, .soundOnly)
        XCTAssertTrue(said.showsNothingMoved)
        XCTAssertEqual(duck.sent, [.skills, .sound(.greet)])
    }

    /// A duck that says no to the nod is not counted as nodding.
    func testARefusedNodIsNotANod() async {
        let duck = HiDuck(skills: #"{"skills":[{"name":"nod"}]}"#, refuse: [.doSkill])
        let said = await Onboarding.sayHi(on: duck)
        XCTAssertEqual(said, .soundOnly)
        XCTAssertEqual(duck.sent, [.skills, .doSkill("nod"), .sound(.greet)])
    }

    /// The real wire's refusal: robot.do answers {"accepted": false, "reason": ...} as a normal
    /// result, not an error. That is not a nod, and the page says to look.
    func testANodAnsweredAcceptedFalseIsNotANod() async {
        let duck = HiDuck(skills: #"{"skills":[{"name":"nod"}]}"#,
                          answers: [.doSkill: #"{"accepted":false,"reason":"not standing"}"#])
        let said = await Onboarding.sayHi(on: duck)
        XCTAssertEqual(said, .soundOnly)
        XCTAssertTrue(said.showsNothingMoved)
        XCTAssertEqual(duck.sent, [.skills, .doSkill("nod"), .sound(.greet)])
    }

    /// Both answered accepted:false: nothing was taken, and the duck's own reason is shown.
    func testNodAndSoundBothAcceptedFalseIsRefusedWithTheReason() async {
        let duck = HiDuck(skills: #"{"skills":[{"name":"nod"}]}"#,
                          answers: [.doSkill: #"{"accepted":false,"reason":"not standing"}"#,
                                    .sound: #"{"accepted":false,"reason":"muted"}"#])
        let said = await Onboarding.sayHi(on: duck)
        XCTAssertEqual(said, .refused("not standing"))
        XCTAssertTrue(said.showsNothingMoved)
    }

    /// After a Stop and no re-arm, the latch keeps the nod and the sound off the wire.
    func testALatchedStopKeepsTheNodOffTheWire() async {
        let duck = HiDuck(skills: #"{"skills":[{"name":"nod"}]}"#)
        let said = await Onboarding.sayHi(on: LatchedPeer(duck, latch: ShutLatch()))
        XCTAssertEqual(said, .refused(LatchWords.refused))
        XCTAssertEqual(duck.sent, [.skills])
    }

    // MARK: - Stop is a software command (D3)

    func testStopIsSoftwareNamesNoSwitchAndIsNotShownYet() {
        XCTAssertEqual(ControllerWords.stopIsSoftware,
                       "Stop is a software command. To stop it for sure, pick the duck up.")
        XCTAssertFalse(ControllerWords.stopIsSoftware.lowercased().contains("switch"),
                       "the physical step is not settled (D3): name no switch")
        XCTAssertFalse(ControllerWords.stopIsSoftware.contains("\u{2014}"))
        XCTAssertFalse(ControllerWords.showsStopIsSoftware, "off until D3 is answered")
        XCTAssertNil(ControllerWords.stopIsSoftwareLine(firstRealConnect: true))
        XCTAssertEqual(ControllerWords.stopIsSoftwareLine(firstRealConnect: true, enabled: true),
                       ControllerWords.stopIsSoftware)
        XCTAssertNil(ControllerWords.stopIsSoftwareLine(firstRealConnect: false, enabled: true))
    }

    private final class ShutLatch: MotionLatch, @unchecked Sendable {
        var admits: Bool { false }
    }

    /// A duck that lists the given skills, answers yes, and says no to the methods in `refuse`.
    private final class HiDuck: DuckPeer, @unchecked Sendable {
        let identity = DuckIdentity(name: "Pip", kind: .real)
        let transportKind: DuckTransportKind = .bridge
        let reach = DuckMethod.reach(for: .bridge)
        private let skills: String
        private let refuse: Set<DuckMethod>
        private let answers: [DuckMethod: String]
        private let lock = NSLock()
        private var _sent: [DuckCall] = []
        var sent: [DuckCall] { lock.lock(); defer { lock.unlock() }; return _sent }
        init(skills: String, refuse: Set<DuckMethod> = [], answers: [DuckMethod: String] = [:]) {
            self.skills = skills; self.refuse = refuse; self.answers = answers
        }

        func call(_ c: DuckCall) async throws -> DuckReply {
            try vet(c, asNotification: false)
            lock.lock(); _sent.append(c); lock.unlock()
            if refuse.contains(c.method) {
                return DuckReply(id: 1, result: nil, failure: .init(code: -32000, message: "not now"))
            }
            let body = c == .skills ? skills : (answers[c.method] ?? #"{"accepted":true}"#)
            return DuckReply(id: 1, result: Data(body.utf8), failure: nil)
        }

        func notify(_ c: DuckCall) async throws { try vet(c, asNotification: true) }

        nonisolated func states() -> AsyncStream<DuckState> { AsyncStream { $0.finish() } }
    }
}
