import Foundation

/// What the modes hold, and how much of each of them is real.
///
/// WHY THIS IS A TABLE AND NOT A SCREEN FULL OF ROWS. These modes are where
/// this app is most likely to start overclaiming: a ghost duck standing on your
/// carpet and a duck chasing a ball both LOOK like capability, and neither is a
/// robot doing anything. Every other surface in this app states what it
/// measured and what it assumed; these have to as well, and the cheapest way to
/// make that true is to keep the claim beside the mode in a place `swift test`
/// can read.
///
/// THE TYPE IS STILL CALLED `LabCatalogue`, AND THE LAB IS NOT A PLACE ANY
/// MORE. These rows are drawn under Studio > Modes; the name is kept because it
/// is referenced across the kit, the app and this repository's history, and
/// renaming a type is not the same work as telling the truth in a sentence. The
/// STRINGS are what a person reads, so the strings are what moved.
///
/// NOTHING HERE TALKS TO A ROBOT, AND THAT IS SAID ONCE RATHER THAN NINE TIMES.
/// Pollen's stated first Microduck deliveries are around Christmas 2026. Until
/// then every mode below runs on a recorded policy, a trained network on the
/// phone, or a physics bench on somebody's desk. `modesPreamble` is that
/// sentence, and a screen that shows any of these modes must show it.
public enum LabCatalogue {

    /// How much of a mode exists, which is the only thing a row must not lie
    /// about. A row whose status is anything but `.here` is a row the screen
    /// must draw disabled, with the reason next to it — the same rule the rest
    /// of the app follows for a control that cannot work yet.
    public enum Status: Equatable, Sendable {
        /// Built, in this app, reachable now.
        case here
        /// Written and shipping in another app in this family, not yet ported.
        /// Carries the app it comes from, because "coming soon" is what a row
        /// says when nobody has written it.
        case portingFrom(String)
        /// Designed, not written anywhere.
        case planned
        /// Cannot be honest without a robot on the floor.
        case waitingOnHardware

        /// What the row says about itself when it is not usable yet.
        ///
        /// EVERY ONE OF THESE NAMES A REASON, not a date. This family has three
        /// apps that were planned, gated, given bundle identifiers and never
        /// written, and "coming soon" is exactly what their rows would have
        /// said for a year.
        public var reason: String? {
            switch self {
            case .here:
                return nil
            case .portingFrom(let app):
                return "Written and running in \(app). Not ported here yet."
            case .planned:
                return "Designed, not written. There is nothing behind this row yet."
            case .waitingOnHardware:
                return "Needs a Microduck on the floor. Nobody has one until Pollen ships."
            }
        }
    }

    public struct Mode: Equatable, Sendable, Identifiable {
        public let id: String
        public let name: String
        /// The SF Symbol the row is drawn with. Presentation truth lives here
        /// with the sentence it sits beside, so the two cannot be changed apart.
        public let symbol: String
        /// One line saying what the mode DOES, in terms of what is real about
        /// it. Never what it feels like.
        public let blurb: String
        public let status: Status

        public init(id: String, name: String, symbol: String, blurb: String, status: Status) {
            self.id = id; self.name = name; self.symbol = symbol
            self.blurb = blurb; self.status = status
        }

        /// What the row says on the Studio list: one line, so the list reads as a list. The
        /// whole `blurb` stays for the screen behind the row and for `swift test`.
        public var summary: String {
            LabCatalogue.summaries[id] ?? String(blurb.prefix { $0 != "." }) + "."
        }
    }

    /// One line per mode, at most 60 characters (`LabCatalogueTests`).
    static let summaries: [String: String] = [
        "bench": "Run motions in real physics on a computer nearby.",
        "ghost": "A life-size duck replaying a real gait, on a stage or your floor.",
        "soccer": "Kick a ball around a stage or your own floor.",
        "room": "Measure the floor and tables around you.",
        "sounds": "Seven duck calls, each with its own movement.",
        "trials": "Run a policy at an object, again and again.",
        "bobsled": "A steered run down a mountain.",
        "deck": "Big buttons and a stop bar for driving by feel.",
        "diary": "A signed record of what a duck actually did.",
    ]

