# Pose & Movement Measurement — canonical rules

How this app measures a body and decides that something happened. Every
tracker follows these rules; a new movement is written by applying them, not
by inventing its own approach.

Read this before touching anything in `Pose/` or `Movements/`. Product
context is in [SPEC.md](SPEC.md); current build state is in `CLAUDE.md`.
**Per-movement measurements live in [BIOMETRICS.md](BIOMETRICS.md)** — what
each movement is counted on, scored on, and deliberately quiet about. This
file is the rules; that one applies them movement by movement.

The rules exist because each one is a bug we already shipped. The failures
are catalogued at the bottom — if you're about to break a rule, read its
entry first.

---

## 0. The one product constraint everything derives from

**The app must work from any camera angle, with no setup step.** Prop the
phone, start training. The only requirement is that most of the body is
visible.

That single constraint is why the math looks the way it does. Almost every
rule below is a consequence of it.

---

## 1. Coordinate spaces

Three spaces exist. Using the wrong one is the single most common bug in
this codebase.

| Space | Type | Units | Origin | Use it for |
|---|---|---|---|---|
| **Image normalized** | `Pose.points: [CGPoint]` | 0…1 per axis | frame top-left | **Drawing only** |
| **Aspect-corrected 2D** | `corrected(_:)`, private | 0…1 × aspect | frame top-left | Legacy fallback when world points are missing |
| **Metric 3D world** | `Pose.worldPoints: [SIMD3<Double>]` | metres | hip midpoint | **All measurement** |

### Law 1 — Measure in 3D, draw in 2D. Never mix.

`Pose.angle(at:from:to:)` prefers world points and only falls back to 2D.
Anything that produces a number a state machine acts on must go through it
or use `worldPoint(_:)` directly.

Why: the 2D projection cannot measure a joint whose motion runs along the
camera axis. Filmed head-on, a push-up's torso collapses to a few pixels
and no amount of 2D trigonometry recovers it. World landmarks are
view-independent, which is what makes Law 0 achievable at all.

Corollary: **never feed world coordinates to a renderer.** They are metres,
not fractions of a frame. The review overlay once drew them as image
fractions and produced garbage. This is why `TelemetryStore` persists both
spaces (CVT2, 5 floats/landmark: `x, y` normalized + `wx, wy, wz` metric).

Axis conventions in world space:
- **y runs downward**, matching the image. "Above" means a *smaller* y.
- **z is depth**, and it is the weakest axis — see Law 5.

---

## 2. The primitives

Everything is built from four measurements. Add new ones here rather than
computing geometry inside a tracker.

### `angle(at:from:to:)` → degrees, 0…180
Interior angle at a vertex. The one primitive behind every movement rule.
A straight limb or body reads ~180°; deviation either way is flexion.

```
elbow = angle(at: .leftElbow, from: .leftShoulder, to: .leftWrist)
hip   = angle(at: .leftHip,   from: .leftShoulder, to: .leftAnkle)
```

Returns `nil` when a landmark is missing or the vectors are degenerate.
**`nil` means unknown, never zero** — see Law 8.

### `isTorsoHorizontal` → `Bool?`
Verticality of the shoulder→hip vector: `abs(torso.y) / length`. Upright ≈ 1,
lying flat ≈ 0. True below **0.7** (more than ~45° off vertical).

This is the orientation gate. It distinguishes a push-up from someone
standing and bending their arms, which sweeps an identical elbow range.

Note it measures *the body's* orientation, not the camera's. A torso running
straight into depth is still horizontal. Comparing image x to image y here —
the obvious implementation — silently reintroduces a required camera angle.

### `bodyLineDepthFraction` → `Double?`
How much of the shoulder→ankle line lies along the camera axis:
`abs(line.z) / length`, 0…1. Above **0.6** the body is pointed end-on and
posture is not measurable. See Law 5.

### `worldMidpoint(_:_:)`
Bilateral joints are averaged before comparing heights or directions.
Single-sided comparisons flip meaning when the body rotates.

---

## 3. Confidence

### Weakest-link rule
A joint triple is only as trustworthy as its least visible landmark:

