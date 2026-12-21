import EngFixCore
import Foundation
import FoundationModels

@Generable
private struct AppleSuggestion {
    @Guide(description: "The text with only its errors fixed, close to the original wording")
    var corrected: String
    @Guide(description: "The same meaning as a fluent native speaker would write it")
    var natural: String
    @Guide(description: "Short explanations in Vietnamese of the main fixes", .maximumCount(4))
    var notes: [String]
}

enum Engine {
    /// Priority order for automatic mode.
    static let order: [EngineChoice] = [.apple, .groq, .gemini, .openai, .claude]

    struct Result {
        let suggestion: Suggestion
        let engine: EngineChoice
    }

    static func suggest(_ text: String) async throws -> Result {
        let choice = Settings.engine
        guard choice == .auto else { return Result(suggestion: try await run(choice, text), engine: choice) }

        // Try each engine that is set up, moving on when one fails (busy, out of quota...).
        var lastError: Error?
        for engine in order where isReady(engine) {
            do { return Result(suggestion: try await run(engine, text), engine: engine) } catch {
                try Task.checkCancellation()
                lastError = error
            }
        }
        throw lastError ?? EngineError("Chưa có engine nào dùng được. Nhập Groq hoặc Gemini API key (có free tier) trong Cài đặt. Apple on-device: \(appleProblem ?? "sẵn sàng")")
    }

    static func isReady(_ engine: EngineChoice) -> Bool {
        if engine == .apple { return appleProblem == nil }
        return engine.account.flatMap(Keychain.load) != nil
    }

    private static func run(_ engine: EngineChoice, _ text: String) async throws -> Suggestion {
        guard let account = engine.account else { return try await apple(text) }
        guard let key = Keychain.load(account) else {
            throw EngineError("Chưa có API key cho \(engine.name). Mở Cài đặt để nhập.")
        }
        switch engine {
        case .groq:
            return try await send(GroqAPI.request(text: text, apiKey: key), GroqAPI.parse)
        case .gemini:
            return try await send(GeminiAPI.request(text: text, model: Settings.geminiModel, apiKey: key), GeminiAPI.parse)
        case .openai:
            return try await send(OpenAIAPI.request(text: text, apiKey: key), OpenAIAPI.parse)
        default:
            return try await send(ClaudeAPI.request(text: text, model: Settings.model, apiKey: key), ClaudeAPI.parse)
        }
    }

    private static func send(_ request: URLRequest, _ parse: (Int, Data) throws -> Suggestion) async throws -> Suggestion {
        let (data, response) = try await URLSession.shared.data(for: request)
        return try parse((response as? HTTPURLResponse)?.statusCode ?? 0, data)
    }

    /// nil when the on-device model can be used.
    static var appleProblem: String? {
        switch SystemLanguageModel.default.availability {
        case .available: return nil
        case .unavailable(.appleIntelligenceNotEnabled): return "Apple Intelligence chưa bật trong System Settings."
        case .unavailable(.modelNotReady): return "model chưa sẵn sàng (có thể macOS còn đang tải)."
        case .unavailable(.deviceNotEligible): return "máy này không hỗ trợ."
        case .unavailable: return "hiện không dùng được."
        }
    }

    private static func apple(_ text: String) async throws -> Suggestion {
        if let problem = appleProblem { throw EngineError("Apple on-device: \(problem)") }
        let session = LanguageModelSession(instructions: Prompt.system)
        let r = try await session.respond(to: Prompt.user(text), generating: AppleSuggestion.self).content
        return Suggestion(corrected: r.corrected, natural: r.natural, notes: r.notes)
    }
}
