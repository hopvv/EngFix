import Foundation

/// Spots text that looks like it holds a credential, so it is not sent out by accident.
/// It errs towards asking; it cannot recognise every secret (a plain-word password, for example).
public enum SecretDetector {
    private static let patterns = [
        // Known key formats: OpenAI/Anthropic, Groq, Google, GitHub, GitLab, Slack, AWS, JWT, private keys.
        #"\b(sk|pk|rk)[-_][A-Za-z0-9_-]{12,}"#, #"\bgsk_[A-Za-z0-9]{12,}"#, #"\bAIza[A-Za-z0-9_-]{20,}"#,
        #"\bAQ\.[A-Za-z0-9_-]{20,}"#, #"\bgh[pousr]_[A-Za-z0-9]{12,}"#, #"\bgithub_pat_[A-Za-z0-9_]{12,}"#,
        #"\bglpat-[A-Za-z0-9_-]{12,}"#, #"\bxox[a-z]-[A-Za-z0-9-]{8,}"#, #"\b(AKIA|ASIA)[A-Z0-9]{12,}"#,
        #"\beyJ[A-Za-z0-9_-]{10,}\."#, #"-----BEGIN [A-Z ]*PRIVATE KEY"#,
        // user:password@host
        #"://[^/\s:@]+:[^/\s@]+@"#,
        // "password: x", "mật khẩu là x"
        #"(?i)\b(password|passwd|pwd|passcode|pin|otp|secret|token|api[ _-]?key|access[ _-]?key|mật khẩu|mat khau)\s*(:|=|\bis\b|\blà\b)\s*\S+"#,
    ]
    private static let expressions = patterns.map { try! NSRegularExpression(pattern: $0) }
    private static let longToken = try! NSRegularExpression(pattern: #"[A-Za-z0-9_\-+/=.~]{20,}"#)
    private static let digits = try! NSRegularExpression(pattern: #"\b\d(?:[ -]?\d){12,18}\b"#)

    public static func looksSecret(_ text: String) -> Bool {
        let all = NSRange(text.startIndex..., in: text)
        if expressions.contains(where: { $0.firstMatch(in: text, range: all) != nil }) { return true }
        let ns = text as NSString
        // Long unbroken runs mixing letters and digits: keys, hashes, tokens in URLs.
        if longToken.matches(in: text, range: all).contains(where: { match in
            ns.substring(with: match.range).split(separator: "/").contains { part in
                part.count >= 20 && part.contains(where: \.isLetter) && part.contains(where: \.isNumber)
            }
        }) { return true }
        return digits.matches(in: text, range: all).contains { luhn(ns.substring(with: $0.range)) }
    }

    /// Checksum used by payment card numbers.
    private static func luhn(_ s: String) -> Bool {
        let sum = s.compactMap(\.wholeNumberValue).reversed().enumerated().reduce(0) { total, item in
            let (i, d) = item
            return total + (i % 2 == 0 ? d : (d * 2 > 9 ? d * 2 - 9 : d * 2))
        }
        return sum % 10 == 0
    }
}