```swift
private func confidence(_ pose: Pose, _ joints: PoseJoint...) -> Float {
    joints.reduce(Float(1)) { min($0, pose.confidence[$1.rawValue]) }
}
```

### Side selection
Measure on whichever side is more visible, then check the *better* side
against the threshold. Filmed side-on, one arm is occluded by the body
essentially always.

### Two thresholds, deliberately different

| Purpose | Constant | Value | Rationale |
|---|---|---|---|
| Counting a rep / timing a hold | `minConfidence` | **0.5** | A missed rep reads as a broken app |
| Judging form | `formConfidence` | **0.8** | A wrong warning is worse than no warning |

MediaPipe emits an extrapolated landmark for a cropped-out ankle rather than
nothing. With the phone close, legs leave frame constantly. Form judged off a
guessed ankle is the "keep your hips in line" false positive that made the
feature untrustworthy.

---

## 3b. Is that even a person?

**MediaPipe has no "that isn't a body" output.** It returns a pose whenever it
fires, with confidences attached — so a coat on a chair or a pattern on a wall
can produce a full 33-point skeleton for a frame or two, and nothing in the
result says otherwise.

Two gates, because either alone is insufficient:

### Geometry — `Pose.isPlausibleBody`

A real torso has a length and a width and they're in proportion. World
landmarks are metric, so this is checkable in absolute terms:

| Check | Bounds |
|---|---|
| Torso length (shoulder mid → hip mid) | 0.12–1.0 m |
| Shoulder width | 0.08–0.8 m |
| Hip width | 0.05–0.7 m |
| Shoulder width ÷ torso length | 0.2–3.0 |

Bounds are deliberately wide: the job is to reject nonsense, not to police
body shape. They cover a small child through a very large adult.

### Time — the detection has to persist

A real body stays; a spurious detection doesn't. A pose must appear in
**3 consecutive frames** (~100 ms) before it is published to the overlay or
any tracker.

Dropping is slower than confirming — **6 frames** — because briefly losing a
limb behind your own torso is normal, and tearing the pose down would stop a
hold clock mid-hold. Smoothing runs during the unconfirmed window, so the
first published pose is already settled rather than snapping in.

**Never lower the confirm count to zero for responsiveness.** 100 ms is below
noticing; a flickering skeleton on an empty room is not.

## 4. Smoothing

`PoseSmoother` applies an EMA (`factor = 0.6`) to **both** point arrays
before any tracker sees the pose. Raw landmarks jitter enough to cross a
threshold repeatedly in a few frames, which double-counts reps.

Smooth once, centrally, upstream of the state machines. Do not smooth again
inside a tracker, and do not let a tracker see raw poses.

---

## 5. What you are allowed to say

### Law 5 — Say nothing you cannot measure.

Depth is the weakest axis of a monocular estimate. Joint angles measured
across the image survive that fine — elbow flexion is measured across the
body, not along it — but **straightness measured end-on is dominated by z
error** and will read as bent no matter how straight the person is.

So the two judgements are gated differently:

| Judgement | Gate |
|---|---|
| Counting reps / timing holds | Orientation only. Runs at any camera angle. |
| Form and posture feedback | Also requires `bodyLineDepthFraction ≤ 0.6` and `formConfidence` landmarks. Goes quiet otherwise. |

Every tracker exposes `isFormMeasurable` (or equivalent in `diagnostics`) so
the HUD can explain silence rather than appearing to approve.

**An unmeasurable pose is not a failing one.** When measurement becomes
impossible, clear the failure state and emit `.formRecovered` — otherwise
the skeleton stays stuck red because the legs left the frame.

---

## 6. Thresholds

### Law 9 — Count the thing the movement *is*, not a proxy for it.

A push-up is the chest going down. The elbow angle correlates with that, and
counting on it shipped an exploit anyone could find in a minute: **lift one
hand off the floor and put it back**. The elbow sweeps its entire range while
the body doesn't move at all, and every one of those counted. You could lie in
a plank and rack up a hundred by waving.

Ask what the movement is defined by, then find the most direct measurement of
*that*. `PushUpTracker` counts on how far the shoulders ride above the hands.

