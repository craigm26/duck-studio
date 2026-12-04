# Empathy layer (`DuckEmpathy`) for Microduck Studio

Status: design spec paired with measured Day-0 numbers in `duckbatch/records/e001-reachy-mapped-router/`. Nothing in StudioKit or DuckStudio has been wired from this document yet.

## 1. Why a separate classifier, not a planner tool

Reachy Mini’s conversation app exposed its recorded emotions as an LLM tool for a year; in practice the LLM triggered an emotion on **<1% of turns** (*“Reachy Mini comes alive: teaching Reachy empathy”*, Hugging Face, 2026-12-04). Replacing tool-calling with a dedicated small text encoder + linear head lifted real-conversation accuracy from 83% (phrase lookup) to 95% at ~63–100 ms on a Raspberry Pi CM4 without touching conversation latency.

Microduck already has the actuator half in upstream `robotd/src/emotion.rs` (Pollen #384): 13 emotions played via `robot.do <name>` (`angry`, `curious`, `defiant`, `devastated`, `excited`, `impatient`, `laugh`, `mmh`, `mock`, `no`, `sad`, `yes`, `yes_fast`). Each emotion drives only the walking policy’s `head`, `pose`, and `mouth` commands with zero twist, stops on a fall, and sits behind the same skill allowlist as any other `robot.do` skill.

This spec adds a small, closed-set, local **empathy classifier** beside `TellRouter`, `DuckListener`, and `AskTheDuck` so the duck can react physically to what a person says — in both the practice duck and on hardware — without bloating `microduck-bridge.py`, touching `StopPath`, or sending audio/text off the device.

## 2. Core invariants (carried from `brains-layer.md`)

1. **No new motion path, no new `DuckDecision` case.** An emotion reaction resolves to `DuckDecision.skill(name:)` (checked against `robot.skills` so emotions missing on an older daemon are skipped cleanly) plus an optional `DuckDecision.sound(name:)` on the practice duck when emotion `.wav` banks are absent. It passes through `ControlArbiter`, `DuckEnvelopeGate` (skill allowlist + skills-per-minute cap), and `LatchedPeer`.
2. **Stop sits outside the layer.** `StopWords` on partial transcripts (`DuckListener.swift`) and `StopPath` never import or wait on `DuckEmpathy`. A Stop cancels every in-flight empathy decision synchronously via a monotonic generation counter (`EmpathyCancellationGate`).
3. **Deterministic commands win.** In `Tell` / voice mode, the order is strictly:
   1. `StopWords` (partial & final transcripts) → `StopPath`
   2. `DuckOrderMatcher` / `DuckTalk` (explicit commands like `"sit down"`, `"kick left"`, `"walk forward"`) → `BrainRunner`
   3. Explicit planner (`AskTheDuck` / `TellRouter`) when the utterance is an actionable request
   4. `DuckEmpathy` (only on non-command conversational utterances, when **React while listening** is toggled on)
4. **On the device or not at all.** Default inference runs locally on the iPhone/iPad/Mac via CoreML (ANE/CPU). No hosted API, no telemetry, no transcript logging. An optional user-configured LAN sidecar (same pattern as `duckbatch/scripts/route_server.py`) is allowed only when the user enters an address in Settings > Models, with the plaintext LAN caveat.
5. **Never inside `microduck-bridge.py` or `robotd`’s 50 Hz loop.** `microduck-bridge.py` stays Python stdlib-only with zero ML dependencies. If an on-duck daemon ever runs empathy on the RK3566, it runs as a separate low-priority process pinned to 1 Cortex-A55 core using a compact student (Step 3), never inside `robotd`.
6. **Honest copy.** Never call the gate “safety” or imply the classifier understands intent. Card copy: *“Picks from your duck’s emotions, on this phone. Nothing leaves it.”* and *“Not Pollen’s.”*

## 3. Runtime architecture & deployment targets

| Target | Model format | Where it runs | Size | Latency target | Notes |
|---|---|---|---:|---:|---|
| **iOS / macOS (primary)** | CoreML `.mlpackage` (FP16 / int8 palettized) | `StudioEmpathy` target (Apple Silicon ANE/CPU), behind a `StudioKit` protocol | ~22 MB (MiniLM-L6 student) or ~113 MB (multilingual L12) | <10 ms p50 on iPhone | Zero Python, zero network; lazy-loaded *after* opening audio/connect so app launch never stalls. |
| **LAN sidecar (optional)** | int8 ONNX (`onnxruntime`, 1 thread) | User’s Mac/Linux box (`duckbatch/scripts/empathy_server.py`, stdlib `ThreadingHTTPServer`) | ~22–113 MB | 5–15 ms p50 | Mirrors `route_server.py` (`/health`, `POST /empathy`); zero storage; no hosted default. |
| **On-duck RK3566 (future)** | int8 ONNX (`ort` / Rust or Python sidecar, 1 core) | Separate process on RK3566 talking to `/run/robotd.sock` | **≤25 MB** (6-layer student) | <60 ms p50 (unverified until measured on RK3566) | 113 MB multilingual L12 is too heavy for RK3566 RAM/A55 budget; compact student required. |

**Target fencing (mirrors `StudioMCP` in `brains-layer.md` 5.3):**
- `StudioKit` defines the pure-Swift, Linux-testable protocol, tokenizer/truncation rules, expressiveness threshold logic, cancellation counter, and `EvidenceRow` gate (`DuckEmpathy.swift`). Zero CoreML imports in `StudioKit`.
- `StudioEmpathy` (iOS/macOS only) holds the `MLModel` loader and WordPiece/SentencePiece tokenizer wrapper.
- `StopPath`, `LinePeer`, `DuckPeer`, and `ControlArbiter` have no dependency on `StudioEmpathy` (verified by a Linux source-import test).

## 4. Swift contracts (`StudioKit`)

```swift
/// Exact upstream `robotd/emotions/` closed set, plus `.none`.
public enum DuckEmotion: String, CaseIterable, Codable, Hashable, Sendable {
    case angry, curious, defiant, devastated, excited, impatient
    case laugh, mmh, mock, no, sad, yes, yesFast = "yes_fast"
    case none

    public enum Valence: Sendable { case positive, negative, neutral }
    public var valence: Valence {
        switch self {
        case .excited, .laugh, .yes, .yesFast: return .positive
        case .angry, .defiant, .devastated, .impatient, .mock, .no, .sad: return .negative
        case .curious, .mmh, .none: return .neutral
        }
    }
}

/// Four-level expressiveness knob (Reachy Mini v1.3.0 semantics).
public enum EmpathyExpressiveness: String, CaseIterable, Codable, Hashable, Sendable {
    case whenNecessary    // threshold 0.80 — strong emotions only
    case whenSure         // threshold 0.40 — default
    case evenWhenUnsure   // threshold 0.05 — livelier reactions
    case everyTurn        // threshold 0.05 + benign filler (mmh / curious) on neutral replies

    public var threshold: Double {
        switch self {
        case .whenNecessary:  return 0.80
        case .whenSure:       return 0.40
        case .evenWhenUnsure: return 0.05
        case .everyTurn:      return 0.05
        }
    }
}

public struct EmpathyResult: Equatable, Hashable, Sendable {
    public let emotion: DuckEmotion
    public let probability: Double
    public let companionSound: DuckSound?   // optional practice-duck audio cue
    public let usedFiller: Bool
    public let generation: UInt64
    public let latencyMs: Double
}

public protocol EmpathyClassifier: Sendable {
    var info: EmpathyModelInfo { get }      // id, modelVersion, runsOn, evidence, terms
    func score(_ text: String, head: EmpathyHead) async throws -> [DuckEmotion: Double]
}
```

### Key behavioral rules enforced in `StudioKit` (Linux-tested)

1. **Whole turn, last 64 tokens.** Never split multi-sentence utterances from `SFSpeechRecognizer`. Truncate from the left (`[CLS, ...last62, SEP]`) so the emotional punchline at the end of a long sentence is preserved.
2. **Threshold on `max_{e != .none} P(e)`.** Do *not* threshold on the argmax class (where `none` dominates and makes low thresholds dead). Compare the top non-`none` emotion’s probability directly against `expressiveness.threshold`.
3. **Benign fillers only in `.everyTurn`.** When `expressiveness == .everyTurn` and the top non-`none` emotion is below `0.05`, cycle only over neutral-valence fillers (`[.mmh, .curious]`) — **never** fire a negative emotion as a filler, and never pad user turns when a reaction already played in the last cooldown window (`>= 2.0 s`).
4. **Monotonic cancellation counter.** Every `StopPath` call, stick touch (`"You took over"`), `PendingPlan` start, or explicit `robot.do` skill increments `EmpathyCancellationGate.generation`. Any classification whose snapshot generation no longer matches is dropped silently without wedging the next turn.
5. **Cooldown & rate limit.** At most one empathy emotion per `2.5 s` (and subject to `DuckEnvelopeGate`’s skills-per-minute cap). Rapid consecutive triggers while an emotion is already playing are dropped (matching `robotd`’s single-slot `intents.take_emotion()` behavior).
6. **Single `"react"` head for Microduck voice-only mode.** Because Microduck vocalizes via `.wav` banks rather than speaking prose, only the `react` (user-heard) head is required on Play. A `say` head is reserved for companion/narration UI if Studio ever speaks replies aloud.

## 5. Physical / daemon polish: smooth return-to-neutral

Upstream `robotd/src/emotion.rs` applies emotion keyframes directly to `snapshot.command.head`, `snapshot.pose`, and `snapshot.mouth` and snaps back to client intent the tick an emotion ends or is cut off. Reachy Mini’s live tests showed two problems when reactions fire regularly:
- Cutting a gesture mid-pose when the person starts speaking freezes the head at an awkward tilt.
- Snapping back fast injects servo whine into the mic and a sudden step into the 50 Hz balance controller (`kp = 0.55`, soft servos).

**Mitigation (two layers):**
- **In Studio / `DuckPerformance` (no daemon change needed):** When a practice-duck or bridged emotion finishes or is superseded by listening, blend `head` and `pose` back to neutral over `0.6–2.5 s` using smoothstep / minimum-jerk (~8°/s max head slew), matching `DuckMove.swift`.
- **Measured in MuJoCo (`duckbench/sim/empathy_stability.mjs`, `ac_scene.mjb` + BAM m6 friction + 15–30 ms actuation delay, 2026-12-04):**
  - `BEST_alpha_stand.onnx`: **13/13 solo emotions standing** (worst tilt 7.0° on `angry`, min trunk z 115.2 mm); across **50 mid-pose interruptions**, both hard-cut and 0.6 s minimum-jerk blend scored **0/50 falls**, and the 0.6 s blend cut median transition angular-velocity jolt by **51%** (`p50 0.55 → 0.27 rad/s`, `p95 0.86 → 0.68 rad/s`).
  - `alpha_walking.onnx`: **13/13 solo emotions standing** (worst tilt 3.5° on `devastated`, min trunk z 116.3 mm); **0/50 falls** on both hard-cut and 0.6 s blend (`p95 0.14 → 0.09 rad/s`, −36% transition jolt).
- **Optional upstream PR to `pollen-robotics/microduck`:** Add a short configurable settle ramp (`settle_s = 0.6–1.2`) in `robotd/src/emotion.rs` when `Playing` ends or is preempted while standing.

## 6. Evidence & offer rule (`BrainEvidence.swift`)

Before any empathy model is enabled in Studio UI (outside Settings > Labs / Measure), it must carry a pinned `EvidenceRow` + `TermsRow`:

- **Measured splits (frozen in `duckbatch/records/e*`):**
  1. `test_real` (411 real multilingual turns — measures false-trigger rate on everyday neutral speech)
  2. `test_glm_react` (187 unseen-LLM user turns — measures generalization)
  3. `hard` (119 hand-written negation / neutral-trap / multilingual cases)
  4. `microduck` (50 Microduck-specific cases: stop/command preemption, praise, empathy, impatience, teasing, long-end turns)
- **Proposed offer bar (at default `whenSure = 0.40`):**
  - `test_real` accuracy **≥ 90%** (beats do-nothing neutral baseline without spamming reactions)
  - `microduck` accuracy **≥ 85%**, **100% stop & command preemption**, and **0 severe opposite-feeling errors**
  - `hard` severe opposite-feeling errors **≤ 2 / 119**
  - On-device latency **p95 < 50 ms**
  - License & terms verified permissive (Apache-2.0 / MIT) and zero network transmission
- **Measured rows (2026-12-04, Cortex-A76, 1 ORT thread, default `whenSure = 0.40`):**
  - `e001-reachy-mapped-router` (112.6 MB multiling L12, mapped): `test_real` 94.7% (1 sev) · `test_glm_react` 86.1% (1 sev) · `hard` 86.6% (0 sev) · `microduck` 98.0% (0 sev) · p50 8.3–13.0 ms. **Passes offer bar** as Day-0 baseline; misses native `impatient` (*“Hurry up…”* → `mmh`).
  - `e002-microduck-minilm-l6` (21.8 MB EN `MiniLM-L6-v2` student, 5.5k CPU rows + KL): `test_real_en` 86.5% (4 sev) · `hard_en` 73.8% (8 sev) · `microduck_en` 95.7% (1 sev) · p50 **4.3 ms**, load **0.23 s**. **Held back by offer rule** until distilled over the full 370k pool on GPU/HF Jobs; proves the 21.8 MB / 4.3 ms RK3566 & iOS footprint.
  - `e003-microduck-native-head` (112.6 MB frozen multiling L12 + 43.1 KB native 14-class Microduck heads): `test_real` 94.4% (2 sev) · `test_glm` 85.7% (5 sev) · `hard` 84.0% (0 sev) · `microduck` **100.0% (50/50, 0 sev)** · p50 8.4–13.0 ms. **Passes every offer bar** with native `impatient`/`defiant`/`mock`/`curious` supervision.

## 7. Rollout phases

1. **Kit-only (no UI, Linux-tested):** Land `DuckEmotion`, `EmpathyExpressiveness`, `EmpathyCancellationGate`, `EmpathyRouter` wrapper, and `StopPath` non-import test in `StudioKit`.
2. **Practice-duck preview & Measure:** Wire `StudioEmpathy` CoreML model into Play’s listening loop behind an off-by-default Settings toggle (*“React while listening”* + 4-level Expressiveness picker). Verify zero impact on `StopWords` latency and `DuckOrderMatcher`.
3. **Real-duck verification (Build 94+):** Confirm `robot.skills` advertises `#384` emotion names, run the 50-transition emotion-interruption check in `duckbench` MuJoCo, and record real-duck `EvidenceRow` separately from practice-duck numbers.
