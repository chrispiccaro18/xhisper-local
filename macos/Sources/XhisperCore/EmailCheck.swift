import Foundation

/// Shorter dictations need no paragraphs
public let minEmailWords = 20

public func wordCount(_ text: String) -> Int { text.split(whereSeparator: \.isWhitespace).count }

/// A model's paragraphs, with its stray spaces and extra blank lines removed
public func tidyParagraphs(_ text: String) -> String {
    let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
    var out: [String] = []
    for line in lines where !(line.isEmpty && (out.last?.isEmpty ?? true)) { out.append(line) }
    return out.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
}

/// Whether a formatted email still says what was dictated: punctuation,
/// case and line breaks aside, only a few words may differ, and hardly any
/// may be new, as a model may make up a subject or a sign-off.
public func isFaithfulEmail(_ formatted: String, to dictated: String) -> Bool {
    func words(_ text: String) -> [String] {
        text.lowercased().split(whereSeparator: \.isWhitespace)
            .map { $0.filter { $0.isLetter || $0.isNumber } }.filter { !$0.isEmpty }
    }
    let (before, after) = (words(dictated), words(formatted))
    guard !after.isEmpty else { return false }
    if after[0] == "subject", before.first != "subject" { return false }
    let changes = after.difference(from: before)
    return changes.insertions.count <= max(2, before.count / 20)
        && changes.removals.count <= max(3, before.count / 10)
}
