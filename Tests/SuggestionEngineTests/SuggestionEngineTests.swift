import Foundation
import Testing
import Shared
@testable import SuggestionEngine

@Suite(.serialized) struct SuggestionEngineTests {
    /// Plenty of time for the system, so quality tests do not depend on machine load.
    private let patient = SuggestionEngine(budget: 3, pause: 0.01)

    /// The settled answer: follows `isPending` the way the app does.
    private func ask(_ partial: String, _ before: String = "", limit: Int = 3) -> [String] {
        settled(patient, TypingContext(partialWord: partial, textBefore: before, bundleID: nil), limit: limit)
    }

    private func settled(_ engine: SuggestionEngine, _ context: TypingContext, limit: Int = 3) -> [String] {
        let news = DispatchSemaphore(value: 0)
        engine.onLateResult = { if $0 == context { news.signal() } }
        for _ in 0..<5 {
            let answer = engine.answer(for: context, limit: limit)
            if !answer.isPending { return answer.words }
            #expect(news.wait(timeout: .now() + 5) == .success, "pending, but onLateResult never came")
        }
        Issue.record("never settled")
        return []
    }

    @Test func completesWithContext() {
        #expect(ask("nich", "Das ist ").contains("nicht"))
        #expect(ask("Hau", "Ich gehe jetzt nach ").contains("Hause"))
        #expect(ask("tomo", "I will see you ").contains("tomorrow"))
    }

    @Test func touchPrefersTouchbar() {
        #expect(ask("Touch").contains("Touchbar"))
        #expect(!ask("Touch").contains("Touchier"))
    }

    @Test func casing() {
        #expect(ask("haus").first == "Haus")
        #expect(ask("Schr").allSatisfy { $0.hasPrefix("Schr") })
        #expect(ask("NICH", "Das ist ").contains("NICHT"))
        #expect(ask("morge", "Bis ").first == "morgen")
    }

    @Test func correctsTypos() {
        #expect(ask("nihct", "Das ist ").contains("nicht"))
        #expect(ask("shcreib", "Ich ").contains { $0.hasPrefix("schreib") })
        #expect(ask("becuase", "I like you ").contains("because"))
    }

    /// The system autocorrects only finished typos; a pause in the middle of one must help too.
    @Test func correctsUnfinishedTypos() {
        #expect(ask("vileich").first == "vielleicht")
    }

    @Test func nextWord() {
        #expect(!ask("", "Ich habe ").isEmpty)
        #expect(ask("", "How are ").contains("you"))
        #expect(ask("", "Das war gut. ").first == "Ich")
    }

    @Test func staysSilentWhereNothingFits() {
        #expect(ask("") == [])
        #expect(ask("", "Haus") == [])
        #expect(ask("exa", "name@") == [])
        #expect(ask("goo", "www.") == [])
        #expect(ask("s", "geht'") == [])
        #expect(ask("ich", limit: 0) == [])
        #expect(ask(String(repeating: "x", count: 100)) == [])
    }

    @Test func limitAndUniqueness() {
        for partial in ["d", "sch", "ge", "mor"] {
            let words = ask(partial, limit: 3)
            #expect(words.count == 3)
            #expect(Set(words.map { $0.lowercased() }).count == 3)
        }
    }

    @Test func followUpsLongestEndingWins() {
        #expect(FollowUps.after("Kannst du mir ", .german) == ["bitte", "helfen", "das"])
        #expect(FollowUps.after("ja, ", .german) == [])
    }

    @Test func oneSlip() {
        func slip(_ a: String, _ b: String) -> Bool { Lexicon.isOneSlip(Array(a), Array(b)) }
        #expect(slip("shcreib", "schreiben"))
        #expect(!slip("vileicht", "vielleicht")) // two slips; the system handles it
        #expect(slip("morgn", "morgen"))
        #expect(slip("haallo", "hallo"))
        #expect(!slip("haus", "maus"))
    }

    @Test func umlautsTypedAsTwoLetters() {
        #expect(ask("fuer", "Das ist ").contains("für"))
    }

    /// With no time for the system, the built-in words still answer, and the late result arrives.
    @Test func deadlineFallbackAndLateResult() {
        let hurried = SuggestionEngine(budget: 0, pause: 0.05)
        let context = TypingContext(partialWord: "schr", textBefore: "Ich ", bundleID: nil)
        let first = hurried.answer(for: context, limit: 3)
        #expect(first.isPending)
        #expect(first.words.contains("schreiben"))
        #expect(settled(hurried, context) == settled(patient, context))
    }

    /// Letter by letter must settle on the same words as asking once.
    @Test func narrowedListsSettleOnTheFullAnswer() {
        for (word, before) in [("Hause", "Ich gehe nach "), ("schrei", "Ich "), ("Wochen", "Schönes ")] {
            let typing = SuggestionEngine(budget: 3, pause: 0.01)
            for length in 1..<word.count {
                _ = typing.answer(for: TypingContext(partialWord: String(word.prefix(length)),
                                                     textBefore: before, bundleID: nil), limit: 3)
            }
            let context = TypingContext(partialWord: word, textBefore: before, bundleID: nil)
            #expect(settled(typing, context) == ask(word, before))
        }
    }

    @Test func nothingYetDiffersFromNothingAtAll() {
        let engine = SuggestionEngine(budget: 3, pause: 0.05)
        // A typo: the correction waits for the pause, so at first there is nothing to show.
        let typo = TypingContext(partialWord: "vileicht", textBefore: "", bundleID: nil)
        #expect(engine.answer(for: typo, limit: 3) == SuggestionAnswer(words: [], isPending: true))
        #expect(settled(engine, typo) == ["vielleicht"])
        let nonsense = TypingContext(partialWord: "xqzxqzxq", textBefore: "", bundleID: nil)
        #expect(settled(engine, nonsense) == [])
        #expect(engine.answer(for: nonsense, limit: 3) == SuggestionAnswer(words: [], isPending: false))
        let empty = TypingContext(partialWord: "", textBefore: "", bundleID: nil)
        #expect(engine.answer(for: empty, limit: 3) == SuggestionAnswer(words: [], isPending: false))
    }

    /// A newer question cancels the older one's callback, and re-asking an old one still settles.
    @Test func onlyTheNewestContextIsAnnounced() {
        let engine = SuggestionEngine(budget: 0, pause: 0.05)
        let old = TypingContext(partialWord: "vileich", textBefore: "", bundleID: nil)
        let new = TypingContext(partialWord: "shcreib", textBefore: "Ich ", bundleID: nil)
        let lock = NSLock()
        var seen: [TypingContext] = []
        engine.onLateResult = { context in lock.withLock { seen.append(context) } }
        _ = engine.answer(for: old, limit: 3)
        _ = engine.answer(for: new, limit: 3)
        Thread.sleep(forTimeInterval: 0.6)
        #expect(lock.withLock { seen } == [new])
        #expect(settled(engine, old) == ["vielleicht"])
    }
}
