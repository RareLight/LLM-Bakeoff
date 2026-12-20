import Foundation
import os
import Testing
import SwiftData
@testable import BenchmarkCore

@Test func lmStudioModelMetadataExcludesEmbeddingModels() throws {
    let data = Data(#"{"data":[{"id":"nomic","type":"embeddings"},{"id":"vision-chat","type":"vlm"},{"id":"chat","type":"llm"},{"id":"text-embedding-legacy"}]}"#.utf8)
    let models = try JSONDecoder().decode(ModelList.self, from: data).data
    #expect(LocalRuntime.chatModels(models).map(\.id) == ["vision-chat", "chat"])
}

@Test func runtimeErrorReportsServerMessageAndRedactsToken() {
    let data = Data(#"{"error":{"message":"Failed to load model; token secret-value"}}"#.utf8)
    let error = LocalRuntime.responseError(status: 400, data: data, token: "secret-value")
    #expect(error.localizedDescription.contains("Failed to load model"))
    #expect(!error.localizedDescription.contains("secret-value"))
    #expect(error.localizedDescription.contains("[redacted]"))
    #expect(LocalRuntime.responseError(status: 500, data: Data(), token: nil).localizedDescription.contains("500"))
}

@Test func unslothMemoryFailuresKeepRedactedDetailsAndSummarizeTheAvailableRemedy() {
    let id = "unsloth-studio/org/model:Q4"
    let data = Data(#"{"detail":"Failed to load model: No context fits in this Mac's unified memory with this model. UNSLOTH_ALLOW_METAL_CTX_OVERCOMMIT=1 secret-value"}"#.utf8)
    let error = LocalRuntime.responseError(status: 500, data: data, token: "secret-value")
    let failure = ResponseFailure(modelID: id, detail: error.localizedDescription)
    #expect(error.isMemoryRefusal)
    #expect(failure.summary == "Unsloth needs more memory. Close other apps or use a smaller model.")
    #expect(failure.diagnostic.contains("HTTP 500"))
    #expect(failure.diagnostic.contains("[redacted]"))
    #expect(!failure.diagnostic.contains("secret-value"))
    let smaller = ResponseFailure(modelID: id, detail: "A context of 32,768 tokens does not fit in this Mac's unified memory. The largest that fits is 4,864 tokens.")
    #expect(smaller.summary?.contains("4,864") == true)
    #expect(ResponseFailure(modelID: id, detail: "Model not found").summary == nil)
    #expect(ResponseFailure(modelID: "lm-studio", detail: failure.detail).summary == nil)
}

@Test func generationDefaultsPreserveOverrideOrderAndPromptSelection() throws {
    let defaults: GenerationDefaults = try decodeFixture("generation-defaults")
    #expect(defaults.parameters(for: "qwen3.6-35b-a3b-optiq")["thinking"] == .bool(false))
    #expect(defaults.parameters(for: "qwen3.6-35b-a3b-optiq")["temperature"] == .number(0.6))
    #expect(defaults.parameters(for: "gemma-4")["temperature"] == .number(0.7))
    #expect(defaults.systemPrompt(for: try question("m1", "medical")).contains("knowledgeable"))
}

@Test(arguments: [
    ("<think>secret</think>Final answer", "Final answer"),
    ("<thinking>secret</thinking>Final answer", "Final answer"),
    ("<|channel>thought secret<channel|>Final answer", "Final answer"),
    ("<|think|>secret<|end|>Final answer", "Final answer"),
    ("Reasoning before close</think>\nFinal answer", "Final answer"),
    ("Ordinary answer", "Ordinary answer")
])
func thinkingFilterRemovesReasoning(input: String, expected: String) {
    #expect(ThinkingFilter.strip(input) == expected)
}

@Test func incompleteLongReasoningIsNeverStored() {
    let input = "Visible prefix\n<think>" + String(repeating: "reasoning", count: 1000)
    #expect(ThinkingFilter.strip(input) == "Visible prefix")
}

@Test func resumeRequiresTheConfiguredEndpoint() throws {
    let endpoint = try RuntimeEndpoint.trustedResume(saved: "HTTP://LOCALHOST:80/base/", configured: "http://localhost/base")
    #expect(endpoint.url.absoluteString == "http://localhost/base")
    for wrong in ["http://localhost:8888/base", "http://localhost/elsewhere", "https://localhost/base", "http://example.invalid/base",
                  "http://user:pass@localhost/base", "http://localhost/base?target=a", "http://localhost/base#fragment"] {
        #expect(throws: (any Error).self) {
            try RuntimeEndpoint.trustedResume(saved: wrong, configured: "http://localhost/base")
        }
    }
}

@Test func streamHidesUnterminatedReasoningAcrossParagraphsAndChunks() {
    var stream = ThinkingFilter.Stream()
    #expect(stream.append(" \n<thi") == " \n")
    #expect(stream.append("nk>hidden\n\nanother paragraph") == "")
    #expect(stream.append("</thi") == "")
    #expect(stream.append("nk>\nVisible answer") == "\nVisible answer")
    #expect(stream.append("<think>one\n\ntwo") == "")
    #expect(stream.finish() == "")
    #expect(ThinkingFilter.strip("<think>hidden\n\nstill hidden") == "")
}

@Test func validatesRequestedModelAndKeepsOnlyWireGenerationFields() throws {
    try LocalRuntime.validateModel("selected", requested: "selected", isUnsloth: false)
    try LocalRuntime.validateModel("org/repo", requested: "org/repo:Q4_K_M", isUnsloth: true)
    for wrong in ["other", "selected-other", ""] {
        #expect(throws: RuntimeError.self) {
            try LocalRuntime.validateModel(wrong, requested: "selected", isUnsloth: false)
        }
    }
    #expect(throws: RuntimeError.self) {
        try LocalRuntime.validateModel("org/repo:Q8", requested: "org/repo:Q4_K_M", isUnsloth: true)
    }
    let defaults: [String: JSONValue] = ["thinking": .bool(true), "thinking_inflation": .number(2),
        "max_tokens": .number(50), "temperature": .number(0.5)]
    let lm = LocalRuntime.effectiveParameters(defaults, isUnsloth: false)
    let unsloth = LocalRuntime.effectiveParameters(defaults, isUnsloth: true)
    #expect(lm == ["temperature": .number(0.5)])
    #expect(unsloth["enable_thinking"] == .bool(true))
    #expect(unsloth["thinking_inflation"] == nil)
}