**Then find out what that measurement actually reads before scaling anything
to it.** Your shoulders never approach the floor, even with your chest flat
on it: the forearm stays vertical through a push-up, so the elbow sits a
forearm's length up and the shoulder sits at about elbow height. Chest on the
floor reads ~0.39 of an arm length, not ~0. Scaling the meter as though it
reached zero showed a full-depth rep at about half the bar — and put the
counting standard below anything reachable, which fired the
can't-reach-the-standard rescue on every set and set the line wandering
again. One wrong constant, both complaints.

**Normalise by the limb the measurement is made of.** Arm length — shoulder
to elbow to wrist, a constant whatever the elbow does — divides body size out
exactly, because it's the same limbs in numerator and denominator. Torso
length was the first choice and it leaves the arm-to-torso ratio in the
answer, which varies enough between people to move where the standard lands.
Take the whole arm from the *planted* side too: average the two and the
lifted one is back in the denominator, and the exploit walks in through it.

When the honest measurement needs a ground reference, the part of the body
that's on the ground is it — and pick the part that **stays** there. The lower
of the two wrists is the planted hand; their midpoint is not, because lifting
one drags the midpoint up with it and reinstates the same exploit.

### Law 3 — Thresholds calibrate to the person. Never ship a fixed angle.

Fixed gates do not survive contact with real bodies. Arm proportions, how far
someone locks out, how deep they go, and residual landmark error all shift
the numbers. A literal 160° lockout means a person whose arms read 150° at
the top counts **zero reps forever**.

The pattern, from `PushUpTracker`:

1. Observe the driving angle's running extremes, with slow decay
   (`0.05°/frame` ≈ 1.5°/s) so one unusually deep rep doesn't set the gates
   permanently. **The decay runs only while the angle is actually moving
   (>0.5°/frame), and floors at `minimumRange`.** An extreme goes stale
   because you've since done reps that didn't reach it, not because time
   passed — decaying through a rest ate the range at 1.5°/s, so half a minute
   holding the top of a plank un-learned the person mid-set.

   **The depth gate is a standard first, and calibration only rescues.**
   `standardDepthFraction` puts the line at a fixed place on the meter (0.80
   by default), known before anyone has moved, so it is drawn from the first
   frame of the recording. The personal loosening applies **only where a rep
   has shown the standard is out of reach** — deepest reading shallower than
   the standard — which is what stops a short range counting nothing (Law 3).
   Taking `max(standard, bottom + tolerance)` unconditionally instead
   loosened the gate under everyone who was already clearing it, so reps
   counted a visible distance short of the line they were being shown.

   **The line is drawn at the gate itself, never at a stand-in for it.**
   Anything else and "reach the line" stops meaning "the rep counts", which
   is the line's only job. Where the gate does relocate, the line goes with
   it. `settledMin` only ever deepens, so that relocation can only move the
   line back *toward* the standard: a shallow first rep can't pin a shallow
   target on a whole set. Every frame in position was the wrong
   sample: setting up in a plank holds the elbows locked at ~178° while the
   top people return to between reps is nearer 160°, so the setup — not the
   reps — set the maximum. Since every gate is a fraction of the range, one
   inflated end pushed the depth gate *up* (barely have to go down) and the
   lockout gate up with it (have to go all the way back up), and the gates
   moved after every rep. A finished rep holds exactly one top and one
   bottom, both of them yours. The window opens on arriving at the rest
   position — not when the descent is detected, which is already a dwell
   margin late.
2. Refuse to count until total travel exceeds `minimumRange` (**45°**), so
   fidgeting in position can't calibrate its way into counting. Arming the
   state machine is the one thing allowed to use a seeded angle: the observed
   range only grows once you move, so waiting for calibration to arm meant
   the counter woke up halfway down your first rep and ate it.
3. Place gates as *fractions into the observed range*, not absolute angles.

| Gate | Value | Anchored to |
|---|---|---|
| Bottom (depth) | standard, or `bottom + 15°` when the standard is out of reach | A fixed place on the meter; relocated only to rescue a short range. |
| Top (lockout) | fraction **0.25** | The top the last rep finished at. |

