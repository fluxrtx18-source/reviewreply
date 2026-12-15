import Foundation

/// Which inbox draft the Compose editor currently owns, independent of whether a generation is running.
/// Clearing the editor during a generation defers the discard to the end of that generation, and the
/// editor never keeps an id after it was cleared, so unrelated text can never delete someone else's draft.
struct DraftOwnership: Equatable {
    private(set) var applied: UUID?
    private(set) var deferredDiscard: UUID?

    mutating func apply(_ id: UUID) { applied = id }

    /// The editor became empty. Returns a draft file to remove right now.
    mutating func editorCleared(generating: Bool) -> UUID? {
        guard let id = applied else { return nil }
        applied = nil
        if generating { deferredDiscard = id; return nil }
        return id
    }

    /// A generation ended. `submitted` is the draft owned when it started; `saved` says the review was persisted.
    /// Returns the draft files to remove.
    mutating func generationEnded(submitted: UUID?, saved: Bool) -> [UUID] {
        var remove: [UUID] = []
        if saved, let submitted { remove.append(submitted); if applied == submitted { applied = nil } }
        if let deferred = deferredDiscard {
            if !remove.contains(deferred) { remove.append(deferred) }
            deferredDiscard = nil
        }
        return remove
    }
}
