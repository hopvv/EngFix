import Foundation

/// OpenAI Responses API: https://developers.openai.com/api/docs/guides/structured-outputs
public enum OpenAIAPI {
    public static let model = "gpt-6-luna"

    public static func request(text: String, apiKey: String) throws -> URLRequest {
        let string: [String: Any] = ["type": "string"]
        let body: [String: Any] = [
            "model": model,
            "store": false,
            "reasoning": ["effort": "low"],
            "input": [
                ["role": "system", "content": Prompt.system],
                ["role": "user", "content": Prompt.user(text)],
            ],
            "text": ["format": [
                "type": "json_schema",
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
            ]],
        ]
        var req = URLRequest(url: URL(string: "https://api.openai.com/v1/responses")!, timeoutInterval: 60)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "authorization")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        return req
    }

    private struct Response: Decodable {
        struct Item: Decodable { let type: String; let content: [Part]? }
        struct Part: Decodable { let type: String; let text: String? }
        let status: String?
        let output: [Item]?
    }
    private struct Failure: Decodable {
        struct Detail: Decodable { let message: String }
        let error: Detail
    }

    public static func parse(status: Int, data: Data) throws -> Suggestion {
        guard status == 200 else {
            let detail = (try? JSONDecoder().decode(Failure.self, from: data))?.error.message ?? ""
            switch status {
            case 401: throw EngineError("OpenAI API key không hợp lệ. Kiểm tra lại trong Cài đặt.")
            case 429: throw EngineError("OpenAI: hết hạn mức hoặc hết credit. \(detail)")
            case 500...: throw EngineError("OpenAI đang bận (\(status)). Thử lại sau.")
            default: throw EngineError("Lỗi OpenAI \(status): \(detail)")
            }
        }
        let response = try JSONDecoder().decode(Response.self, from: data)
        let parts = (response.output ?? []).filter { $0.type == "message" }.flatMap { $0.content ?? [] }
        if parts.contains(where: { $0.type == "refusal" }) { throw EngineError("ChatGPT từ chối xử lý đoạn này.") }
        if response.status == "incomplete" { throw EngineError("ChatGPT chưa trả lời xong. Hãy chọn đoạn ngắn hơn.") }
        let json = parts.filter { $0.type == "output_text" }.compactMap(\.text).joined()
        guard let result = try? JSONDecoder().decode(Suggestion.self, from: Data(json.utf8)),
              !result.corrected.isEmpty, !result.natural.isEmpty
        else { throw EngineError("ChatGPT không trả về kết quả đọc được. Thử lại nhé.") }
        return result
    }
}
