import Foundation

/// Duck skate's look and its noise: the colours, and the words it shouts.
///
/// THE LOOK IS THE MICRODUCK PAGE'S. Pollen's launch page for the robot is a
/// late-night music-TV tape: near-black panels, cream paper, four neons
/// (orange, yellow, pink, cyan) and a lilac, tall condensed capitals split
/// cyan and pink like a misaligned tube, square stickers with hard offset
/// shadows tilted a couple of degrees, scanlines, a turning sunburst and a
/// ticker. `Look` holds those inks and measures, so the screen and the tests
/// agree on them; the drawing is the app's.
///
/// THE NOISE IS `Hype`. The run reports plain events (picked, jumped, landed,
/// splashed); `Hype` turns a stream of them into the shouts a toy should make:
/// a crumb streak, big air with its time, the whole flock. It lives here so
/// `swift test` can check that a three-crumb streak says x3 and a splash ends
/// it, which nobody would ever check by playing.
extension DuckSkate {

    public enum Look {
        /// The page's inks, by name. Hex in the comment is the page's own.
        public enum Ink: String, CaseIterable, Sendable {
            case ink        // #08080c, the page's black
            case card       // #101018, the black of a card
            case night      // #1c1c28, a lifted black for a night course
            case cream      // #faf8f2
            case paper      // #f2ecdd
            case orange     // #FF7A2F
            case yellow     // #FFD23F
            case pink       // #FF2FA8
            case cyan       // #2FF0E6
            case lilac      // #9D87E8
            case burnt      // #C2500A, the orange's shadow
            case deepTeal   // #14605f, bath water under a cyan sky

            public var hex: UInt32 {
                switch self {
                case .ink: return 0x08080C
                case .card: return 0x101018
                case .night: return 0x1C1C28
                case .cream: return 0xFAF8F2
                case .paper: return 0xF2ECDD
                case .orange: return 0xFF7A2F
                case .yellow: return 0xFFD23F
                case .pink: return 0xFF2FA8
                case .cyan: return 0x2FF0E6
                case .lilac: return 0x9D87E8
                case .burnt: return 0xC2500A
                case .deepTeal: return 0x14605F
                }
            }

            public var rgb: (Double, Double, Double) {
                (Double((hex >> 16) & 0xFF) / 255, Double((hex >> 8) & 0xFF) / 255, Double(hex & 0xFF) / 255)
            }

            /// Relative luminance (WCAG), for picking ink or cream text on it.
            public var luminance: Double {
                func lin(_ c: Double) -> Double { c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
                let (r, g, b) = rgb
                return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
            }

            /// The text that sits on this ink: whichever of black and cream
            /// stands out more. Black on the neons and paper, cream on the blacks.
            public var onIt: Ink { Look.contrast(self, .ink) >= Look.contrast(self, .cream) ? .ink : .cream }
        }

        /// WCAG contrast between two inks.
        public static func contrast(_ a: Ink, _ b: Ink) -> Double {
            let hi = max(a.luminance, b.luminance), lo = min(a.luminance, b.luminance)
            return (hi + 0.05) / (lo + 0.05)
        }

        /// The sticker tilts the page uses most, in degrees.
        public static let tilts: [Double] = [2.5, -2.5, 0.75, -1.5]
        /// Hard shadow offset under a card, in points.
        public static let shadow = 6.0
        /// Border width round a card, in points.
        public static let border = 3.0
        /// The colour split on a headline, as a share of its size: cyan left,
        /// pink right, and a black drop at 0.06.
        public static let split = 0.035
        public static let drop = 0.06
        /// Scanline pitch and how far it rolls per second, in points.
        public static let scanPitch = 4.0
        public static let scanRoll = 8.0
        /// Seconds for the sunburst to turn once.
        public static let sunburstTurn = 24.0
        /// How long a shout stays up, seconds.
        public static let shoutSeconds = 0.9
        /// The countdown before a run, seconds.
        public static let countdown = 2.4
    }

    /// A word for the screen to shout, and how loudly.
    public struct Shout: Equatable, Sendable, Identifiable {
        public let id: Int
        public let text: String
        public let ink: Look.Ink
        public let big: Bool
    }

    /// Turns a run's events into shouts. Feed it every tick's events.
    ///
    /// QUIET BY DESIGN, after the first build on a phone: shouting every
    /// third crumb, every bump and every lily pad covered the course the
    /// player was trying to read. It now speaks only for what a player would
    /// want to hear about: a duckling, the whole flock, real air, going off
    /// the track, a crumb streak in tens, and the finish. The rest shows in
    /// the HUD (the turbo flash, the duckling dots) or not at all.
    public struct Hype: Equatable, Sendable {
        /// Crumbs picked within this long of the last one keep a streak going.
        public static let streakGap = 1.0
        /// A streak is called out at every multiple of this.
        public static let streakCall = 10
        /// Air time that counts as big, seconds.
        public static let bigAir = 0.7

