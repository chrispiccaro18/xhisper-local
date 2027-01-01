import Foundation

/// The end of a text for the live preview, from a word start, after "…" if
/// something is left out. `cut`: the text itself starts mid-speech, so its
/// first word may be half of one.
public func previewText(_ text: String, limit: Int = 80, cut: Bool = false) -> String {
    var words = text.split(whereSeparator: \.isWhitespace)
    var shortened = cut
    if cut, words.count > 1 { words.removeFirst() }
    var length = words.reduce(-1) { $0 + $1.count + 1 }
    while length > limit, words.count > 1 {
        length -= words.removeFirst().count + 1
        shortened = true
    }
    guard !words.isEmpty else { return "" }
    return (shortened ? "…" : "") + words.joined(separator: " ")
}
