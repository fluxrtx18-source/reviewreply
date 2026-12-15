import Testing
import Foundation
@testable import ReviewReply

struct PromptBuilderTests {
    @Test func ratingLine() {
        #expect(PromptBuilder.build(makeRequest(rating: 2), tone: sampleTone).prompt.contains("Star rating: 2 out of 5."))
        #expect(!PromptBuilder.build(makeRequest(rating: nil), tone: sampleTone).prompt.contains("Star rating"))
    }

    @Test func platformHint() {
        #expect(PromptBuilder.build(makeRequest(platform: .yelp), tone: sampleTone).prompt.contains("Yelp review"))
        #expect(PromptBuilder.build(makeRequest(platform: .other, custom: "Trustpilot"), tone: sampleTone).prompt.contains("Trustpilot review"))
        #expect(PromptBuilder.build(makeRequest(platform: .other), tone: sampleTone).prompt.contains("customer review"))
    }

    @Test func languageInstruction() {
        let i = PromptBuilder.build(makeRequest(language: german), tone: sampleTone).instructions
        #expect(i.contains("locale is de"))
        #expect(i.contains("MUST respond in German"))
    }

    @Test func toneInstructionIncluded() {
        #expect(PromptBuilder.build(makeRequest(), tone: sampleTone).instructions.contains("Be calm."))
    }

    @Test func tonesKeepOrder() {
        let a = ToneSnapshot(id: UUID(), name: "A", emoji: "1", instruction: "ia")
        let b = ToneSnapshot(id: UUID(), name: "B", emoji: "2", instruction: "ib")
        let built = PromptBuilder.buildAll(makeRequest(tones: [b, a]))
        #expect(built.map(\.tone.name) == ["B", "A"])
    }

    @Test func reviewTextIsCapped() {
        let long = String(repeating: "x", count: 5000)
        let p = PromptBuilder.build(makeRequest(text: long), tone: sampleTone).prompt
        #expect(p.count < 2300)
    }
}

struct ReplyValidatorTests {
    @Test func empty() {
        #expect(ReplyValidator.validate("  \n") == .empty)
    }
    @Test func placeholder() {
        #expect(ReplyValidator.validate("Thanks, [Business Name] team") == .placeholder)
        #expect(ReplyValidator.validate("Regards, [Your Name]") == .placeholder)
    }
    @Test func valid() {
        #expect(ReplyValidator.validate("Thank you for visiting.") == nil)
    }
    @Test func softWordLimit() {
        let long = Array(repeating: "word", count: 130).joined(separator: " ")
        #expect(ReplyValidator.exceedsSoftLimit(long))
        #expect(ReplyValidator.validate(long) == nil) // length is soft: never a hard failure
        #expect(!ReplyValidator.exceedsSoftLimit("short reply"))
    }
}

struct LanguageSelectionTests {
    @Test func reviewLanguageWhenSupported() {
        let r = LanguageSelection.choose(reviewText: "x", appLanguageCode: "en", detect: { _ in "de" }, supports: { _ in true })
        #expect(r == ReplyLanguage(code: "de", isFallback: false))
    }
    @Test func fallsBackToAppLanguage() {
        let r = LanguageSelection.choose(reviewText: "x", appLanguageCode: "en", detect: { _ in "tr" }, supports: { $0 == "en" })
        #expect(r == ReplyLanguage(code: "en", isFallback: true))
    }
    @Test func undetectedUsesAppLanguage() {
        let r = LanguageSelection.choose(reviewText: "x", appLanguageCode: "es", detect: { _ in nil }, supports: { _ in true })
        #expect(r == ReplyLanguage(code: "es", isFallback: true))
    }
    @Test func nothingSupported() {
        #expect(LanguageSelection.choose(reviewText: "x", appLanguageCode: "tr", detect: { _ in "tr" }, supports: { _ in false }) == nil)
    }
    @Test func shortEnglishReviewsUseAppLanguage() {
        for text in ["Great hotel", "Nice pasta"] {
            let r = LanguageSelection.choose(reviewText: text, appLanguageCode: "en",
                                             detect: LanguageSelection.detectLanguage, supports: { _ in true })
            #expect(r == ReplyLanguage(code: "en", isFallback: true))
        }
    }
    @Test func detectsTurkishSentence() {
        #expect(LanguageSelection.detectLanguage("Yemekler çok lezzetliydi ve personel oldukça ilgiliydi.") == "tr")
    }
    @Test func detectsRealText() {
        #expect(LanguageSelection.detectLanguage("Das Essen war ausgezeichnet und der Service sehr freundlich.") == "de")
    }
}

struct ToneValidationTests {
    @Test func validTone() {
        #expect(ToneValidation.validate(name: "Warm", instruction: "Be warm.", emoji: "🔥", existingNames: ["Cold"]).isEmpty)
    }
    @Test func uniqueNameCaseInsensitive() {
        #expect(ToneValidation.validate(name: "cold", instruction: "x", emoji: "🔥", existingNames: ["Cold"]) == [.nameTaken])
    }
    @Test func lengths() {
        let issues = ToneValidation.validate(name: String(repeating: "a", count: 31), instruction: String(repeating: "b", count: 301), emoji: "ab", existingNames: [])
        #expect(issues == [.nameTooLong, .instructionTooLong, .emojiInvalid])
        #expect(ToneValidation.validate(name: " ", instruction: "", emoji: "🔥", existingNames: []) == [.nameEmpty, .instructionEmpty])
    }
}
