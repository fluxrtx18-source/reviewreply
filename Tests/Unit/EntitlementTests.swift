import Testing
import Foundation
import StoreKit
@testable import ReviewReply

struct EntitlementSnapshotTests {
    private let now = date("2026-03-01T10:00:00Z")

    @Test func freeByDefault() {
        #expect(!EntitlementSnapshot.read(from: makeDefaults()).isPro(now: now))
    }
    @Test func activeNonExpiring() {
        #expect(EntitlementSnapshot(isActive: true, expiration: nil).isPro(now: now))
    }
    @Test func futureExpirationIsPro_pastIsFree() {
        #expect(EntitlementSnapshot(isActive: true, expiration: now.addingTimeInterval(60)).isPro(now: now))
        #expect(!EntitlementSnapshot(isActive: true, expiration: now.addingTimeInterval(-60)).isPro(now: now))
    }
    @Test func inactiveIsFreeEvenWithFutureDate() {
        #expect(!EntitlementSnapshot(isActive: false, expiration: now.addingTimeInterval(60)).isPro(now: now))
    }
    @Test func roundTripThroughDefaults() {
        let d = makeDefaults()
        let s = EntitlementSnapshot(isActive: true, expiration: now)
        s.write(to: d)
        #expect(EntitlementSnapshot.read(from: d) == s)
        EntitlementSnapshot.free.write(to: d)
        #expect(EntitlementSnapshot.read(from: d) == .free)
    }
    @Test func productIDs() {
        #expect(ProductIDs.all == ["com.reviewreply.monthly", "com.reviewreply.annual"])
    }
}

struct AIAvailabilityTests {
    @Test func messagesAndActions() {
        let all: [AIAvailability] = [.available, .deviceNotEligible, .appleIntelligenceNotEnabled, .modelNotReady, .unknown]
        #expect(Set(all.map(\.message)).count == all.count)
        #expect(all.filter(\.offersCheckAgain) == [.modelNotReady])
    }
    @Test func errorMapping() {
        #expect(FoundationModelsReplyGenerator.map(CancellationError()) == .cancelled)
    }
}

struct EntitlementMappingTests {
    private let now = date("2026-03-01T10:00:00Z")
    private func input(_ id: String = ProductIDs.monthly, exp: Date? = nil, rev: Date? = nil, grace: Date? = nil) -> EntitlementInput {
        EntitlementInput(productID: id, expirationDate: exp, revocationDate: rev, graceExpirationDate: grace)
    }

    @Test func noTransactionsIsFree() {
        #expect(EntitlementMapping.snapshot(from: [], now: now) == .free)
    }
    @Test func foreignProductIgnored() {
        #expect(!EntitlementMapping.snapshot(from: [input("com.other.pro", exp: now + 3600)], now: now).isPro(now: now))
    }
    @Test func activeKeepsLatestExpiration() {
        let s = EntitlementMapping.snapshot(from: [input(exp: now + 100), input(ProductIDs.annual, exp: now + 5000)], now: now)
        #expect(s == EntitlementSnapshot(isActive: true, expiration: now + 5000))
    }
    @Test func expiredAndRevokedAreFree() {
        #expect(!EntitlementMapping.snapshot(from: [input(exp: now - 1)], now: now).isPro(now: now))
        #expect(!EntitlementMapping.snapshot(from: [input(exp: now + 100, rev: now - 5)], now: now).isPro(now: now))
    }
    @Test func gracePeriodIsPro() {
        let s = EntitlementMapping.snapshot(from: [input(exp: now - 100, grace: now + 600)], now: now)
        #expect(s.isPro(now: now))
        #expect(!s.isPro(now: now + 601))
    }
}

struct ToneCapTests {
    @Test func emojiGraphemeCounts() {
        #expect(ToneValidation.validate(name: "A", instruction: "x", emoji: "👨‍👩‍👧", existingNames: []).isEmpty)
        #expect(ToneValidation.validate(name: "A", instruction: "x", emoji: "ab", existingNames: []) == [.emojiInvalid])
    }
    @Test func lengthLimits() {
        let long = String(repeating: "a", count: 31)
        #expect(ToneValidation.validate(name: long, instruction: "x", emoji: "🔥", existingNames: []) == [.nameTooLong])
        #expect(ToneValidation.validate(name: "A", instruction: String(repeating: "a", count: 301), emoji: "🔥", existingNames: []) == [.instructionTooLong])
    }
}

