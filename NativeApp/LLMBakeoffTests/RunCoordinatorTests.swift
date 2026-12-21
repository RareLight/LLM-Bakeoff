import Foundation
import Testing
import SwiftData
@testable import BenchmarkCore

actor FixtureClient: CompletionClient {
    var calls = 0
    var lastSystemPrompt: String?
    func complete(model: String, messages: [ChatMessage], parameters: [String: JSONValue],
                  isUnsloth: Bool, purpose: CompletionPurpose) async throws -> CompletionResult {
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
                  isUnsloth: Bool, purpose: CompletionPurpose) async throws -> CompletionResult {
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
                  isUnsloth: Bool, purpose: CompletionPurpose) async throws -> CompletionResult {
        if messages.last?.text != "Reply with OK." { try await Task.sleep(for: .seconds(3)) }
        return CompletionResult()
    }
}

private struct EmptyTruncatedClient: CompletionClient {
    func complete(model: String, messages: [ChatMessage], parameters: [String: JSONValue],
                  isUnsloth: Bool, purpose: CompletionPurpose) async throws -> CompletionResult {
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
        try await coordinator.execute(directory: dir, store: store, client: InterruptedClient(), defaults: defaults) { event in
            if case .started(_, _, 2, _) = event {
                #expect((try? store.loadResponses(in: dir).count) == 1)
                #expect((try? FileManager.default.contentsOfDirectory(atPath: dir.appending(path: "by_question").path)) == [])
            }
        }
    }
    let (manifest, restored) = try store.loadSnapshot(in: dir)
    #expect(manifest.state == "interrupted")
    #expect(restored.questions == questions.questions)
    #expect(try store.loadResponses(in: dir).count == 1)
    let folder = dir.appending(path: "by_question")
    let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
    #expect(files.count == 1)
    let partial = try String(contentsOf: #require(files.first), encoding: .utf8)
    #expect(partial.contains("A response saved before an interruption"))
    // Simulate a crash that left no derived summaries.
    try FileManager.default.removeItem(at: folder)
    let client = FixtureClient()
    try await coordinator.execute(directory: dir, store: store, client: client, defaults: defaults) { _ in }
    #expect(await client.calls == 1)
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 2)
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

private actor LimitedContextClient: CompletionClient {
    private(set) var steps: [String] = []
    private(set) var requests: [[String: JSONValue]] = []

    func loadedContext(model: String, isUnsloth: Bool) async -> Int? {
        steps.append("context")
        return 256
    }

    func complete(model: String, messages: [ChatMessage], parameters: [String: JSONValue],
                  isUnsloth: Bool, purpose: CompletionPurpose) async throws -> CompletionResult {
        let warmup = messages.count == 1
        steps.append(warmup ? "warmup" : "answer")
        requests.append(parameters)
        var result = CompletionResult()
        result.finishReason = "length"
        result.usage = StreamUsage(promptTokens: 190, completionTokens: 66)
        return result
    }
}

@Test func tinyContextWarnsBeforeQuestionsAndRepeatedCutoffsPersist() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = RunStore(root: root)
    let source = QuestionSelectionProvenance(mode: "sampled", sourceNames: [], requestedCount: 3,
        categoryAllocation: ["c0": 3], samplingSeed: nil, samplingVersion: nil)
    let model = RunModel(id: "fixture", safeID: "fixture", queried: false, provider: "unsloth",
                         generationParameters: ["enable_thinking": .bool(false)])
    let dir = try store.create(questions: makeSet(sizes: [3]), models: [model], maxTokens: 0, provenance: source)
    let client = LimitedContextClient()
    let defaults: GenerationDefaults = try decodeFixture("generation-defaults")
    try await RunCoordinator().execute(directory: dir, store: store, client: client, defaults: defaults) { event in
        if case .started(_, _, 1, _) = event {
            let saved = try? store.loadManifest(in: dir).models.first
            #expect(saved?.truncationWarning?.contains("256") == true)
        }
    }
    #expect(await client.steps == ["warmup", "context", "answer", "answer", "answer"])
    let requests = await client.requests
    #expect(requests.first?["max_tokens"] == nil)
    #expect(requests.dropFirst().allSatisfy { $0["max_tokens"] == nil })
    let saved = try store.loadManifest(in: dir)
    #expect(saved.models.first?.loadedContextTokens == 256)
    #expect(saved.models.first?.truncationWarning?.contains("Three answers") == true)
    let responses = try store.loadResponses(in: dir)
    #expect(PerformanceSummary(responses: responses, maxTokens: 0).truncated == 3)
    #expect(responses.allSatisfy { $0.completionTokens == 66 && $0.finishReason == "length" })
}

