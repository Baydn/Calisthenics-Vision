//
//  CoachConversation.swift
//  Calisthenics Vision
//
//  One chat with the coach: the messages shown, the raw history sent to
//  Gemini, and the tool-calling loop between them.
//
//  Owned by RootView rather than the Coach screen, for the same reason the
//  capture stack is: tabs are switched with a `switch`, which destroys the
//  screen, and a chat that empties every time you check your history isn't a
//  chat.
//

import Foundation
import Observation
import Security
import SwiftData

@Observable
final class CoachConversation {

    struct Message: Identifiable, Equatable {
        enum Role { case user, coach, error }
        let id = UUID()
        let role: Role
        let text: String
    }

    private(set) var messages: [Message] = []
    private(set) var isThinking = false
    /// What the coach is doing right now, shown under the last message.
    private(set) var activity: String?

    var hasKey: Bool { CoachKeyStore.key != nil }

    /// Raw `contents` for the API, parts kept exactly as returned.
    @ObservationIgnored private var history: [GeminiClient.JSON] = []

    /// A tool-calling turn rarely needs more than three round trips; this
    /// only stops a confused model looping forever.
    private let maximumRounds = 6

    func reset() {
        messages = []
        history = []
        activity = nil
    }

    func send(_ text: String, context: ModelContext) async {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isThinking else { return }
        guard let key = CoachKeyStore.key else {
            messages.append(Message(role: .error, text: GeminiError.missingKey.localizedDescription))
            return
        }

        messages.append(Message(role: .user, text: text))
        history.append(["role": "user", "parts": [["text": text]]])
        isThinking = true
        activity = "Thinking…"
        defer { isThinking = false; activity = nil }

        let client = GeminiClient(apiKey: key)
        let system = CoachKnowledge.systemPrompt()
        let historyBeforeTurn = history.count - 1

        do {
            for _ in 0..<maximumRounds {
                let (content, finish) = try await client.generate(
                    system: system, contents: history, tools: CoachTools.declarations
                )
                // Appended whole: thought signatures ride on these parts.
                history.append(content)

                let parts = content["parts"] as? [GeminiClient.JSON] ?? []
                let calls = parts.compactMap { $0["functionCall"] as? GeminiClient.JSON }

                guard !calls.isEmpty else {
                    let reply = parts
                        .filter { ($0["thought"] as? Bool) != true }
                        .compactMap { $0["text"] as? String }
                        .joined()
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if reply.isEmpty { throw GeminiError.emptyResponse(finish) }
                    messages.append(Message(role: .coach, text: reply))
                    return
                }

                var responses: [GeminiClient.JSON] = []
                for call in calls {
                    let name = call["name"] as? String ?? ""
                    activity = Self.activityLabel(for: name)
                    let output = CoachTools.run(name, args: call["args"] as? GeminiClient.JSON ?? [:], context: context)
                    var response: GeminiClient.JSON = ["name": name, "response": output]
                    if let id = call["id"] { response["id"] = id }
                    responses.append(["functionResponse": response])
                }
                history.append(["role": "user", "parts": responses])
                activity = "Thinking…"
            }
            throw GeminiError.emptyResponse("too many steps")
        } catch {
            // Roll the failed turn out of the history, so the next message
            // doesn't inherit a half-finished tool exchange the API rejects.
            history.removeSubrange(historyBeforeTurn...)
            messages.append(Message(role: .error, text: error.localizedDescription))
        }
    }

    private static func activityLabel(for tool: String) -> String {
        switch tool {
        case "get_training_overview": "Looking over your training…"
        case "list_sessions":         "Finding your sets…"
        case "get_session_details":   "Analysing a set…"
        case "get_progress":          "Charting your progress…"
        case "get_form_guide":        "Checking technique notes…"
        case "get_resources":         "Finding resources…"
        default:                      "Working…"
        }
    }
}

// MARK: - Key storage

/// The Gemini key, kept in the Keychain on this device.
///
/// Typed in on the Coach screen rather than built into the app: the
/// repository is public, and a key in the source would be scraped within
/// minutes of a push. A gitignored `Secrets.plist` with a `GeminiAPIKey`
/// entry is also read, for builds where typing it in is a nuisance.
enum CoachKeyStore {
    private static let service = "com.baydon.CalisthenicsVision.gemini"

    static var key: String? {
        if let stored = read(), !stored.isEmpty { return stored }
        guard let url = Bundle.main.url(forResource: "Secrets", withExtension: "plist"),
              let plist = NSDictionary(contentsOf: url),
              let bundled = plist["GeminiAPIKey"] as? String, !bundled.isEmpty
        else { return nil }
        return bundled
    }

    static func save(_ key: String) {
        clear()
        let item: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecValueData as String: Data(key.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        SecItemAdd(item as CFDictionary, nil)
    }

    static func clear() {
        SecItemDelete([
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
        ] as CFDictionary)
    }

    private static func read() -> String? {
        var result: AnyObject?
        let status = SecItemCopyMatching([
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ] as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
