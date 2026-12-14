import Foundation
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
    #expect(lm == ["max_tokens": .number(50), "temperature": .number(0.5)])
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
        if url.path.hasPrefix("/switch") {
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
    let result = try await fixture.complete(model: "benchmark", messages: [], parameters: [:], isUnsloth: false)
    #expect(result.content.trimmingCharacters(in: .whitespacesAndNewlines) == "Visible answer")
    #expect(result.firstOutputSeconds != nil && result.identityVerified == true)
    #expect(result.usage?.completionTokens == 14)
    let changed = LocalRuntime(baseURL: base.appending(path: "switch"), token: nil, session: session)
    await #expect(throws: RuntimeError.self) {
        try await changed.complete(model: "benchmark", messages: [], parameters: [:], isUnsloth: false)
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
func responseLimitOverridesTheBundledDefaultOrDefersToRuntime(isUnsloth: Bool) throws {
    let defaults: GenerationDefaults = try decodeFixture("generation-defaults")
    let model = "gemma-4"
    #expect(defaults.parameters(for: model)["max_tokens"] == .number(Double(GenerationDefaults.defaultResponseLimit)))
    for limit in [0, 512, 16_384] {
        let parameters = defaults.parameters(for: model, responseLimit: limit)
        let wire = LocalRuntime.effectiveParameters(parameters, isUnsloth: isUnsloth)
        let expected: JSONValue? = limit == 0 ? nil : .number(Double(limit))
        #expect(wire["max_tokens"] == expected)
    }
}

private final class LoadFixtureProtocol: URLProtocol, @unchecked Sendable {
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
        switch (request.httpMethod, url.path) {
        case ("GET", "/api/v1/models"):
            reply = #"{"models":[{"key":"org/test","loaded_instances":[{"id":"original","config":{"context_length":8192}}]}]}"#
        case ("POST", "/api/v1/models/load") where body == [
            "model": .string("org/test"), "context_length": .number(16384), "echo_load_config": .bool(true)
        ]:
            reply = #"{"status":"loaded","instance_id":"new-instance","load_config":{"context_length":16384}}"#
        case ("POST", "/api/v1/models/unload") where body == ["instance_id": .string("new-instance")]:
            reply = #"{"instance_id":"new-instance"}"#
        case ("POST", "/api/inference/load") where request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture" &&
            body?["model_path"] == .string("org/test") && body?["gguf_variant"] == .string("Q4") &&
            body?["use_saved_settings"] == .bool(true) && body?["require_idle"] == .bool(true):
            if body?["max_seq_length"] == .number(16_384) {
                reply = #"{"_deferred_error":{"status_code":400,"detail":"A context of 16,384 tokens does not fit in this Mac's unified memory. fixture"}}"#
            } else if body?["max_seq_length"] == .number(12_288) {
                reply = #"{"status":"loaded","model":"org/test","gguf_variant":"Q4","context_length":12288}"#
            } else { reply = "{}" }
        default:
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        guard let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil) else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(reply.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@Test func providerLoadsPinQuantizationAndRespectExistingInstances() async throws {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [LoadFixtureProtocol.self]
    let session = URLSession(configuration: config)
    defer { session.invalidateAndCancel() }
    let runtime = LocalRuntime(baseURL: try #require(URL(string: "http://load.invalid")), token: "fixture", session: session)
    let reuse = try await runtime.load(model: "org/test", context: 8_192, isUnsloth: false)
    #expect(reuse.queryID == "original" && !reuse.unloadAfterUse)
    let fresh = try await runtime.load(model: "original", context: 16_384, isUnsloth: false)
    #expect(fresh.queryID == "new-instance" && fresh.unloadAfterUse && fresh.context == 16_384)
    try await runtime.unload(instance: fresh.queryID)
    do {
        _ = try await runtime.load(model: "org/test:Q4", context: 16_384, isUnsloth: true)
        Issue.record("Expected a delayed memory refusal")
    } catch let error as RuntimeError {
        #expect(error.isMemoryRefusal)
        #expect(!error.localizedDescription.contains("fixture"))
    }
    let loaded = try await runtime.load(model: "org/test:Q4", context: 12_288, isUnsloth: true)
    #expect(loaded.context == 12_288 && loaded.queryID == "org/test:Q4" && !loaded.unloadAfterUse)
    #expect(!RuntimeError.server(400, "Context length exceeded").isMemoryRefusal)
    #expect(!RuntimeError.server(403, "Insufficient memory").isMemoryRefusal)
}
