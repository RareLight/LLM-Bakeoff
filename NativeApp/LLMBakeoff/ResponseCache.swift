import CryptoKit
import Foundation
import SwiftData

private struct CacheIdentity: Encodable {
    let provider: String
    let model: String
    let question: [String: JSONValue]
    let systemPrompt: String
    let parameters: [String: JSONValue]
    let processingVersion = ThinkingFilter.version
}

@ModelActor
actor ResponseCache {
    static func open(in folder: AppDataFolder?) throws -> ResponseCache {
        let schema = Schema(versionedSchema: RunIndexSchemaV1.self)
        let config: ModelConfiguration
        if let folder {
            try folder.checkAccess()
            config = ModelConfiguration(schema: schema, url: folder.cache, cloudKitDatabase: .none)
        } else {
            config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        }
        let container = try ModelContainer(for: schema, migrationPlan: RunIndexMigrationPlan.self, configurations: [config])
        return ResponseCache(modelContainer: container)
    }

    func key(provider: String, model: String, question: Question, systemPrompt: String,
             parameters: [String: JSONValue]) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let identity = CacheIdentity(provider: provider, model: model, question: question.identityFields,
                                     systemPrompt: systemPrompt, parameters: parameters)
        return SHA256.hash(data: try encoder.encode(identity)).map { String(format: "%02x", $0) }.joined()
    }

    func lookup(_ key: String, validation: [String: JSONValue]? = nil, maxTokens: Int = 0) throws -> StoredResponse? {
        let descriptor = FetchDescriptor<ResponseCacheEntry>(predicate: #Predicate { $0.key == key })
        guard let entry = try modelContext.fetch(descriptor).first else { return nil }
        let response = try JSONDecoder().decode(StoredResponse.self, from: entry.payload)
        return ResponseEligibility.classify(response, validation: validation, maxTokens: maxTokens) == .usable ? response : nil
    }

    func save(_ response: StoredResponse, key: String, validation: [String: JSONValue]? = nil, maxTokens: Int = 0) throws {
        guard ResponseEligibility.classify(response, validation: validation, maxTokens: maxTokens) == .usable else { return }
        let payload = try JSONEncoder().encode(response)
        let descriptor = FetchDescriptor<ResponseCacheEntry>(predicate: #Predicate { $0.key == key })
        if let existing = try modelContext.fetch(descriptor).first {
            existing.payload = payload
            existing.savedAt = .now
        } else {
            modelContext.insert(ResponseCacheEntry(key: key, payload: payload))
        }
        try modelContext.save()
    }
}
