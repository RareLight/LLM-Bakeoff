import Foundation

struct LocalModel: Identifiable, Decodable, Sendable {
    let id: String
    let quant: String?
    let loaded: Bool?
    var type: String? = nil
    var artifactFingerprint: String? = nil
    var visionFingerprint: String? = nil

    func fingerprint(vision: Bool) -> String? {
        vision ? visionFingerprint : artifactFingerprint
    }
    var supportsVision: Bool? {
        switch type?.lowercased() {
        case "vlm", "image-text-to-text": true
        case "llm": false
        default: nil
        }
    }
    var visionLabel: String {
        switch supportsVision {
        case true: "Vision"
        case false: "Text only"
        case nil: "Vision unconfirmed"
        }
    }
}

struct ModelList: Decodable { let data: [LocalModel] }

struct StreamDelta: Decodable {
    let content: String?
    let reasoningContent: String?
    enum CodingKeys: String, CodingKey {
        case content
        case reasoningContent = "reasoning_content"
    }
}

struct StreamChoice: Decodable {
    let delta: StreamDelta
    let finishReason: String?
    enum CodingKeys: String, CodingKey {
        case delta
        case finishReason = "finish_reason"
    }
}

struct StreamUsage: Decodable, Sendable {
    let promptTokens: Int?
    let completionTokens: Int?
    enum CodingKeys: String, CodingKey {
        case promptTokens = "prompt_tokens"
        case completionTokens = "completion_tokens"
    }
}

struct StreamChunk: Decodable {
    let model: String?
    let choices: [StreamChoice]
    let usage: StreamUsage?
}

struct CompletionResult: Sendable {
    var content = ""
    var model = ""
    var finishReason: String?
    var outputTokens: Int?
    var usage: StreamUsage?
    var firstOutputSeconds: Double?
    var elapsedSeconds: Double = 0
    var visibleOutputFiltered = false
    var identityVerified: Bool?

    /// Only commit the filtered text on a cutoff or at end of stream. Legacy
    /// reasoning headers may still need the next chunk to reveal the answer.
    fileprivate mutating func measureAnswer(limit: Int, final: Bool) throws -> Int {
        let answer = ThinkingFilter.stripLegacy(content)
        let ends = try AnswerTokenizer.shared.get().boundaries(answer, through: limit)
        // The provider may send "stop" with the last token or in the next event.
        let cutoff = limit > 0 && ends.count >= limit
        if final || cutoff {
            if answer != content { firstOutputSeconds = nil }
            content = answer
            outputTokens = ends.count
            if cutoff {
                content = AnswerTokenizer.prefix(answer, byteCount: ends[limit - 1])
                outputTokens = limit
                finishReason = "length"
            }
        }
        return ends.count
    }
}

struct ChatMessage: Sendable {
    let role: String
    let text: String
    var images: [Data] = []

    var payload: JSONValue {
        var content = JSONValue.string(text)
        if !images.isEmpty {
            var parts = images.map { image -> JSONValue in
                let mime = image.starts(with: [0xff, 0xd8]) ? "image/jpeg" : "image/png"
                let url = "data:\(mime);base64,\(image.base64EncodedString())"
                return .object(["type": .string("image_url"), "image_url": .object(["url": .string(url)])])
            }
            parts.append(.object(["type": .string("text"), "text": .string(text)]))
            content = .array(parts)
        }
        return .object(["role": .string(role), "content": content])
    }
}

enum CompletionPurpose: Sendable, Equatable {
    case warmup
    case question(outputLimit: Int, timeoutSeconds: Int)
}

protocol CompletionClient: Sendable {
    func prepareForLoad(model: String, isUnsloth: Bool) async throws -> String
    func load(model: String, context: Int, isUnsloth: Bool, vision: Bool) async throws -> ModelLoad
    func unload(instance: String, isUnsloth: Bool) async throws
    func loadedContext(model: String, isUnsloth: Bool) async -> Int?
    func complete(
        model: String, messages: [ChatMessage], parameters: [String: JSONValue], isUnsloth: Bool,
        purpose: CompletionPurpose
    ) async throws -> CompletionResult
}

