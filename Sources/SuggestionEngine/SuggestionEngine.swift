import AppKit
import Shared

/// What the engine can say about a context right now.
public struct SuggestionAnswer: Equatable, Sendable {
    /// Best first. May be empty.
    public var words: [String]
    /// True while a better answer is still being worked out: `onLateResult` will then be called once
    /// for this context, unless the engine is asked about something else first. Empty and pending
    /// means "nothing yet"; empty and not pending means "nothing at all".
    public var isPending: Bool
}

/// Word suggestions for German and English.
///
/// The system spell checker knows the sentence and predicts the next word, but each question costs its
/// service 5-60 ms of CPU. So it is asked about once per word while typing; in between, that list is
/// narrowed here and topped up from a small built-in list. When typing pauses, one full lookup settles
/// the answer. Every call returns within a fixed time budget.
///
/// Typed text stays in memory only and is never logged or written.
public final class SuggestionEngine: SuggestionProviding {

    /// Called on a private queue when the answer for the most recent context has improved or settled.
    /// Ask again with that context, on your own queue, to get it from the cache.
    public var onLateResult: ((TypingContext) -> Void)? {
        get { lock.withLock { lateHandler } }
        set { lock.withLock { lateHandler = newValue } }
    }

    /// One question to the system dictionary.
    private struct Request {
        let context: TypingContext
        let prefix: String
        let sentence: String
        let language: Language
        let undecided: Bool
        let key: Int
    }

    private let budget: TimeInterval
    private let pause: TimeInterval
    private let worker = DispatchQueue(label: "touchbar.suggestions.system", qos: .userInteractive)
    private let system = SystemWords()
    private let pauseTimer: DispatchSourceTimer

    // Everything below is guarded by `lock`.
    private let lock = NSLock()
    private var lateHandler: ((TypingContext) -> Void)?
    private var cache: [Int: SystemResult] = [:]
    private var cacheOrder: [Int] = []
    /// The newest question; work for any other is dropped.
    private var currentKey: Int?
    /// The caller was told "pending" for this one and is owed a call to `onLateResult`.
    private var owed: Request?
    /// Settled when the timer fires.
    private var unsettled: Request?

    public convenience init() { self.init(budget: 0.014) }

    init(budget: TimeInterval, pause: TimeInterval = 0.2) {
        self.budget = budget
        self.pause = pause
        pauseTimer = DispatchSource.makeTimerSource(queue: worker)
        pauseTimer.schedule(deadline: .distantFuture)
        pauseTimer.setEventHandler { [weak self] in self?.settle() }
        pauseTimer.activate()
    }

    deinit { pauseTimer.cancel() }

    /// Returns at once; loads the system dictionaries in the background.
    public func warmUp() {
        worker.async { [system] in
            _ = system.words(prefix: "sch", before: "Ich wollte ", language: .german)
            _ = system.words(prefix: "", before: "Ich habe ", language: .german)
            _ = system.words(prefix: "th", before: "I want ", language: .english)
        }
        _ = Lexicon.german.words(withPrefix: "a")
        _ = Lexicon.english.words(withPrefix: "a")
    }

    public func suggestions(for context: TypingContext, limit: Int) -> [String] {
        answer(for: context, limit: limit).words
    }

    /// Like `suggestions(for:limit:)`, and also says whether more is on its way.
    public func answer(for context: TypingContext, limit: Int) -> SuggestionAnswer {
        let prefix = context.partialWord
        let before = context.textBefore
        guard limit > 0, prefix.count <= 40,
              prefix.allSatisfy({ $0.isLetter || $0 == "'" || $0 == "’" || $0 == "-" }),
              !Self.isInsideToken(before, prefix: prefix) else { return final([]) }

        let deadline = DispatchTime.now() + budget
        let (language, undecided) = Language.detect(before: before, prefix: prefix)
        let sentence = Self.sentence(before)

        if prefix.isEmpty, sentence.isEmpty {
            // Nothing to go on: only offer openers after a finished sentence, not in empty fields.
            guard !before.allSatisfy(\.isWhitespace) else { return final([]) }
            return final(Array(FollowUps.openers(language).prefix(limit)))
        }

        let request = Request(context: context, prefix: prefix, sentence: sentence, language: language,
                              undecided: undecided, key: Self.key(prefix, sentence, language))
        let (result, isPending) = lookUp(request, deadline: deadline)
        if prefix.isEmpty {
            let words = result.words.isEmpty ? FollowUps.after(sentence, language) : result.words
            return SuggestionAnswer(words: Array(Ranker.unique(words.filter(Ranker.isPlainWord)).prefix(limit)),
                                    isPending: isPending)
        }
        return SuggestionAnswer(words: Ranker.rank(prefix: prefix, system: result, language: language,
                                                   undecided: undecided, limit: limit),
                                isPending: isPending)
    }

    /// An answer that needs no system words. Also drops work still running for an earlier context.
    private func final(_ words: [String]) -> SuggestionAnswer {
        lock.withLock {
            currentKey = nil
            owed = nil
            unsettled = nil
        }
        return SuggestionAnswer(words: words, isPending: false)
    }

    // MARK: - System lookup

