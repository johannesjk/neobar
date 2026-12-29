import AppKit

struct SystemResult {
    /// Completions, or next words when nothing has been typed yet. Best first.
    var words: [String] = []
    /// Corrected spellings of a mistyped word.
    var corrections: [String] = []
    /// False when the system cut its list off, so a longer prefix may bring new words.
    var isComplete = false
    /// True when asking the system again would add nothing.
    var isSettled = false
    /// For a narrowed list: how many letters the original question had.
    var basis = 0
}

/// macOS's own dictionaries. Runs in the local AppleSpell service; only used from one queue.
final class SystemWords {
    /// The system never returns more completions than this.
    static let maximum = 20

    private lazy var checker = NSSpellChecker.shared
    private lazy var tag = NSSpellChecker.uniqueSpellDocumentTag()

    /// Completions, or likely next words for an empty prefix.
    func words(prefix: String, before: String, language: Language) -> [String] {
        autoreleasepool {
            let text = before + prefix
            let length = (prefix as NSString).length
            let range = NSRange(location: (text as NSString).length - length, length: length)
            return checker.completions(forPartialWordRange: range, in: text, language: language.rawValue,
                                       inSpellDocumentWithTag: tag) ?? []
        }
    }

    /// Best first. Slow, 30-60 ms of CPU in the service.
    func corrections(of word: String, language: Language) -> [String] {
        autoreleasepool {
            let range = NSRange(location: 0, length: (word as NSString).length)
            if let sure = checker.correction(forWordRange: range, in: word, language: language.rawValue,
                                             inSpellDocumentWithTag: tag) { return [sure] }
            // `correction` only answers when it would autocorrect: nil for the unfinished "vileich",
            // for which `guesses` knows "vielleicht".
            return Array((checker.guesses(forWordRange: range, in: word, language: language.rawValue,
                                          inSpellDocumentWithTag: tag) ?? []).prefix(5))
        }
    }
}
