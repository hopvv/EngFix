import Foundation

/// Gemini Interactions API: https://aistudio.google.com/docs/structured-output
public enum GeminiAPI {
    public static let models: [(id: String, name: String)] = [
        ("gemini-3.5-flash-lite", "Gemini 3.5 Flash-Lite – nhanh nhất"),
        ("gemini-3.8-flash", "Gemini 3.8 Flash – viết tốt hơn"),
    ]

    public static func request(text: String, model: String, apiKey: String) throws -> URLRequest {
        let string: [String: Any] = ["type": "string"]
        let body: [String: Any] = [
            "model": model,
            "system_instruction": Prompt.system,
            "input": Prompt.user(text),
            "store": false,
            // 3.8 Flash does not support "minimal".
            "generation_config": ["thinking_level": model.contains("lite") ? "minimal" : "low"],
            "response_format": [
                "type": "text",
                "mime_type": "application/json",
                "schema": [
                    "type": "object",
                    "properties": [
                        "corrected": string,
                        "natural": string,
                        "notes": ["type": "array", "items": string],
                    ],
                    "required": ["corrected", "natural", "notes"],
                ],
            ],
        ]
        var req = URLRequest(url: URL(string: "https://generativelanguage.googleapis.com/v1beta/interactions")!,
                             timeoutInterval: 60)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        req.setValue("2026-05-20", forHTTPHeaderField: "Api-Revision")
        req.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        return req
    }

    private struct Response: Decodable {
        struct Step: Decodable { let type: String; let content: [Block]? }
        struct Block: Decodable { let type: String; let text: String? }
        let status: String?
        let steps: [Step]?
    }
    private struct Failure: Decodable {
        struct Detail: Decodable { let message: String }
        let error: Detail
    }

    public static func parse(status: Int, data: Data) throws -> Suggestion {
        guard status == 200 else {
            // Errors arrive either as an object or wrapped in an array.
            let decoder = JSONDecoder()
            let failure = (try? decoder.decode(Failure.self, from: data))
                ?? (try? decoder.decode([Failure].self, from: data))?.first
            let detail = failure?.error.message ?? ""
            if status == 401 || detail.localizedCaseInsensitiveContains("api key not valid") {
                throw EngineError("Gemini API key không hợp lệ. Kiểm tra lại trong Cài đặt.")
            }
            switch status {
            case 429: throw EngineError("Hết hạn mức Gemini lúc này. Đợi một chút, hoặc đổi model trong Cài đặt.")
            case 500...: throw EngineError("Gemini đang bận (\(status)). Thử lại sau.")
            default: throw EngineError("Lỗi Gemini \(status): \(detail)")
            }
        }
        let response = try JSONDecoder().decode(Response.self, from: data)
        if response.status == "incomplete" { throw EngineError("Đoạn văn quá dài. Hãy chọn đoạn ngắn hơn.") }
        let json = (response.steps ?? []).filter { $0.type == "model_output" }
            .flatMap { $0.content ?? [] }.filter { $0.type == "text" }.compactMap(\.text).joined()
        guard let result = try? JSONDecoder().decode(Suggestion.self, from: Data(json.utf8)),
              !result.corrected.isEmpty, !result.natural.isEmpty
        else { throw EngineError("Gemini không trả về kết quả đọc được. Thử lại nhé.") }
        return result
    }
}