    /// The sentence that has to appear above any list of these.
    /// The bare fact, with no claim about any container in it.
    ///
    /// SPLIT OUT SO OTHER SCREENS CAN SAY IT. `RemoteRunView` needs this fact
    /// and must not be handed `modesPreamble`, which asserts that nothing in
    /// THESE MODES is talking to a robot — a true sentence about a place the
    /// reader is not in, since the bench is also reachable from Studio >
    /// Measure on a bench and from a policy under Behaviours. A screen naming
    /// the wrong container is a screen making a claim it cannot support.
    public static let noRobotYet =
        "No Microduck exists yet — Pollen's first deliveries are around Christmas 2026."

    /// THE SENTENCE NAMES NO TAB. It used to say "Nothing in the Lab is talking
    /// to a robot", and there is no Lab tab any more — these rows live under
    /// Studio > Modes, and a sentence that names a container is a sentence that
    /// goes false the next time the shell is rearranged. "these modes" is true
    /// wherever the list is drawn, which is the only claim it needs to make.
    public static let modesPreamble =
        noRobotYet
      + " Nothing in these modes is talking to a robot. What runs here is a trained policy on "
      + "\(DeviceWords.current.this), a physics bench on your own network, or a recorded motion."

    /// Why the modes are one screen rather than three apps.
    public static let rationale =
        "Duck Soccer, Duckboard and Duck Diary were three separate apps on paper. Each one "
      + "needed its own shell, icon, privacy label and review before it could show anybody a "
      + "duck. They are screens here instead."

