import Foundation

struct ModelLoad: Sendable {
    let queryID: String
    let context: Int?
    let isUnsloth: Bool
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

private struct UnslothStatus: Decodable {
    let model_identifier: String?
    let active_model: String?
    let loaded: [String]
    let serving_checkpoints: [String]?
    let loading: [String]?
    let load_in_flight: Bool?
}

extension LocalRuntime {
    private func residents(isUnsloth: Bool) async throws -> [(id: String, key: String)] {
        let (data, response) = try await data(path: isUnsloth ? "api/inference/status" : "api/v1/models")
        guard let http = response as? HTTPURLResponse else { throw RuntimeError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            throw Self.responseError(status: http.statusCode, data: data, token: token)
        }
        if isUnsloth {
            let status = try JSONDecoder().decode(UnslothStatus.self, from: data)
            guard status.load_in_flight != true, status.loading?.isEmpty != false else {
                throw CatalogError.invalid("Unsloth is still loading a model. Wait for it to finish and resume the test.")
            }
            // A display label can differ from the checkpoint required by /unload.
            let checkpoints = status.serving_checkpoints ?? []
            if !checkpoints.isEmpty { return checkpoints.map { ($0, $0) } }
            if let id = status.model_identifier ?? status.active_model { return [(id, id)] }
            return status.loaded.map { ($0, $0) }
        }
        let list = try JSONDecoder().decode(LMStudioContexts.self, from: data)
        return list.models.flatMap { row in row.loaded_instances.map { ($0.id, row.key) } }
    }

    func prepareForLoad(model: String, isUnsloth: Bool) async throws -> String {
        let existing = try await residents(isUnsloth: isUnsloth)
        // Resolve an LM Studio instance alias before unloading it, including for memory retries.
        let key = isUnsloth ? model : existing.first { $0.id == model }?.key ?? model
        for instance in existing {
            try Task.checkCancellation()
            try await unload(instance: instance.id, isUnsloth: isUnsloth)
        }
        // Some servers acknowledge an unload even when the supplied identifier was a no-op.
        if !existing.isEmpty, try await !residents(isUnsloth: isUnsloth).isEmpty {
            throw CatalogError.invalid("The previous model is still loaded. Check the runtime and resume the test.")
        }
        return key
    }

    func load(model: String, context: Int, isUnsloth: Bool, vision: Bool) async throws -> ModelLoad {
        if isUnsloth {
            let parts = model.split(separator: ":", maxSplits: 1)
            guard let repo = parts.first else { throw RuntimeError.wrongModel }
            var body: [String: JSONValue] = [
                "model_path": .string(String(repo)),
                "use_saved_settings": .bool(true), "require_idle": .bool(true)
            ]
            // A multimodal GGUF can otherwise reserve image memory even for text-only runs.
            if !vision { body["disable_vision"] = .bool(true) }
            if context > 0 { body["max_seq_length"] = .number(Double(context)) }
            if parts.count == 2 { body["gguf_variant"] = .string(String(parts[1])) }
            let result = try await postModelRequest("api/inference/load", body)
            guard ["loaded", "already_loaded"].contains(result["status"]?.string) else { throw RuntimeError.invalidResponse }
            if parts.count == 2, let quant = result["gguf_variant"]?.string,
               quant.lowercased() != parts[1].lowercased() { throw RuntimeError.wrongModel }
            return ModelLoad(queryID: model, context: Self.contextLength(result), isUnsloth: true)
        }

        var body: [String: JSONValue] = ["model": .string(model), "echo_load_config": .bool(true)]
        if context > 0 { body["context_length"] = .number(Double(context)) }
        let result = try await postModelRequest("api/v1/models/load", body)
        guard result["status"] == .string("loaded"), let id = result["instance_id"]?.string, !id.isEmpty else {
            throw RuntimeError.invalidResponse
        }
        var length: Int?
        if case .object(let config) = result["load_config"] { length = Self.contextLength(config) }
        return ModelLoad(queryID: id, context: length, isUnsloth: false)
    }

    func unload(instance: String, isUnsloth: Bool) async throws {
        guard !instance.isEmpty else { throw RuntimeError.invalidResponse }
        if isUnsloth {
            let result = try await postModelRequest("api/inference/unload", ["model_path": .string(instance)])
            guard result["status"] == .string("unloaded") else { throw RuntimeError.invalidResponse }
        } else {
            let result = try await postModelRequest("api/v1/models/unload", ["instance_id": .string(instance)])
            guard result["instance_id"] == .string(instance) else { throw RuntimeError.invalidResponse }
        }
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
