import Foundation

enum RunEvent: Sendable {
    case warming(model: String)
    case started(model: String, question: String, index: Int, total: Int)
    case warmed(RunModel)
    case saved(StoredResponse)
    case warning(String)
    case report(NativeReport, URL)
}

private struct QuestionTimeout: LocalizedError {
    var errorDescription: String? { "The model request timed out." }
}

actor RunCoordinator {
    private var active = false

    func execute(
        directory: URL, store: RunStore, client: any CompletionClient,
        defaults: GenerationDefaults, cache: ResponseCache? = nil, reuseCache: Bool = true,
        onEvent: @Sendable (RunEvent) async -> Void
    ) async throws {
        guard !active else { throw CatalogError.invalid("A benchmark is already running.") }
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
        func writeMarkdown(for question: Question, manifest: RunManifest, responses: [ResponseKey: StoredResponse]) throws {
            let related = manifest.models.compactMap { responses[ResponseKey(question: question.id, model: $0.id)] }
            try store.writeScoringInput(question: question, manifest: manifest, responses: related, in: directory)
        }
        for question in questions.questions {
            try Task.checkCancellation()
            try writeMarkdown(for: question, manifest: manifest, responses: responses)
        }
        manifest.state = "running"
        try store.saveManifest(manifest, in: directory)
        let total = manifest.models.count * questions.questions.count
        var index = 0
        do {
            for modelIndex in manifest.models.indices {
                try Task.checkCancellation()
                manifest.models[modelIndex].queried = true
                try store.saveManifest(manifest, in: directory)
                let model = manifest.models[modelIndex]
                let parameters = model.generationParameters ?? defaults.parameters(for: model.queryID ?? model.id)
                let maximum = ResponseEligibility.maxTokens(for: model, manifest: manifest)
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
                                question: question, systemPrompt: runDefaults.systemPrompt(for: question), parameters: parameters)
                            hit = try await cache.lookup(key, validation: manifest.validation, maxTokens: ResponseEligibility.maxTokens(for: model, manifest: manifest))
                        } catch { await onEvent(.warning("Cache read failed: \(error.localizedDescription)")) }
                        if let hit {
                            let cached = StoredResponse(questionID: question.id, modelID: model.id, text: hit.text,
                                finishReason: hit.finishReason, elapsedSeconds: hit.elapsedSeconds,
                                firstOutputSeconds: hit.firstOutputSeconds, promptTokens: hit.promptTokens,
                                completionTokens: hit.completionTokens, outputTokens: hit.outputTokens, error: nil, cached: true, reportedModelID: hit.reportedModelID,
                                modelIdentityVerified: hit.modelIdentityVerified, answerProcessingVersion: hit.answerProcessingVersion)
                            try store.saveResponse(cached, in: directory)
                            responses[cached.key] = cached
                            await onEvent(.saved(cached))
                            try writeMarkdown(for: question, manifest: manifest, responses: responses)
                        }
                    }
                }
                var identityFailure = false
                if questions.questions.contains(where: { !isComplete($0, in: responses) }) {
                    try Task.checkCancellation()
                    await onEvent(.warming(model: model.id))
                    var warmupParameters = parameters
                    warmupParameters["max_tokens"] = .number(1)
                    warmupParameters["thinking"] = .bool(false)
                    warmupParameters["enable_thinking"] = .bool(false)
                    let started = ContinuousClock.now
                    do {
                        _ = try await client.complete(model: model.queryID ?? model.id,
                            messages: [ChatMessage(role: "user", text: "Reply with OK.")],
                            parameters: warmupParameters, isUnsloth: model.provider == "unsloth")
                        let duration = started.duration(to: .now).components
                        manifest.models[modelIndex].warmupSeconds = Double(duration.seconds) + Double(duration.attoseconds) / 1e18
                        manifest.models[modelIndex].warmupError = nil
                    } catch RuntimeError.wrongModel {
                        manifest.models[modelIndex].warmupError = RuntimeError.wrongModel.localizedDescription
                        identityFailure = true
                    } catch {
                        if Task.isCancelled { throw CancellationError() }
                        manifest.models[modelIndex].warmupError = error.localizedDescription
                    }
                    try store.saveManifest(manifest, in: directory)
                    await onEvent(.warmed(manifest.models[modelIndex]))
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
                        if identityFailure { throw RuntimeError.wrongModel }
                        let queryID = model.queryID ?? model.id
                        let isUnsloth = model.provider == "unsloth"
                        let timeout = manifest.queryTimeoutSeconds
                        let result = try await withThrowingTaskGroup(of: CompletionResult.self) { group in
                            group.addTask {
                                try await client.complete(model: queryID, messages: messages,
                                                          parameters: parameters, isUnsloth: isUnsloth)
                            }
                            if timeout > 0 {
                                group.addTask {
                                    try await Task.sleep(for: .seconds(timeout))
                                    throw QuestionTimeout()
                                }
                            }
                            guard let response = try await group.next() else { throw RuntimeError.invalidResponse }
                            group.cancelAll()
                            return response
                        }
                        let answer = result.visibleOutputFiltered ? result.content : ThinkingFilter.strip(result.content)
                        guard !answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                            throw CatalogError.invalid(result.finishReason == "length"
                                ? "The model reached its token limit before producing a visible answer."
                                : "The model returned an empty response.")
                        }
                        stored = StoredResponse(questionID: question.id, modelID: model.id, text: answer,
                            finishReason: result.finishReason, elapsedSeconds: result.elapsedSeconds,
                            firstOutputSeconds: answer == result.content ? result.firstOutputSeconds : nil,
                            promptTokens: result.usage?.promptTokens, completionTokens: result.usage?.completionTokens,
                            outputTokens: nil, error: nil, cached: false, reportedModelID: result.model.isEmpty ? nil : result.model,
                            modelIdentityVerified: result.identityVerified, answerProcessingVersion: ThinkingFilter.version)
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch {
                        if Task.isCancelled { throw CancellationError() }
                        if case RuntimeError.wrongModel = error { identityFailure = true }
                        stored = StoredResponse(questionID: question.id, modelID: model.id, text: "",
                            finishReason: error is QuestionTimeout ? "timeout" : "error", elapsedSeconds: nil, firstOutputSeconds: nil,
                            promptTokens: nil, completionTokens: nil, outputTokens: nil,
                            error: error.localizedDescription, cached: false)
                    }
                    try store.saveResponse(stored, in: directory)
                    responses[stored.key] = stored
                    await onEvent(.saved(stored))
                    try writeMarkdown(for: question, manifest: manifest, responses: responses)
                    if let cache, reuseCache, let fingerprint = model.artifactFingerprint, stored.error == nil {
                        do {
                            let key = try await cache.key(provider: (model.provider ?? "") + "|" + (manifest.providerHost ?? ""), model: model.id + ":" + fingerprint,
                                question: question, systemPrompt: runDefaults.systemPrompt(for: question), parameters: parameters)
                            try await cache.save(stored, key: key, validation: manifest.validation, maxTokens: ResponseEligibility.maxTokens(for: model, manifest: manifest))
                        } catch { await onEvent(.warning("Cache write failed: \(error.localizedDescription)")) }
                    }

                }
            }
            try Task.checkCancellation()
            if questions.isVision {
                let (report, folder) = try VisionScoring.generate(in: directory, manifest: manifest,
                    set: questions, responses: Array(responses.values))
                await onEvent(.report(report, folder.appending(path: "report.html")))
            }
            manifest.state = "inference_complete"
            manifest.completedAt = ISO8601DateFormatter().string(from: Date())
            try store.saveManifest(manifest, in: directory)
        } catch {
            manifest.state = "interrupted"
            try? store.saveManifest(manifest, in: directory)
            throw error
        }
    }
}
