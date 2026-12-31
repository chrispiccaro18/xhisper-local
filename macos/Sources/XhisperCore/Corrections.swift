import Foundation

/// transcription-corrections: "from=to" pairs separated by commas, matched as
/// case-insensitive whole phrases, longest source first, so
/// "clawed code=Claude Code" wins over a standalone "clawed" rule.
/// Unlike the Linux version's sed rules, the source is literal text.
public func applyCorrections(_ text: String, rules: String) -> String {
    let pairs: [(from: String, to: String)] = rules.split(separator: ",").compactMap { pair in
        guard let equals = pair.firstIndex(of: "=") else { return nil }
        let from = pair[..<equals].trimmingCharacters(in: .whitespaces)
        let to = pair[pair.index(after: equals)...].trimmingCharacters(in: .whitespaces)
        return from.isEmpty ? nil : (from, to)
    }
    return pairs.sorted { $0.from.count > $1.from.count }.reduce(text) { text, pair in
        // Lookarounds, not \b, so a source like "c++" can match too
        let pattern = "(?<!\\w)" + NSRegularExpression.escapedPattern(for: pair.from) + "(?!\\w)"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return text }
        return regex.stringByReplacingMatches(
            in: text, range: NSRange(text.startIndex..., in: text),
            withTemplate: NSRegularExpression.escapedTemplate(for: pair.to))
    }
}
