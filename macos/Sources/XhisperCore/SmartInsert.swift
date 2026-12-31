import Foundation

// Smart insertion: a port of fit_to_context in xhisper_ime.py. Keep the two
// in step. A transcription is punctuated as if it were a whole text; this
// fits it to where it goes.

private let openers = "([{“‘«"
private let closers = "\"'”’)]}»"
private let sentenceEnds = ".!?…"
private let noSpaceBefore = ",.;:!?)]}…%"

/// First words lowercased when a dictation continues a sentence: only common
/// words that are not names. "May", "Will" and "March" are left out on purpose.
private let lowercaseMidSentence = Set("""
    a an the and but or nor so yet for then also plus because although though
    while if unless until since whereas whether as than like which that who
    whom whose what when where why how there here this these those it its
    it's that's there's here's what's who's let's we you he she they them us
    him her me my your our their his we're you're they're we've you've
    they've we'll you'll they'll it'll he's she's is are was were be been
    being am do does did don't doesn't didn't isn't aren't wasn't weren't
    can't won't wouldn't couldn't shouldn't have has had would could should
    might must can to of in on at by with from about into onto over under
    after before without within through between around against during
    toward towards just maybe probably really actually now not still even
    only too very some any all each every both either neither more most much
    many such no yes okay ok well anyway though instead otherwise however
    """.split(whereSeparator: \.isWhitespace).map(String.init))

private extension StringProtocol {
    func trimmingEnd(_ drop: (Character) -> Bool) -> String {
        var end = endIndex
        while end > startIndex, drop(self[index(before: end)]) { end = index(before: end) }
        return String(self[..<end])
    }
}

/// Fits a dictation to the text before and after the cursor: spacing, the
/// case of its first word, and its final period.
public func fitToContext(_ dictated: String, before: String, after: String) -> String {
    var text = dictated.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let initial = text.first else { return dictated }

    // Where the cursor is: the start of a line or sentence, or mid-sentence
    let trimmed = before.trimmingEnd { " \t".contains($0) }
    let core = trimmed.trimmingEnd { closers.contains($0) }
    let sentenceStart = trimmed.last?.isNewline ?? true || (core.last.map { sentenceEnds.contains($0) } ?? true)

    // Leading space: after a word or closing punctuation
    var space = ""
    if let last = before.last, !last.isWhitespace, !noSpaceBefore.contains(initial), !openers.contains(last) {
        let previous = before.dropLast().last
        let opensQuote = "\"'".contains(last) && (previous.map { $0.isWhitespace || openers.contains($0) } ?? true)
        if !opensQuote { space = " " }
    }

    // Case of the first word
    if let word = text.firstMatch(of: #/\p{L}[\w'’\-]*/#)?.range {
        let first = text[word]
        let rest = first.dropFirst()
        let start = word.lowerBound..<text.index(after: word.lowerBound)
        if sentenceStart {
            text.replaceSubrange(start, with: first.prefix(1).uppercased())
        } else if first.first!.isUppercase, rest == rest.lowercased(),
            lowercaseMidSentence.contains(first.lowercased().replacingOccurrences(of: "’", with: "'")) {
            text.replaceSubrange(start, with: first.prefix(1).lowercased())
        }
    }

    // The end: the words after the cursor decide whether a sentence ends here
    let next = after.first
    let continues = after.first { !" \t".contains($0) }?.isLowercase ?? false
    let endsTwice = text.count > 1 && sentenceEnds.contains(text.dropLast().last!)  // "...", "?!"
    if let last = text.last, !endsTwice {
        if let next, ",.;:!?".contains(next) {
            if ".,;:!?".contains(last) { text.removeLast() }
        } else if continues, last == "." {
            text.removeLast()
        }
    }
    if let next, next.isLetter || next.isNumber || openers.contains(next) { text += " " }
    return space + text
}
