import Foundation

/// Groq chat completions: https://console.groq.com/docs/structured-outputs
public enum GroqAPI {
    public static let model = "openai/gpt-oss-120b"

    public static func request(text: String, apiKey: String) throws -> URLRequest {
        let string: [String: Any] = ["type": "string"]
        let body: [String: Any] = [
            "model": model,
            "reasoning_effort": "low",
            "messages": [
                ["role": "system", "content": Prompt.system],
                ["role": "user", "content": Prompt.user(text)],
            ],
            "response_format": [
                "type": "json_schema",
                "json_schema": [
                    "name": "suggestion",
                    "strict": true,
                    "schema": [
                        "type": "object",
                        "properties": [
                            "corrected": string,
                            "natural": string,
                            "notes": ["type": "array", "items": string],
                        ],
                        "required": ["corrected", "natural", "notes"],
                        "additionalProperties": false,
                    ],
                ],
            ],
        ]
        var req = URLRequest(url: URL(string: "https://api.groq.com/openai/v1/chat/completions")!, timeoutInterval: 60)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "authorization")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        return req
    }

    private struct Response: Decodable {
        struct Choice: Decodable { let message: Message; let finish_reason: String? }
        struct Message: Decodable { let content: String? }
        let choices: [Choice]
    }
    private struct Failure: Decodable {
        struct Detail: Decodable { let message: String }
        let error: Detail
    }

    public static func parse(status: Int, data: Data) throws -> Suggestion {
        guard status == 200 else {
            let detail = (try? JSONDecoder().decode(Failure.self, from: data))?.error.message ?? ""
            switch status {
            case 401: throw EngineError("Groq API key không hợp lệ. Kiểm tra lại trong Cài đặt.")
            case 429: throw EngineError("Hết hạn mức Groq lúc này. Đợi một chút hoặc đổi engine.")
            case 500...: throw EngineError("Groq đang bận (\(status)). Thử lại sau.")
            default: throw EngineError("Lỗi Groq \(status): \(detail)")
            }
        }
        let choice = try JSONDecoder().decode(Response.self, from: data).choices.first
        if choice?.finish_reason == "length" { throw EngineError("Đoạn văn quá dài. Hãy chọn đoạn ngắn hơn.") }
        guard let json = choice?.message.content,
              let result = try? JSONDecoder().decode(Suggestion.self, from: Data(json.utf8)),
              !result.corrected.isEmpty, !result.natural.isEmpty
        else { throw EngineError("Groq không trả về kết quả đọc được. Thử lại nhé.") }
        return result
    }
}
