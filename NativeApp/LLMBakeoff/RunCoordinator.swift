import Foundation

enum RunEvent: Sendable {
    case warming(model: String)
    case started(model: String, question: String, index: Int, total: Int)
    case modelUpdated(RunModel)
    case saved(StoredResponse)
    case warning(String)
    case markdownWarning(String)
    case report(NativeReport, URL)
}

private struct QuestionTimeout: LocalizedError {
    let seconds: Int
    var errorDescription: String? { "The question exceeded its \(seconds.formatted())-second time limit, including thinking." }
}

struct TruncationMonitor {
    let limit: Int
    private var consecutive = 0
    private var totals: [Int] = []
    private var reachedLimit = 0

    init(limit: Int) { self.limit = limit }

    func preflight(context: Int?) -> String? {
        guard let context else { return nil }
        if context < 1_024 {
            return "Only \(context.formatted()) context tokens are loaded for the prompt, thinking and answer together. Check the runtime’s memory settings and reload with a larger context."
        }
        if limit >= context {
            return "The \(context.formatted())-token context also holds the prompt and thinking. The full \(limit.formatted())-token response limit won’t fit."
        }
        return nil
    }

    // Only actual length stops count. Some servers omit usage or count hidden reasoning.
    mutating func observe(_ response: StoredResponse) -> String? {
        guard !response.cached else { return nil }
        guard response.finishReason == "length" else {
            consecutive = 0
            totals.removeAll()
            reachedLimit = 0
            return nil
        }
        consecutive += 1
        guard consecutive <= 3 else { return nil }
        if limit > 0, response.outputTokens == limit { reachedLimit += 1 }
        if let completion = response.completionTokens, completion >= 0,
           let prompt = response.promptTokens, prompt > 0, completion <= Int.max - prompt {
            totals.append(prompt + completion)
        }
        guard consecutive == 3 else { return nil }
        if reachedLimit == 3 {
            return "Three answers in a row reached the \(limit.formatted())-token response limit. For longer answers, raise the limit in Settings and run this question set again."
        }
        if reachedLimit == 0, totals.count == 3, let low = totals.min(), let high = totals.max(),
           high - low <= 16 {
            return "Three answers in a row were cut off near \(high.formatted()) total tokens including the prompt. Check the loaded context in your runtime before continuing."
        }
        return "Three answers in a row were truncated. Check the runtime’s context and output limits."
    }
}

