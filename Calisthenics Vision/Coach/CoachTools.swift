//
//  CoachTools.swift
//  Calisthenics Vision
//
//  The functions the coach can call, and what each returns.
//
//  Every number the coach quotes about you comes through here, computed from
//  the same SwiftData records and telemetry the rest of the app reads — so
//  the coach and the History screen can't disagree. Results are small JSON
//  objects with readable labels, since the model reads them, not a view.
//

import Foundation
import SwiftData

enum CoachTools {

    typealias JSON = [String: Any]

    // MARK: - Declarations

    static var declarations: [JSON] {
        let movementList = Movement.available.map(\.rawValue).joined(separator: ", ")
        let movementParam: JSON = [
            "type": "string",
            "description": "Movement id, one of: \(movementList).",
        ]
        return [
            [
                "name": "get_training_overview",
                "description": "The user's training at a glance: total sessions, current day streak, sessions in the last 7 and 30 days, and per movement the number of sessions, personal best and most recent date. Call this first for any broad question about their training or progress.",
                "parameters": ["type": "object", "properties": [String: Any]()],
            ],
            [
                "name": "list_sessions",
                "description": "Recent recorded sets, newest first, each with its id, date, movement, result (reps or hold time), form score and form breaks.",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "movement": movementParam,
                        "days": ["type": "integer", "description": "Only sets from the last N days."],
                        "limit": ["type": "integer", "description": "Maximum number of sets (default 10, max 30)."],
                    ],
                ],
            ],
            [
                "name": "get_session_details",
                "description": "Full analysis of one set: result, form score, form-break times, each hold with its line score, kick-up success, and the app's post-set analysis (depth consistency, tempo, fatigue, line decay, sway) with takeaways.",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "session_id": ["type": "string", "description": "Id from list_sessions. Use \"latest\" for the most recent set."],
                    ],
                    "required": ["session_id"],
                ],
            ],
            [
                "name": "get_progress",
                "description": "How one movement has trended: personal best and when, first vs latest result, and a week-by-week series of best result, volume and average form.",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "movement": movementParam,
                        "days": ["type": "integer", "description": "Window in days (default 90)."],
                    ],
                    "required": ["movement"],
                ],
            ],
            [
                "name": "get_form_guide",
                "description": "Coaching reference for a tracked movement: technique cues, common faults, exactly what this app measures and cannot see, easier/harder progressions, and how to film it.",
                "parameters": [
                    "type": "object",
                    "properties": ["movement": movementParam],
                    "required": ["movement"],
                ],
            ],
            [
                "name": "get_resources",
                "description": "Curated, trustworthy calisthenics resources (programs, books, video channels) for a topic. Only share links returned here.",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "topic": ["type": "string", "description": "e.g. beginner program, handstand, planche, pull-ups, mobility."],
                    ],
                ],
            ],
        ]
    }

    // MARK: - Execution

    @MainActor
    static func run(_ name: String, args: JSON, context: ModelContext) -> JSON {
        let sessions = (try? context.fetch(
            FetchDescriptor<WorkoutSession>(sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
        )) ?? []

        switch name {
        case "get_training_overview":
            return overview(sessions)
        case "list_sessions":
            return list(sessions, args: args)
        case "get_session_details":
            return details(sessions, id: args["session_id"] as? String)
        case "get_progress":
            guard let movement = movement(args["movement"]) else { return unknownMovement(args["movement"]) }
            return progress(sessions, movement: movement, days: int(args["days"]) ?? 90)
        case "get_form_guide":
            guard let movement = movement(args["movement"]) else { return unknownMovement(args["movement"]) }
            return formGuide(movement)
        case "get_resources":
            return ["resources": CoachKnowledge.resources(for: args["topic"] as? String).map { resource in
                var entry: JSON = ["title": resource.title, "kind": resource.kind, "about": resource.about]
                if let url = resource.url { entry["url"] = url }
                return entry
            }]
        default:
            return ["error": "Unknown tool \(name)."]
        }
    }

    // MARK: - Tools

    private static func overview(_ sessions: [WorkoutSession]) -> JSON {
        let stats = SessionStore.stats(for: sessions)
        let now = Date()
        let byMovement = Dictionary(grouping: sessions, by: \.movement)

        let movements: [JSON] = byMovement.keys
            .sorted { $0.displayName < $1.displayName }
            .map { movement in
                let sets = byMovement[movement] ?? []
                var entry: JSON = [
                    "movement": movement.rawValue,
                    "name": movement.displayName,
                    "sessions": sets.count,
                    "personal_best": personalBest(sets, movement: movement).label,
                ]
                if let last = sets.first?.startedAt { entry["last_trained"] = dateLabel(last) }
                return entry
            }

        return [
            "total_sessions": sessions.count,
            "day_streak": stats.dayStreak,
            "sessions_last_7_days": sessions.filter { now.timeIntervalSince($0.startedAt) < 7 * 86_400 }.count,
            "sessions_last_30_days": sessions.filter { now.timeIntervalSince($0.startedAt) < 30 * 86_400 }.count,
            "total_reps": stats.totalReps,
            "longest_hold": stats.longestHold > 0 ? SessionResult.durationLabel(stats.longestHold) : "none",
            "first_session": sessions.last.map { dateLabel($0.startedAt) } ?? "none",
            "movements": movements,
            "tracked_movements_in_app": Movement.available.map(\.displayName),
        ]
    }

    private static func list(_ sessions: [WorkoutSession], args: JSON) -> JSON {
        var filtered = sessions
        if let raw = args["movement"] {
            guard let movement = movement(raw) else { return unknownMovement(raw) }
            filtered = filtered.filter { $0.movement == movement }
        }
        if let days = int(args["days"]) {
            let cutoff = Date().addingTimeInterval(-Double(days) * 86_400)
            filtered = filtered.filter { $0.startedAt >= cutoff }
        }
        let limit = min(max(int(args["limit"]) ?? 10, 1), 30)
        return [
            "count_matching": filtered.count,
            "sessions": filtered.prefix(limit).map { summary($0) },
        ]
    }

    private static func details(_ sessions: [WorkoutSession], id: String?) -> JSON {
        let session: WorkoutSession?
        if id == nil || id == "latest" {
            session = sessions.first
        } else {
            session = sessions.first { $0.id.uuidString.caseInsensitiveCompare(id ?? "") == .orderedSame }
        }
        guard let session else { return ["error": "No set with that id. Use list_sessions to find one."] }

        var result = summary(session)
        result["duration_seconds"] = Int(session.duration.rounded())
        if !session.formBreakTimestampsMs.isEmpty {
            let base = session.videoStartMs ?? session.formBreakTimestampsMs.first ?? 0
            result["form_breaks_at_seconds"] = session.formBreakTimestampsMs.map {
                Double($0 - base) / 1000
            }
        }
        if session.movement.isTimedHold {
            result["holds"] = session.holdSegments.enumerated().map { index, hold -> JSON in
                var entry: JSON = ["attempt": index + 1, "seconds": round1(hold.duration)]
                if let quality = hold.quality { entry["line_score"] = percent(quality) }
                return entry
            }
            if session.kickUpAttempts > 0 {
                result["kick_ups"] = "\(session.landedKickUps) of \(session.kickUpAttempts) attempts landed"
            }
        }
        if let analysis = SessionAnalyzer.analyze(session) {
            result["analysis"] = Dictionary(
                analysis.metrics.map { ($0.label, $0.value) }, uniquingKeysWith: { first, _ in first }
            )
            result["takeaways"] = analysis.takeaways.map(\.text)
        } else {
            result["analysis"] = "Not enough recorded pose data for a post-set analysis."
        }
        return result
    }

    private static func progress(_ sessions: [WorkoutSession], movement: Movement, days: Int) -> JSON {
        let cutoff = Date().addingTimeInterval(-Double(days) * 86_400)
        let sets = sessions.filter { $0.movement == movement && $0.startedAt >= cutoff }
        guard !sets.isEmpty else {
            return ["movement": movement.displayName, "sessions": 0,
                    "note": "No \(movement.displayName) sets in the last \(days) days."]
        }

        let calendar = Calendar.current
        let weeks = Dictionary(grouping: sets) {
            calendar.dateInterval(of: .weekOfYear, for: $0.startedAt)?.start ?? $0.startedAt
        }
        let series: [JSON] = weeks.keys.sorted().map { week in
            let group = weeks[week] ?? []
            var entry: JSON = [
                "week_of": dateLabel(week),
                "sessions": group.count,
                "best": personalBest(group, movement: movement).label,
            ]
            if movement.isTimedHold {
                entry["total_hold_time"] = SessionResult.durationLabel(group.reduce(0) { $0 + $1.duration })
            } else {
                entry["total_reps"] = group.reduce(0) { $0 + $1.repCount }
            }
            let scores = group.compactMap(\.formQuality)
            if !scores.isEmpty { entry["average_form"] = percent(scores.reduce(0, +) / Double(scores.count)) }
            return entry
        }

        let best = personalBest(sets, movement: movement)
        let chronological = sets.reversed()
        var result: JSON = [
            "movement": movement.displayName,
            "window_days": days,
            "sessions": sets.count,
            "personal_best": best.label,
            "weekly": series,
        ]
        if let date = best.date { result["personal_best_date"] = dateLabel(date) }
        if let first = chronological.first, let latest = chronological.last, sets.count > 1 {
            result["first_in_window"] = "\(resultLabel(first)) on \(dateLabel(first.startedAt))"
            result["latest"] = "\(resultLabel(latest)) on \(dateLabel(latest.startedAt))"
        }
        return result
    }

    private static func formGuide(_ movement: Movement) -> JSON {
        guard let guide = CoachKnowledge.guide(for: movement) else {
            return ["movement": movement.displayName,
                    "note": "This movement isn't tracked by the app yet; coach it from general knowledge."]
        }
        return [
            "movement": movement.displayName,
            "difficulty": "\(movement.difficulty)/10 (\(movement.tier))",
            "cues": guide.cues,
            "common_faults": guide.commonFaults,
            "what_the_app_measures": guide.appMeasures,
            "what_the_app_cannot_see": guide.appCannotSee,
            "progressions": guide.progressions,
            "filming_tip": guide.filming,
            "builds_on": movement.prerequisites.map(\.displayName),
        ]
    }

    // MARK: - Helpers

    private static func summary(_ session: WorkoutSession) -> JSON {
        var entry: JSON = [
            "id": session.id.uuidString,
            "date": "\(dateLabel(session.startedAt)) \(session.timeLabel)",
            "movement": session.movement.displayName,
            "result": resultLabel(session),
            "form_breaks": session.formBreaks,
        ]
        if let quality = session.formQuality { entry["form_score"] = percent(quality) }
        return entry
    }

    private static func resultLabel(_ session: WorkoutSession) -> String {
        session.movement.isTimedHold
            ? "best hold \(SessionResult.durationLabel(session.bestHold))"
              + (session.holdDurationsSec.count > 1 ? " across \(session.holdDurationsSec.count) holds" : "")
            : "\(session.repCount) reps"
    }

    private static func personalBest(
        _ sets: [WorkoutSession], movement: Movement
    ) -> (label: String, date: Date?) {
        if movement.isTimedHold {
            guard let best = sets.max(by: { $0.bestHold < $1.bestHold }) else { return ("none", nil) }
            return ("\(SessionResult.durationLabel(best.bestHold)) hold", best.startedAt)
        }
        guard let best = sets.max(by: { $0.repCount < $1.repCount }) else { return ("none", nil) }
        return ("\(best.repCount) reps", best.startedAt)
    }

    /// Accepts the raw id or the display name, since models paraphrase.
    private static func movement(_ value: Any?) -> Movement? {
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespaces), !text.isEmpty else { return nil }
        let squashed = text.lowercased().filter(\.isLetter)
        return Movement.available.first {
            $0.rawValue.lowercased() == squashed
                || $0.displayName.lowercased().filter(\.isLetter) == squashed
                || $0.displayName.lowercased().filter(\.isLetter) + "s" == squashed
        }
    }

    private static func unknownMovement(_ value: Any?) -> JSON {
        ["error": "Unknown or untracked movement \(value.map { "\($0)" } ?? "(none)"). Tracked: \(Movement.available.map(\.rawValue).joined(separator: ", "))."]
    }

    private static func int(_ value: Any?) -> Int? {
        (value as? Int) ?? (value as? Double).map { Int($0) } ?? (value as? String).flatMap(Int.init)
    }

    private static func dateLabel(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }

    private static func percent(_ fraction: Double) -> String { "\(Int((fraction * 100).rounded()))%" }
    private static func round1(_ value: Double) -> Double { (value * 10).rounded() / 10 }
}