@MainActor @Test func runOperationOwnershipSurvivesCompetingActions() throws {
    let run = RunViewModel(inMemory: true)
    let owner = try run.reserveOperation()
    #expect(!run.canStart && !run.canOpen && !run.canHandoff)
    #expect(throws: CatalogError.self) { try run.reserveOperation() }
    run.releaseOperation(UUID())
    #expect(run.operation == owner)
    run.releaseOperation(owner)
    #expect(run.canStart)
}

private final class StreamFixtureProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "bakeoff-fixture.invalid" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url,
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                             headerFields: ["Content-Type": "text/event-stream"]) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        if request.httpMethod == "GET" {
            let body: String
            switch url.path {
            case "/v1/models/org/gemma:Q4":
                body = #"{"id":"org/gemma:Q4","loaded":true,"quant":"Q4","context_length":256,"max_context_length":262144}"#
            case "/v1/models/org/gemma:Q8":
                body = #"{"id":"org/gemma:Q8","loaded":false,"context_length":65536}"#
            case "/api/v1/models":
                body = #"{"models":[{"key":"chat","max_context_length":131072,"loaded_instances":[{"id":"chat-1","config":{"context_length":16384}},{"id":"chat-2","config":{"context_length":4096}}]}]}"#
            default:
                body = "{}"
            }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        let chunks: [String]
        if url.path.hasPrefix("/waiting") {
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            let event = #"data: {"model":"benchmark","choices":[{"delta":{"reasoning_content":"Still thinking"}}]}"#
            client?.urlProtocol(self, didLoad: Data((event + "\n\n").utf8))
            // No visible answer or finish event. Stop Test or the timer must interrupt the read.
            return
        } else if url.path.hasPrefix("/exact-limit") {
            let answer = String(repeating: " hello", count: 512)
            if url.path.hasPrefix("/exact-limit/combined") {
                chunks = [
                    #"{"model":"benchmark","choices":[{"delta":{"content":"\#(answer)"},"finish_reason":"stop"}]}"#
                ]
            } else {
                chunks = [
                    #"{"model":"benchmark","choices":[{"delta":{"content":"\#(answer)"}}]}"#,
                    #"{"model":"benchmark","choices":[{"delta":{},"finish_reason":"stop"}]}"#
                ]
            }
        } else if url.path.hasPrefix("/budget") {
            guard request.timeoutInterval >= 1200 else {
                client?.urlProtocol(self, didFailWithError: URLError(.timedOut))
                return
            }
            chunks = [
                #"{"model":"benchmark","choices":[{"delta":{"reasoning_content":"Long hidden reasoning has its own budget."}}]}"#,
                #"{"model":"benchmark","choices":[{"delta":{"reasoning":"A different reasoning field","content":"<thi"}}]}"#,
                #"{"model":"benchmark","choices":[{"delta":{"content":"nk>many words many words many words many words</thi"}}]}"#,
                #"{"model":"benchmark","choices":[{"delta":{"content":"nk>One"}}]}"#,
                #"{"model":"benchmark","choices":[{"delta":{"content":" two three four five"}}]}"#,
                #"{"model":"benchmark","choices":[{"delta":{},"finish_reason":"stop"}]}"#,
                #"{"choices":[],"usage":{"prompt_tokens":10,"completion_tokens":4096}}"#
            ]
        } else if url.path.hasPrefix("/switch") {
            chunks = [
                #"{"model":"benchmark","choices":[{"delta":{"content":"Partial answer"},"finish_reason":null}]}"#,
                #"{"model":"incorrect","choices":[{"delta":{"content":"Wrong answer"},"finish_reason":"stop"}]}"#
            ]
        } else {
            chunks = [
                #"{"model":"benchmark","choices":[{"delta":{"content":" \n<thi"},"finish_reason":null}]}"#,
                #"{"model":"benchmark","choices":[{"delta":{"content":"nk>private\n\nstill private</think>","reasoning_content":"private"},"finish_reason":null}]}"#,
                #"{"model":"benchmark","choices":[{"delta":{"content":"Visible answer"},"finish_reason":"stop"}]}"#,
                #"{"choices":[],"usage":{"prompt_tokens":3,"completion_tokens":14}}"#
            ]
        }
        let events = chunks.map { "data: \($0)\n\n" }.joined() + "data: [DONE]\n\n"
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(events.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@Test func streamedAnswerTracksVisibleOutputAndRejectsMidstreamModelSwitch() async throws {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [StreamFixtureProtocol.self]
    let session = URLSession(configuration: configuration)
    defer { session.invalidateAndCancel() }
    let base = try #require(URL(string: "http://bakeoff-fixture.invalid"))
    let fixture = LocalRuntime(baseURL: base, token: nil, session: session)
    let result = try await fixture.complete(model: "benchmark", messages: [], parameters: [:], isUnsloth: false,
                                            purpose: .question(outputLimit: 0, timeoutSeconds: 600))
    #expect(result.content.trimmingCharacters(in: .whitespacesAndNewlines) == "Visible answer")
    #expect(result.firstOutputSeconds != nil && result.identityVerified == true)
    #expect(result.usage?.completionTokens == 14)
    let changed = LocalRuntime(baseURL: base.appending(path: "switch"), token: nil, session: session)
    await #expect(throws: RuntimeError.self) {
        try await changed.complete(model: "benchmark", messages: [], parameters: [:], isUnsloth: false,
                                            purpose: .question(outputLimit: 0, timeoutSeconds: 600))
    }
}

@Test func ggufFingerprintRequiresCompleteUnambiguousRepoBlobs() throws {
    let repo = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: repo) }
    let snapshots = repo.appendingPathComponent("snapshots")
    let revision = snapshots.appendingPathComponent("revision-a")
    let blobs = repo.appendingPathComponent("blobs")
    let manager = FileManager.default
    try manager.createDirectory(at: revision, withIntermediateDirectories: true)
    try manager.createDirectory(at: blobs, withIntermediateDirectories: true)
    let names = ["a", "b"].map { String(repeating: $0, count: 64) }
    try Data([1]).write(to: blobs.appendingPathComponent(names[0]))
    let relocated = repo.appendingPathComponent("relocated-file")
    try Data([2]).write(to: relocated)
    try manager.createSymbolicLink(at: blobs.appendingPathComponent(names[1]), withDestinationURL: relocated)
    let first = revision.appendingPathComponent("fixture-Q4-00001-of-00002.gguf")
    let second = revision.appendingPathComponent("fixture-Q4-00002-of-00002.gguf")
    try manager.createSymbolicLink(atPath: first.path, withDestinationPath: "../../blobs/" + names[0])
    #expect(UnslothDiscovery.ggufFiles(in: snapshots, quant: "Q4") == nil)
    try manager.createSymbolicLink(atPath: second.path, withDestinationPath: "../../blobs/" + names[1])
    let complete = try #require(UnslothDiscovery.ggufFiles(in: snapshots, quant: "Q4"))
    #expect(complete.count == 2)
    let base = try #require(UnslothDiscovery.fingerprintForCachedFiles(complete, root: snapshots))
    let projector = revision.appendingPathComponent("mmproj-Q4.gguf")
    try manager.createSymbolicLink(atPath: projector.path, withDestinationPath: "../../blobs/" + names[0])
    #expect(UnslothDiscovery.ggufFiles(in: snapshots, quant: "Q4") == complete)
    let projectors = UnslothDiscovery.projectors(in: revision)
    #expect(projectors.map(\.lastPathComponent) == ["mmproj-Q4.gguf"])
    let vision = try #require(UnslothDiscovery.fingerprintForCachedFiles(complete + projectors, root: snapshots))
    #expect(base != vision)
    try Data([2]).write(to: revision.appendingPathComponent("fixture-Q4.gguf"))
    #expect(UnslothDiscovery.ggufFiles(in: snapshots, quant: "Q4") == nil)
}

