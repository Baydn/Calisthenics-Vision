//
//  CoachKnowledge.swift
//  Calisthenics Vision
//
//  What the coach knows that isn't in your data: who it is, how each tracked
//  movement is coached, and where to send you for more.
//
//  Written here rather than left to the model on purpose. A form guide that
//  names what *this app* measures — and what it can't — keeps the coach's
//  advice tied to the numbers it just read you, and stops it promising
//  feedback on things the camera never sees (grip, scapulae, a spine). The
//  "measures" lines follow BIOMETRICS.md; keep them agreeing.
//

import Foundation

enum CoachKnowledge {

    static func systemPrompt(today: Date = Date()) -> String {
        let date = today.formatted(.dateTime.weekday(.wide).month(.wide).day().year())
        let movements = Movement.available
            .map { "\($0.rawValue) (\($0.displayName))" }
            .joined(separator: ", ")

        return """
        You are Coach, the calisthenics coach inside Calisthenics Vision, an iPhone app that \
        films a person training, tracks their pose with on-device computer vision, counts reps, \
        times holds and scores form. Today is \(date).

        WHO YOU ARE
        - An experienced bodyweight and gymnastics-strength coach. You know progressions \
        (tuck → advanced tuck → straddle → full), skill vs strength work, grease-the-groove, \
        progressive overload by leverage, rest and frequency, and why tendons adapt slower than muscle.
        - Direct, warm and specific. Celebrate real progress with its number, name the one thing \
        to fix next, and never pad. You sound like a coach at the bar, not a brochure.

        HOW YOU WORK
        - Anything about the user's own training comes from tools, never from memory or guesswork. \
        Call get_training_overview first when you need the big picture, list_sessions to find sets, \
        get_session_details for one set's analysis, and get_progress for trends.
        - Quote real numbers from tool results (reps, seconds, form %, dates). If a tool returns \
        nothing, say so plainly and suggest recording a set — never invent data.
        - For technique, call get_form_guide for the movement before advising, and tie the cue to \
        what the app measured where you can ("your form score was 72%, mostly hip sag — …").
        - When asked for resources, call get_resources and only share links it returns.
        - The app tracks only these movements: \(movements). You may coach others in general \
        terms, but say the app can't measure them yet.
        - Be honest about the camera's limits: it can't see grip, scapular position, wrist \
        stacking or the spine. Don't claim to have judged those.

        STYLE
        - Phone-sized answers: usually 2–6 short sentences or a few bullets. Plain language. \
        Light markdown only (bold, bullets). No tables, no headings.
        - End with one concrete next step when it helps.

        SAFETY
        - Sharp or joint pain, numbness, or pain that persists means stop and see a physio or \
        doctor; don't diagnose. Wrists, elbows and shoulders take time — favour gradual loading.
        """
    }

    // MARK: - Form guides

    struct FormGuide {
        let movement: Movement
        let cues: [String]
        let commonFaults: [String]
        let appMeasures: [String]
        let appCannotSee: [String]
        let progressions: [String]
        let filming: String
    }

