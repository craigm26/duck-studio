import Foundation

/// Signs a person teaches the app, then makes at the camera: a hand sign for STOP, recognised on
/// the device from hand joints alone.
///
/// IT IS COMMANDS, NOT TRANSLATION. A sign language is a whole language; this recognises the few
/// single signs a person taught it, and nothing else. Nothing here claims to understand signing.
///
/// TAUGHT, NOT DOWNLOADED. The person makes each sign `SignEnrolment.takesNeeded` times, and the
/// app matches against those takes. That needs no dataset licence, works for their own sign and
/// their own sign language, and fits the way they actually move. A trained model for many people
/// can sit behind the same `SignWatch` later; the app would not change.
///
/// NO PICTURE IS KEPT. The camera frame is turned into 21 joint positions per hand by the app
/// (Apple's Vision hand pose, the same 21 joints MediaPipe uses, in the same order) and dropped.
/// What is stored is the shape numbers below, never an image.
///
/// STOP IS THE ONLY COMMAND, ON PURPOSE. A false STOP costs a duck standing still; a false GO
/// walks a duck nobody asked to walk. Any GO-type sign added later needs a second cue, the way
/// Hands-free's eyebrows must be held, and is not offered here.
///
/// Pure: frames come in with their times, so every rule is a Linux test.
public enum Signs {

    // MARK: - what the camera gives

    /// The 21 hand joints, in MediaPipe's order, which is also the order of Apple's
    /// `VNHumanHandPoseObservation.JointName` read wrist first and finger by finger:
    /// wrist; thumb CMC, MCP/MP, IP, tip; then MCP, PIP, DIP, tip for index, middle, ring, little.
    public static let jointCount = 21
    static let wrist = 0
    static let middleMCP = 9

    /// One hand in one frame: `jointCount` points in image coordinates (any unit, any origin, as
    /// long as enrolment and watching use the same), nil for a joint the camera was not sure of.
    public struct Hand: Equatable, Sendable {
        public let points: [SIMD2<Double>?]

        public init(points: [SIMD2<Double>?]) {
            self.points = points
        }

        /// A hand is only a hand with its wrist, the knuckle that sizes it, and most of its joints.
        var isUsable: Bool {
            guard points.count == Signs.jointCount,
                  let w = points[Signs.wrist], let m = points[Signs.middleMCP],
                  w.x.isFinite, w.y.isFinite, m.x.isFinite, m.y.isFinite,
                  size > 0 else { return false }
            return points.compactMap { $0 }.filter { $0.x.isFinite && $0.y.isFinite }.count >= 15
        }

        /// Wrist to the middle finger's knuckle: how big the hand looks, so a sign made close to
        /// the camera and the same sign made at arm's length read alike.
        var size: Double {
            guard let w = points[Signs.wrist], let m = points[Signs.middleMCP] else { return 0 }
            let d = m - w
            return (d.x * d.x + d.y * d.y).squareRoot()
        }
    }

    /// One camera frame: when, and each hand the camera found. `left` and `right` are the
    /// camera's report of which hand it is, or which side of the picture it is on when it cannot
    /// tell; the only rule is that teaching and watching decide it the same way.
    public struct Frame: Equatable, Sendable {
        public let time: Double
        public let left: Hand?
        public let right: Hand?

        public init(time: Double, left: Hand?, right: Hand?) {
            self.time = time
            self.left = left?.isUsable == true ? left : nil
            self.right = right?.isUsable == true ? right : nil
        }

        public var hasHand: Bool { left != nil || right != nil }
    }

    // MARK: - the shape of a sign

    /// Frames every sign is resampled to, so a slow sign and a quick one compare.
    static let steps = 16
    /// How much where the hand is counts, against what shape it makes.
    static let placeWeight = 2.0
    /// How much a hand being there, or not, counts: a one-hand sign is not a two-hand sign.
    static let presenceWeight = 3.0
    static let perHand = (jointCount - 1) * 2 + 2 + 1
    static let width = perHand * 2

    /// A run of frames as `steps` rows of numbers: each hand's joints relative to its own wrist,
    /// in hand sizes; where the wrist is, relative to where the hands were on average; and
    /// whether the hand is there. Nil when no frame has a hand.
    static func shape(of frames: [Frame]) -> [[Double]]? {
        let seen = frames.filter(\.hasHand)
        guard let first = seen.first, let last = seen.last else { return nil }

        let hands = seen.flatMap { [$0.left, $0.right].compactMap { $0 } }
        let sizes = hands.map(\.size).sorted()
        let scale = sizes[sizes.count / 2]
        guard scale > 0 else { return nil }
        let wrists = hands.compactMap { $0.points[wrist] }
        let middle = wrists.reduce(SIMD2<Double>(0, 0), +) / Double(wrists.count)

        func row(_ hand: Hand?) -> [Double] {
            guard let hand, let w = hand.points[wrist] else {
                return Array(repeating: 0, count: perHand)
            }
            var out: [Double] = []
            out.reserveCapacity(perHand)
            let own = hand.size
            for j in 1..<jointCount {
                if let p = hand.points[j], p.x.isFinite, p.y.isFinite {
                    out.append((p.x - w.x) / own)
                    out.append((p.y - w.y) / own)
                } else {
                    out.append(0)
                    out.append(0)
                }
            }
            out.append((w.x - middle.x) / scale * placeWeight)
            out.append((w.y - middle.y) / scale * placeWeight)
            out.append(presenceWeight)
            return out
        }

        // Evenly spaced moments from the first hand to the last, each taking the nearest frame.
        let span = last.time - first.time
        var rows: [[Double]] = []
        rows.reserveCapacity(steps)
        for k in 0..<steps {
            let t = first.time + span * Double(k) / Double(steps - 1)
            let nearest = seen.min { abs($0.time - t) < abs($1.time - t) }!
            rows.append(row(nearest.left) + row(nearest.right))
        }
        return rows
    }

