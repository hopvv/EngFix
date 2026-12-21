import XCTest
@testable import EngFixCore

final class CoreTests: XCTestCase {
    func testTargetPrefersSelectionAndTrims() {
        let t = "Hi 😀  he go home  now"
        let sel = (t as NSString).range(of: "  he go home  ")
        let r = TextLogic.targetRange(in: t, selection: sel)!
        XCTAssertEqual((t as NSString).substring(with: r), "he go home")
    }
    func testTargetUsesParagraphInLongText() {
        let t = String(repeating: "x", count: 1600) + "\nshe have a cat\nend"
        let caret = NSRange(location: 1605, length: 0)
        let r = TextLogic.targetRange(in: t, selection: caret)!
        XCTAssertEqual((t as NSString).substring(with: r), "she have a cat")
    }
    func testTargetRejectsBadInput() {
        XCTAssertNil(TextLogic.targetRange(in: "abc", selection: NSRange(location: 9, length: 0)))
        XCTAssertNil(TextLogic.targetRange(in: "abc", selection: NSRange(location: NSNotFound, length: 0)))
        XCTAssertNil(TextLogic.targetRange(in: "abc", selection: NSRange(location: 1, length: Int.max)))
        XCTAssertNil(TextLogic.targetRange(in: "  \n", selection: NSRange(location: 0, length: 0)))
    }
    func testRelocate() {
        let old = NSRange(location: 0, length: 5)
        XCTAssertEqual(TextLogic.relocate("he go", oldRange: old, in: "he go"), old)
        XCTAssertEqual(TextLogic.relocate("he go", oldRange: old, in: "ok he go")?.location, 3)
        XCTAssertNil(TextLogic.relocate("he go", oldRange: old, in: "x he go, he go"))
        XCTAssertNil(TextLogic.relocate("he go", oldRange: old, in: "he went"))
    }
    func testLanguage() {
        XCTAssertTrue(TextLogic.looksEnglish("Yesterday I go to office and meeting with client", minWords: 3))
        XCTAssertTrue(TextLogic.looksEnglish("she don't like it", minWords: 3))
        XCTAssertFalse(TextLogic.looksEnglish("Hôm nay tao đi làm rất mệt", minWords: 3))
        XCTAssertFalse(TextLogic.looksEnglish("hello there", minWords: 3))
    }
    func testDiff() {
        let d = TextLogic.diff(old: "He go home", new: "He goes\nhome now")
        XCTAssertEqual(d.map(\.text).joined(), "He goes\nhome now")
        XCTAssertEqual(d.filter(\.changed).map(\.text), ["goes", "now"])
    }
    func testRequestBody() throws {
        let r = try ClaudeAPI.request(text: "he go", model: "claude-opus-5-5", apiKey: "k")
        let b = try JSONSerialization.jsonObject(with: r.httpBody!) as! [String: Any]
        XCTAssertEqual(b["fallbacks"] as? String, "default")
        XCTAssertNil(b["thinking"])
        let h = try ClaudeAPI.request(text: "he go", model: "claude-haiku-5-5", apiKey: "k")
        XCTAssertNil(h.value(forHTTPHeaderField: "anthropic-beta"))
    }
    func testParse() throws {
        let ok = #"{"content":[{"type":"thinking","thinking":""},{"type":"text","text":"{\"corrected\":\"a\",\"natural\":\"b\",\"notes\":[]}"}],"stop_reason":"end_turn"}"#
        XCTAssertEqual(try ClaudeAPI.parse(status: 200, data: Data(ok.utf8)),
                       Suggestion(corrected: "a", natural: "b", notes: []))
        XCTAssertThrowsError(try ClaudeAPI.parse(status: 200, data: Data(#"{"content":[],"stop_reason":"refusal"}"#.utf8)))
        XCTAssertThrowsError(try ClaudeAPI.parse(status: 401, data: Data()))
    }
    func testGemini() throws {
        let ok = #"{"status":"completed","steps":[{"type":"thought","signature":"x"},{"type":"model_output","content":[{"type":"text","text":"{\"corrected\":\"a\",\"natural\":\"b\",\"notes\":[]}"}]}]}"#
        XCTAssertEqual(try GeminiAPI.parse(status: 200, data: Data(ok.utf8)),
                       Suggestion(corrected: "a", natural: "b", notes: []))
        XCTAssertThrowsError(try GeminiAPI.parse(status: 200, data: Data(#"{"status":"incomplete"}"#.utf8)))
        XCTAssertThrowsError(try GeminiAPI.parse(status: 429, data: Data()))
        let badKey = #"[{"error":{"code":400,"message":"API key not valid. Please pass a valid API key."}}]"#
        XCTAssertThrowsError(try GeminiAPI.parse(status: 400, data: Data(badKey.utf8))) {
            XCTAssertTrue($0.localizedDescription.contains("không hợp lệ"))
        }
    }
    func testOpenAI() throws {
        let ok = #"{"status":"completed","output":[{"type":"reasoning"},{"type":"message","content":[{"type":"output_text","text":"{\"corrected\":\"a\",\"natural\":\"b\",\"notes\":[]}"}]}]}"#
        XCTAssertEqual(try OpenAIAPI.parse(status: 200, data: Data(ok.utf8)),
                       Suggestion(corrected: "a", natural: "b", notes: []))
        let refusal = #"{"status":"completed","output":[{"type":"message","content":[{"type":"refusal","refusal":"no"}]}]}"#
        XCTAssertThrowsError(try OpenAIAPI.parse(status: 200, data: Data(refusal.utf8)))
        XCTAssertThrowsError(try OpenAIAPI.parse(status: 401, data: Data()))
    }
    func testGroq() throws {
        let ok = #"{"choices":[{"finish_reason":"stop","message":{"content":"{\"corrected\":\"a\",\"natural\":\"b\",\"notes\":[]}"}}]}"#
        XCTAssertEqual(try GroqAPI.parse(status: 200, data: Data(ok.utf8)),
                       Suggestion(corrected: "a", natural: "b", notes: []))
        XCTAssertThrowsError(try GroqAPI.parse(status: 200, data: Data(#"{"choices":[]}"#.utf8)))
        XCTAssertThrowsError(try GroqAPI.parse(status: 429, data: Data()))
    }
    func testSecrets() {
        // Made-up values, split so that secret scanners do not flag this file.
        for secret in [
            "AQ" + ".Ab0000000000000000000000000000000", "here is my key gsk" + "_abcdEFGH1234abcdEFGH",
            "sk" + "-ant-api03-abcdefghijkl", "ghp" + "_abcdefghijkl1234", "AKIA" + "ABCDEFGHIJKLMNOP",
            "please login with password: hunter2", "the password is hunter2", "mật khẩu là abc",
            "postgres://admin:pass@db.local/app", "commit 3f786850e387550fdab836ed7e6dc881de23001b",
            "my card is 4111 1111 1111 1111", "-----BEGIN RSA PRIVATE KEY-----",
        ] { XCTAssertTrue(SecretDetector.looksSecret(secret), secret) }
        for safe in [
            "Yesterday I go to office and meeting with client about new feature.",
            "I forgot my password, can you help me reset it?", "Call me at 0901 234 567 tomorrow.",
            "See https://example.com/docs/getting-started for more details, version 2.10.3",
            "We will deploy on 2026-12-21 at 10:30, ticket ABC-1234.",
        ] { XCTAssertFalse(SecretDetector.looksSecret(safe), safe) }
    }
}
