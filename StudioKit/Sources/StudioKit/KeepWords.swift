import Foundation

/// The words of the one Keep flow (build 104): keep it, use it, share it.
///
/// WHY ONE SET OF WORDS FOR THREE THINGS. A pose, a motion and a sequence
/// each had their own save sheet with its own vocabulary, and the one test of
/// the flow that mattered, a person trying to get a saved pose into something
/// they could share, went through three of them. The things stay different
/// (see `DuckSequence.whatThisIs`); the steps after keeping one are the same.
///
/// WHAT SHARING IS, SAID WHERE THE BUTTON IS. A motion goes up as a community
/// move, a Hugging Face dataset, the way Pollen shares moves
/// (`MotionPublication`). It is never an `.onnx`: that is a trained network,
/// and a track of keyframes is not one.
public enum KeepWords {
    /// The single menu on the posing bar.
    public static let keepMenu = "Keep it"
    public static let asAPose = "As a pose"
    public static let asAMotion = "As a motion"
    /// After a pose is kept: go and see it.
    public static let openMyPoses = "Open My poses"
    /// Folded engineering detail on a keep sheet.
    public static let details = "Details"
    /// Sharing a motion made from poses.
    public static let shareMotion = "Share with the community"
    public static let shareMotionSaid =
        "It goes to Hugging Face as a community move, the way Pollen shares moves. A motion is "
      + "keyframes, not a trained network, so it is shared as data rather than as an .onnx file."

    /// Labels: on buttons and menus, so no full stop.
    public static let labels: [String] = [keepMenu, asAPose, asAMotion, openMyPoses, details,
                                          shareMotion]
    public static let everySentence: [String] = labels + [shareMotionSaid]
}
