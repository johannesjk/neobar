import Foundation

/// Pure text logic, free of AppKit and AX so it can be checked on its own.
enum WordExtraction {
    static let maxContext = 200
    static let maxWord = 64
    /// UTF-16 units read before the caret: context, word and some room for surrogate pairs.
    static let window = 320

    struct Split: Equatable {
        var partialWord: String
        var textBefore: String
    }

    /// Splits the text that ends at the caret. nil means the run before the caret is too long to be a word.
    /// `truncated`: the text starts somewhere inside the document, so its first character may be cut.
    static func split(_ text: String, truncated: Bool = false) -> Split? {
        let chars = truncated ? text.dropFirst() : Substring(text)
        var start = chars.endIndex
        var length = 0
        while start > chars.startIndex {
            let previous = chars.index(before: start)
            let c = chars[previous]
            if isWordLetter(c) {
                start = previous
            } else if isConnector(c), start < chars.endIndex, isWordLetter(chars[start]),
                      previous > chars.startIndex, isWordLetter(chars[chars.index(before: previous)]) {
                // Apostrophes and hyphens count only between two letters: geht's, E-Mail.
                start = previous
            } else {
                break
            }
            length += 1
            if length > maxWord { return nil }
        }
        return Split(partialWord: String(chars[start...]),
                     textBefore: String(chars[..<start].suffix(maxContext)))
    }

    static func isWordLetter(_ c: Character) -> Bool { c.isLetter }

    static func isConnector(_ c: Character) -> Bool {
        switch c {
        case "'", "\u{2019}", "-", "\u{2010}", "\u{2011}": return true
        default: return false
        }
    }

    /// Cuts `text`, which begins at the window start, at the caret. Offsets are UTF-16 units.
    /// nil if the caret lies outside the text or inside a surrogate pair.
    static func cut(_ text: String, caret: Int) -> (before: String, after: Character?)? {
        let units = text.utf16
        guard caret >= 0,
              let i = units.index(units.startIndex, offsetBy: caret, limitedBy: units.endIndex),
              let s = i.samePosition(in: text.unicodeScalars) else { return nil }
        return (String(text.unicodeScalars[..<s]), text[s...].first)
    }

    struct Replacement: Equatable {
        var backspaces: Int
        var insert: String
    }

    /// Smallest edit that turns `partial` into `word`, plus a space unless one is already there. Usually it only appends,
    /// which is the gentlest edit for the target app's undo.
    static func replacement(partial: String, word: String, addSpace: Bool = true) -> Replacement? {
        guard !word.isEmpty, word.count <= maxWord,
              !word.unicodeScalars.contains(where: { $0.properties.generalCategory == .control })
        else { return nil }
        var p = partial.startIndex, w = word.startIndex
        // Compare scalars, not canonical equivalence, so composed and decomposed umlauts never mix.
        while p < partial.endIndex, w < word.endIndex,
              partial[p].unicodeScalars.elementsEqual(word[w].unicodeScalars) {
            p = partial.index(after: p)
            w = word.index(after: w)
        }
        return Replacement(backspaces: partial.distance(from: p, to: partial.endIndex),
                           insert: String(word[w...]) + (addSpace ? " " : ""))
    }

    /// A keyboard event carries at most 20 UTF-16 units; characters stay whole.
    static func chunks(_ text: String, limit: Int = 20) -> [String] {
        var result: [String] = []
        var current = ""
        for c in text {
            if !current.isEmpty, current.utf16.count + c.utf16.count > limit {
                result.append(current)
                current = ""
            }
            current.append(c)
        }
        if !current.isEmpty { result.append(current) }
        return result
    }
}