enum RuntimeError: LocalizedError {
    case invalidURL, invalidResponse, http(Int), server(Int, String), incompleteStream, wrongModel
    var errorDescription: String? {
        switch self {
        case .invalidURL: "The runtime server URL is invalid."
        case .invalidResponse: "The runtime returned an invalid response."
        case .http(let code): "The runtime returned HTTP \(code)."
        case .server(let code, let message): "The runtime returned HTTP \(code): \(message)"
        case .incompleteStream: "The runtime ended the response without a finish reason."
        case .wrongModel: "The runtime did not confirm the requested model and quantization."
        }
    }
}

enum RuntimeProvider: String, Codable, Hashable, Sendable, CaseIterable {
    case lmStudio = "lm-studio"
    case unsloth

    var displayName: String {
        switch self {
        case .lmStudio: "LM Studio"
        case .unsloth: "Unsloth Studio"
        }
    }
}

struct RuntimeEndpoint: Hashable, Sendable {
    let url: URL
    let origin: String

    init(_ address: String) throws {
        guard var parts = URLComponents(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = parts.encodedHost?.lowercased(), !host.isEmpty,
              !host.contains("%"), !host.contains(where: \.isWhitespace),
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              (parts.port.map { (1...65535).contains($0) } ?? true) else {
            throw RuntimeError.invalidURL
        }
        let defaultPort = scheme == "https" ? 443 : 80
        parts.scheme = scheme
        parts.encodedHost = host
        if parts.port == defaultPort { parts.port = nil }
        let path = parts.percentEncodedPath
        parts.percentEncodedPath = path.replacingOccurrences(of: "/+$", with: "", options: .regularExpression)
        guard let url = parts.url else { throw RuntimeError.invalidURL }
        self.url = url
        origin = "\(scheme)://\(host):\(parts.port ?? defaultPort)"
    }

    static func trustedResume(saved: String?, configured: String) throws -> Self {
        guard let saved, let endpoint = try? Self(saved), endpoint == (try? Self(configured)) else {
            throw CatalogError.invalid("The saved runtime endpoint differs from Settings. Select the original endpoint before resuming.")
        }
        return endpoint
    }
}

final class RuntimeRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        guard let original = task.originalRequest?.url, let destination = request.url,
              let from = try? RuntimeEndpoint(original.absoluteString),
              let to = try? RuntimeEndpoint(destination.absoluteString),
              from.origin == to.origin else { return nil }
        return request
    }
}

extension CompletionClient {
    func loadedContext(model: String, isUnsloth: Bool) async -> Int? { nil }
}

private struct UnslothContext: Decodable {
    let id: String
    let loaded: Bool
    let context_length: Int?
    let quant: String?
}

struct LMStudioContexts: Decodable {
    struct Model: Decodable {
        struct Instance: Decodable {
            struct Config: Decodable { let context_length: Int? }
            let id: String
            let config: Config?
        }
        let key: String
        let loaded_instances: [Instance]
    }
    let models: [Model]
}