        public private(set) var streak = 0
        private var lastCrumb = -10.0
        private var leftGround: Double?
        private var count = 0

        public init() {}

        /// `wet`: whether what is under the duck where it went off is water,
        /// for SPLASH rather than TUMBLE.
        public mutating func take(_ events: [Event], run: Run, wet: Bool = true) -> [Shout] {
            var out: [Shout] = []
            func say(_ text: String, _ ink: Look.Ink, big: Bool) {
                count += 1
                out.append(Shout(id: count, text: text, ink: ink, big: big))
            }
            for event in events {
                switch event {
                case .picked(.crumb):
                    streak = run.time - lastCrumb <= Self.streakGap ? streak + 1 : 1
                    lastCrumb = run.time
                    if streak % Self.streakCall == 0 { say(Words.streak(streak), .yellow, big: false) }
                case .picked(.duckling):
                    if run.ducklings == run.level.ducklings {
                        say(Words.fullFlock, .pink, big: true)
                    } else {
                        say(Words.duckling(run.ducklings, of: run.level.ducklings), .yellow, big: false)
                    }
                case .picked, .bumped, .backOn: break
                case .jumped: leftGround = run.time
                case .landed:
                    let air = leftGround.map { run.time - $0 } ?? 0
                    leftGround = nil
                    if air >= Self.bigAir { say(Words.bigAir(air), .pink, big: false) }
                case .splashed:
                    streak = 0; leftGround = nil
                    say(wet ? Words.splash : Words.tumble, .cyan, big: true)
                case .finished:
                    say(run.stars == 3 ? Words.perfect : Words.nested, run.stars == 3 ? .yellow : .orange, big: true)
                }
            }
            return out
        }

        /// The shout that starts a run when the countdown ends.
        public mutating func go() -> Shout {
            count += 1
            return Shout(id: count, text: Words.go, ink: .orange, big: true)
        }
    }
}

extension DuckSkate.Run {
    /// Speed as a share of the most a lily pad can give, 0…1, for the meter.
    public var speedShare: Double { min(max(speed / (feel.fastest + feel.boost), 0), 1) }
    public var boosting: Bool { boostLeft > 0 }
}

extension DuckSkate.Words {
    public static let shoutTitle = "DUCK SKATE"
    public static let kicker = "Practice duck · on wheels"
    public static let ticker =
        "★ Central Park ★ Playground ★ Backyard ★ Living room ★ Catch the ducklings ★ Gaps want speed "
    public static let go = "SKATE!"
    public static let fullFlock = "FULL FLOCK!"
    public static let turbo = "TURBO!"
    public static let bonk = "BONK!"
    public static let nice = "NICE!"
    public static let splash = "SPLASH!"
    public static let tumble = "TUMBLE!"
    public static let backOn = "BACK ON"
    public static let perfect = "PERFECT!"
    public static let nested = "NESTED!"
    public static let skate = "Skate"
    public static let again = "Again"
    public static let next = "Next level"
    public static let previous = "Previous level"
    public static let speed = "Speed"

    public static func streak(_ n: Int) -> String { "×\(n) CRUMBS" }
    public static func duckling(_ n: Int, of total: Int) -> String { "DUCKLING \(n)/\(total)" }
    public static func bigAir(_ seconds: Double) -> String { String(format: "BIG AIR %.1f s", seconds) }

    /// The big number before a run: 3, 2, 1 over `Look.countdown` seconds.
    public static func countdown(left: Double) -> String {
        let step = DuckSkate.Look.countdown / 3
        return "\(min(max(Int((left / step).rounded(.up)), 1), 3))"
    }

    /// The level line on the ready card, in capitals for the sticker.
    public static func levelSticker(_ run: DuckSkate.Run) -> String {
        "LEVEL \(run.level.number) · \(run.level.world.name.uppercased())"
    }

    /// The ready card's place line: the level and, in the park, where in it.
    public static func placeSticker(_ run: DuckSkate.Run, place: String) -> String {
        "LEVEL \(run.level.number) · \(place.uppercased())"
    }

    public static func picker(level: Int, open: Int, stars: Int) -> String {
        "Level \(level) of \(open) open · \(stars) ★"
    }
}