@MainActor
struct TransactionDeliveryTests {
    @Test func appliesBeforeFinishingOurProducts() async {
        var log: [String] = []
        let handled = await TransactionDelivery.process(productID: ProductIDs.annual,
                                                        apply: { log.append("apply") }, finish: { log.append("finish") })
        #expect(handled)
        #expect(log == ["apply", "finish"])
    }

    @Test func unrelatedProductsAreNeitherAppliedNorFinished() async {
        var log: [String] = []
        let handled = await TransactionDelivery.process(productID: "com.other.pro",
                                                        apply: { log.append("apply") }, finish: { log.append("finish") })
        #expect(!handled)
        #expect(log.isEmpty)
    }

    @Test func dismissKeepsRunningOperationsAndClearsResults() {
        typealias S = EntitlementStore
        #expect(S.feedbackAfterDismiss(S.PurchaseState.purchasing) == .purchasing)
        #expect(S.feedbackAfterDismiss(S.PurchaseState.pending) == .pending)
        #expect(S.feedbackAfterDismiss(S.PurchaseState.failed("x")) == .idle)
        #expect(S.feedbackAfterDismiss(S.RestoreState.restoring) == .restoring)
        #expect(S.feedbackAfterDismiss(S.RestoreState.restoredPro) == .idle)
        #expect(S.feedbackAfterDismiss(S.RestoreState.failed("x")) == .idle)
    }
}

struct AppLanguageTests {
    @Test func usesResolvedLocalizationNotSystemList() {
        #expect(LanguageSelection.appLanguageCode(preferredLocalizations: ["pt-BR", "en"]) == "pt")
        #expect(LanguageSelection.appLanguageCode(preferredLocalizations: ["tr"]) == "tr")
        #expect(LanguageSelection.appLanguageCode(preferredLocalizations: []) == "en")
    }
}

@MainActor
struct AppEnvironmentIsolationTests {
    @Test func testHostNeverUsesTheRealAppGroup() throws {
        let env = AppEnvironment.make()
        let tmp = FileManager.default.temporaryDirectory.standardizedFileURL.path
        let inbox = try #require(env.inbox)
        #expect(inbox.directory.standardizedFileURL.path.hasPrefix(tmp))
        #expect(try #require(env.snapshotDirectory).standardizedFileURL.path.hasPrefix(tmp))
        if let group = AppGroup.containerURL?.standardizedFileURL.path {
            #expect(!inbox.directory.standardizedFileURL.path.hasPrefix(group))
        }
    }
}