@Test func truncationStreakResetsAndDistinguishesOutputLimitFromContext() {
    func answer(_ reason: String, _ count: Int?) -> StoredResponse {
        StoredResponse(questionID: "q", modelID: "m", text: "Partial", finishReason: reason,
                       elapsedSeconds: nil, firstOutputSeconds: nil, promptTokens: 180,
                       completionTokens: count, outputTokens: count, error: nil, cached: false)
    }
    var monitor = TruncationMonitor(limit: 8192)
    #expect(monitor.preflight(context: nil) == nil)
    #expect(monitor.preflight(context: 16384) == nil)
    #expect(monitor.preflight(context: 8192) != nil)
    for count in [74, 75] { #expect(monitor.observe(answer("length", count)) == nil) }
    #expect(monitor.observe(answer("stop", 74)) == nil)
    for count in [74, 75] { #expect(monitor.observe(answer("length", count)) == nil) }
    #expect(monitor.observe(answer("length", 76))?.contains("256 total tokens") == true)
    #expect(monitor.observe(answer("length", 76)) == nil)
    for count in [8192, nil] as [Int?] {
        var next = TruncationMonitor(limit: 8192)
        for _ in 0..<2 { #expect(next.observe(answer("length", count)) == nil) }
        let warning = next.observe(answer("length", count))
        #expect(warning?.contains(count == nil ? "were truncated" : "response limit") == true)
    }
}

private actor ContextClient: CompletionClient {
    let refusals: Int
    let error: RuntimeError
    private(set) var sizes: [Int] = []
    private(set) var queries: [String] = []
    private(set) var unloaded: [String] = []

    init(refusals: Int, error: RuntimeError = .server(400, "A context of this size does not fit in this Mac's unified memory.")) {
        self.refusals = refusals
        self.error = error
    }

    func load(model: String, context: Int, isUnsloth: Bool, vision: Bool) async throws -> ModelLoad {
        sizes.append(context)
        if sizes.count <= refusals { throw error }
        return ModelLoad(queryID: "instance-1", context: context, isUnsloth: isUnsloth)
    }

    func unload(instance: String, isUnsloth: Bool) async throws { unloaded.append(instance) }

    func complete(model: String, messages: [ChatMessage], parameters: [String: JSONValue],
                  isUnsloth: Bool, purpose: CompletionPurpose) async throws -> CompletionResult {
        queries.append(model)
        #expect(parameters["max_tokens"] == nil)
        #expect(purpose == (messages.count == 1 ? .warmup : .question(outputLimit: 8192, timeoutSeconds: 600)))
        #expect(parameters["context_length"] == nil)
        return CompletionResult(content: String(repeating: "Answer ", count: 12), model: model,
                                finishReason: "stop", identityVerified: true)
    }
}

@Test(arguments: [0, 1, 2, 3, 4])
func contextRetriesOnlyMemoryFailuresAndNeverFallsBackToProviderDefaults(refusals: Int) async throws {
    let store = RunStore(root: URL.temporaryDirectory.appending(path: UUID().uuidString))
    defer { try? FileManager.default.removeItem(at: store.root) }
    let model = RunModel(id: "fixture", safeID: "fixture", queried: false, provider: "lm-studio",
                         generationParameters: ["max_tokens": .number(8192)])
    let source = QuestionSelectionProvenance(mode: "sampled", sourceNames: [], requestedCount: 2,
        categoryAllocation: ["c0": 2], samplingSeed: nil, samplingVersion: nil)
    let directory = try store.create(questions: makeSet(sizes: [2]), models: [model], maxTokens: 8192,
                                     provenance: source, contextTokens: 32_768)
    let client = refusals == 4 ? ContextClient(refusals: 4, error: .http(401)) : ContextClient(refusals: refusals)
    let defaults: GenerationDefaults = try decodeFixture("generation-defaults")
    try await RunCoordinator().execute(directory: directory, store: store, client: client, defaults: defaults) { _ in }
    let expected = Array([32_768, 24_576, 16_384].prefix(refusals == 4 ? 1 : refusals + 1))
    #expect(await client.sizes == expected)
    let saved = try store.loadManifest(in: directory)
    #expect(saved.requestedContextTokens == 32_768)
    #expect(saved.models.first?.attemptedContextTokens == expected)
    let responses = try store.loadResponses(in: directory)
    #expect(responses.count == 2)
    if refusals < 3 {
        #expect(saved.models.first?.loadedContextTokens == expected.last)
        #expect(await client.queries == Array(repeating: "instance-1", count: 3))
        #expect(await client.unloaded == ["instance-1"])
        #expect(responses.allSatisfy { $0.error == nil })
    } else {
        #expect(saved.models.first?.warmupError != nil)
        #expect(await client.queries.isEmpty)
        #expect(responses.allSatisfy { $0.error != nil })
    }
}

@Test func contextOverridesDoNotReuseDefaultOrReducedWindowAnswers() async throws {
    let store = RunStore(root: URL.temporaryDirectory.appending(path: UUID().uuidString))
    defer { try? FileManager.default.removeItem(at: store.root) }
    let model = RunModel(id: "fixture", safeID: "fixture", queried: false, provider: "unsloth",
                         generationParameters: ["max_tokens": .number(8192)], artifactFingerprint: "verified")
    let source = QuestionSelectionProvenance(mode: "sampled", sourceNames: [], requestedCount: 1,
        categoryAllocation: ["c0": 1], samplingSeed: nil, samplingVersion: nil)
    let defaults: GenerationDefaults = try decodeFixture("generation-defaults")
    let cache = try ResponseCache.open(in: nil)
    func run(context: Int?, refusals: Int) async throws -> Bool {
        let directory = try store.create(questions: makeSet(sizes: [1]), models: [model], maxTokens: 8192,
                                         provenance: source, contextTokens: context)
        let client = ContextClient(refusals: refusals)
        try await RunCoordinator().execute(directory: directory, store: store, client: client,
                                           defaults: defaults, cache: cache) { _ in }
        return try #require(store.loadResponses(in: directory).first).cached
    }
    #expect(try await !run(context: nil, refusals: 0))
    #expect(try await !run(context: 16_384, refusals: 2))
    #expect(try await !run(context: 16_384, refusals: 0))
    #expect(try await run(context: 16_384, refusals: 0))
    #expect(try await !run(context: 32_768, refusals: 0))
}

@Test(arguments: [RuntimeError.http(409), .server(409, "Unsloth is no longer idle.")])
func loadConflictInterruptsOnceWithoutRecordingSkippedQuestionsAsErrors(conflict: RuntimeError) async throws {
    let store = RunStore(root: URL.temporaryDirectory.appending(path: UUID().uuidString))
    defer { try? FileManager.default.removeItem(at: store.root) }
    let models = ["one", "two"].map { RunModel(id: $0, safeID: $0, queried: false, provider: "unsloth") }
    let source = QuestionSelectionProvenance(mode: "sampled", sourceNames: [], requestedCount: 2,
        categoryAllocation: ["c0": 2], samplingSeed: nil, samplingVersion: nil)
    let dir = try store.create(questions: makeSet(sizes: [2]), models: models, maxTokens: 8192,
                               provenance: source, contextTokens: 65_536)
    let client = ContextClient(refusals: 2, error: conflict)
    let defaults: GenerationDefaults = try decodeFixture("generation-defaults")
    await #expect(throws: CatalogError.self) {
        try await RunCoordinator().execute(directory: dir, store: store, client: client, defaults: defaults) { _ in }
    }
    #expect(await client.sizes == [65_536])
    #expect(await client.queries.isEmpty)
    #expect(try store.loadResponses(in: dir).isEmpty)
    #expect(try store.loadManifest(in: dir).state == "interrupted")
}

@Test func savedExactLimitStopIsACutoffOnlyWhenLimited() {
    let saved = StoredResponse(questionID: "q", modelID: "m", text: String(repeating: " hello", count: 512),
        finishReason: "stop", elapsedSeconds: 20, firstOutputSeconds: 12, promptTokens: 190,
        completionTokens: 1024, outputTokens: 512, error: nil, cached: true, outputTokenizer: AnswerTokenizer.name)
    #expect(ResponseEligibility.classify(saved, validation: nil, maxTokens: 512) == .cutoff)
    #expect(ResponseEligibility.classify(saved, validation: nil, maxTokens: 0) == .usable)
}

@Test func reasoningCannotTriggerVisibleCutoffWarningsOrDisqualifyACompletedAnswer() {
    var monitor = TruncationMonitor(limit: 512)
    let stopped = StoredResponse(questionID: "q", modelID: "m", text: String(repeating: "word ", count: 511),
        finishReason: "stop", elapsedSeconds: 20, firstOutputSeconds: 12, promptTokens: 190,
        completionTokens: 16_384, outputTokens: 511, error: nil, cached: false, outputTokenizer: AnswerTokenizer.name)
    #expect(ResponseEligibility.classify(stopped, validation: nil, maxTokens: 512) == .usable)
    let cutoff = StoredResponse(questionID: "q", modelID: "m", text: "", finishReason: "length",
        elapsedSeconds: 20, firstOutputSeconds: nil, promptTokens: 190, completionTokens: 16_384,
        outputTokens: 0, error: nil, cached: false, outputTokenizer: AnswerTokenizer.name)
    for _ in 0..<2 { #expect(monitor.observe(cutoff) == nil) }
    #expect(monitor.observe(cutoff)?.contains("context") == true)
}

@MainActor @Test func markdownFailurePreservesCompletedResponses() async throws {
    let store = RunStore(root: URL.temporaryDirectory.appending(path: UUID().uuidString))
    defer { try? FileManager.default.removeItem(at: store.root) }
    let directory = try store.create(questions: makeSet(sizes: [2]),
        models: [RunModel(id: "m", safeID: "m", queried: false)], maxTokens: 512,
        provenance: QuestionSelectionProvenance(mode: "imported", sourceNames: [], requestedCount: 2,
                                                categoryAllocation: ["c0": 2], samplingSeed: nil, samplingVersion: nil))
    let folder = directory.appending(path: "by_question")
    try FileManager.default.removeItem(at: folder)
    try Data("occupied".utf8).write(to: folder)
    let defaults: GenerationDefaults = try decodeFixture("generation-defaults")
    actor ConfirmationBox {
        var message: String?
        func record(_ value: String) { message = value }
    }
    let warning = ConfirmationBox()
    try await RunCoordinator().execute(directory: directory, store: store, client: FixtureClient(), defaults: defaults) { event in
        if case let .markdownWarning(message) = event {
            #expect((try? store.loadManifest(in: directory).state) == "running")
            await warning.record(message)
        }
    }
    #expect(await warning.message?.contains("by_question") == true)
    #expect(try store.loadManifest(in: directory).state == "inference_complete")
    #expect(try store.loadResponses(in: directory).count == 2)
    #expect(try String(contentsOf: folder, encoding: .utf8) == "occupied")
    let reopened = RunViewModel(inMemory: true)
    try await reopened.open(directory: directory)
    #expect(!reopened.canResume)
    let manifest = try Data(contentsOf: directory.appending(path: "manifest.json"))
    await reopened.rebuildMarkdown()
    #expect(reopened.markdownWarning != nil && !reopened.isBusy)
    try FileManager.default.removeItem(at: folder)
    let lock = try RunLock(directory: directory)
    await reopened.rebuildMarkdown()
    lock.unlock()
    #expect(reopened.markdownWarning != nil && !FileManager.default.fileExists(atPath: folder.path))
    await reopened.rebuildMarkdown()
    #expect(reopened.markdownWarning == nil && !reopened.isBusy)
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 2)
    #expect(try Data(contentsOf: directory.appending(path: "manifest.json")) == manifest)
}
