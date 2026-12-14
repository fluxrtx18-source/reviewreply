import SwiftData

// MARK: - Schema V1
// Increment this version and add a MigrationStage every time a model changes.
// Never edit an existing VersionedSchema — always add a new one.

enum SchemaV1: VersionedSchema {
    static let versionIdentifier = Schema.Version(1, 0, 0)
    static var models: [any PersistentModel.Type] {
        [ReviewSession.self, SavedResponse.self, ToneConfig.self]
    }
}

// MARK: - Migration Plan

enum AppMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [SchemaV1.self] }
    /// Add lightweight or custom MigrationStage values here when V2 is introduced.
    static var stages: [MigrationStage] { [] }
}
