import Foundation
import NaturalLanguage

/// Pure text logic. Ranges are UTF-16 (NSRange) to match the Accessibility API.
public enum TextLogic {
    public static let wholeFieldLimit = 1500
    public static let maxTargetLength = 4000

    /// What to check: the selection if there is one, the whole field if it is short,
    /// otherwise the paragraph around the caret. Surrounding whitespace is excluded.
    public static func targetRange(in text: String, selection: NSRange) -> NSRange? {
        let ns = text as NSString
        guard selection.location != NSNotFound, selection.location >= 0, selection.length >= 0,
              selection.location <= ns.length, selection.length <= ns.length - selection.location
        else { return nil }
        let raw: NSRange
        if selection.length > 0 {
            raw = selection
        } else if ns.length <= wholeFieldLimit {
            raw = NSRange(location: 0, length: ns.length)
        } else {
            raw = ns.paragraphRange(for: selection)
        }
        let trimmed = trim(raw, in: ns)
        guard trimmed.length > 0, trimmed.length <= maxTargetLength else { return nil }
        return trimmed
    }

    static func trim(_ range: NSRange, in ns: NSString) -> NSRange {
        let ws = CharacterSet.whitespacesAndNewlines
        func isSpace(_ i: Int) -> Bool {
            UnicodeScalar(ns.character(at: i)).map(ws.contains) ?? false
        }
        var start = range.location, end = NSMaxRange(range)
        while start < end, isSpace(start) { start += 1 }
        while end > start, isSpace(end - 1) { end -= 1 }
        return NSRange(location: start, length: end - start)
    }

    /// Where `original` is now: at its old range, or elsewhere if it occurs exactly once.
    public static func relocate(_ original: String, oldRange: NSRange, in text: String) -> NSRange? {
        let ns = text as NSString
        if NSMaxRange(oldRange) <= ns.length, ns.substring(with: oldRange) == original { return oldRange }
        let first = ns.range(of: original, options: .literal)
        guard first.location != NSNotFound else { return nil }
        let last = ns.range(of: original, options: [.literal, .backwards])
        return first == last ? first : nil
    }

    public static func looksEnglish(_ text: String, minWords: Int) -> Bool {
        let words = text.split { !$0.isLetter && $0 != "'" && $0 != "’" }
        guard words.count >= minWords else { return false }
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = [.english, .vietnamese, .french, .spanish, .german]
        recognizer.processString(text)
        return (recognizer.languageHypotheses(withMaximum: 5)[.english] ?? 0) > 0.6
    }

    /// Web editors report line breaks and non-breaking spaces inconsistently.
    public static func sameIgnoringWhitespace(_ a: String, _ b: String) -> Bool {
        a.split(whereSeparator: \.isWhitespace) == b.split(whereSeparator: \.isWhitespace)
    }

    public struct DiffToken: Equatable {
        public let text: String
        public let changed: Bool
    }

    /// Words of `new`, flagged when they are not in `old`. Joined, they equal `new`.
    public static func diff(old: String, new: String) -> [DiffToken] {
        let o = tokens(old).filter { !isBlank($0) }
        let n = tokens(new)
        let solid = n.indices.filter { !isBlank(n[$0]) }
        var changed = Set<Int>()
        for case let .insert(offset, _, _) in solid.map({ n[$0] }).difference(from: o) {
            changed.insert(solid[offset])
        }
        return n.indices.map { DiffToken(text: n[$0], changed: changed.contains($0)) }
    }

    private static func isBlank(_ s: String) -> Bool { s.allSatisfy(\.isWhitespace) }

    private static func tokens(_ s: String) -> [String] {
        var out: [String] = []
        var lastBlank: Bool?
        for c in s {
            if lastBlank == c.isWhitespace { out[out.count - 1].append(c) } else { out.append(String(c)) }
            lastBlank = c.isWhitespace
        }
        return out
    }
}
