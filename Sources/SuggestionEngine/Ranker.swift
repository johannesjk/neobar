import Foundation

/// Merges system words with the built-in list and puts them into the user's casing.
enum Ranker {
    static func rank(prefix: String, system: SystemResult, language: Language, undecided: Bool,
                     limit: Int) -> [String] {
        let typed = prefix.lowercased()
        let length = typed.count
        let main = Lexicon.of(language)
        var scores: [String: Double] = [:]   // by lowercased word
        var spelling: [String: String] = [:]
        let typedLower = prefix.first?.isLowercase ?? true

        func add(_ word: String, _ score: Double) {
            let key = word.lowercased()
            if let known = spelling[key] {
                // "morgen" and "Morgen" both exist: follow what the user typed.
                if typedLower, word.first?.isLowercase == true { spelling[key] = word }
                else if !typedLower, known.first?.isLowercase == true { spelling[key] = word }
            } else {
                spelling[key] = word
            }
            scores[key] = max(scores[key] ?? -.infinity, score)
        }

        // The system knows the sentence, so its order counts most.
        for (index, word) in system.words.enumerated() where isPlainWord(word) && starts(word, with: prefix) {
            let key = word.lowercased()
            var score = 10 - Double(index) * 0.5
            if let commonness = main.commonness(key) {
                score += 3 * commonness
            } else if key.count - length > 6 {
                if main.commonness(typed) != nil { continue }   // "ich" -> "ichsüchtigerem"
                score -= 3   // rare long inflections such as "touchierenden"
            } else if key.contains(where: { $0 == "'" || $0 == "’" }), !typed.contains("'") {
                score -= 6   // "ich's", "tomorrow's"
            }
            add(word, score)
        }
        // Common words the system left out. The longer the matching prefix, the surer the hit.
        let base = min(3 + 2 * Double(length), 12)
        for entry in main.words(withPrefix: typed) where scores[entry.key] == nil {
            add(entry.word, base + 2 * entry.commonness)
        }
        // Typed without umlauts: "fuer", "koennen".
        if language == .german {
            let umlauts = typed.replacingOccurrences(of: "ae", with: "ä")
                .replacingOccurrences(of: "oe", with: "ö").replacingOccurrences(of: "ue", with: "ü")
            if umlauts != typed {
                for entry in main.words(withPrefix: umlauts) { add(entry.word, base + 2 * entry.commonness) }
            }
        }
        if undecided {
            for entry in Lexicon.of(language.other).words(withPrefix: typed)
            where scores[entry.key] == nil {
                add(entry.word, base - 3 + 2 * entry.commonness)
            }
        }
        // Nothing starts like this: probably a typo.
        if scores.isEmpty {
            for (index, word) in system.corrections.enumerated() where isPlainWord(word) {
                add(word, 20 - Double(index) * 0.5)
            }
            if length >= 4 {
                for entry in main.similar(to: typed) { add(entry.word, 10 + entry.commonness) }
            }
        }
        // Repeating the typed word only helps if it is a real word or fixes its casing ("haus").
        if let same = spelling[typed], same == prefix, main.commonness(typed) == nil {
            scores[typed] = nil
        }

        let ordered = scores.sorted { ($0.value, $1.key) > ($1.value, $0.key) }
        let cased = ordered.lazy.compactMap { spelling[$0.key] }.map { matchCase($0, typed: prefix) }
        return Array(unique(Array(cased.prefix(limit * 2 + 4))).prefix(limit))
    }

    /// True when there is something to show without asking the system again.
    static func hasWords(prefix: String, system: SystemResult, language: Language) -> Bool {
        count(system.words) > 0 || !Lexicon.of(language).words(withPrefix: prefix.lowercased()).isEmpty
    }

    /// Different usable words, ignoring case.
    static func count(_ words: [String]) -> Int {
        Set(words.filter(isPlainWord).map { $0.lowercased() }).count
    }

    static func starts(_ word: String, with prefix: String) -> Bool {
        word.lowercased().hasPrefix(prefix.lowercased())
    }

    /// No phrases, digits or punctuation. Apostrophes only inside, as in "don't".
    static func isPlainWord(_ word: String) -> Bool {
        guard let first = word.first, let last = word.last, first.isLetter, last.isLetter else { return false }
        return word.allSatisfy { $0.isLetter || $0 == "'" || $0 == "’" || $0 == "-" }
    }

    /// Lowercase input keeps the dictionary spelling, so German nouns stay capitalised.
    static func matchCase(_ word: String, typed: String) -> String {
        let letters = typed.filter(\.isLetter)
        guard let first = letters.first, first.isUppercase else { return word }
        if letters.count >= 2, letters.allSatisfy(\.isUppercase) { return word.uppercased() }
        return word.prefix(1).uppercased() + word.dropFirst()
    }

    static func unique(_ words: [String]) -> [String] {
        var seen = Set<String>()
        return words.filter { seen.insert($0.lowercased()).inserted }
    }
}