struct EntitlementRound2Tests {
    @Test func malformedOrUnversionedSnapshotIsFree() {
        let d = makeDefaults()
        d.set(Data("junk".utf8), forKey: AppGroup.Key.entitlement)
        #expect(EntitlementSnapshot.read(from: d) == .free)
        d.set(Data(#"{"version":99,"isActive":true}"#.utf8), forKey: AppGroup.Key.entitlement)
        #expect(EntitlementSnapshot.read(from: d) == .free)
        // Active without expiration written as one value stays non-expiring, but only when written whole.
        EntitlementSnapshot(isActive: true, expiration: nil).write(to: d)
        #expect(EntitlementSnapshot.read(from: d).isPro())
    }

    @Test func pendingNeverBlocksANewAttempt() {
        typealias S = EntitlementStore
        #expect(S.canStartPurchase(.pending))
        #expect(S.canStartPurchase(.idle))
        #expect(!S.canStartPurchase(.purchasing))
    }

    @Test func approvalClearsPendingRejectionKeepsTheNote() {
        typealias S = EntitlementStore
        #expect(S.purchaseStateAfterReconcile(.pending, isPro: true) == .idle)
        #expect(S.purchaseStateAfterReconcile(.pending, isPro: false) == .pending)
        #expect(S.purchaseStateAfterReconcile(.failed("x"), isPro: true) == .failed("x"))
    }

    @Test func onlyFreeTrialModeIsCalledAFreeTrial() {
        typealias S = EntitlementStore
        #expect(S.isFreeTrial(eligible: true, mode: .freeTrial))
        #expect(!S.isFreeTrial(eligible: true, mode: .payAsYouGo))
        #expect(!S.isFreeTrial(eligible: true, mode: .payUpFront))
        #expect(!S.isFreeTrial(eligible: false, mode: .freeTrial))
        #expect(!S.isFreeTrial(eligible: true, mode: nil))
    }

    @Test func transientFailureWinsWhenEveryToneFailed() {
        #expect(ReplyError.dominant(of: [.guardrail, .rateLimited]) == .rateLimited)
        #expect(ReplyError.dominant(of: [.guardrail, .invalidOutput]) == .guardrail)
        #expect(ReplyError.dominant(of: []) == nil)
    }
}

@MainActor
struct SerialReconcilerTests {
    @Test func neverOverlapsAndRerunsOnceForRequestsDuringARun() async throws {
        let r = SerialReconciler()
        var running = 0, maxRunning = 0, runs = 0
        let work: @MainActor () async -> Void = {
            running += 1; maxRunning = max(maxRunning, running); runs += 1
            try? await Task.sleep(for: .milliseconds(80))
            running -= 1
        }
        let first = Task { await r.run(work) }
        try await Task.sleep(for: .milliseconds(20))
        let second = Task { await r.run(work) }
        let third = Task { await r.run(work) }
        await first.value; await second.value; await third.value
        #expect(maxRunning == 1)
        #expect(runs == 2) // the in-flight run plus one rerun that covers both late requests
        await r.run(work)
        #expect(runs == 3)
    }
}

struct DraftOwnershipTests {
    @Test func clearingWhileGeneratingDefersTheDiscardAndDetachesTheEditor() {
        let a = UUID()
        var o = DraftOwnership()
        o.apply(a)
        #expect(o.editorCleared(generating: true) == nil)
        #expect(o.applied == nil)
        // Generation fails: the deferred discard is applied; unrelated text can no longer own the draft.
        #expect(o.generationEnded(submitted: a, saved: false) == [a])
        #expect(o.generationEnded(submitted: nil, saved: true).isEmpty)
    }

    @Test func clearingWhenIdleDiscardsAtOnceAndSuccessRemovesTheSubmittedDraft() {
        let a = UUID(), b = UUID()
        var o = DraftOwnership()
        o.apply(a)
        #expect(o.editorCleared(generating: false) == a)
        o.apply(b)
        #expect(o.generationEnded(submitted: b, saved: true) == [b])
        #expect(o.applied == nil)
        o.apply(a)
        #expect(o.generationEnded(submitted: a, saved: false).isEmpty)
        #expect(o.applied == a)
    }
}

struct StoreFailureTests {
    @Test func networkErrors() {
        #expect(StoreFailure(URLError(.notConnectedToInternet)) == .network)
        #expect(StoreFailure(URLError(.timedOut)) == .network)
        #expect(StoreFailure(StoreKitError.networkError(URLError(.networkConnectionLost))) == .network)
    }
    @Test func unavailableErrors() {
        #expect(StoreFailure(Product.PurchaseError.purchaseNotAllowed) == .unavailable)
        #expect(StoreFailure(Product.PurchaseError.productUnavailable) == .unavailable)
        #expect(StoreFailure(StoreKitError.notAvailableInStorefront) == .unavailable)
    }
    @Test func everythingElseIsOther() {
        #expect(StoreFailure(StoreKitError.unknown) == .other)
        #expect(StoreFailure(CocoaError(.fileNoSuchFile)) == .other)
    }
    @Test func messageNeverLeaksSystemText() {
        let e = URLError(.notConnectedToInternet)
        #expect(StoreFailure(e).message != e.localizedDescription)
        #expect(Set([StoreFailure.network, .unavailable, .other].map(\.message)).count == 3)
    }
}

@MainActor
struct RecoveryIsolationTests {
    @Test func isolatedEnvironmentHasNoRecoveryRoot() {
        #expect(AppEnvironment.make().recoveryRoot == nil)
    }
}