    private func lookUp(_ request: Request, deadline: DispatchTime) -> (SystemResult, isPending: Bool) {
        lock.lock()
        currentKey = request.key
        owed = nil
        if let hit = cache[request.key] {
            defer { lock.unlock() }
            return (hit, hit.isSettled ? false : settleAfterPause(request))
        }
        let known = narrowed(request)
        if known.isSettled {
            unsettled = nil
            lock.unlock()
            return (known, false)
        }
        guard needsSystemNow(request, known: known) else {
            defer { lock.unlock() }
            return (known, settleAfterPause(request))
        }
        lock.unlock()

        let done = DispatchSemaphore(value: 0)
        worker.async { [weak self] in
            self?.ask(request)
            done.signal()
        }
        _ = done.wait(timeout: deadline)

        lock.lock()
        defer { lock.unlock() }
        if let result = cache[request.key], result.isSettled {
            unsettled = nil
            return (result, false)
        }
        return (cache[request.key] ?? known, settleAfterPause(request))
    }

    /// While typing, ask at the second letter unless the predicted next words already contain a match,
    /// and later only when nothing is left to show.
    private func needsSystemNow(_ request: Request, known: SystemResult) -> Bool {
        if request.prefix.isEmpty { return true }
        if known.isComplete { return false }
        if known.basis >= 2 || request.prefix.count == 1 {
            return !Ranker.hasWords(prefix: request.prefix, system: known, language: request.language)
        }
        return Ranker.count(known.words) == 0
    }

    /// The longest list already known for this word, reduced to what still fits. Call with `lock` held.
    private func narrowed(_ request: Request) -> SystemResult {
        var shorter = request.prefix
        while !shorter.isEmpty {
            shorter.removeLast()
            guard let list = cache[Self.key(shorter, request.sentence, request.language)] else { continue }
            var result = SystemResult()
            result.words = list.words.filter { Ranker.starts($0, with: request.prefix) }
            result.basis = shorter.count
            result.isComplete = list.isComplete && !shorter.isEmpty
            // Three words the system itself picked for this sentence are as good as asking again.
            result.isSettled = shorter.count >= 2 && Ranker.count(result.words) >= 3
            return result
        }
        return SystemResult()
    }

    /// Notes that the caller is owed a better answer. Call with `lock` held.
    private func settleAfterPause(_ request: Request) -> Bool {
        owed = request
        // Asking again about the same context must not push the timer back.
        if unsettled?.key != request.key {
            pauseTimer.schedule(deadline: .now() + pause, leeway: .milliseconds(20))
        }
        unsettled = request
        return true
    }

    /// Runs on `worker`: the quick question, without spelling correction.
    private func ask(_ request: Request) {
        guard isCurrent(request.key), lock.withLock({ cache[request.key] }) == nil else { return }
        var result = SystemResult()
        result.words = system.words(prefix: request.prefix, before: request.sentence, language: request.language)
        result.isComplete = result.words.count < SystemWords.maximum
        if request.undecided, !request.prefix.isEmpty, result.words.count < 3 {
            guard isCurrent(request.key) else { return }
            result.words += system.words(prefix: request.prefix, before: request.sentence,
                                         language: request.language.other)
        }
        // Without any word it is probably a typo; the costly correction waits for a pause.
        result.isSettled = !result.words.isEmpty || request.prefix.count < 3
        deliver(result, for: request)
    }

    /// Runs on `worker` once typing has paused.
    private func settle() {
        guard let request = lock.withLock({ () -> Request? in
            defer { unsettled = nil }
            return unsettled
        }), isCurrent(request.key) else { return }
        ask(request)
        guard isCurrent(request.key), var result = lock.withLock({ cache[request.key] }) else { return }
        if !result.isSettled {
            result.corrections = system.corrections(of: request.prefix, language: request.language)
            result.isSettled = true
        }
        deliver(result, for: request)
    }

    private func deliver(_ result: SystemResult, for request: Request) {
        lock.lock()
        store(result, key: request.key)
        // An unsettled answer is not announced: the timer follows up on it.
        let announce = result.isSettled && owed?.key == request.key
        let context = owed?.context
        let handler = announce ? lateHandler : nil
        if announce { owed = nil }
        if result.isSettled, unsettled?.key == request.key { unsettled = nil }
        lock.unlock()
        if let handler, let context { handler(context) }
    }

    private func isCurrent(_ key: Int) -> Bool { lock.withLock { currentKey == key } }

    /// Call with `lock` held.
    private func store(_ result: SystemResult, key: Int) {
        if cache.updateValue(result, forKey: key) == nil { cacheOrder.append(key) }
        if cacheOrder.count > 128 { cache[cacheOrder.removeFirst()] = nil }
    }

    // MARK: - Text helpers

    /// Seeded per process, so the cache keys hold no readable typed text.
    private static func key(_ prefix: String, _ sentence: String, _ language: Language) -> Int {
        var hasher = Hasher()
        hasher.combine(prefix)
        hasher.combine(sentence)
        hasher.combine(language)
        return hasher.finalize()
    }

    /// True in the middle of something that is not a normal word: `user@fir`, `www.go`, `foo_ba`, `geht's`.
    static func isInsideToken(_ before: String, prefix: String) -> Bool {
        guard let end = before.last, !end.isWhitespace else { return false }
        if prefix.isEmpty { return true }
        if "([{\"„“”»«‚‘–—-…".contains(end) { return false }
        if ",;:!?".contains(end) { return false }
        // An opening quote is fine, an apostrophe inside a word is not.
        if end == "'" { return before.dropLast().last?.isLetter ?? false }
        return true
    }

    /// The last six words of the current sentence. Fewer would be cheaper but predict clearly worse:
    /// with two, the right next word was among the first three 64 times out of 187 instead of 104.
    static func sentence(_ before: String) -> String {
        var tail = before[...]
        if let end = before.lastIndex(where: { ".!?\n…".contains($0) }) {
            tail = before[before.index(after: end)...]
        }
        let words = tail.split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return "" }
        let text = words.suffix(6).joined(separator: " ")
        return tail.last?.isWhitespace == true ? text + " " : text
    }
}