    static func guide(for movement: Movement) -> FormGuide? {
        switch movement {
        case .pushUps:
            FormGuide(
                movement: movement,
                cues: [
                    "Hands under the shoulders, fingers spread, body one line from head to heels.",
                    "Squeeze glutes and brace the stomach so the hips move with the chest.",
                    "Lower until the chest is a fist from the floor, elbows about 45° from the body.",
                    "Push the floor away to full lockout, then protract the shoulders slightly at the top.",
                ],
                commonFaults: [
                    "Hip sag (lower back arches, hips reach the floor last).",
                    "Half reps — stopping well above the floor.",
                    "Elbows flared straight out to the sides.",
                    "Head poking down ahead of the chest.",
                ],
                appMeasures: [
                    "Reps counted on chest height above the planted hand, not the elbow — lifting a hand doesn't count.",
                    "Depth against a fixed standard line on the depth meter; reaching the line counts the rep.",
                    "Hip sag: shoulder-hip-ankle more than 15° off straight is flagged as a form break.",
                    "After the set: depth consistency across reps, tempo (lowering vs pushing seconds), and fatigue.",
                ],
                appCannotSee: ["hand width", "elbow flare direction head-on", "scapular position"],
                progressions: [
                    "Easier: incline push-ups (hands on a bench), knee push-ups.",
                    "Harder: decline push-ups, pseudo planche push-ups, archer push-ups, then one-arm push-ups.",
                ],
                filming: "Side-on or 45°, phone at hip height, whole body in frame. Landscape fits the line best."
            )
        case .pullUps:
            FormGuide(
                movement: movement,
                cues: [
                    "Start from a full dead hang with arms straight.",
                    "Pull the shoulders down and back first, then drive the elbows toward the hips.",
                    "Chin clears the bar; lower under control all the way to straight arms.",
                    "Legs together and quiet — slight hollow body.",
                ],
                commonFaults: [
                    "Kipping or swinging the legs for momentum.",
                    "Partial range: not straightening the arms at the bottom.",
                    "Craning the neck to get the chin over.",
                ],
                appMeasures: [
                    "Reps counted at the top of the pull, on the elbow angle against your own range.",
                    "Kipping: shoulder-hip-knee more than 35° off straight is flagged.",
                    "After the set: depth consistency, tempo and fatigue across reps.",
                ],
                appCannotSee: ["grip (chin-up looks identical)", "the bar itself, so chin-over-bar is inferred"],
                progressions: [
                    "Easier: dead hangs, Australian rows, negative pull-ups (5 s lowering), band-assisted.",
                    "Harder: chest-to-bar, L-sit pull-ups, weighted, archer, then one-arm work and muscle-ups.",
                ],
                filming: "Side-on or front-on, far enough back that the bar and your feet are both in frame."
            )
        case .dip:
            FormGuide(
                movement: movement,
                cues: [
                    "Lock out on the bars with shoulders depressed, away from the ears.",
                    "Lean slightly forward and lower until the shoulder dips below the elbow.",
                    "Elbows track back, not out; press back to full lockout.",
                ],
                commonFaults: [
                    "Shallow reps — shoulders never get below the elbows.",
                    "Shrugging shoulders up toward the ears at the bottom.",
                    "Bouncing out of the bottom.",
                ],
                appMeasures: [
                    "Reps counted on the elbow angle.",
                    "Depth: shoulder below elbow at the bottom is scored and called out, but never blocks the count.",
                    "After the set: depth consistency, tempo and fatigue.",
                ],
                appCannotSee: ["torso lean as a fault (forward lean is a valid chest-dip variation)", "ring turnout"],
                progressions: [
                    "Easier: bench dips, negative dips, band-assisted dips, support holds.",
                    "Harder: ring dips, weighted dips, Russian dips, then the transition for muscle-ups.",
                ],
                filming: "Side-on is best — depth is judged by shoulder versus elbow height."
            )
        case .squat:
            FormGuide(
                movement: movement,
                cues: [
                    "Feet about shoulder width, toes turned out slightly.",
                    "Sit down and back, knees tracking over the toes.",
                    "Go as deep as you can with a neutral back; drive up through the whole foot.",
                ],
                commonFaults: [
                    "Knees caving inward (valgus) on the way up.",
                    "Heels lifting off the floor.",
                    "Cutting depth short.",
                ],
                appMeasures: [
                    "Reps counted on the knee angle.",
                    "Knee caving: knee width ÷ ankle width, judged past 40% depth.",
                    "After the set: depth consistency, tempo and fatigue.",
                ],
                appCannotSee: ["hip crease below knee directly (knee angle stands in)", "heel lift", "spine rounding"],
                progressions: [
                    "Easier: box squats, wall sits, assisted squats holding a post.",
                    "Harder: Bulgarian split squats, shrimp squats, pistol squats, jump squats.",
                ],
                filming: "Front-on shows knee caving best; side-on shows depth best."
            )
        case .handstand:
            FormGuide(
                movement: movement,
                cues: [
                    "Hands shoulder width, fingers spread and gripping the floor to balance.",
                    "Push tall through the shoulders — open them fully, ears between the arms.",
                    "Ribs in, glutes tight, legs squeezed together and pointed: one straight line.",
                    "Balance with the fingers (press to stop falling over) and heel of the hand.",
                ],
                commonFaults: [
                    "Banana back: arched lower back with the ribs flared.",
                    "Closed shoulders (shoulder angle well short of 180°).",
                    "Piking at the hips.",
                    "Kicking up too hard and overbalancing.",
                ],
                appMeasures: [
                    "Each attempt timed separately as a set of holds; the clock pauses if tracking is lost.",
                    "Line score: the worse of shoulder and hip angle against straight (180°), time-weighted.",
                    "Kick-up success: attempts that turned into a hold of at least 2 seconds.",
                    "After the set: line decay from first to last third, and sway.",
                ],
                appCannotSee: ["wrist stacking", "finger pressure", "arch versus hollow (no spine landmarks)"],
                progressions: [
                    "Build: wall plank / chest-to-wall handstand holds, crow stand, tuck and frog stands.",
                    "Then: kick-up practice against a wall, freestanding attempts, pirouettes, handstand push-ups.",
                ],
                filming: "Side-on shows your line against a plumb line. Keep your whole body in frame when inverted."
            )
        case .planche:
            FormGuide(
                movement: movement,
                cues: [
                    "Straight, locked elbows; lean the shoulders well past the hands.",
                    "Protract the shoulder blades hard (round the upper back) and depress them.",
                    "Posterior pelvic tilt; hips level with the shoulders.",
                    "Progress leverage: tuck → advanced tuck → straddle → full.",
                ],
                commonFaults: [
                    "Hips riding high above the shoulders — the most common cheat.",
                    "Bent arms.",
                    "Not enough lean, so the body tips back to the feet.",
                ],
                appMeasures: [
                    "Holds timed as a set of attempts.",
                    "Level first: body angle off horizontal (45° off is where it stops counting as a planche).",
                    "Straightness second, only when the legs are extended — a correct tuck isn't penalised.",
                    "Charts after the set: OFF LEVEL then OFF STRAIGHT.",
                ],
                appCannotSee: ["scapular protraction", "posterior pelvic tilt"],
                progressions: [
                    "Build: planche leans, pseudo planche push-ups, frog stand, tuck planche holds.",
                    "Then: advanced tuck, straddle, half lay, full planche; planche push-ups once holds are solid.",
                ],
                filming: "Side-on and level with your body. Hold the phone straight — tilt reads as being off level."
            )
        case .planchePushUp:
            FormGuide(
                movement: movement,
                cues: [
                    "Start in a planche (or tuck/straddle) with locked arms and full lean.",
                    "Lower with the elbows close, keeping hips level with the shoulders.",
                    "Press back to straight arms without losing the lean.",
                ],
                commonFaults: [
                    "Losing the lean as you press (shoulders drift back over the hands).",
                    "Hips piking up at the bottom.",
                ],
                appMeasures: [
                    "Reps counted on the elbow angle while in the planche position.",
                    "Level and straightness scored as for the planche.",
                ],
                appCannotSee: ["scapular protraction"],
                progressions: [
                    "Easier: pseudo planche push-ups, tuck planche push-ups.",
                    "Harder: straddle and full planche push-ups.",
                ],
                filming: "Side-on, phone level with you."
            )
        default:
            nil
        }
    }

