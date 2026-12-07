//
//  GeminiClient.swift
//  Calisthenics Vision
//
//  The smallest client that does function calling against Gemini's REST
//  `generateContent` endpoint. No SDK: Google's Swift SDK is deprecated, and
//  the request is one POST.
//
//  History is kept as the raw JSON the API returned, not decoded into our own
//  types. Gemini 3 and later attach a `thoughtSignature` to the parts of a
//  function-calling turn and reject the next request (400) unless those parts
//  come back exactly as received — decoding into a struct and re-encoding it
//  would silently drop any field we didn't model.
//

import Foundation

enum GeminiError: LocalizedError {
    case missingKey
    case http(Int, String)
    case emptyResponse(String?)

    var errorDescription: String? {
        switch self {
        case .missingKey:
            "Add a Gemini API key to use the coach."
        case .http(429, _):
            "The free tier's rate limit was hit. Wait a minute and try again."
        case .http(let code, let message) where code == 400 || code == 403:
            "Gemini rejected the request (\(code)). Check the API key. \(message)"
        case .http(let code, let message):
            "Gemini returned an error (\(code)). \(message)"
        case .emptyResponse(let reason):
            "The coach didn't answer\(reason.map { " (\($0))" } ?? ""). Try rephrasing."
        }
    }
}

struct GeminiClient {
    /// Free on the Gemini API tier, with function calling. The second is tried
    /// only if the first isn't available to this key.
    static let models = ["gemini-4-hydrogen", "gemini-3.8-flash"]

    let apiKey: String

    typealias JSON = [String: Any]

    /// One `generateContent` call. Returns the candidate's `content` object
    /// verbatim, plus its finish reason.
    func generate(
        system: String,
        contents: [JSON],
        tools: [JSON]
    ) async throws -> (content: JSON, finishReason: String?) {
        var lastError: Error = GeminiError.emptyResponse(nil)
        for model in Self.models {
            do {
                return try await generate(model: model, system: system, contents: contents, tools: tools)
            } catch GeminiError.http(404, let message) {
                lastError = GeminiError.http(404, message)
                continue
            }
        }
        throw lastError
    }

    private func generate(
        model: String,
        system: String,
        contents: [JSON],
        tools: [JSON]
    ) async throws -> (content: JSON, finishReason: String?) {
        let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent")!
        var request = URLRequest(url: url, timeoutInterval: 60)
        request.httpMethod = "POST"
        // Header rather than query string, so the key never lands in a URL.
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let body: JSON = [
            "systemInstruction": ["parts": [["text": system]]],
            "contents": contents,
            "tools": [["functionDeclarations": tools]],
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let json = (try? JSONSerialization.jsonObject(with: data)) as? JSON

        guard status == 200 else {
            let message = ((json?["error"] as? JSON)?["message"] as? String) ?? ""
            throw GeminiError.http(status, message)
        }

        guard let candidate = (json?["candidates"] as? [JSON])?.first else {
            let blocked = (json?["promptFeedback"] as? JSON)?["blockReason"] as? String
            throw GeminiError.emptyResponse(blocked)
        }
        let finish = candidate["finishReason"] as? String
        guard let content = candidate["content"] as? JSON,
              let parts = content["parts"] as? [JSON], !parts.isEmpty
        else { throw GeminiError.emptyResponse(finish) }

        return (content, finish)
    }
}
