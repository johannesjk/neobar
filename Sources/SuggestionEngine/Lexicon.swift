import Foundation

enum Language: String {
    case german = "de"
    case english = "en"

    var other: Language { self == .german ? .english : .german }

    /// Counts recent words that exist in only one of the two built-in lists. German when unclear.
    static func detect(before: String, prefix: String) -> (language: Language, undecided: Bool) {
        var german = 0, english = 0
        for word in before.split(whereSeparator: { !$0.isLetter && $0 != "'" }).suffix(10) {
            let key = word.lowercased()
            let de = Lexicon.german.commonness(key) != nil, en = Lexicon.english.commonness(key) != nil
            if de && !en { german += 1 }
            if en && !de { english += 1 }
            if key.contains(where: { "äöüß".contains($0) }) { german += 1 }
        }
        if english > german { return (.english, false) }
        return (.german, german == english)
    }
}

/// A small list of common words, ordered by rough frequency. A few hundred kilobytes in memory.
final class Lexicon {
    struct Entry { let word: String; let key: String; let commonness: Double }

    static let german = Lexicon(WordLists.german)
    static let english = Lexicon(WordLists.english)
    static func of(_ language: Language) -> Lexicon { language == .german ? german : english }

    private let sorted: [Entry]
    private let byKey: [String: Double]
    private let letters: [[Character]]

    init(_ list: String) {
        let words = list.split(whereSeparator: \.isWhitespace).map(String.init)
        var seen: [String: Double] = [:], entries: [Entry] = []
        for (index, word) in words.enumerated() {
            let key = word.lowercased()
            guard seen[key] == nil else { continue }
            let commonness = 1 - Double(index) / Double(words.count)
            seen[key] = commonness
            entries.append(Entry(word: word, key: key, commonness: commonness))
        }
        sorted = entries.sorted { $0.key < $1.key }
        letters = sorted.map { Array($0.key) }
        byKey = seen
    }

    /// 1 for the most common word down to 0, nil if not listed.
    func commonness(_ key: String) -> Double? { byKey[key] }

    func words(withPrefix prefix: String) -> [Entry] {
        var low = 0, high = sorted.count
        while low < high {
            let middle = (low + high) / 2
            if sorted[middle].key < prefix { low = middle + 1 } else { high = middle }
        }
        return Array(sorted[low...].prefix { $0.key.hasPrefix(prefix) })
    }

    /// Words whose beginning is one slip (swap, missing, extra or wrong letter) away from `typed`.
    func similar(to typed: String) -> [Entry] {
        let a = Array(typed)
        return sorted.indices.filter { Self.isOneSlip(a, letters[$0]) }.map { sorted[$0] }
    }

    static func isOneSlip(_ a: [Character], _ b: [Character]) -> Bool {
        var i = 0
        while i < a.count, i < b.count, a[i] == b[i] { i += 1 }
        func matches(_ x: Int, _ y: Int) -> Bool {
            guard x <= a.count, y <= b.count, b.count - y >= a.count - x else { return false }
            return (0..<(a.count - x)).allSatisfy { a[x + $0] == b[y + $0] }
        }
        if i + 1 < a.count, i + 1 < b.count, a[i] == b[i + 1], a[i + 1] == b[i], matches(i + 2, i + 2) { return true }
        // A difference at the very start says too little, and so does a wrong or extra last letter.
        guard i > 0, i < a.count else { return false }
        return matches(i, i + 1) || i < a.count - 1 && (matches(i + 1, i + 1) || matches(i + 1, i))
    }
}
