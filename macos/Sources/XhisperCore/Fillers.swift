import Foundation

// Filler words (remove-fillers), English only: a port of drop_fillers in
// xhisper_transcribe.py, whose rules come from Hex (anomalyco/hex,
// src/dictation/filler_words.rs, MIT). Keep the two in step.

private let fillers = ["um", "umm", "uh", "uhh", "erm", "er", "ah"]

private extension Character {
    var isBlank: Bool { isWhitespace && self != "\n" }
    var joinsWord: Bool { isLetter || isNumber || "-'’".contains(self) }
}

/// The text without fillers; empty if it is only fillers.
public func dropFillers(_ text: String) -> String {
    onlyFillers(text) ? "" : removeFillers(text)
}

/// Whether every word is a filler, mm or hmm, or one repeated ("Mm-mm-mm").
func onlyFillers(_ text: String) -> Bool {
    let words = text.matches(of: #/[\p{L}\p{N}]+(?:[-'’][\p{L}\p{N}]+)*/#)
    for word in words {
        let parts = Set(word.output.split(separator: "-").map { $0.lowercased() })
        guard parts.count == 1, let part = parts.first else { return false }  // "uh-huh" is a word
        if !fillers.contains(part), part.wholeMatch(of: #/m{2,}|h+m+/#) == nil { return false }
    }
    return !words.isEmpty
}

func removeFillers(_ text: String) -> String {
    let chars = Array(text)
    var out: [Character] = []
    var removed = false  // the next text decides the spacing
    var capitalize = false
    var i = 0

    func skipBlanks(_ start: Int) -> Int {
        var index = start
        while index < chars.count, chars[index].isBlank { index += 1 }
        return index
    }
    /// Where the filler starting at `start` ends, if one does
    func fillerEnd(_ start: Int) -> Int? {
        if start > 0, chars[start - 1].joinsWord { return nil }
        for word in fillers {
            let end = start + word.count
            guard end <= chars.count else { continue }
            let candidate = String(chars[start..<end])
            guard candidate == word || candidate == word.capitalized else { continue }
            if end == chars.count || !chars[end].joinsWord { return end }
        }
        return nil
    }
    /// Past the filler's own comma or ellipsis
    func afterFiller(_ end: Int) -> Int {
        var index = skipBlanks(end)
        if index < chars.count, ",…".contains(chars[index]) {
            index += 1
        } else if index + 3 <= chars.count, chars[index..<index + 3].allSatisfy({ $0 == "." }) {
            index += 3
        }
        return skipBlanks(index)
    }
    func trimEnd(also: String = "") {
        while let last = out.last, last.isBlank || also.contains(last) { out.removeLast() }
    }
    func sentenceStart() -> Bool { out.last.map { ".!?\n".contains($0) } ?? true }
    func needsSpace() -> Bool {
        guard let last = out.last, !"\n([{“‘".contains(last) else { return false }
        if last == "\"" { return out.count > 1 && !out[out.count - 2].isWhitespace }
        return true
    }

    while i < chars.count {
        if let end = fillerEnd(i) {
            trimEnd()
            if !removed { capitalize = chars[i].isUppercase && sentenceStart() }
            i = afterFiller(end)
            removed = true
            continue
        }
        let c = chars[i]
        i += 1
        if removed {
            if c.isBlank { continue }
            if c == "\n" {
                removed = false
                capitalize = false
                out.append(c)
                continue
            }
            if ".!?,".contains(c), sentenceStart() { continue }
            removed = false
            let closesQuote = c == "\"" && (i >= chars.count || !(chars[i].isLetter || chars[i].isNumber))
            if ".,;:!?)]}”’…".contains(c) || closesQuote {
                trimEnd(also: ",")
                capitalize = false
            } else {
                if needsSpace() { out.append(" ") }
                if capitalize {
                    capitalize = false
                    out.append(contentsOf: c.uppercased())
                    continue
                }
            }
        }
        out.append(c)
    }
    if removed { trimEnd(also: ",") }
    return String(out)
}