struct LocalRuntime: CompletionClient {
    // Read the active window after auto-loading. Advertised model maxima can be much larger.
    func loadedContext(model: String, isUnsloth: Bool) async -> Int? {
        var probe = request(path: isUnsloth ? "v1/models/\(model)" : "api/v1/models")
        probe.cachePolicy = .reloadIgnoringLocalCacheData
        probe.timeoutInterval = 5
        guard let (data, response) = try? await session.data(for: probe, delegate: redirects),
              let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return nil }
        let decoder = JSONDecoder()
        let length: Int?
        if isUnsloth {
            guard let row = try? decoder.decode(UnslothContext.self, from: data), row.loaded,
                  row.id.lowercased() == model.lowercased() else { return nil }
            if let quant = row.quant, let pin = model.split(separator: ":").dropFirst().first,
               quant.lowercased() != pin.lowercased() { return nil }
            length = row.context_length
        } else {
            guard let list = try? decoder.decode(LMStudioContexts.self, from: data) else { return nil }
            let instances = list.models.flatMap(\.loaded_instances)
            let exact = instances.filter { $0.id == model }
            let candidates = exact.isEmpty
                ? list.models.filter { $0.key == model }.flatMap(\.loaded_instances) : exact
            guard candidates.count == 1 else { return nil }
            length = candidates.first?.config?.context_length
        }
        guard let length, length > 0 else { return nil }
        return length
    }

    let baseURL: URL
    let token: String?
    let timeoutSeconds: TimeInterval
    var session: URLSession

    init(baseURL: URL, token: String?, timeoutSeconds: TimeInterval = 720, session: URLSession? = nil) {
        self.baseURL = baseURL
        self.token = token
        self.timeoutSeconds = timeoutSeconds
        #if DEBUG && !SWIFT_PACKAGE
        if session == nil, baseURL.host() == "bakeoff-ui.invalid",
           ProcessInfo.processInfo.environment["BAKEOFF_UI_TEST_RUNS"] != nil {
            self.session = UITestRuntime.session()
            return
        }
        #endif
        self.session = session ?? Self.runtimeSession
    }

    private static let runtimeSession = URLSession(configuration: .ephemeral)
    let redirects = RuntimeRedirects()

    static func effectiveParameters(_ parameters: [String: JSONValue], isUnsloth: Bool) -> [String: JSONValue] {
        var result: [String: JSONValue] = [:]
        for key in ["temperature", "top_p", "top_k", "min_p", "repetition_penalty",
                    "presence_penalty", "frequency_penalty"] {
            result[key] = parameters[key]
        }
        if isUnsloth {
            result["enable_tools"] = .bool(false)
            result["mcp_enabled"] = .bool(false)
            result["enable_thinking"] = parameters["enable_thinking"] ?? parameters["thinking"] ?? .bool(false)
        }
        return result
    }

    static func validateModel(_ reported: String, requested: String, isUnsloth: Bool) throws {
        let requested = isUnsloth ? requested.lowercased() : requested
        let reported = isUnsloth ? reported.lowercased() : reported
        let repo = requested.split(separator: ":", maxSplits: 1).first.map(String.init) ?? requested
        guard !reported.isEmpty, reported == requested || (isUnsloth && reported == repo) else {
            throw RuntimeError.wrongModel
        }
    }

    func request(path: String) -> URLRequest {
        var request = URLRequest(url: baseURL.appending(path: path), cachePolicy: .reloadIgnoringLocalCacheData)
        if let token, !token.isEmpty { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        return request
    }

    func data(path: String) async throws -> (Data, URLResponse) {
        try await session.data(for: request(path: path), delegate: redirects)
    }

    func models() async throws -> [LocalModel] {
        let (data, response) = try await data(path: "v1/models")
        guard let http = response as? HTTPURLResponse else { throw RuntimeError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else { throw RuntimeError.http(http.statusCode) }
        return try JSONDecoder().decode(ModelList.self, from: data).data
    }

    func lmStudioModels() async throws -> [LocalModel] {
        let (data, response) = try await data(path: "api/v0/models")
        guard let http = response as? HTTPURLResponse else { throw RuntimeError.invalidResponse }
        if http.statusCode == 404 || http.statusCode == 405 {
            return Self.chatModels(try await models())
        }
        guard (200..<300).contains(http.statusCode) else { throw RuntimeError.http(http.statusCode) }
        return Self.chatModels(try JSONDecoder().decode(ModelList.self, from: data).data)
    }

    static func chatModels(_ models: [LocalModel]) -> [LocalModel] {
        models.filter { model in
            let type = model.type?.lowercased()
            return type != "embedding" && type != "embeddings"
                && !model.id.localizedCaseInsensitiveContains("embedding")
        }
    }

    static func responseError(status: Int, data: Data, token: String?) -> RuntimeError {
        let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        let deferred = object?["_deferred_error"] as? [String: Any]
        let status = deferred?["status_code"] as? Int ?? status
        let detail = deferred?["detail"] ?? object?["detail"] ?? object?["error"]
        let fields = detail as? [String: Any]
        let nested = fields?["error"] as? [String: Any]
        guard var message = (detail as? String) ?? (fields?["message"] as? String)
                ?? (nested?["message"] as? String) ?? (object?["message"] as? String),
              !message.isEmpty else { return .http(status) }
        if let token, !token.isEmpty { message = message.replacingOccurrences(of: token, with: "[redacted]") }
        return .server(status, String(message.prefix(1024)))
    }

    func model(id: String) async throws -> LocalModel {
        let (data, response) = try await data(path: "v1/models/\(id)")
        guard let http = response as? HTTPURLResponse else { throw RuntimeError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            throw Self.responseError(status: http.statusCode, data: data, token: token)
        }
        return try JSONDecoder().decode(LocalModel.self, from: data)
    }

    func complete(
        model: String, messages: [ChatMessage], parameters: [String: JSONValue],
        isUnsloth: Bool, purpose: CompletionPurpose
    ) async throws -> CompletionResult {
        var request = request(path: "v1/chat/completions")
        request.httpMethod = "POST"
        request.timeoutInterval = timeoutSeconds
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var body: [String: JSONValue] = [
            "model": .string(model),
            "messages": .array(messages.map(\.payload)),
            "stream": .bool(true),
            "stream_options": .object(["include_usage": .bool(true)])
        ]
        body.merge(Self.effectiveParameters(parameters, isUnsloth: isUnsloth)) { _, value in value }
        // Both providers can charge reasoning against max_tokens. Only the
        // one-token warmup should ever send that field.
        let limit: Int
        switch purpose {
        case .warmup:
            body["max_tokens"] = .number(1)
            limit = 0
        case .question(let outputLimit, let seconds):
            limit = outputLimit
            // The coordinator enforces the absolute deadline, even for a
            // continuously streaming response. Don't impose a shorter idle limit.
            request.timeoutInterval = max(timeoutSeconds, Double(seconds))
        }
        request.httpBody = try JSONEncoder().encode(body)
        let clock = ContinuousClock()
        let start = clock.now
        let (bytes, response) = try await session.bytes(for: request, delegate: redirects)
        defer { bytes.task.cancel() }
        guard let http = response as? HTTPURLResponse else { throw RuntimeError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            var body = Data()
            for try await byte in bytes {
                body.append(byte)
                if body.count >= 65_536 { break }
            }
            throw Self.responseError(status: http.statusCode, data: body, token: token)
        }
        var result = CompletionResult()
        var filter = ThinkingFilter.Stream()
        var pendingTime: Double?
        var confirmedQuant = false
        var nextCheck = limit
        stream: for try await line in bytes.lines {
            try Task.checkCancellation()
            guard line.hasPrefix("data:") else { continue }
            let value = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if value == "[DONE]" { break }
            guard let data = value.data(using: .utf8) else { throw RuntimeError.invalidResponse }
            let chunk = try JSONDecoder().decode(StreamChunk.self, from: data)
            if let reported = chunk.model, !reported.isEmpty {
                try Self.validateModel(reported, requested: model, isUnsloth: isUnsloth)
                if result.model.isEmpty || !chunk.choices.isEmpty { result.model = reported }
                if reported.caseInsensitiveCompare(model) == .orderedSame { confirmedQuant = true }
            }
            if let usage = chunk.usage { result.usage = usage }
            for choice in chunk.choices {
                if let content = choice.delta.content, !content.isEmpty {
                    let time = start.duration(to: clock.now).seconds
                    let visible = filter.append(content)
                    if result.firstOutputSeconds == nil && visible.contains(where: { !$0.isWhitespace }) {
                        result.firstOutputSeconds = filter.emittedFromPending ? pendingTime ?? time : time
                    }
                    pendingTime = filter.hasPending ? time : nil
                    result.content += visible
                    if limit > 0, !visible.isEmpty, result.content.utf8.count >= nextCheck,
                       choice.finishReason == nil {
                        let count = try result.measureAnswer(limit: limit, final: false)
                        if count >= limit {
                            bytes.task.cancel()
                            break stream
                        }
                        // Check in batches while far from the limit. Every
                        // additional token needs at least one byte.
                        nextCheck = result.content.utf8.count + (limit - count)
                    }
                }
                if let finish = choice.finishReason { result.finishReason = finish }
            }
        }
        result.elapsedSeconds = start.duration(to: clock.now).seconds
        guard result.finishReason != nil else { throw RuntimeError.incompleteStream }
        try Self.validateModel(result.model, requested: model, isUnsloth: isUnsloth)
        if isUnsloth && model.contains(":") && !confirmedQuant {
            let details = try await self.model(id: model)
            guard details.loaded == true, details.id.lowercased() == model.lowercased() else {
                throw RuntimeError.wrongModel
            }
        }
        let tail = filter.finish()
        if result.firstOutputSeconds == nil && tail.contains(where: { !$0.isWhitespace }) {
            result.firstOutputSeconds = pendingTime
        }
        result.content += tail
        if purpose != .warmup, result.outputTokens == nil {
            _ = try result.measureAnswer(limit: limit, final: true)
        }
        result.visibleOutputFiltered = true
        result.identityVerified = true
        return result
    }
}

private extension Duration {
    var seconds: Double { Double(components.seconds) + Double(components.attoseconds) / 1e18 }
}
