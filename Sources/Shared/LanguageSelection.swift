import Foundation
import FoundationModels
import NaturalLanguage

struct ReplyLanguage: Equatable, Sendable {
    /// BCP 47 code, e.g. "de".
    var code: String
    /// True when the review's language was not usable and the app language was chosen instead ("Replied in X" note).
    var isFallback: Bool

    var englishName: String { Locale(identifier: "en").localizedString(forLanguageCode: code) ?? code }
    /// Name in the UI language, for the "Replied in X" note.
    var displayName: String { Locale.current.localizedString(forLanguageCode: code) ?? englishName }
}

/// K3: review language when the model supports it, else the app language if supported, else nil (unsupportedLanguage).
enum LanguageSelection {
    static func choose(
        reviewText: String,
        appLanguageCode: String,
        detect: (String) -> String?,
        supports: (String) -> Bool
    ) -> ReplyLanguage? {
        if let detected = detect(reviewText), supports(detected) {
            return ReplyLanguage(code: detected, isFallback: false)
        }
        if supports(appLanguageCode) {
            return ReplyLanguage(code: appLanguageCode, isFallback: true)
        }
        return nil
    }

    /// Languages the on-device model can write; limiting the recognizer to them stops misdetections such as "Great hotel" -> Indonesian.
    private static let candidates: [NLLanguage] = [.english, .spanish, .german, .french, .italian, .portuguese, .turkish,
                                                   .dutch, .danish, .norwegian, .swedish, .simplifiedChinese,
                                                   .traditionalChinese, .japanese, .korean, .vietnamese]

    /// Reviews shorter than this are too short to detect reliably; the app language is used instead.
    private static let minWords = 4

    /// Dominant language with at least 0.5 confidence, reduced to its language code ("pt-BR" -> "pt").
    /// nil for very short text.
    static func detectLanguage(_ text: String) -> String? {
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = text
        var words = 0
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { _, _ in words += 1; return words < minWords }
        guard words >= minWords else { return nil }
        // B-01: the constraint below maps unsupported Latin languages (id, cs, fi, ...) onto vi/es/sv/nb. A very confident
        // unconstrained hit outside the candidates is returned as is, so supports() rejects it and the app language is used.
        // shortcut: 0.99 sits between short English misread as Indonesian (0.92 max measured) and real id/cs/fi hits (>= 0.999); re-tune on a device.
        let open = NLLanguageRecognizer()
        open.processString(text)
        if let (other, q) = open.languageHypotheses(withMaximum: 1).first, q >= 0.99, !candidates.contains(other) {
            return other.rawValue
        }
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = candidates
        recognizer.processString(text)
        guard let (lang, p) = recognizer.languageHypotheses(withMaximum: 1).first, p >= 0.5 else { return nil }
        return lang.rawValue
    }

    /// The language the app UI actually resolved to (not the first system language, which may be unsupported).
    static var appLanguageCode: String { appLanguageCode(preferredLocalizations: Bundle.main.preferredLocalizations) }

    static func appLanguageCode(preferredLocalizations: [String]) -> String {
        preferredLocalizations.first.flatMap { Locale(identifier: $0).language.languageCode?.identifier } ?? "en"
    }

    static func resolve(reviewText: String) -> ReplyLanguage? {
        choose(reviewText: reviewText,
               appLanguageCode: appLanguageCode,
               detect: detectLanguage,
               supports: { SystemLanguageModel.default.supportsLocale(Locale(identifier: $0)) })
    }
}
