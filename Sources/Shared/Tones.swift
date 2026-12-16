import Foundation

/// Sendable tone value used by the generator, the Share extension and tones.json.
struct ToneSnapshot: Codable, Equatable, Sendable, Identifiable {
    var id: UUID
    var name: String
    var emoji: String
    var instruction: String
}

enum DefaultTones {
    /// Fixed ids so the extension's built-in fallback and the seeded rows agree.
    static var all: [ToneSnapshot] {
        [
            ToneSnapshot(
                id: UUID(uuidString: "00000000-0000-4000-8000-000000000001")!,
                name: String(localized: "Apologetic"), emoji: "🙏",
                instruction: String(localized: "Write a sincere, empathetic apology for the customer's experience. Acknowledge how it affected them and offer a way forward, without admitting to anything they allege that the business has not confirmed.")),
            ToneSnapshot(
                id: UUID(uuidString: "00000000-0000-4000-8000-000000000002")!,
                name: String(localized: "Professional"), emoji: "💼",
                instruction: String(localized: "Respond calmly and professionally. Address each specific concern, avoid defensiveness, and offer one clear next step, such as inviting the customer to get in touch.")),
            ToneSnapshot(
                id: UUID(uuidString: "00000000-0000-4000-8000-000000000003")!,
                name: String(localized: "Grateful"), emoji: "🌟",
                instruction: String(localized: "Thank the reviewer warmly for taking the time to give feedback. Acknowledge the specific points they raised, including any complaint, and say how the feedback helps."))
        ]
    }
}

enum ToneValidation {
    static let maxNameLength = 30
    static let maxInstructionLength = 300
    static let maxEnabledTones = 5

    enum Issue: Equatable { case nameEmpty, nameTooLong, nameTaken, instructionEmpty, instructionTooLong, emojiInvalid }

    /// `existingNames` are the names of the other tones (exclude the one being edited).
    static func validate(name: String, instruction: String, emoji: String, existingNames: [String]) -> [Issue] {
        var issues: [Issue] = []
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let i = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        if n.isEmpty { issues.append(.nameEmpty) }
        else if n.count > maxNameLength { issues.append(.nameTooLong) }
        else if existingNames.contains(where: { $0.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(n) == .orderedSame }) { issues.append(.nameTaken) }
        if i.isEmpty { issues.append(.instructionEmpty) }
        else if i.count > maxInstructionLength { issues.append(.instructionTooLong) }
        if emoji.count != 1 { issues.append(.emojiInvalid) }
        return issues
    }
}

/// `tones.json` in the App Group: ordered enabled tones, written by the app, read by the extension.
enum TonesSnapshot {
    static let fileName = "tones.json"

    static func write(_ tones: [ToneSnapshot], in directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(tones).write(to: directory.appending(path: fileName), options: .atomic)
    }

    /// Falls back to the built-in tones only when the file is missing or unreadable.
    /// A valid empty list means the user turned every tone off and is returned as is.
    static func read(from directory: URL?) -> [ToneSnapshot] {
        guard let directory,
              let data = try? Data(contentsOf: directory.appending(path: fileName)),
              let tones = try? JSONDecoder().decode([ToneSnapshot].self, from: data) else { return DefaultTones.all }
        return tones
    }
}
