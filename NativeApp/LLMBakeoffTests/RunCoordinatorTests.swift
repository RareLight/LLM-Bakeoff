import Foundation
import Testing
import SwiftData
@testable import BenchmarkCore

actor FixtureClient: CompletionClient {
    var calls = 0
    var lastSystemPrompt: String?
    func complete(model: String, messages: [ChatMessage], parameters: [String: JSONValue],
                  isUnsloth: Bool) async throws -> CompletionResult {
        if messages.last?.text != "Reply with OK." {
            calls += 1
            lastSystemPrompt = messages.first(where: { $0.role == "system" })?.text
        }
        var result = CompletionResult()
        result.model = model
        result.content = "<think>hidden</think>This answer contains sufficient detail for the scoring pipeline to evaluate it."
        result.finishReason = "stop"
        result.elapsedSeconds = 1.25
        result.firstOutputSeconds = 0.25
        return result
    }
}

@Test func coordinatorUsesSavedSystemPromptsAfterDefaultsChange() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let questions = try makeSet(sizes: [1])
    let provenance = QuestionSelectionProvenance(mode: "imported", sourceNames: ["fixture"],
        requestedCount: 1, categoryAllocation: ["c0": 1], samplingSeed: nil, samplingVersion: nil)
    let store = RunStore(root: root)
    let dir = try store.create(questions: questions,
        models: [RunModel(id: "model", safeID: "model", queried: false)], maxTokens: 100,
        provenance: provenance, systemPrompts: ["general_system_prompt": "Original prompt"])
    let defaults: GenerationDefaults = try decodeFixture("generation-defaults")
    let client = FixtureClient()
    try await RunCoordinator().execute(directory: dir, store: store, client: client, defaults: defaults) { _ in }
    #expect(await client.lastSystemPrompt == "Original prompt")
}

private actor InterruptedClient: CompletionClient {
    var calls = 0
    func complete(model: String, messages: [ChatMessage], parameters: [String: JSONValue],
                  isUnsloth: Bool) async throws -> CompletionResult {
        if messages.last?.text == "Reply with OK." {
            var result = CompletionResult()
            result.model = model
            result.content = "OK"
            result.finishReason = "stop"
            return result
        }
        calls += 1
        if calls == 2 { throw CancellationError() }
        var result = CompletionResult()
        result.model = model
        result.content = "A response saved before an interruption and available for resuming the test."
        result.finishReason = "stop"
        return result
    }
}

private struct SlowClient: CompletionClient {
    func complete(model: String, messages: [ChatMessage], parameters: [String: JSONValue],
                  isUnsloth: Bool) async throws -> CompletionResult {
        if messages.last?.text != "Reply with OK." { try await Task.sleep(for: .seconds(3)) }
        return CompletionResult()
    }
}

private struct EmptyTruncatedClient: CompletionClient {
    func complete(model: String, messages: [ChatMessage], parameters: [String: JSONValue],
                  isUnsloth: Bool) async throws -> CompletionResult {
        var result = CompletionResult()
        result.finishReason = "length"
        return result
    }
}

@Test func emptyTruncatedResponseExplainsTokenLimit() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let questions = try makeSet(sizes: [1])
    let provenance = QuestionSelectionProvenance(mode: "imported", sourceNames: ["fixture"],
        requestedCount: 1, categoryAllocation: ["c0": 1], samplingSeed: nil, samplingVersion: nil)
    let store = RunStore(root: root)
    let dir = try store.create(questions: questions,
        models: [RunModel(id: "model", safeID: "model", queried: false)], maxTokens: 100, provenance: provenance)
    let defaults: GenerationDefaults = try decodeFixture("generation-defaults")
    try await RunCoordinator().execute(directory: dir, store: store, client: EmptyTruncatedClient(), defaults: defaults) { _ in }
    #expect(try store.loadResponses(in: dir).first?.error?.contains("token limit") == true)
}

