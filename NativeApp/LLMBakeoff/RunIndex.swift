import Foundation
import SwiftData

@Model
final class RunIndexRecord {
    @Attribute(.unique) var runID: String
    var directoryPath: String
    var startedAt: Date
    var state: String
    var questionCount: Int

    init(runID: String, directoryPath: String, startedAt: Date, state: String, questionCount: Int) {
        self.runID = runID
        self.directoryPath = directoryPath
        self.startedAt = startedAt
        self.state = state
        self.questionCount = questionCount
    }
}

@Model
final class ResponseCacheEntry {
    @Attribute(.unique) var key: String
    var payload: Data
    var savedAt: Date

    init(key: String, payload: Data, savedAt: Date = .now) {
        self.key = key
        self.payload = payload
        self.savedAt = savedAt
    }
}

enum RunIndexSchemaV1: VersionedSchema {
    static let versionIdentifier = Schema.Version(1, 0, 0)
    static var models: [any PersistentModel.Type] { [RunIndexRecord.self, ResponseCacheEntry.self] }
}

enum RunIndexMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [RunIndexSchemaV1.self] }
    static var stages: [MigrationStage] { [] }
}
