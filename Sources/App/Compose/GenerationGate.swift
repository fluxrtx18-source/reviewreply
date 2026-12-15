import Foundation
import Observation

/// One in-process gate for every free-reply generation (Compose and History regenerate), so the quota check
/// and the success record cannot interleave across two `ReplyFlow`s.
// shortcut: GenerationGate (app) and ShareFlow (extension) share no cross-process lock; the app/extension race can at worst grant one extra free reply. Accepted risk, upgrade only if it shows up in practice.
@MainActor @Observable
final class GenerationGate {
    private(set) var isBusy = false

    /// Returns false when another generation is running.
    func enter() -> Bool {
        guard !isBusy else { return false }
        isBusy = true
        return true
    }

    func leave() { isBusy = false }
}