@Test func coordinatorPersistsAndResumesWithoutRepeatingCompletedWork() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let questions = try makeSet(sizes: [2])
    let model = RunModel(id: "fixture/model", safeID: "fixture_model", queried: false)
    let provenance = QuestionSelectionProvenance(mode: "imported", sourceNames: ["fixture"],
        requestedCount: 2, categoryAllocation: ["c0": 2], samplingSeed: nil, samplingVersion: nil)
    let store = RunStore(root: root)
    let dir = try store.create(questions: questions, models: [model], maxTokens: 100, provenance: provenance)
    let defaults: GenerationDefaults = try decodeFixture("generation-defaults")
    let client = FixtureClient()
    let coordinator = RunCoordinator()
    try await coordinator.execute(directory: dir, store: store, client: client, defaults: defaults) { _ in }
    try await coordinator.execute(directory: dir, store: store, client: client, defaults: defaults) { _ in }
    #expect(await client.calls == 2)
    let (manifest, _) = try store.loadSnapshot(in: dir)
    #expect(manifest.state == "inference_complete")
    let responses = try store.loadResponses(in: dir)
    #expect(responses.count == 2)
    #expect(responses.allSatisfy { !$0.text.contains("hidden") && $0.firstOutputSeconds == nil })
}

@Test func interruptedRunRetainsResponsesAndSnapshot() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let questions = try makeSet(sizes: [2])
    let model = RunModel(id: "fixture/model", safeID: "fixture_model", queried: false)
    let provenance = QuestionSelectionProvenance(mode: "imported", sourceNames: ["fixture"],
        requestedCount: 2, categoryAllocation: ["c0": 2], samplingSeed: nil, samplingVersion: nil)
    let store = RunStore(root: root)
    let dir = try store.create(questions: questions, models: [model], maxTokens: 100, provenance: provenance)
    let defaults: GenerationDefaults = try decodeFixture("generation-defaults")
    let coordinator = RunCoordinator()
    await #expect(throws: CancellationError.self) {
        try await coordinator.execute(directory: dir, store: store, client: InterruptedClient(), defaults: defaults) { _ in }
    }
    let (manifest, restored) = try store.loadSnapshot(in: dir)
    #expect(manifest.state == "interrupted")
    #expect(restored.questions == questions.questions)
    #expect(try store.loadResponses(in: dir).count == 1)
    let client = FixtureClient()
    try await coordinator.execute(directory: dir, store: store, client: client, defaults: defaults) { _ in }
    #expect(await client.calls == 1)
}

@Test(.timeLimit(.minutes(1))) func coordinatorRecordsQuestionTimeout() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let questions = try makeSet(sizes: [1])
    let provenance = QuestionSelectionProvenance(mode: "imported", sourceNames: ["fixture"],
        requestedCount: 1, categoryAllocation: ["c0": 1], samplingSeed: nil, samplingVersion: nil)
    let store = RunStore(root: root)
    let dir = try store.create(questions: questions,
        models: [RunModel(id: "model", safeID: "model", queried: false)],
        maxTokens: 100, provenance: provenance, timeoutSeconds: 1)
    let defaults: GenerationDefaults = try decodeFixture("generation-defaults")
    try await RunCoordinator().execute(directory: dir, store: store, client: SlowClient(), defaults: defaults) { _ in }
    #expect(try store.loadResponses(in: dir).first?.finishReason == "timeout")
}

private actor ResponseEvents {
    private var index: [ResponseKey: StoredResponse] = [:]
    private(set) var count = 0

    func handle(_ event: RunEvent) {
        if case .saved(let response) = event {
            index[response.key] = response
            count += 1
        }
    }

    func texts() -> [ResponseKey: String] { index.mapValues(\.text) }
}

@Test func responseEventsCanReconstructLargeRunWithoutReadingPerCompletion() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let set = try makeSet(sizes: [250, 250])
    let models = ["a", "b"].map { RunModel(id: $0, safeID: $0, queried: false) }
    let source = QuestionSelectionProvenance(mode: "sampled", sourceNames: [], requestedCount: 500,
        categoryAllocation: ["c0": 250, "c1": 250], samplingSeed: nil, samplingVersion: nil)
    let store = RunStore(root: root)
    let run = try store.create(questions: set, models: models, maxTokens: 1_000, provenance: source)
    let defaults = GenerationDefaults(systemPrompts: [:], generation: [:], modelOverrides: [])
    let events = ResponseEvents()
    try await RunCoordinator().execute(directory: run, store: store, client: FixtureClient(), defaults: defaults) {
        await events.handle($0)
    }
    #expect(await events.count == 1_000)
    let disk = try RunStore.indexedResponses(store.loadResponses(in: run)).mapValues(\.text)
    #expect(await events.texts() == disk)
}