The depth gate is **not a fraction of the range**, because the range's two
ends are not equally trustworthy: the top is fragile — the plank you set up
in reads straighter than any rep you'll do — and a gate hanging off it drifts
shallow. It is a fixed position on the meter, loosened where someone's own
measured bottom needs it to be. That also can't be read backwards, which the
old fractions were: the setting's "strict" 0.58 sat *higher* up the range
than its "lenient" 0.32, so picking Strict made counting looser.

**A target has to be there before you aim at it.** The line is drawn from the
first frame, doesn't move, and doesn't disappear when the person walks out of
shot — only the *fill* goes quiet then. Versions that withheld it until
calibration settled had it appear partway through a set, which reads as the
app making the rules up as it goes.

Nominal angles (`lockoutAngle = 160`, `bottomAngle = 90`) survive only as
pre-calibration seeds.

### What Law 3 does not govern: drawing scales

A fixed angle used as a *threshold* is the bug. A fixed angle used as an
**axis** is the fix. The depth meter (`DepthGauge`) draws its bar from a
straight arm down to chest-on-floor, always the same angles, and puts its
line at the calibrated `bottomThreshold`. Drawn the other way round — the bar
scaled to the person's own observed range — the units moved every frame and
the gauge became unreadable. Same rule as the angle chart's `displayRange`.

---

## 7. Counting vs. scoring

### Law 4 — Never withhold the count for form.

**An uncounted rep reads as "the app is broken", not as "go deeper."** This
is the single most damaging failure mode the app has, and it has been
introduced twice — once for push-ups (fixed depth gate) and once for
handstands (165° straightness gate that timed nothing for a real hold).

The split:

- **Did it happen?** — geometry only. Count it.
- **How well?** — a continuous 0…1 score, reported alongside, never a gate.

`MovementProgress.formQuality` carries the score. Handstands compute it as:

```swift
let worstDeviation = angles.map { abs(idealAlignment - $0) }.max() ?? 0
return max(0, 1 - worstDeviation / 90)
```

### Law 7 — Score the worst joint, not the average.

Averaging a perfect shoulder with a 40° piked hip scored **78%** — a bad
handstand reading as a good one. A line is only as good as its biggest bend,
which is also how a coach reads it. This was caught by a test, not by eye.

Time-weight the running mean (`quality × seconds`), not frame-count-weight,
so a dropped frame doesn't skew the score.

---

## 8. Time

Holds accrue **frame to frame only**:

```swift
guard let previous = lastTimestampMs else { return nil }
let delta = timestampMs - previous
guard delta > 0, delta <= maxFrameGapMs else { return nil }   // 500 ms
```

Losing the pose sets `lastTimestampMs = nil`, which pauses the clock rather
than silently crediting a minute spent out of frame. Never compute a hold as
`now − startTime`.

Whole-second crossings emit `.holdTick(seconds:)` for haptics and audio.

### A hold set is many holds

A session is a *set of attempts*, not one unbroken hold — you come down,
shake out, and go again. Leaving position closes the attempt; re-entering
opens a new one, each timed and scored on its own.

Two guards keep that from turning noise into data:

| Guard | Constant | Why |
|---|---|---|
| Grace window before an attempt closes | `holdGapToleranceMs` **400 ms** | One dropped frame would otherwise chop a clean hold into fragments |
| Shortest attempt worth recording | `minimumHoldSeconds` **1.0 s** | A wobble on the way up isn't a hold, and listing it buries the real attempts |

Discarded time is never credited: `holdDuration` sums the *recorded* holds
plus the one in progress, so a rejected blip contributes nothing.

`finish()` closes whatever is still open. Without it, stopping the recording
while still inverted would silently discard the attempt in progress.

### Kick-up success

Every entry into inversion is an attempt, counted in `beginHold` whether or
not it turns into anything. The ones that never reach `minimumHoldSeconds`
are discarded as holds but still counted as attempts — which is exactly what
makes a success rate meaningful, since the failures *are* the discarded ones.
A landed kick-up is a hold of at least `HoldSegment.kickUpSuccessSeconds`
(**2 s**): getting up and holding two seconds is a landed kick-up even if it
isn't a good handstand yet.

The grace window applies first, so a dropped frame mid-hold cannot inflate
the attempt count by splitting one kick-up into two.