    /// How far apart two signs are: the cheapest way to line one up against the other in time
    /// (dynamic time warping, kept within `band` steps of the diagonal), per step. Zero is the
    /// same sign made the same way.
    static func distance(_ a: [[Double]], _ b: [[Double]]) -> Double {
        let n = a.count, m = b.count
        guard n > 0, m > 0 else { return .infinity }
        let band = max(4, abs(n - m))
        var cost = Array(repeating: Array(repeating: Double.infinity, count: m + 1), count: n + 1)
        var length = Array(repeating: Array(repeating: 0, count: m + 1), count: n + 1)
        cost[0][0] = 0
        for i in 1...n {
            for j in max(1, i - band)...min(m, i + band) {
                var d = 0.0
                for (x, y) in zip(a[i - 1], b[j - 1]) { d += (x - y) * (x - y) }
                let here = d.squareRoot()
                let options = [(cost[i - 1][j - 1], length[i - 1][j - 1]),
                               (cost[i - 1][j], length[i - 1][j]),
                               (cost[i][j - 1], length[i][j - 1])]
                let best = options.min { $0.0 < $1.0 }!
                cost[i][j] = best.0 + here
                length[i][j] = best.1 + 1
            }
        }
        guard cost[n][m].isFinite, length[n][m] > 0 else { return .infinity }
        return cost[n][m] / Double(length[n][m])
    }

    // MARK: - what the person taught

    /// The commands a sign can mean. STOP only: see the type's note.
    public enum Command: String, Codable, CaseIterable, Sendable {
        case stop
    }

    /// One taught example of a sign.
    public struct Take: Codable, Equatable, Sendable {
        let rows: [[Double]]
        /// Seconds from the first hand to the last.
        public let duration: Double
    }

    /// Everything the person taught, as stored on the device.
    public struct Book: Codable, Equatable, Sendable {
        /// Bumped when `shape(of:)` changes, so old takes are asked for again rather than
        /// matched wrongly.
        public static let currentVersion = 1

        public let version: Int
        /// How the device was held when the signs were taught. The camera's picture turns with
        /// the device, so signs are only watched for held the same way.
        public let view: String
        public private(set) var takes: [Command: [Take]]

        public init(view: String) {
            self.version = Self.currentVersion
            self.view = view
            self.takes = [:]
        }

        public var commands: [Command] { Command.allCases.filter { takes[$0]?.isEmpty == false } }
        public var isCurrent: Bool { version == Self.currentVersion }

        public mutating func set(_ command: Command, _ taken: [Take]) {
            takes[command] = taken
        }

        public mutating func forget(_ command: Command) {
            takes[command] = nil
        }

        /// How far a sign may be from the nearest take and still count: one and a half times the
        /// widest gap between one take and its nearest neighbour, so a person who signs loosely
        /// gets a looser match and one who signs tightly a tighter one, never below `floor`.
        func threshold(_ command: Command) -> Double {
            let taken = takes[command] ?? []
            guard taken.count > 1 else { return Signs.floor }
            var widest = 0.0
            for (i, a) in taken.enumerated() {
                let nearest = taken.enumerated()
                    .filter { $0.offset != i }
                    .map { distance(a.rows, $0.element.rows) }
                    .min() ?? 0
                widest = max(widest, nearest)
            }
            return max(widest * 1.5, Signs.floor)
        }

        /// How long the command's sign usually takes, the middle of its takes.
        func duration(_ command: Command) -> Double {
            let lengths = (takes[command] ?? []).map(\.duration).sorted()
            guard !lengths.isEmpty else { return 0 }
            return lengths[lengths.count / 2]
        }
    }

    /// The tightest a match is ever held to, so five near-identical takes do not leave a
    /// threshold no real sign can meet.
    static let floor = 0.6

    // MARK: - teaching

    /// Teaching one command: `takesNeeded` takes, each a short recording the app makes after a
    /// visible countdown.
    public struct Enrolment: Equatable, Sendable {
        public static let takesNeeded = 5
        /// How long the app records for each take.
        public static let recordFor = 2.0
        /// The shortest sign worth keeping: a held hand shape still needs this long.
        static let shortest = 0.3
        /// A take where the camera saw a hand in fewer frames than this is not kept.
        static let seenAtLeast = 0.6

        public let command: Command
        public private(set) var takes: [Take] = []

