import Foundation
import SwiftData
import Observation
import OSLog

@MainActor
@Observable
final class ComposeViewModel {

    // MARK: - Input State

    var reviewText: String       = ""
    var selectedPlatform         = ReviewPlatform.google
    var customPlatformName: String = ""
    var starRating: Int?         = nil

    // MARK: - Output State

    var generatedResponses: [AIReviewResponse] = []
    var isGenerating: Bool       = false
    var errorMessage: String?    = nil
    var showPaywall: Bool        = false
    var navigateToResponses: Bool = false

    // MARK: - Dependencies

    private let modelContext: ModelContext
    private(set) var activeTones: [ToneConfig] = []
    private var currentSession: ReviewSession?
    private let logger = Logger(subsystem: "com.reviewreply", category: "Persistence")

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
        loadTones()
    }

    // MARK: - Tone Loading

    private func loadTones() {
        let descriptor = FetchDescriptor<ToneConfig>(
            sortBy: [SortDescriptor(\.sortOrder)]
        )
        activeTones = (try? modelContext.fetch(descriptor)) ?? []
    }

    func reloadTones() { loadTones() }

    // MARK: - Generate

    func generate(store: StoreService) async {
        // Claim the lock before any async suspension — prevents double-tap bypass.
        guard !isGenerating else { return }
        isGenerating = true
        defer { isGenerating = false }

        // Refresh tone cache in case seeding completed after this view model was initialised.
        if activeTones.isEmpty { loadTones() }

        let trimmed = reviewText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        // Check quota
        if !store.isPremium && !UsageLimiter.canUseForFree {
            showPaywall = true
            return
        }

        let shouldTrackUsage = !store.isPremium
        if shouldTrackUsage { UsageLimiter.recordUsage() }

        errorMessage = nil

        do {
            let toneSnapshots = activeTones
                .filter(\.isEnabled)
                .sorted { $0.sortOrder < $1.sortOrder }
                .map { ToneSnapshot(name: $0.name, emoji: $0.emoji, instruction: $0.instruction) }
            let platformDisplay = selectedPlatform == .other
                ? (customPlatformName.isEmpty ? "customer review" : customPlatformName)
                : selectedPlatform.contextHint
            let rating = starRating

            generatedResponses = try await ReviewAIService.generateResponses(
                reviewText: trimmed,
                platform: platformDisplay,
                starRating: rating,
                tones: toneSnapshots
            )

            if !generatedResponses.isEmpty {
                let session = createSession()
                currentSession = session
                saveResponses(to: session)
                navigateToResponses = true
            }
        } catch let error as AIServiceError {
            if shouldTrackUsage { UsageLimiter.undoUsage() }
            errorMessage = error.errorDescription
        } catch is CancellationError {
            // Task cancelled (user navigated away) — no visible error needed.
            if shouldTrackUsage { UsageLimiter.undoUsage() }
        } catch {
            if shouldTrackUsage { UsageLimiter.undoUsage() }
            let nsError = error as NSError
            // Log the full chain so it's always visible in Console.app.
            logger.error("Generate failed — domain: \(nsError.domain) code: \(nsError.code) — \(nsError.localizedDescription)")

            // Walk the NSError underlying-error chain: the safety-model error is often
            // wrapped one level deep inside a higher-level FoundationModels NSError.
            if (nsError as NSError).containsError(inDomain: "com.apple.SensitiveContentAnalysisML") {
                errorMessage = "The AI safety model is not yet ready. Ensure Apple Intelligence has fully downloaded in Settings → Apple Intelligence & Siri."
            } else {
                // In DEBUG expose the real error so it's visible on-device without Console.
                #if DEBUG
                errorMessage = "[\(nsError.domain) \(nsError.code)] \(nsError.localizedDescription)"
                #else
                errorMessage = "Couldn't generate responses. Please try again."
                #endif
            }
        }
        // defer { isGenerating = false } handles all exit paths above.
    }

    // MARK: - Session Persistence

    private func createSession() -> ReviewSession {
        let session = ReviewSession(
            platform: selectedPlatform,
            reviewText: reviewText.trimmingCharacters(in: .whitespacesAndNewlines),
            starRating: starRating,
            customPlatformName: selectedPlatform == .other ? customPlatformName : nil
        )
        modelContext.insert(session)
        return session
    }

    private func saveResponses(to session: ReviewSession) {
        // Map tone emoji from active tones list
        let emojiMap = Dictionary(uniqueKeysWithValues: activeTones.map { ($0.name, $0.emoji) })

        for r in generatedResponses {
            let saved = SavedResponse(
                tone: r.tone,
                toneEmoji: emojiMap[r.tone] ?? "💬",
                responseText: r.response,
                keyPoints: r.keyPoints
            )
            session.responses.append(saved)
        }
        do {
            try modelContext.save()
        } catch {
            logger.error("Failed to save responses: \(error)")
        }
    }

    // MARK: - Helpers

    func reset() {
        reviewText        = ""
        selectedPlatform  = .google
        customPlatformName = ""
        starRating        = nil
        generatedResponses = []
        errorMessage      = nil
        navigateToResponses = false
        currentSession    = nil
    }

    var platformDisplayName: String {
        selectedPlatform == .other
            ? (customPlatformName.isEmpty ? "Other" : customPlatformName)
            : selectedPlatform.rawValue
    }

    var canGenerate: Bool {
        reviewText.contains(where: { !$0.isWhitespace }) && !isGenerating
    }

    /// Whether to show the usage limit banner (checked via view model, not in view body).
    func shouldShowUsageBanner(isPremium: Bool) -> Bool {
        !isPremium && !UsageLimiter.canUseForFree
    }
}

// MARK: - NSError chain helper

private extension NSError {
    /// Returns true if this error, or any error reachable via NSUnderlyingErrorKey,
    /// has the given domain. Needed because FoundationModels wraps lower-level
    /// errors (e.g. SensitiveContentAnalysisML) inside higher-level NSErrors.
    func containsError(inDomain domain: String) -> Bool {
        if self.domain == domain { return true }
        return (userInfo[NSUnderlyingErrorKey] as? NSError)?
            .containsError(inDomain: domain) ?? false
    }
}