    /// Ordered as a person meets them: what works now, then what is being
    /// brought over, then what is waiting on a robot.
    public static let modes: [Mode] = [
        .init(id: "bench", name: "Physics bench", symbol: "server.rack",
              blurb: "A machine on your network that has MuJoCo, which a phone does not. "
                   + "Run an imported policy, record it into a motion, or measure how often "
                   + "it ends standing.",
              status: .here),
        .init(id: "ghost", name: "Ghost duck", symbol: "figure.walk.motion",
              blurb: "A life-size duck at 1:1, replaying a gait recorded from the trained "
                   + "policy — and the games that hang off it: golf, fetch, follow me, "
                   + "the bow bridge, the trick run, the slalom, the flamingo hold, and Play "
                   + "(send it to a spot, plan then Go, a safe area, a laser, a ball, a race "
                   + "track, posing and reacting to what you say). "
                   + "Kinematics, not a simulation of a robot.",
              status: .here),
        .init(id: "soccer", name: "Duck soccer", symbol: "soccerball",
              blurb: "A ball on a stage or on your own floor. Goals are hash-chained and "
                   + "signed on the device; practice matches are refused for export on "
                   + "purpose.",
              status: .here),
        // WHAT IT WRITES IS AN MJCF FILE, NOT A SCENE, and the blurb used to say
        // otherwise. `RoomCaptureView.emit()` sets `mjcf` text and shows it in a
        // read-only sheet; it never touches `SceneStore`, so nothing else in
        // the app can stand a duck in the room you captured.
        //
        // AND WHAT IT MEASURES IS FLAT SURFACES, NOT FURNITURE. "Real boxes at
        // real dimensions" was still rounder than the code: `RoomCaptureView`
        // runs ARKit plane detection — deliberately NOT the LiDAR mesh, so it
        // works on every ARKit device — and `DuckRoomReduction.reduce` takes the
        // lowest large-enough horizontal plane as the floor and gives every
        // other plane `planeThickness` = 20 mm. So a table arrives as a slab at
        // table height, not as a table, and the blurb now says so: somebody
        // training against this scene has to know a chair is a rectangle.
        .init(id: "room", name: "Room capture", symbol: "square.split.bottomrightquarter",
              blurb: "Measures the flat surfaces ARKit finds around you and writes them out as "
                   + "MuJoCo scene geometry for a simulator elsewhere: the lowest big-enough "
                   + "horizontal surface becomes the floor, and every other surface becomes a "
                   + "20 mm-thick box at the size and place it was seen. Boxes, not furniture "
                   + "shapes. It does not yet become a scene this app can stand a duck in.",
              status: .here),
        // THE FOURTH APP TO STOP BEING AN APP. Duck Sounds was a separate iOS
        // app with its own README, gates and bundle identifier; it is a screen
        // here for the same reason Duck Soccer is.
        //
        // MOST OF IT WAS ALREADY SHARED. `DuckSound`, `DuckVoice` and
        // `DuckPerformance` are in DuckKit and tested on a Pi with no phone in
        // the room, and the voice is synthesised rather than recorded, so there
        // were no audio assets to move. What had to be written was the screen
        // and `SoundStaging` — the step the web version does inside MuJoCo in
        // duckloop.mjs, done without a physics engine.
        //
        // THE BLURB SAYS HOLD THE LAST ONE, NOT THE LAST TWO. It said "hold coo
        // or wheee", which the app it came from says in its README table and
        // DuckKit contradicts with a reason: "held is not long" — `coo` is the
        // longest thing sent whole and is still fire-and-forget, while every
        // part `wheee` is sent in is shorter and held regardless. Held means
        // the duck is waiting to hear from you again. `DuckSound.isHeld` is the
        // robot's own hold semantics, so the button follows it and this
        // sentence follows the button.
        .init(id: "sounds", name: "Duck sounds", symbol: "waveform",
              blurb: "Seven duck calls — the honk, the tilt, the peck, the joy ride. Each one is "
                   + "a voice synthesised on \(DeviceWords.current.this) and a movement of the whole body, not a "
                   + "sound effect with an animation over it. Hold the last one and the duck "
                   + "keeps going until you let go. The head and beak are exactly what the robot "
                   + "would be commanded; the legs are a recording.",
              status: .here),
        .init(id: "trials", name: "Trials", symbol: "chart.dots.scatter",
              blurb: "Place an object at a bearing and a range, run a policy at it a set "
                   + "number of times, and report the fraction that met a stated criterion. "
                   + "A success rate, not a highlight reel.",
              status: .planned),
        .init(id: "bobsled", name: "Bobsled", symbol: "figure.snowboarding",
              blurb: "A run down a mountain, steered. The version in OpenCastor is a rover "
                   + "game wearing a duck; this one is to be built for the duck's own turn "
                   + "radius rather than ported.",
              status: .planned),
        .init(id: "deck", name: "Deck", symbol: "square.grid.2x2",
              blurb: "Six fat buttons and a stop bar you can hit without looking, over your "
                   + "own Wi-Fi. The whole design is about how fast a stop reaches a robot.",
              status: .waitingOnHardware),
        .init(id: "diary", name: "Diary", symbol: "book.closed",
              blurb: "A signed, hash-chained ledger of what a duck actually did — distance, "
                   + "falls, how often it hit its own speed limit. Share a number and you "
                   + "share a signature over it.",
              status: .waitingOnHardware),
    ]

    /// The modes a person can actually open today.
    public static var usable: [Mode] { modes.filter { $0.status == .here } }

    /// The rows a screen may draw, which is not the same list as `modes`.
    ///
    /// A ROW NOBODY CAN OPEN IS PLACEHOLDER CONTENT TO APP REVIEW, whatever it
    /// says about itself. The table above is the honest record and stays whole;
    /// this is the part of it a shipped build lists. With the gate off, that is
    /// exactly the rows whose status is `.here` — so Trials, Bobsled, Deck and
    /// Diary are not listed rather than listed-and-inert, and none of their
    /// code, sentences or tests are gone.
    ///
    /// THE FLAG IS AN ARGUMENT WITH A DEFAULT, not a read of the constant in
    /// the body, so a test can assert both sides of it without a build setting.
    public static func listed(
        showingUnfinished: Bool = ReleaseGates.showUnfinishedModes
    ) -> [Mode] {
        showingUnfinished ? modes : usable
    }

    /// Where each row of the catalogue lives since build 91: a node id of
    /// `ScreenHierarchy.target`. The Studio section that listed them is gone; a row with no home
    /// here would be a mode nobody can open.
    public static let homes: [String: String] = [
        "bench": "studio.measure.benches",
        "ghost": "studio.measure.ghost",
        "soccer": "moves.games",
        "room": "duckSheet.room",
        "sounds": "moves.sounds",
    ]
}