**The set's headline number is the best single hold, not the total.** Six
five-second handstands are not a thirty-second handstand, and any personal
record or trend line that sums them is lying about progress.

---

## 9. Hysteresis

### Law 6 — Every transition needs a dead band or a dwell count.

Landmark noise sitting exactly on a threshold will otherwise fire
continuously.

| Mechanism | Where | Value |
|---|---|---|
| Dwell margin around a rep gate | `PushUpTracker.dwellMargin` | `max(5°, range × 0.1)` — scales with the person |
| Consecutive bad frames before flagging form | push-up `framesToFlag` | 12 (~0.4 s) |
| Same, for a hold | handstand `framesToFlag` | 20 (~0.7 s) |

Form breaks fire **once per episode** (`badFormFrames == framesToFlag`, not
`>=`), then latch until recovery.

### Law 10 — Gate on the most reliable landmark available, never the least.

A gate is an AND of its conditions, so its stability is that of its *worst*
term. Adding a condition measured on an unreliable joint does not make a gate
stricter — it makes it random.

Feet are the least reliable thing in any frame: furthest from the camera,
first out of shot, and reported as confident guesses when they are gone. Hips
are the opposite — always in frame, rigid relative to the shoulders.

The handstand gate required hips above shoulders **and** ankles above
shoulders. Measured over a real failing set (995 frames):

| Condition | True for | Longest unbroken run | State flips |
|---|---|---|---|
| Hips above shoulders | 43% | **12.1 s** | 4 |
| Ankles above shoulders | 12% | 0.6 s | **60** |
| Both (the shipped gate) | 0% | 0.1 s | 2 |

A twelve-second handstand, and the gate never stayed open a tenth of a
second. Because hold time only accumulates when the *previous* frame was also
in position (§8), it banked nothing and was discarded as too short.

Two corollaries:

- **A gate that flickers is worse than one that is wrong**, because the clock
  behind it integrates. Pair every gate with Law 6 — the handstand uses
  entry 0.25 torso, exit 0.02.
- **Prefer a gate that can be fooled to one that can be blinded.** Dropping
  the ankles lets a downward dog read as inverted (~0.32 torso, inside the
  range real piked handstands occupy). That is acceptable: the tracker only
  runs on a set someone chose to start as a handstand. Refusing to count a
  real handstand is not.

---

## 10. Law 8 — `nil` is unknown. `false` is measured-and-negative.

Optionals in this layer mean "not measurable", and callers must not coerce
them. `?? 0` on an angle silently converts "I can't see the hip" into "the
hip is folded at 0°" and produces a confident wrong warning. Diagnostics show
`—` for nil; they never show a fabricated number.

Same principle at the movement level: `Movement.makeTracker()` returns `nil`
for muscle-ups and L-sits, and the HUD says the movement isn't tracked yet. It
does **not** substitute a push-up counter that would appear to work while
counting nothing. Keep that pattern when adding movements.

---

## 11. Writing a new tracker

Conform to `MovementTracker`. `update(pose:timestampMs:)` runs in this order —
deviating from it is how bugs get in:

1. **Handle `nil` pose.** Clear cached angles, pause any clock, drop out of
   position. Return `nil`.
2. **Measure.** Compute the driving angles on the more-visible side and cache
   them for `diagnostics`.
3. **Orientation gate.** Is the body in a posture this movement can even
   occur in? On a transition into or out of position, reset the phase so a
   half-finished rep can't complete later, and clear form state.
4. **Calibrate.** Feed the driving angle into the observed range.
5. **Form.** Check measurability first, then the judgement. Return early on
   an emitted event.
6. **Advance the state machine.** Return at most one event per frame.

**Copying a tracker copies its idea of what "good" looks like.** The state
machine is nearly always reusable; the scoring nearly never is. Before reusing
a quality function, ask what shape the movement is actually meant to hold:
a handstand wants every joint at 180°, a planche wants the arm closed to ~60°
and the *body* level with the ground, an L-sit wants the hip at 90°. Scoring
the second against the first gave a correct planche zero out of a hundred.
The same goes for the reference line the overlay draws (`Movement.idealLine`)
— end-to-end shows bend only, so anything whose correct angle is set by
gravity needs a plumb or a level reference instead.

