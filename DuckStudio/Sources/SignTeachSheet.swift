import SwiftUI
import StudioKit

/// Teaching the app a stop sign: five takes at the front camera, each after a countdown you can
/// see, then saved as this device's stop sign (`Signs`).
///
/// EVERYTHING HERE IS VISUAL. The countdown is a big number, "now" is a word on the screen, and
/// whether the camera can see your hand is a pill that changes as you move. Nothing relies on a
/// sound.
///
/// THE FACE DOES NOT DRIVE WHILE THIS IS UP: `HandsFreeFace.beginTeaching()` centres the sticks
/// and ignores the eyebrows until the sheet closes.
struct SignTeachSheet: View {
    @ObservedObject var face: HandsFreeFace
    @Environment(\.dismiss) private var dismiss

    @State private var enrolment = Signs.Enrolment(command: .stop)
    /// The big word in the middle: a countdown number or "sign now".
    @State private var big: String?
    /// What the last take did.
    @State private var note: String?
    @State private var running = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Theme.spacing(.standard)) {
                    Text(Signs.Words.teachHint)
                        .font(.body)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    Label(face.handSeen ? Signs.Words.handInView : Signs.Words.noHandInView,
                          systemImage: face.handSeen ? "hand.raised.fill" : "hand.raised.slash")
                        .font(.headline)
                        .padding(.horizontal, Theme.spacing(.snug))
                        .padding(.vertical, Theme.spacing(.tight))
                        .background(face.handSeen ? Color.green.opacity(0.25) : Color.secondary.opacity(0.15),
                                    in: Capsule())
                        .accessibilityElement(children: .combine)

                    Text(big ?? " ")
                        .font(.system(size: 64, weight: .bold, design: .rounded))
                        .minimumScaleFactor(0.4)
                        .lineLimit(1)
                        .accessibilityHidden(big == nil)

                    ProgressView(value: Double(enrolment.takes.count),
                                 total: Double(Signs.Enrolment.takesNeeded))

                    if let note {
                        Text(note)
                            .font(.callout.weight(.semibold))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    if enrolment.isDone {
                        Button(Signs.Words.save) {
                            face.keep(enrolment)
                            dismiss()
                        }
                        .buttonStyle(.primaryAction)
                    } else {
                        Button(buttonTitle) { Task { await takeOne() } }
                            .buttonStyle(.primaryAction)
                            .disabled(running)
                    }

                    if face.hasStopSign {
                        Button(Signs.Words.forget, role: .destructive) {
                            face.forgetStopSign()
                            dismiss()
                        }
                        .buttonStyle(.bordered)
                    }

                    VStack(alignment: .leading, spacing: Theme.spacing(.tight)) {
                        Text(Signs.Words.privacy)
                        Text(Signs.Words.notTranslation)
                    }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(Theme.spacing(.standard))
            }
            .navigationTitle(Signs.Words.title)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(Signs.Words.cancel) { dismiss() }
                }
            }
        }
        .onAppear { face.beginTeaching() }
        .onDisappear { face.endTeaching() }
    }

    private var buttonTitle: String {
        if note == Signs.Words.noHand || note == Signs.Words.tooShort { return Signs.Words.tryAgain }
        return enrolment.takes.isEmpty ? Signs.Words.start : Signs.Words.nextTake
    }

    /// One take: a visible three-second countdown, then the recording.
    private func takeOne() async {
        running = true
        note = nil
        for n in [3, 2, 1] {
            big = Signs.Words.countdown(n)
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
        big = Signs.Words.now
        face.startTake()
        try? await Task.sleep(nanoseconds: UInt64(Signs.Enrolment.recordFor * 1_000_000_000))
        let frames = face.finishTake()
        big = nil
        switch enrolment.add(frames) {
        case .kept(let count):
            note = enrolment.isDone ? Signs.Words.done : Signs.Words.kept(count)
        case .noHand:
            note = Signs.Words.noHand
        case .tooShort:
            note = Signs.Words.tooShort
        }
        running = false
    }
}