@Test func contextProbeRequiresAnIdentifiableLoadedInstance() async throws {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [StreamFixtureProtocol.self]
    let session = URLSession(configuration: config)
    defer { session.invalidateAndCancel() }
    let url = try #require(URL(string: "http://bakeoff-fixture.invalid"))
    let runtime = LocalRuntime(baseURL: url, token: nil, session: session)
    #expect(await runtime.loadedContext(model: "org/gemma:Q4", isUnsloth: true) == 256)
    #expect(await runtime.loadedContext(model: "org/gemma:Q8", isUnsloth: true) == nil)
    #expect(await runtime.loadedContext(model: "chat-1", isUnsloth: false) == 16_384)
    #expect(await runtime.loadedContext(model: "chat", isUnsloth: false) == nil)
    #expect(await runtime.loadedContext(model: "unknown", isUnsloth: true) == nil)
}

@Test(arguments: [true, false])
func providerParametersOmitCombinedLimitsEvenForLegacyRuns(isUnsloth: Bool) throws {
    let defaults: GenerationDefaults = try decodeFixture("generation-defaults")
    var parameters = defaults.parameters(for: "gemma-4")
    #expect(parameters["max_tokens"] == nil)
    parameters["max_tokens"] = .number(512)
    parameters["max_completion_tokens"] = .number(512)
    let wire = LocalRuntime.effectiveParameters(parameters, isUnsloth: isUnsloth)
    #expect(wire["max_tokens"] == nil && wire["max_completion_tokens"] == nil)
}

