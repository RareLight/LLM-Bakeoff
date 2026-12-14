import Foundation
import Testing
import SwiftData
@testable import BenchmarkCore

@Test @MainActor func responseCacheKeysSettingsAndRejectsIncompleteResponses() async throws {
    let schema = Schema([ResponseCacheEntry.self])
    let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
    let cache = ResponseCache(modelContainer: container)
    let input = try question("m1", "medical")
    let key = try await cache.key(provider: "unsloth", model: "repo/model:Q4", question: input,
        systemPrompt: "prompt", parameters: ["temperature": .number(0.7)])
    let other = try await cache.key(provider: "unsloth", model: "repo/model:Q4", question: input,
        systemPrompt: "prompt", parameters: ["temperature": .number(0.6)])
    #expect(key != other)
    let truncated = StoredResponse(questionID: "m1", modelID: "repo/model", text: String(repeating: "a", count: 60),
        finishReason: "length", elapsedSeconds: 1, firstOutputSeconds: 0.1,
        promptTokens: 2, completionTokens: 20, outputTokens: 20, error: nil, cached: false)
    try await cache.save(truncated, key: key)
    #expect(try await cache.lookup(key) == nil)
    let failure = StoredResponse(questionID: "m1", modelID: "repo/model",
        text: "ERROR: " + String(repeating: "server failure ", count: 8),
        finishReason: "stop", elapsedSeconds: 1, firstOutputSeconds: nil, promptTokens: nil,
        completionTokens: nil, outputTokens: nil, error: nil, cached: false)
    try await cache.save(failure, key: key)
    #expect(try await cache.lookup(key) == nil)
    let valid = StoredResponse(questionID: "m1", modelID: "repo/model", text: String(repeating: "a", count: 60),
        finishReason: "stop", elapsedSeconds: 1, firstOutputSeconds: 0.1,
        promptTokens: 2, completionTokens: 20, outputTokens: 20, error: nil, cached: false)
    try await cache.save(valid, key: key)
    #expect(try await cache.lookup(key)?.text == valid.text)
}

@Test @MainActor func verifiedModelCacheReusesResponsesAcrossRuns() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let questions = try makeSet(sizes: [2])
    let model = RunModel(id: "fixture/model", safeID: "fixture_model", queried: false,
                         provider: "unsloth", artifactFingerprint: "verified-blob")
    let provenance = QuestionSelectionProvenance(mode: "imported", sourceNames: ["fixture"],
        requestedCount: 2, categoryAllocation: ["c0": 2], samplingSeed: nil, samplingVersion: nil)
    let store = RunStore(root: root)
    let first = try store.create(questions: questions, models: [model], maxTokens: 100, provenance: provenance)
    let second = try store.create(questions: questions, models: [model], maxTokens: 100, provenance: provenance)
    let uncached = try store.create(questions: questions, models: [model], maxTokens: 100, provenance: provenance)
    let defaults: GenerationDefaults = try decodeFixture("generation-defaults")
    let schema = Schema([ResponseCacheEntry.self])
    let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
    let cache = ResponseCache(modelContainer: container)
    let client = FixtureClient()
    let runner = RunCoordinator()
    try await runner.execute(directory: uncached, store: store, client: client, defaults: defaults, cache: cache, reuseCache: false) { _ in }
    try await runner.execute(directory: first, store: store, client: client, defaults: defaults, cache: cache) { _ in }
    #expect(await client.calls == 4)
    try await runner.execute(directory: second, store: store, client: client, defaults: defaults, cache: cache) { _ in }
    #expect(await client.calls == 4)
    let reused = try store.loadResponses(in: second)
    #expect(reused.count == 2 && reused.allSatisfy(\.cached))
}

@Test func responseEligibilityUsesSavedValidationRules() {
    let validation: [String: JSONValue] = ["min_response_chars": .number(30), "cutoff_token_buffer": .number(10)]
    func response(_ text: String, finish: String = "stop", outputTokens: Int? = nil) -> StoredResponse {
        StoredResponse(questionID: "q", modelID: "m", text: text, finishReason: finish, elapsedSeconds: nil,
                       firstOutputSeconds: nil, promptTokens: nil, completionTokens: nil, outputTokens: outputTokens, error: nil, cached: false)
    }
    #expect(ResponseEligibility.skipReason(response(String(repeating: "x", count: 35)), validation: validation, maxTokens: 100) == nil)
    #expect(ResponseEligibility.skipReason(response(String(repeating: "x", count: 29)), validation: validation, maxTokens: 100) == "ERROR")
    #expect(ResponseEligibility.skipReason(response("", finish: "timeout"), validation: validation, maxTokens: 100) == "TIMEOUT")
    #expect(ResponseEligibility.skipReason(response(String(repeating: "x", count: 40), outputTokens: 90), validation: validation, maxTokens: 100) == "CUTOFF")
}

@Test func diskCacheIsIsolatedByAppDataFolder() async throws {
    let parent = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: parent) }
    let first = AppDataFolder(root: parent.appending(path: "One"))
    let second = AppDataFolder(root: parent.appending(path: "Two"))
    for folder in [first, second] {
        try FileManager.default.createDirectory(at: folder.root, withIntermediateDirectories: true)
    }
    let response = StoredResponse(questionID: "q", modelID: "m", text: String(repeating: "x", count: 60),
        finishReason: "stop", elapsedSeconds: 1, firstOutputSeconds: nil, promptTokens: nil,
        completionTokens: nil, outputTokens: nil, error: nil, cached: false)
    let original = try ResponseCache.open(in: first)
    try await original.save(response, key: "same-key")
    #expect(FileManager.default.fileExists(atPath: first.cache.path))
    #expect(!FileManager.default.fileExists(atPath: second.cache.path))
    let other = try ResponseCache.open(in: second)
    #expect(try await other.lookup("same-key") == nil)
    #expect(try await original.lookup("same-key")?.text == response.text)
}