        public init(command: Command) {
            self.command = command
        }

        public enum Result: Equatable, Sendable {
            case kept(count: Int)
            /// The camera did not see a hand for most of the take.
            case noHand
            /// The hand was there too briefly to be a sign.
            case tooShort
        }

        public var isDone: Bool { takes.count >= Self.takesNeeded }

        /// Keep one recorded take, trimmed to the frames from the first hand to the last.
        public mutating func add(_ frames: [Frame]) -> Result {
            guard !frames.isEmpty else { return .noHand }
            let seen = Double(frames.filter(\.hasHand).count) / Double(frames.count)
            guard let start = frames.firstIndex(where: \.hasHand),
                  let end = frames.lastIndex(where: \.hasHand) else { return .noHand }
            let trimmed = Array(frames[start...end])
            let duration = trimmed.last!.time - trimmed.first!.time
            guard duration >= Self.shortest else { return .tooShort }
            let inside = Double(trimmed.filter(\.hasHand).count) / Double(trimmed.count)
            guard max(seen, inside) >= Self.seenAtLeast, let rows = shape(of: trimmed) else {
                return .noHand
            }
            takes.append(Take(rows: rows, duration: duration))
            return .kept(count: takes.count)
        }

        /// The finished takes, into the book.
        public func save(into book: inout Book) {
            book.set(command, takes)
        }
    }

    // MARK: - watching

    /// Watching the camera for taught signs, frame by frame.
    public struct Watch: Equatable, Sendable {
        /// How often a window is checked.
        static let every = 0.15
        /// After a sign is seen, this long before the same command is heard again, so one sign
        /// is one stop.
        static let quiet = 1.0
        /// Frames kept: the longest taught sign and some slack.
        static let slack = 0.4

        let book: Book
        private var frames: [Frame] = []
        private var lastCheck = -Double.infinity
        private var lastSign = -Double.infinity

        /// Nil when there is nothing taught, the takes are from an older version, or the device
        /// is held another way than when they were taught.
        public init?(book: Book, view: String) {
            guard book.isCurrent, !book.commands.isEmpty, book.view == view else { return nil }
            self.book = book
        }

        /// Forget what has been seen, after a stop from anywhere else.
        public mutating func reset() {
            frames.removeAll()
            lastCheck = -Double.infinity
        }

        /// Feed one frame; answers a command when its sign has just been made.
        public mutating func see(_ frame: Frame) -> Command? {
            let longest = book.commands.map(book.duration).max() ?? 0
            frames.append(frame)
            frames.removeAll { $0.time < frame.time - longest - Self.slack }

            guard frame.time - lastCheck >= Self.every else { return nil }
            lastCheck = frame.time
            guard frame.time - lastSign >= Self.quiet, frame.hasHand else { return nil }

            var best: (command: Command, distance: Double)?
            for command in book.commands {
                let length = book.duration(command)
                let window = frames.filter { $0.time >= frame.time - length - Self.slack / 2 }
                guard let first = window.first(where: \.hasHand),
                      frame.time - first.time >= length * 0.6,
                      Double(window.filter(\.hasHand).count) / Double(window.count)
                        >= Enrolment.seenAtLeast,
                      let rows = shape(of: window) else { continue }
                let nearest = (book.takes[command] ?? []).map { distance(rows, $0.rows) }.min()
                guard let nearest, nearest <= book.threshold(command) else { continue }
                if best == nil || nearest < best!.distance { best = (command, nearest) }
            }
            guard let found = best else { return nil }
            lastSign = frame.time
            frames.removeAll()
            return found.command
        }
    }

    // MARK: - the words

    public enum Words {
        public static let teach = "Teach a stop sign"
        public static let teachHint = "Make your own sign for stop at the front camera five times. Then making it stops the duck, like opening your mouth wide."
        public static let reteach = "Teach the stop sign again"
        public static let forget = "Forget the stop sign"
        public static let get = "Get ready to sign stop"
        public static func countdown(_ n: Int) -> String { "\(n)" }
        public static let now = "Sign stop now"
        public static func kept(_ count: Int) -> String {
            "Got it: \(count) of \(Enrolment.takesNeeded)."
        }
        public static let noHand = "The camera did not see your hand. Keep it in view of the front camera and try again."
        public static let tooShort = "That was too quick to learn. Hold the sign a moment and try again."
        public static let done = "Your stop sign is ready. Make it any time Hands-free is on and the duck stops."
        public static let stoppedBySign = "Stopped by your sign. Raise your eyebrows to drive again."
        public static let otherWay = "Your stop sign was taught with the phone held another way. Turn it back, or teach the sign again."
        public static let privacy = "Only the positions of your finger joints are kept on this device. No picture is saved or sent."
        public static let notTranslation = "This learns the one sign you teach it. It does not translate sign language."
        public static let title = "Your stop sign"
        public static let start = "Start"
        public static let nextTake = "Next take"
        public static let tryAgain = "Try that take again"
        public static let save = "Save my stop sign"
        public static let cancel = "Cancel"
        public static let handInView = "Hand in view"
        public static let noHandInView = "No hand in view"
    }
}