Also required:
- Populate `TrackerDiagnostics` honestly — `isReady`, both labelled angles,
  and a `note` explaining *why* nothing is counting ("calibrating…",
  "waiting for inversion", "gates 118°/152° · form off").
- `reset()` must clear calibration and clocks, not just totals.
- Trackers are `struct`s. `TrainIdleView` copies, mutates, writes back.

---

## 12. Verification

There is no XCTest target. Pure-logic files compile into a standalone
harness, which is how all of this is actually tested:

```
swiftc main.swift "<src>/Pose/PoseSkeleton.swift" "<src>/Movements/PushUpTracker.swift" ... -o test
```

Synthetic poses are built in **world space** and rotated, so a single fixture
generator produces every camera angle.

### `Movements/` stays pure

Nothing in `Movements/` may import app state — no `UserDefaults`, no
`AppSettings`, no SwiftUI. That directory compiles into the standalone
harness, and the harness is the *only* way this app's measurement is
verified; a settings dependency would break it silently.

User preferences are applied one level up, in `TrackerFactory`. A tracker's
own defaults are the ones the tests exercise.

### Mandatory matrix for any new tracker

| Case | Asserts |
|---|---|
| Side-on, head-on, oblique, inclined | Identical counts — Law 0 |
| Rolled about the camera axis (0/30/60°) | Identical counts |
| Wrong orientation (standing, lying) | Counts **zero** |
| Partial rep / abandoned mid-way | Counts zero |
| Enter mid-movement | No free rep before the first lockout |
| Poor form but real movement | **Still counted**, scored lower — Law 4 |
| Confidence below threshold | No form warning; counting unaffected |
| Frame gap mid-hold | Gap not credited |
| Reset | Clears calibration, not just totals |

For a segmented hold additionally: several attempts recorded separately, rest
between them uncounted, a brief dropout not splitting one hold, a sub-second
blip discarded along with its time, and finishing mid-hold keeping it.

Current coverage: **38 push-up, 46 handstand, 24 pull-up, 21 squat, 25 dip, 148 planche, planche push-up, depth meter, rep calibration and the hand-lift exploit, 17 body-plausibility checks (319 total)**, all passing. Fixtures for the push-up build a real arm from limb lengths — an earlier one placed the elbow at half the chest height, so its "arm" shrank as the chest descended and the measured ratio never moved.

A fixture that shares a bug with the code proves nothing — the aspect-ratio
distortion bug passed 14 tests because the fixtures were generated in the
same distorted space. Fixtures must be built from physical reasoning
(metres, real limb lengths), never from a recording of the code's own output.

`VideoFileSource` replays a real clip through the identical pipeline. A clip
of known rep count is a repeatable assertion a live camera can never provide.

---

## 13. Failure catalogue

Every rule above, and the bug that earned it.