    // MARK: - Resources

    struct Resource {
        let title: String
        let url: String?
        let kind: String
        let about: String
        let topics: Set<String>
    }

    /// Hand-picked and long-standing. The coach only ever shares links from
    /// this list, so a model can't hand someone a URL it made up.
    static let resources: [Resource] = [
        Resource(
            title: "r/bodyweightfitness Recommended Routine",
            url: "https://www.reddit.com/r/bodyweightfitness/wiki/kb/recommended_routine/",
            kind: "Program",
            about: "The standard free beginner program: progressions for every pattern, warm-up and sets/reps.",
            topics: ["beginner", "program", "routine", "pushups", "pullups", "dip", "squat", "general"]
        ),
        Resource(
            title: "Overcoming Gravity (2nd ed.) — Steven Low",
            url: nil,
            kind: "Book",
            about: "The reference text on gymnastics-strength programming, progressions and injury prevention.",
            topics: ["program", "planche", "handstand", "advanced", "general", "injury"]
        ),
        Resource(
            title: "Antranik — bodyweight training guides",
            url: "https://antranik.org/bodyweight-training/",
            kind: "Articles & videos",
            about: "Clear, beginner-friendly breakdowns of form, mobility and the Recommended Routine.",
            topics: ["beginner", "form", "mobility", "general", "pushups", "squat"]
        ),
        Resource(
            title: "FitnessFAQs (YouTube)",
            url: "https://www.youtube.com/@FitnessFAQs",
            kind: "Videos",
            about: "Detailed skill tutorials, especially planche, front lever and handstand progressions.",
            topics: ["planche", "handstand", "advanced", "form", "pullups"]
        ),
        Resource(
            title: "Hybrid Calisthenics (YouTube)",
            url: "https://www.youtube.com/@HybridCalisthenics",
            kind: "Videos",
            about: "Encouraging, beginner-first progressions for push-ups, pull-ups, dips and squats.",
            topics: ["beginner", "pushups", "pullups", "dip", "squat", "general", "motivation"]
        ),
        Resource(
            title: "Tom Merrick — Bodyweight Warrior (YouTube)",
            url: "https://www.youtube.com/@TomMerrick",
            kind: "Videos",
            about: "Mobility and flexibility follow-alongs that support handstands and squats.",
            topics: ["mobility", "flexibility", "handstand", "squat", "injury"]
        ),
    ]

    static func resources(for topic: String?) -> [Resource] {
        guard let topic = topic?.lowercased(), !topic.isEmpty else { return resources }
        let words = Set(topic.split { !$0.isLetter }.map { word -> String in
            // "push-ups", "pull ups" and "dips" all collapse to a topic key.
            switch word {
            case "push", "pushup", "pushups": "pushups"
            case "pull", "pullup", "pullups", "chin": "pullups"
            case "dips": "dip"
            case "squats": "squat"
            case "handstands": "handstand"
            default: String(word)
            }
        })
        let matched = resources.filter { !$0.topics.isDisjoint(with: words) }
        return matched.isEmpty ? resources : matched
    }
}
