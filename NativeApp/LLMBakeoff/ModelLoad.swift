import Foundation

struct ModelLoad: Sendable {
    let queryID: String
    let context: Int?
    var unloadAfterUse = false
}

extension RuntimeError {
    var isMemoryRefusal: Bool {
        guard case let .server(status, message) = self,
              ![401, 403, 404, 405, 429].contains(status) else { return false }
        let text = message.lowercased()
        if text.contains("unsloth_allow_metal_ctx_overcommit") || text.contains("insufficient system resources") {
            return true
        }
        let memory = text.contains(/\b(memory|v?ram|oom|cuda_error_out_of_memory)\b/)
        return memory && ["not fit", "no context fits", "too large", "insufficient", "not enough", "too little",
                          "out of memory", "out-of-memory", "oom", "allocate", "allocation failed",
                          "exceed", "more than", "requires", "limit", "guardrail", "overcommit",
                          "over-commit", "would crash", "too much", "memory pressure", "unified memory",
                          "cuda_error_out_of_memory"].contains(where: text.contains)
    }
}

extension LocalRuntime {
    func load(model: String, context: Int, isUnsloth: Bool) async throws -> ModelLoad {
        if isUnsloth {
            let parts = model.split(separator: ":", maxSplits: 1)
            guard let repo = parts.first else { throw RuntimeError.wrongModel }
            var body: [String: JSONValue] = [
                "model_path": .string(String(repo)), "max_seq_length": .number(Double(context)),
                "use_saved_settings": .bool(true), "require_idle": .bool(true)
            ]
            if parts.count == 2 { body["gguf_variant"] = .string(String(parts[1])) }
            let result = try await postModelRequest("api/inference/load", body)
            guard ["loaded", "already_loaded"].contains(result["status"]?.string) else { throw RuntimeError.invalidResponse }
            if parts.count == 2, let quant = result["gguf_variant"]?.string,
               quant.lowercased() != parts[1].lowercased() { throw RuntimeError.wrongModel }
            return ModelLoad(queryID: model, context: Self.contextLength(result))
        }

        // Avoid loading a duplicate or unloading an instance that was already in use.
        let (data, response) = try await data(path: "api/v1/models")
        guard let http = response as? HTTPURLResponse else { throw RuntimeError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            throw Self.responseError(status: http.statusCode, data: data, token: token)
        }
        let list = try JSONDecoder().decode(LMStudioContexts.self, from: data)
        let existing = list.models.flatMap(\.loaded_instances)
        let selected = list.models.first { row in row.loaded_instances.contains { $0.id == model } }
        let key = selected?.key ?? model
        if let match = list.models.first(where: { $0.key == key })?.loaded_instances.first(where: { $0.config?.context_length == context }) {
            return ModelLoad(queryID: match.id, context: context)
        }
        let result = try await postModelRequest("api/v1/models/load", [
            "model": .string(key), "context_length": .number(Double(context)), "echo_load_config": .bool(true)
        ])
        guard result["status"] == .string("loaded"), let id = result["instance_id"]?.string, !id.isEmpty else {
            throw RuntimeError.invalidResponse
        }
        var length: Int?
        if case .object(let config) = result["load_config"] { length = Self.contextLength(config) }
        return ModelLoad(queryID: id, context: length, unloadAfterUse: !existing.contains { $0.id == id })
    }

    func unload(instance: String) async throws {
        _ = try await postModelRequest("api/v1/models/unload", ["instance_id": .string(instance)])
    }

    private static func contextLength(_ result: [String: JSONValue]) -> Int? {
        guard case .number(let value) = result["context_length"], value > 0 else { return nil }
        return Int(exactly: value)
    }

    private func postModelRequest(_ path: String, _ body: [String: JSONValue]) async throws -> [String: JSONValue] {
        var request = request(path: path)
        request.httpMethod = "POST"
        request.timeoutInterval = timeoutSeconds
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)
        let (data, response) = try await session.data(for: request, delegate: redirects)
        guard let http = response as? HTTPURLResponse else { throw RuntimeError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            throw Self.responseError(status: http.statusCode, data: data, token: token)
        }
        let result = try JSONDecoder().decode([String: JSONValue].self, from: data)
        // Unsloth can commit HTTP 200 before a slow load finishes.
        if result["_deferred_error"] != nil || result["error"] != nil {
            throw Self.responseError(status: http.statusCode, data: data, token: token)
        }
        return result
    }
}