| Symptom | Root cause | Rule |
|---|---|---|
| Reps counted while standing and waving arms | No orientation gate; elbow sweep is identical | §2 `isTorsoHorizontal` |
| Zero reps facing the camera; hip reads "—" | Angles from the 2D projection; torso collapses to nothing head-on | Law 1 |
| Angles wrong for anything not axis-aligned | x÷width vs y÷height are different real distances; fixtures shared the distortion so tests passed | Law 1, §12 |
| Zero reps for a real person | Fixed 160°/90° gates | Law 3 |
| Red "keep your hips in line" while correctly in position | Straightness measured along the depth axis | Law 5 |
| Warning stuck on after the legs left frame | Unmeasurable treated as failing | Law 5 |
| Handstand timed nothing while actually held | Straightness used as a gate on the clock | Law 4 |
| Bad handstand scored 78% | Averaging masked a 40° pike | Law 7 |
| Review skeleton drawn nowhere near the body | World metres rendered as image fractions | Law 1 |
| Replay stretched | Writer sized from the sensor's landscape format while the connection was rotated to portrait | — (`VideoRecorder` sizes from the first real frame) |
| Handstands counted side-on but not head-on | Gate AND-ed the hips with the ankles; head-on the feet leave frame and the ankle term flipped 60×, so the clock never accumulated | Law 10 |
| Depth line drifted down through a set | Gate was `max(standard, your bottom + tolerance)` and your measured bottom keeps deepening, so the drawn line chased it | Law 3's limit — see §"What Law 3 does not govern" |
| Preview sideways in portrait, upside down in landscape | `RotationCoordinator` built with `previewLayer: nil` returns 0° forever — the native sensor orientation, which is landscape | — (rotation follows the *interface*; see `CameraController.rotationAngle(for:)`) |
| Skeleton beside the body in landscape | Overlay assumed a 9:16 source while the data output emits physically rotated 16:9 buffers | Law 1 (draw in the space the frames are actually in) |
| SIGSEGV on the first device build | Main-actor state read from the capture queue | `CLAUDE.md` concurrency invariant |
| Random crash when switching tabs | The Train screen owned the capture stack, so every tab switch tore down an `AVCaptureSession` and a MediaPipe graph; `AVCaptureVideoDataOutput` doesn't retain its delegate, so a frame landed on freed memory | — (`CaptureStack`, owned above the tab bar) |
| Fixture and code sharing a bug | A tracker's test fixture must build poses from limb lengths and physical reasoning, never from the tracker's own maths — the pull-up harness asserts the generator produces the angle it claims before testing anything else | §12 |
| Skeleton flashing onto furniture and empty rooms | Any non-empty landmark array was accepted — no geometry check, no confidence check, no persistence requirement | §3b |
| A set of short holds reported as one long hold | Personal records read the session total rather than the best attempt | §8 |
| A push-up lockout timed as a planche | The gate assumed a push-up's hip rides down at hand level. It doesn't — only the hands and toes are on the floor, so the body is a diagonal and the hip sits *midway*, which passed the test. The harness fixture was built from the same wrong picture, so 38 checks agreed with it | §12 |
| Lifting one hand off the floor and putting it back counted as a push-up, repeatably | Reps counted on the elbow angle, which a hand sweeps through its whole range with the body still. Count the movement's own definition — chest height above the planted hand | Law 9 |
| A chest-to-floor push-up filled only half the depth meter, and the line kept moving | The meter's deep end assumed the shoulder reaches the floor. It can't — the forearm holds it a forearm's length up — so a full rep read ~0.44 against a scale bottoming at 0.20, and the standard sat below anything reachable, firing the rescue path every set | Law 9 |
| Reps counted while visibly short of the depth line | The gate was `max(standard, bottom + tolerance)`, which loosened for *everyone* rather than only for people who couldn't reach the standard: clear it at 95° against a 108° standard and the max still moved the gate to 110°. The line must be the gate, not a stand-in | §6 |
| The depth line appeared partway through the set and vanished when the person stepped out of shot | It was drawn from calibrated state, so it existed only once a rep had taught it and only while a pose was visible. A target has to precede the aiming: it's a fixed standard now, and only the fill depends on seeing anyone | §6 |
| The depth line only appeared on the second rep, and the first rep never counted | Arming needed a calibrated range, but the range only grows once you move — so the counter armed halfway down the first descent, too late to leave a top. The seeded lockout now arms it | §6 |
| The depth line sat halfway up the bar when it belongs near the bottom | Two causes: the gate was a fraction of a range whose top end came from the setup, and the bar's deep end (80°) was set below where anyone goes, so real travel bunched in the middle | §6 |
| Barely had to go down for a rep to count, but had to go all the way back up before it would — and the target moved after every rep | The range was learned from every frame in position, so the plank you set up in (elbows locked, ~178°) set the maximum instead of your reps (~160°). Gates are fractions of the range, so an inflated end loosened the depth gate and tightened the lockout gate at once | §6 |
| Gates collapsed and a small bob scored a rep after a rest; the meter's line wandered up the bar, then jumped to the bottom | Range decay ran every frame in position, including while holding still, at 1.5°/s. After ~20 s motionless the range fell under `minimumRange` and the tracker un-learned the person mid-set. Decay now needs movement, and floors at `minimumRange` | §6 |
| The depth meter's line sat at the floor of the bar, then leapt on the first rep | The pre-calibration seed (`bottomAngle` 90°) was drawn as if it were a real gate. It lands 90% down a bar scaled 180°→80°, nowhere near anyone's actual gate. No line until the range is known | §6 |
| The depth meter swung end to end on a fidget, and changed meaning mid-set | The bar was drawn against the person's own observed range, which drifts every frame on purpose. A gauge needs fixed units; only the *line* on it should be personal | Law 3 (what it does and doesn't govern) |
| A textbook planche scored 0% line quality | The handstand's scoring was copied along with its state machine. A handstand's arm is in line with its torso at 180°; a planche's is meant to sit at ~60°, because that angle *is* the lean holding it up | §11 |

