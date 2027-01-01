import Foundation

/// Longer texts would be cut off by the cleanup model's output limit
public let maxCleanupLength = 3_000

/// Whether a cleaned-up text can replace the original. Cleanup only removes
/// and reformats, so one that grew, or lost most of a longer text, went wrong.
public func isPlausibleCleanup(_ cleaned: String, of original: String) -> Bool {
    let words = { (text: String) in text.split(whereSeparator: \.isWhitespace).count }
    let (before, after) = (words(original), words(cleaned))
    guard after > 0, cleaned.count <= original.count * 5 / 4 + 20 else { return false }
    return before < 12 || after * 5 >= before * 2
}