private final class LoadFixtureProtocol: URLProtocol, @unchecked Sendable {
    struct Slot: Sendable {
        var loaded: [String] = []
        var events: [String] = []
        var contexts: [Int?] = []

        mutating func reply(_ path: String, _ body: [String: JSONValue]) -> (Int, String) {
            switch path {
            case "/serial/api/inference/status":
                guard let id = loaded.first else { return (200, #"{"active_model":null,"loaded":[]}"#) }
                return (200, #"{"model_identifier":"\#(id)","active_model":"label","loaded":["label"]}"#)
            case "/serial/api/v1/models":
                let instances = loaded.map { #"{"id":"\#($0)"}"# }.joined(separator: ",")
                return (200, #"{"models":[{"key":"other","loaded_instances":[\#(instances)]}]}"#)
            case "/serial/api/inference/unload", "/serial/api/v1/models/unload":
                let unsloth = path.contains("/inference/")
                let id = body[unsloth ? "model_path" : "instance_id"]?.string ?? ""
                events.append("unload " + id)
                guard body["force_cancel_active"] != .bool(true), loaded.contains(id) else { return (400, "{}") }
                if id != "stuck" { loaded.removeAll { $0 == id } }
                return (200, #"{"status":"unloaded","model":"\#(id)","instance_id":"\#(id)"}"#)
            case "/serial/api/inference/load", "/serial/api/v1/models/load":
                let unsloth = path.contains("/inference/")
                let quant = body["gguf_variant"]?.string ?? ""
                let id = unsloth ? (body["model_path"]?.string ?? "") + ":" + quant : body["model"]?.string ?? ""
                events.append("load " + id)
                guard loaded.isEmpty else { return (409, #"{"detail":"Unsloth is no longer idle. Run the command again."}"#) }
                if unsloth && body["require_idle"] != .bool(true) { return (400, "{}") }
                guard body["disable_vision"] == (unsloth ? .bool(true) : nil) else { return (400, "{}") }
                if case .number(let size) = body[unsloth ? "max_seq_length" : "context_length"] {
                    contexts.append(Int(size))
                } else { contexts.append(nil) }
                loaded = [id]
                return (200, #"{"status":"loaded","instance_id":"\#(id)","gguf_variant":"\#(quant)"}"#)
            case "/serial/v1/chat/completions":
                guard let id = loaded.first, body["model"] == .string(id) else {
                    events.append("unexpected chat")
                    return (409, "{}")
                }
                let warmup = body["messages"] == .array([.object(["role": .string("user"), "content": .string("Reply with OK.")])])
                guard body["max_tokens"] == (warmup ? .number(1) : nil), body["max_completion_tokens"] == nil else {
                    return (400, "{}")
                }
                return (200, #"data: {"model":"\#(id)","choices":[{"delta":{"content":"A complete answer that is sufficiently long to qualify for reuse."},"finish_reason":"stop"}]}"# + "\n\n")
            default: return (404, "{}")
            }
        }
    }
    static let slot = OSAllocatedUnfairLock(initialState: Slot())

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "load.invalid" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url else { return }
        var data = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 1024)
            while true {
                let count = stream.read(&buffer, maxLength: buffer.count)
                if count <= 0 { break }
                data.append(buffer, count: count)
            }
        }
        let body = try? JSONDecoder().decode([String: JSONValue].self, from: data)
        let reply: String
        var status = 200
        switch (request.httpMethod, url.path) {
        case (_, let path) where path.hasPrefix("/serial/"):
            (status, reply) = Self.slot.withLock { $0.reply(path, body ?? [:]) }
        case ("POST", "/api/v1/models/load") where body == [
            "model": .string("org/test"), "context_length": .number(16384), "echo_load_config": .bool(true)
        ]:
            reply = #"{"status":"loaded","instance_id":"new-instance","load_config":{"context_length":16384}}"#
        case ("POST", "/api/v1/models/unload") where body == ["instance_id": .string("new-instance")]:
            reply = #"{"instance_id":"new-instance"}"#
        case ("POST", "/api/inference/load") where request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture" &&
            body?["model_path"] == .string("org/test") && body?["gguf_variant"] == .string("Q4") &&
            body?["use_saved_settings"] == .bool(true) && body?["require_idle"] == .bool(true):
            if body?["max_seq_length"] == .number(16_384), body?["disable_vision"] == .bool(true) {
                reply = #"{"_deferred_error":{"status_code":400,"detail":"A context of 16,384 tokens does not fit in this Mac's unified memory. fixture"}}"#
            } else if body?["max_seq_length"] == .number(12_288), body?["disable_vision"] == nil {
                reply = #"{"status":"loaded","model":"org/test","gguf_variant":"Q4","context_length":12288}"#
            } else { reply = "{}" }
        default:
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil) else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(reply.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@Test func providerLoadsPinQuantizationAndUseReturnedInstanceIDs() async throws {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [LoadFixtureProtocol.self]
    let session = URLSession(configuration: config)
    defer { session.invalidateAndCancel() }
    let runtime = LocalRuntime(baseURL: try #require(URL(string: "http://load.invalid")), token: "fixture", session: session)
    let fresh = try await runtime.load(model: "org/test", context: 16_384, isUnsloth: false, vision: false)
    #expect(fresh.queryID == "new-instance" && !fresh.isUnsloth && fresh.context == 16_384)
    try await runtime.unload(instance: fresh.queryID, isUnsloth: fresh.isUnsloth)
    do {
        _ = try await runtime.load(model: "org/test:Q4", context: 16_384, isUnsloth: true, vision: false)
        Issue.record("Expected a delayed memory refusal")
    } catch let error as RuntimeError {
        #expect(error.isMemoryRefusal)
        #expect(!error.localizedDescription.contains("fixture"))
    }
    let loaded = try await runtime.load(model: "org/test:Q4", context: 12_288, isUnsloth: true, vision: true)
    #expect(loaded.context == 12_288 && loaded.queryID == "org/test:Q4" && loaded.isUnsloth)
    #expect(!RuntimeError.server(400, "Context length exceeded").isMemoryRefusal)
    #expect(!RuntimeError.server(403, "Insufficient memory").isMemoryRefusal)
}

@Test func bothProvidersEjectExternalModelsAndSwitchSerially() async throws {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [LoadFixtureProtocol.self]
    let session = URLSession(configuration: config)
    defer { session.invalidateAndCancel() }
    let store = RunStore(root: URL.temporaryDirectory.appending(path: UUID().uuidString))
    defer { try? FileManager.default.removeItem(at: store.root) }
    let defaults: GenerationDefaults = try decodeFixture("generation-defaults")
    let source = QuestionSelectionProvenance(mode: "sampled", sourceNames: [], requestedCount: 1,
        categoryAllocation: ["c0": 1], samplingSeed: nil, samplingVersion: nil)
    for provider in RuntimeProvider.allCases {
        let unsloth = provider == .unsloth
        let ids = unsloth ? ["org/test:Q4", "org/test:Q8"] : ["first", "second"]
        let models = ids.enumerated().map { index, id in
            RunModel(id: id, safeID: "m\(index)", queried: false, queryID: id, provider: provider.rawValue)
        }
        let initial = unsloth ? ["external"] : ["external", "another"]
        for context in [nil, 65_536] as [Int?] {
            LoadFixtureProtocol.slot.withLock { $0 = .init(loaded: initial) }
            let runtime = LocalRuntime(baseURL: URL(string: "http://load.invalid/serial")!, token: "fixture", session: session)
            let dir = try store.create(questions: makeSet(sizes: [1]), models: models, maxTokens: 100,
                                       provenance: source, contextTokens: context)
            try await RunCoordinator().execute(directory: dir, store: store, client: runtime, defaults: defaults) { _ in }
            let rows = try store.loadResponses(in: dir)
            #expect(rows.count == 2 && rows.allSatisfy { $0.error == nil })
            #expect(rows.allSatisfy { ($0.outputTokens ?? 0) > 0 && $0.outputTokenizer == "cl100k_base" })
            #expect(try store.loadManifest(in: dir).queryTimeoutSeconds == 600)
            let state = LoadFixtureProtocol.slot.withLock { $0 }
            #expect(state.loaded.isEmpty)
            #expect(state.events == initial.map { "unload " + $0 } + ids.flatMap { ["load " + $0, "unload " + $0] })
            #expect(state.contexts == [context, context])

            // A fully answered run must not evict a model that arrived later.
            LoadFixtureProtocol.slot.withLock { $0 = .init(loaded: ["external"]) }
            try await RunCoordinator().execute(directory: dir, store: store, client: runtime, defaults: defaults) { _ in }
            #expect(LoadFixtureProtocol.slot.withLock { $0.events }.isEmpty)
        }

        // A nominally successful unload can leave a resident behind. Never try a load or chat then.
        LoadFixtureProtocol.slot.withLock { $0 = .init(loaded: ["stuck"]) }
        let runtime = LocalRuntime(baseURL: URL(string: "http://load.invalid/serial")!, token: "fixture", session: session)
        let dir = try store.create(questions: makeSet(sizes: [1]), models: models, maxTokens: 100, provenance: source)
        await #expect(throws: CatalogError.self) {
            try await RunCoordinator().execute(directory: dir, store: store, client: runtime, defaults: defaults) { _ in }
        }
        #expect(LoadFixtureProtocol.slot.withLock { $0.events } == ["unload stuck"])
        #expect(try store.loadResponses(in: dir).isEmpty)
        #expect(try store.loadManifest(in: dir).state == "interrupted")
    }
}

@Test func offlineTokenizerMatchesCl100kAndKeepsUnicodeIntact() throws {
    let tokenizer = try AnswerTokenizer.shared.get()
    // Byte boundaries from tiktoken.encode_ordinary, including split scalars.
    for (text, expected) in [
        ("Hello, world!", [5, 6, 12, 13]),
        ("antidisestablishmentarianism", [3, 7, 16, 20, 25, 28]),
        ("a\n\n café 😁解答", [1, 3, 9, 13, 14, 17, 19, 20]),
        ("こんにちは世界🌷", [15, 17, 18, 21, 23, 24, 25]),
        ("hello\r\n  1 + 2 = 3.", [5, 7, 8, 9, 10, 12, 13, 14, 16, 17, 18, 19]),
        (String(repeating: "x", count: 1024), Array(stride(from: 8, through: 1024, by: 8)))
    ] {
        #expect(try tokenizer.boundaries(text) == expected)
    }
    #expect(AnswerTokenizer.prefix("A😀B", byteCount: 4) == "A")
    #expect(AnswerTokenizer.prefix("A😀B", byteCount: 5) == "A😀")
}

@Test(arguments: [false, true])
func answerBudgetIgnoresReasoningAndCancelsLongAnswers(isUnsloth: Bool) async throws {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [StreamFixtureProtocol.self]
    let session = URLSession(configuration: configuration)
    defer { session.invalidateAndCancel() }
    let base = try #require(URL(string: "http://bakeoff-fixture.invalid/budget"))
    let runtime = LocalRuntime(baseURL: base, token: nil, session: session)
    func generate(_ limit: Int) async throws -> CompletionResult {
        try await runtime.complete(model: "benchmark", messages: [],
            parameters: ["enable_thinking": .bool(true), "max_tokens": .number(2)],
            isUnsloth: isUnsloth, purpose: .question(outputLimit: limit, timeoutSeconds: 1200))
    }
    for limit in [0, 6] {
        let result = try await generate(limit)
        #expect(result.content == "One two three four five")
        #expect(result.outputTokens == 5)
        #expect(result.usage?.completionTokens == 4096)
        #expect(result.finishReason == "stop")
    }
    let clipped = try await generate(3)
    #expect(clipped.content == "One two three")
    #expect(clipped.outputTokens == 3 && clipped.finishReason == "length")
    #expect(clipped.usage == nil)
}

@Test(arguments: ["combined", "separate"], [false, true])
func exactAnswerLimitIsACutoff(stopEvent: String, isUnsloth: Bool) async throws {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [StreamFixtureProtocol.self]
    let session = URLSession(configuration: configuration)
    defer { session.invalidateAndCancel() }
    let base = try #require(URL(string: "http://bakeoff-fixture.invalid/exact-limit/\(stopEvent)"))
    let runtime = LocalRuntime(baseURL: base, token: nil, session: session)
    let result = try await runtime.complete(model: "benchmark", messages: [], parameters: [:],
        isUnsloth: isUnsloth, purpose: .question(outputLimit: 512, timeoutSeconds: 600))
    #expect(result.content == String(repeating: " hello", count: 512))
    #expect(result.outputTokens == 512)
    #expect(result.finishReason == "length")
}

@Test(.timeLimit(.minutes(1))) func cancellationInterruptsAReasoningOnlyStream() async throws {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [StreamFixtureProtocol.self]
    let session = URLSession(configuration: configuration)
    defer { session.invalidateAndCancel() }
    let base = try #require(URL(string: "http://bakeoff-fixture.invalid/waiting"))
    let runtime = LocalRuntime(baseURL: base, token: nil, session: session)
    let request = Task {
        try await runtime.complete(model: "benchmark", messages: [], parameters: [:], isUnsloth: true,
                                   purpose: .question(outputLimit: 512, timeoutSeconds: 600))
    }
    try await Task.sleep(for: .milliseconds(100))
    request.cancel()
    // A fallback network cancellation makes a broken implementation fail instead of hanging.
    let fallback = Task {
        try await Task.sleep(for: .seconds(3))
        session.invalidateAndCancel()
    }
    defer { fallback.cancel() }
    let start = ContinuousClock.now
    await #expect(throws: (any Error).self) { try await request.value }
    #expect(start.duration(to: .now) < .seconds(2))
}