---

## 14. Constants, in one place

Change these deliberately; each has a reason above.

**Pose** — verticality gate `0.7` · depth-dominant `0.6` · EMA factor `0.6`

**PushUpTracker** — counts on **chest height above the planted hand, as a
fraction of that arm's length** (~0.95 at the top, ~0.39 chest-to-floor), not
on the elbow · `lockoutHeight 0.80` (seed; arms the state machine) ·
`maxHipDeviation 15` · `minimumRange 0.28` · `standardDepthFraction 0.80` of
the bar (the drawn line) · `depthTolerance 0.08`, applied only when the
standard is out of reach · `topGateFraction 0.25` · meter scale `1.0→0.35` · `minConfidence 0.5` · `formConfidence 0.8` ·
`maxBodyLineDepth 0.6` · `framesToFlag 12` · range decay `0.05`/frame

**SquatTracker** — `standAngle 168` `bottomAngle 95` (seeds only) ·
`minimumRange 40` · `bottomGateFraction 0.42` · `topGateFraction 0.25` ·
`valgusRatio 0.72` (knee-width ÷ ankle-width, judged only past 40% depth) ·
`minConfidence 0.5` · `formConfidence 0.8` · `framesToFlag 12`

**DipTracker** — `lockoutAngle 168` `bottomAngle 95` (seeds only) ·
`minimumRange 40` · `bottomGateFraction 0.42` · `topGateFraction 0.25` ·
depth signal: shoulder-below-elbow, boolean not scored · `minConfidence 0.5`
· `formConfidence 0.8` · `framesToFlag 15`

**PullUpTracker** — `hangAngle 165` `topAngle 70` (seeds only) ·
`minimumRange 40` · `topGateFraction 0.42` · `hangGateFraction 0.25` ·
`maxHipDeviation 35` · `minConfidence 0.5` · `formConfidence 0.8` ·
`maxBodyLineDepth 0.6` · `framesToFlag 12` · hands-overhead margin `0.15 m`

**HandstandTracker** — `idealAlignment 180` · `warnDeviation 45` (warn only,
never a gate) · `minConfidence 0.5` · `framesToFlag 20` · `maxFrameGapMs 500`
· `holdGapToleranceMs 400` · `minimumHoldSeconds 1.0` ·
`HoldSegment.kickUpSuccessSeconds 2.0` · quality taper `90°` → 0
· inversion separation `0.3 m`

**PlancheGeometry** (the gate both planche movements share) —
`lockedElbowAngle 140` (static hold only; the push-up bends the arm on
purpose) · `extendedKneeAngle 150` (below it the body is tucked and
straightness isn't scored) · lean `> 0.2 ×` torso · hand drop `> 0.4 ×` torso
(static) / `> −0.3` (push-up, whose shoulders sink past the hands at the
bottom) · level `< 45°` (static) / `< 55°` (push-up) · feet above hands
`> 0.4 ×` torso · `levelTaperDegrees 45`

**PlancheTracker** — hold segmentation as HandstandTracker (`minConfidence
0.5` · `framesToFlag 20` · `maxFrameGapMs 500` · `holdGapToleranceMs 400` ·
`minimumHoldSeconds 1.0`) · `warnDeviation 35`, scored as the worst of level
and straightness, never gating

**PlanchePushUpTracker** — `lockoutAngle 165` `bottomAngle 100` (seeds only) ·
`minimumRange 35` · `bottomGateFraction 0.42` · `topGateFraction 0.25` ·
`framesToFlag 15` · `warnDeviation 45`