actor RunCoordinator {
    private var active = false

    func execute(
        directory: URL, store: RunStore, client: any CompletionClient,
        defaults: GenerationDefaults, cache: ResponseCache? = nil, reuseCache: Bool = true,
        onEvent: @Sendable (RunEvent) async -> Void
    ) async throws {
        guard !active else { throw CatalogError.invalid("A benchmark is already running.") }
        let lock = try RunLock(directory: directory)
        defer { lock.unlock() }
        active = true
        let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                                                            reason: "Running a local benchmark")
        defer {
            ProcessInfo.processInfo.endActivity(activity)
            active = false
        }
        var (manifest, questions) = try store.loadSnapshot(in: directory)
        let runDefaults = GenerationDefaults(systemPrompts: manifest.systemPrompts ?? defaults.systemPrompts,
            generation: defaults.generation, modelOverrides: defaults.modelOverrides)
        var responses = try RunStore.indexedResponses(store.loadResponses(in: directory))
        // JSON is durable per answer. Rebuild the summaries once, under the run lock.
        var attemptedRefresh = false
        func refreshMarkdown() -> RunEvent? {
            guard !attemptedRefresh else { return nil }
            attemptedRefresh = true
            do {
                try store.refreshMarkdown(questions: questions, manifest: manifest,
                                          responses: responses, in: directory)
                return nil
            } catch {
                return .markdownWarning("Markdown summaries may be missing or outdated. Check the by_question folder and available space, then choose Run → Rebuild Markdown Summaries. \(error.localizedDescription)")
            }
        }
        try Task.checkCancellation()
        manifest.state = "running"
        try store.saveManifest(manifest, in: directory)
        let total = manifest.models.count * questions.questions.count
        var index = 0
        var pendingUnload: ModelLoad?
        do {
            for modelIndex in manifest.models.indices {
                try Task.checkCancellation()
                manifest.models[modelIndex].queried = true
                try store.saveManifest(manifest, in: directory)
                let model = manifest.models[modelIndex]
                var parameters = model.generationParameters ?? defaults.parameters(for: model.queryID ?? model.id)
                // Old snapshots include a provider-wide max_tokens. Its value
                // is now the local visible answer budget, even on retry.
                parameters.removeValue(forKey: "max_tokens")
                let maximum = ResponseEligibility.maxTokens(for: model, manifest: manifest)
                var cacheParameters = parameters
                cacheParameters["visible_output_limit"] = .number(Double(maximum))
                cacheParameters["output_tokenizer"] = .string(AnswerTokenizer.name)
                cacheParameters["query_timeout_seconds"] = .number(Double(manifest.queryTimeoutSeconds))
                if let requested = manifest.requestedContextTokens {
                    cacheParameters["context_length"] = .number(Double(requested))
                }
                let validation = manifest.validation
                func isComplete(_ question: Question, in index: [ResponseKey: StoredResponse]) -> Bool {
                    ResponseEligibility.classify(index[ResponseKey(question: question.id, model: model.id)],
                        validation: validation, maxTokens: maximum, requireCurrentProcessing: model.provider != nil) == .usable
                }
                if let cache, reuseCache, let fingerprint = model.artifactFingerprint {
                    for question in questions.questions where !isComplete(question, in: responses) {
                        try Task.checkCancellation()
                        var hit: StoredResponse?
                        do {
                            let key = try await cache.key(provider: (model.provider ?? "") + "|" + (manifest.providerHost ?? ""), model: model.id + ":" + fingerprint,
                                question: question, systemPrompt: runDefaults.systemPrompt(for: question), parameters: cacheParameters)
                            hit = try await cache.lookup(key, validation: manifest.validation, maxTokens: maximum)
                        } catch { await onEvent(.warning("Cache read failed: \(error.localizedDescription)")) }
                        if let hit {
                            let cached = StoredResponse(questionID: question.id, modelID: model.id, text: hit.text,
                                finishReason: hit.finishReason, elapsedSeconds: hit.elapsedSeconds,
                                firstOutputSeconds: hit.firstOutputSeconds, promptTokens: hit.promptTokens,
                                completionTokens: hit.completionTokens, outputTokens: hit.outputTokens, error: nil, cached: true, outputTokenizer: hit.outputTokenizer,
                                reportedModelID: hit.reportedModelID,
                                modelIdentityVerified: hit.modelIdentityVerified, answerProcessingVersion: hit.answerProcessingVersion)
                            try store.saveResponse(cached, in: directory)
                            responses[cached.key] = cached
                            await onEvent(.saved(cached))
                        }
                    }
                }
                var failure: String?
                var query = model.queryID ?? model.id
                let isUnsloth = model.provider == "unsloth"
                var monitor = TruncationMonitor(limit: maximum)
                if questions.questions.contains(where: { !isComplete($0, in: responses) }) {
                    try Task.checkCancellation()
                    let result = try await warmUp(model, parameters: parameters, context: manifest.requestedContextTokens,
                                                  vision: questions.isVision, monitor: monitor, client: client, onEvent: onEvent)
                    manifest.models[modelIndex] = result.model
                    query = result.queryID
                    failure = result.failure
                    pendingUnload = result.unload
                    try store.saveManifest(manifest, in: directory)
                    await onEvent(.modelUpdated(manifest.models[modelIndex]))
                }
                for question in questions.questions {
                    try Task.checkCancellation()
                    index += 1
                    if isComplete(question, in: responses) { continue }
                    await onEvent(.started(model: model.id, question: question.id, index: index, total: total))
                    let messages = [
                        ChatMessage(role: "system", text: runDefaults.systemPrompt(for: question)),
                        ChatMessage(role: "user", text: question.text, images: question.images)
                    ]
                    let stored: StoredResponse
                    do {
                        if let failure { throw CatalogError.invalid(failure) }
                        let queryID = query
                        let timeout = manifest.queryTimeoutSeconds
                        let result = try await withThrowingTaskGroup(of: CompletionResult.self) { group in
                            group.addTask { [parameters] in
                                try await client.complete(model: queryID, messages: messages,
                                                          parameters: parameters, isUnsloth: isUnsloth,
                                                          purpose: .question(outputLimit: maximum, timeoutSeconds: timeout))
                            }
                            if timeout > 0 {
                                group.addTask {
                                    try await Task.sleep(for: .seconds(timeout))
                                    throw QuestionTimeout(seconds: timeout)
                                }
                            }
                            guard let response = try await group.next() else { throw RuntimeError.invalidResponse }
                            group.cancelAll()
                            return response
                        }
                        let answer = result.visibleOutputFiltered ? result.content : ThinkingFilter.strip(result.content)
                        let empty = answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        if empty && result.finishReason != "length" {
                            throw CatalogError.invalid("The model returned an empty response.")
                        }
                        stored = StoredResponse(questionID: question.id, modelID: model.id, text: answer,
                            finishReason: result.finishReason, elapsedSeconds: result.elapsedSeconds,
                            firstOutputSeconds: answer == result.content ? result.firstOutputSeconds : nil,
                            promptTokens: result.usage?.promptTokens, completionTokens: result.usage?.completionTokens,
                            outputTokens: result.outputTokens,
                            error: empty ? "The runtime reached its context or generation token limit before producing a visible answer." : nil,
                            cached: false, outputTokenizer: result.outputTokens == nil ? nil : AnswerTokenizer.name,
                            reportedModelID: result.model.isEmpty ? nil : result.model,
                            modelIdentityVerified: result.identityVerified, answerProcessingVersion: ThinkingFilter.version)
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch {
                        if Task.isCancelled { throw CancellationError() }
                        if case RuntimeError.wrongModel = error { failure = error.localizedDescription }
                        stored = StoredResponse(questionID: question.id, modelID: model.id, text: "",
                            finishReason: error is QuestionTimeout ? "timeout" : "error", elapsedSeconds: nil, firstOutputSeconds: nil,
                            promptTokens: nil, completionTokens: nil, outputTokens: nil,
                            error: error.localizedDescription, cached: false)
                    }
                    try store.saveResponse(stored, in: directory)
                    responses[stored.key] = stored
                    await onEvent(.saved(stored))
                    if let warning = monitor.observe(stored) {
                        manifest.models[modelIndex].truncationWarning = warning
                        try store.saveManifest(manifest, in: directory)
                        await onEvent(.modelUpdated(manifest.models[modelIndex]))
                    }
                    if let cache, reuseCache, let fingerprint = model.artifactFingerprint, stored.error == nil,
                       manifest.requestedContextTokens == nil || manifest.requestedContextTokens == manifest.models[modelIndex].loadedContextTokens {
                        do {
                            let key = try await cache.key(provider: (model.provider ?? "") + "|" + (manifest.providerHost ?? ""), model: model.id + ":" + fingerprint,
                                question: question, systemPrompt: runDefaults.systemPrompt(for: question), parameters: cacheParameters)
                            try await cache.save(stored, key: key, validation: manifest.validation, maxTokens: maximum)
                        } catch { await onEvent(.warning("Cache write failed: \(error.localizedDescription)")) }
                    }

                }
                if let loaded = pendingUnload {
                    pendingUnload = nil
                    try await releaseInstance(loaded, client: client)
                }
            }
            try Task.checkCancellation()
            if questions.isVision {
                let (report, folder) = try VisionScoring.generate(in: directory, manifest: manifest,
                    set: questions, responses: Array(responses.values))
                await onEvent(.report(report, folder.appending(path: "report.json")))
            }
            if let warning = refreshMarkdown() { await onEvent(warning) }
            manifest.state = "inference_complete"
            manifest.completedAt = ISO8601DateFormatter().string(from: Date())
            try store.saveManifest(manifest, in: directory)
        } catch {
            if let loaded = pendingUnload {
                do { try await releaseInstance(loaded, client: client) }
                catch { await onEvent(.warning(error.localizedDescription)) }
            }
            manifest.state = "interrupted"
            try? store.saveManifest(manifest, in: directory)
            if let warning = refreshMarkdown() { await onEvent(warning) }
            throw error
        }
    }

    private func warmUp(
        _ model: RunModel, parameters: [String: JSONValue], context requested: Int?,
        vision: Bool, monitor: TruncationMonitor, client: any CompletionClient, onEvent: @Sendable (RunEvent) async -> Void
    ) async throws -> (model: RunModel, queryID: String, unload: ModelLoad?, failure: String?) {
        var failure: String?
        var pendingUnload: ModelLoad?
        var query = model.queryID ?? model.id
        let isUnsloth = model.provider == "unsloth"
        await onEvent(.warming(model: model.id))
        var warmupParameters = parameters
        warmupParameters["thinking"] = .bool(false)
        warmupParameters["enable_thinking"] = .bool(false)
        var updated = model
        updated.warmupSeconds = nil
        updated.loadedContextTokens = nil
        updated.truncationWarning = nil
        updated.attemptedContextTokens = nil
        let sizes = requested.map { [$0, $0 - $0 / 4, $0 / 2] } ?? [0]
        var loadID = query
        for size in sizes {
            try Task.checkCancellation()
            let detail = size > 0 ? " with \(size.formatted()) context tokens" : ""
            await onEvent(.warning("Unloading previous models before loading \(model.id)\(detail)…"))
            do {
                loadID = try await client.prepareForLoad(model: loadID, isUnsloth: isUnsloth)
            } catch {
                try Task.checkCancellation()
                throw CatalogError.invalid("Could not clear the runtime before loading \(model.id). \(error.localizedDescription)")
            }
            try Task.checkCancellation()
            let started = ContinuousClock.now
            do {
                if size > 0 {
                    updated.attemptedContextTokens = (updated.attemptedContextTokens ?? []) + [size]
                }
                await onEvent(.warning("Loading \(model.id)\(detail)…"))
                let loaded = try await client.load(model: loadID, context: size, isUnsloth: isUnsloth, vision: vision)
                pendingUnload = loaded
                query = loaded.queryID
                try Task.checkCancellation()
                _ = try await client.complete(model: query,
                    messages: [ChatMessage(role: "user", text: "Reply with OK.")],
                    parameters: warmupParameters, isUnsloth: isUnsloth, purpose: .warmup)
                let duration = started.duration(to: .now).components
                updated.warmupSeconds = Double(duration.seconds) + Double(duration.attoseconds) / 1e18
                updated.warmupError = nil
                let context = await client.loadedContext(model: query, isUnsloth: isUnsloth) ?? loaded.context
                updated.loadedContextTokens = context
                updated.truncationWarning = monitor.preflight(context: context)
                if size > 0, context != size {
                    let actual = context.map { "\($0.formatted()) tokens" } ?? "no context size"
                    updated.truncationWarning = "Requested \(size.formatted()) tokens, but the runtime reported \(actual)."
                }
            } catch {
                if let loaded = pendingUnload {
                    pendingUnload = nil
                    try await releaseInstance(loaded, client: client)
                }
                if Task.isCancelled || error is CancellationError { throw CancellationError() }
                if let runtimeError = error as? RuntimeError {
                    switch runtimeError {
                    case _ where runtimeError.isMemoryRefusal:
                        if size != sizes.last { continue }
                    case .http(409), .server(409, _):
                        throw CatalogError.invalid("The runtime is busy. Resume the test when it is idle. \(error.localizedDescription)")
                    default: break
                    }
                }
                updated.warmupError = error.localizedDescription
                // Never let a chat request implicitly load after a failed load or released warmup.
                failure = error.localizedDescription
            }
            break
        }
        return (updated, query, pendingUnload, failure)
    }

    private func releaseInstance(_ loaded: ModelLoad, client: any CompletionClient) async throws {
        // Stop Test cancels the benchmark task. Cleanup still needs a live request.
        do {
            try await Task.detached {
                try await client.unload(instance: loaded.queryID, isUnsloth: loaded.isUnsloth)
            }.value
        } catch {
            throw CatalogError.invalid("Could not unload \(loaded.queryID). \(error.localizedDescription)")
        }
    }
}
