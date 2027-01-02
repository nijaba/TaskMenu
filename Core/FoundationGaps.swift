import Foundation

extension FileManager {
    /// No App Groups on Linux (and no widget to share with).
    func containerURL(forSecurityApplicationGroupIdentifier: String) -> URL? { nil }
}

/// Linux stand-in for link detection: http(s), www., email, and any `scheme:` link.
final class NSDataDetector: Sendable {
    private let regex: NSRegularExpression
    init(types: NSTextCheckingResult.CheckingType.RawValue) throws {
        regex = try NSRegularExpression(pattern: #"(?i)\b(?:[a-z][a-z0-9+.-]*://[^\s<>"]+|www\.[^\s<>"]+|(?:mailto:)?[a-z0-9._%+-]+@[a-z0-9.-]+\.[a-z]{2,})"#)
    }
    struct Match { let range: NSRange; let url: URL? }
    func matches(in text: String, options: NSRegularExpression.MatchingOptions, range: NSRange) -> [Match] {
        let ns = text as NSString
        return regex.matches(in: text, options: options, range: range).map { m in
            var s = ns.substring(with: m.range)
            while let last = s.last, ".,;:!?'\")]}".contains(last) {
                if last == ")", s.filter({ $0 == "(" }).count >= s.filter({ $0 == ")" }).count { break }
                s.removeLast()
            }
            let lower = s.lowercased()
            let full = lower.hasPrefix("www.") ? "http://" + s : (s.contains("://") || lower.hasPrefix("mailto:")) ? s : "mailto:" + s
            return Match(range: NSRange(location: m.range.location, length: (s as NSString).length), url: URL(string: full))
        }
    }
}
