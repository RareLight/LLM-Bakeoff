import Foundation
import Observation

struct RecoverableRun: Identifiable, Sendable {
    let directory: URL
    let manifest: RunManifest
    var id: URL { directory }
}

enum RunState: String {
    case ready, running, stopping, interrupted, failed, complete
    case inferenceComplete = "inference_complete"
}

/// Keep the original, token-redacted error for diagnostics and for older saved runs.
struct ResponseFailure: Hashable {
    let modelID: String
    let detail: String

    var summary: String? {
        guard modelID.hasPrefix("unsloth-studio/"), detail.localizedCaseInsensitiveContains("unified memory") else {
            return nil
        }
        if detail.localizedCaseInsensitiveContains("no context fits") {
            return "Unsloth needs more memory. Close other apps or use a smaller model."
        }
        if let match = detail.firstMatch(of: /The largest that fits is ([0-9,]+) tokens/) {
            return "Unsloth estimates that up to \(match.1) context tokens will fit in memory."
        }
        return nil
    }

    var diagnostic: String { "\(modelID): \(detail)" }
}

@MainActor @Observable
final class RunViewModel {
    private(set) var state: RunState = .ready
    private(set) var operation: UUID?
    var isBusy: Bool { operation != nil }
    var canStart: Bool { state == .ready && !isBusy }
    var canOpen: Bool { canStart }
    var canReset: Bool { state != .ready && !isBusy }
    var canStop: Bool { state == .running && task != nil }
    private(set) var previewQuestions: [String: Question] = [:]
    var isVision: Bool { !previewQuestions.isEmpty }
    private(set) var handoffURL: URL?

    func recordHandoff(_ url: URL, directory: URL, operation id: UUID) {
        guard operation == id, runDirectory == directory else { return }
        handoffURL = url
    }

    var canHandoff: Bool { canReset && runDirectory != nil && !isVision }
    var canResume: Bool {
        guard canReset, runDirectory != nil else { return false }
        return state == .interrupted || state == .failed ||
            (state == .inferenceComplete && (completed < total || responses.contains { response in
                guard let manifest = savedManifest, let model = manifest.models.first(where: { $0.id == response.modelID }) else { return false }
                return !ResponseEligibility.isUsable(response, model: model, manifest: manifest)
            }))
    }

    func reserveOperation() throws -> UUID {
        guard operation == nil else { throw CatalogError.invalid("Another run operation is in progress.") }
        let id = UUID()
        operation = id
        return id
    }

    func releaseOperation(_ id: UUID) {
        if operation == id { operation = nil }
    }
    var message = ""
    var currentModel = ""
    var currentQuestion = ""
    var completed: Int { responseIndex.count }
    var total = 0
    var runDirectory: URL?
    private var responseIndex: [ResponseKey: StoredResponse] = [:]
    var responses: [StoredResponse] { Array(responseIndex.values) }
    var failures: [ResponseFailure] {
        Set(responseIndex.values.compactMap { response in
            response.error.map { ResponseFailure(modelID: response.modelID, detail: $0) }
        }).sorted { ($0.modelID, $0.detail) < ($1.modelID, $1.detail) }
    }
    private var savedManifest: RunManifest?
    var requestedContext: Int? { savedManifest?.requestedContextTokens }
    var questionTimeout: Int? { savedManifest?.queryTimeoutSeconds }
    var responseLimit: Int? { savedManifest?.generationMaxTokens }
    var checkedModels: [RunModel] {
        savedManifest?.models.filter { $0.warmupSeconds != nil || $0.truncationWarning != nil || $0.attemptedContextTokens != nil } ?? []
    }
    var latestResponse: StoredResponse?
    var warmups: [String: Double] = [:]
    var warmupFailures = Set<String>()
    var reportURL: URL?
    var nativeReport: NativeReport?
    private(set) var markdownWarning: String?
    var cacheMessage: String?
    var resumeIdentityWarning: String?
    var recoverableRuns: [RecoverableRun] = []
    private var task: Task<Void, Never>?
    private let coordinator = RunCoordinator()
    private var responseCache: ResponseCache?
    private let inMemory: Bool
    private let preferences: UserDefaults
    private let runsRoot: URL?
    private(set) var dataFolder: AppDataFolder
    private var scanID: UUID?

    init(inMemory: Bool = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil,
         runsRoot: URL? = nil, preferences: UserDefaults = .standard) {
        self.runsRoot = runsRoot
        self.inMemory = inMemory
        self.preferences = preferences
        dataFolder = AppDataFolder(preferences: preferences)
    }

    func setDataFolder(_ url: URL?) throws {
        guard canStart else { throw CatalogError.invalid("Return to New Test before changing the data folder.") }
        let folder = AppDataFolder(root: url ?? AppDataFolder.standard)
        try folder.checkAccess()
        guard dataFolder != folder else { return }
        preferences.set(url?.path, forKey: AppDataFolder.preference)
        responseCache = nil
        cacheMessage = nil
        scanID = nil
        recoverableRuns = []
        dataFolder = folder
    }

    private func cacheIfEnabled(_ enabled: Bool) -> ResponseCache? {
        guard enabled else { return nil }
        if let responseCache { return responseCache }
        do {
            responseCache = try ResponseCache.open(in: inMemory ? nil : dataFolder)
        } catch {
            cacheMessage = "Response cache unavailable: \(error.localizedDescription)"
        }
        return responseCache
    }

    var summaries: [ModelMetrics] {
        guard let manifest = savedManifest else { return [] }
        let grouped = Dictionary(grouping: responses, by: \.modelID)
        return manifest.models.compactMap { model -> ModelMetrics? in
            guard let samples = grouped[model.id] else { return nil }
            return ModelMetrics(id: model.id, responses: samples,
                                maxTokens: ResponseEligibility.maxTokens(for: model, manifest: manifest))
        }
            .sorted { $0.id < $1.id }
    }

    private func defaultRunStore() throws -> RunStore {
        if let runsRoot { return RunStore(root: runsRoot) }
        try dataFolder.checkAccess()
        return RunStore(root: dataFolder.runs)
    }

    func findInterruptedRuns() async {
        let id = UUID()
        scanID = id
        do {
            let store = try defaultRunStore()
            let runs = try await Task.detached {
                try store.interruptedRuns().map { RecoverableRun(directory: $0.directory, manifest: $0.manifest) }
            }.value
            if scanID == id { recoverableRuns = runs }
        } catch {
            guard scanID == id else { return }
            recoverableRuns = []
            cacheMessage = "Could not find interrupted tests: \(error.localizedDescription)"
        }
    }

    func clearInterruptedRuns(_ confirmed: [RecoverableRun]) async throws {
        guard canStart else { throw CatalogError.invalid("A test is already open.") }
        let id = try reserveOperation()
        defer { releaseOperation(id) }
        let store = try defaultRunStore()
        let result = await Task.detached { try store.clearInterrupted(confirmed) }.result
        await findInterruptedRuns()
        try result.get()
    }

    func start(
        questionSet: QuestionSet, models: [LocalModel], provider: String, runtime: LocalRuntime,
        provenance: QuestionSelectionProvenance, responseLimit: Int, contextSize: Int = 0,
        timeoutSeconds: Int = GenerationDefaults.defaultTimeoutSeconds, reuseCache: Bool, operation id: UUID
    ) async throws {
        guard operation == id, state == .ready else { throw CatalogError.invalid("The test is no longer ready to start.") }
        _ = try questionSet.runnable()
        if questionSet.isVision, let unsupported = models.first(where: { $0.supportsVision != true }) {
            throw CatalogError.invalid("Cannot confirm image support for \(unsupported.id). Select a vision model.")
        }
        let defaults = try GenerationDefaults.load()
        guard responseLimit == 0 || GenerationDefaults.responseLimits.contains(responseLimit) else {
            throw CatalogError.invalid("Select a response limit in Settings.")
        }
        guard contextSize == 0 || GenerationDefaults.contextSizes.contains(contextSize) else {
            throw CatalogError.invalid("Select a context size in Settings.")
        }
        guard timeoutSeconds > 0 else {
            throw CatalogError.invalid("Enter a positive time limit in seconds in Settings.")
        }
        let runModels = models.map { model in
            let id = provider == "unsloth" ? "unsloth-studio/" + model.id : model.id
            let safeID = String(id.replacingOccurrences(of: #"[^\w\-.]"#, with: "_", options: .regularExpression).prefix(200))
            return RunModel(id: id, safeID: safeID, queried: false, queryID: model.id,
                provider: provider, generationParameters: LocalRuntime.effectiveParameters(defaults.parameters(for: model.id), isUnsloth: provider == "unsloth"),
                artifactFingerprint: model.fingerprint(vision: questionSet.isVision))
        }
        guard Set(runModels.map(\.safeID)).count == runModels.count else {
            throw CatalogError.invalid("Selected model IDs produce duplicate output identifiers.")
        }
        let store = try defaultRunStore()
        let directory = try await Task.detached {
            try store.create(questions: questionSet, models: runModels, maxTokens: responseLimit,
                             provenance: provenance, timeoutSeconds: timeoutSeconds, providerHost: runtime.baseURL.absoluteString,
                             systemPrompts: defaults.systemPrompts, validation: defaults.validation,
                             contextTokens: contextSize == 0 ? nil : contextSize)
        }.value
        resumeIdentityWarning = provider == "lm-studio"
            ? "LM Studio does not provide a verified model file identity. Make sure the same model files are loaded before resuming."
            : nil
        savedManifest = try store.loadManifest(in: directory)
        previewQuestions = questionSet.previewQuestions
        beginExecution(directory: directory, store: store, runtime: runtime, defaults: defaults,
                       total: questionSet.questions.count * models.count, reuseCache: reuseCache, operation: id)
    }

    func resume(directory: URL, reuseCache: Bool, cacheRoot: URL, lmStudioHost: String, unslothHost: String) async throws {
        guard canResume, directory == runDirectory else { throw CatalogError.invalid("This test cannot be resumed now.") }
        let id = try reserveOperation()
        defer { if task == nil { releaseOperation(id) } }
        let store = RunStore(root: directory.deletingLastPathComponent())
        let (manifest, questions) = try await Task.detached { try store.loadSnapshot(in: directory) }.value
        let providers = Set(manifest.models.map(\.provider))
        guard providers.count == 1, let raw = providers.first ?? nil, let provider = RuntimeProvider(rawValue: raw) else {
            throw CatalogError.invalid("The run does not identify one supported provider.")
        }
        let endpoint = try RuntimeEndpoint.trustedResume(saved: manifest.providerHost,
            configured: provider == .unsloth ? unslothHost : lmStudioHost)
        let token = provider == .unsloth ? try CredentialStore().unslothToken(for: endpoint) : nil
        let runtime = LocalRuntime(baseURL: endpoint.url, token: token)
        let responses = try await Task.detached {
            let scoped = directory.startAccessingSecurityScopedResource()
            defer { if scoped { directory.stopAccessingSecurityScopedResource() } }
            return try RunStore.indexedResponses(store.loadResponses(in: directory))
        }.value
        let pending = manifest.models.filter { model in
            questions.questions.contains { question in
                !ResponseEligibility.isUsable(responses[ResponseKey(question: question.id, model: model.id)],
                                              model: model, manifest: manifest)
            }
        }
        if !pending.isEmpty {
            _ = try questions.runnable()
            guard pending.allSatisfy({ $0.generationParameters != nil && manifest.systemPrompts != nil }) else {
                throw CatalogError.invalid("This run lacks saved generation settings. Start a fresh run from its question set.")
            }
            let available = if provider == .unsloth {
                try await UnslothDiscovery(runtime: runtime, cacheRoot: cacheRoot).models()
            } else {
                try await runtime.lmStudioModels()
            }
            for model in pending {
                guard let current = available.first(where: { $0.id == (model.queryID ?? model.id) }),
                      !questions.isVision || current.supportsVision == true,
                      provider == .lmStudio || (model.artifactFingerprint != nil && current.fingerprint(vision: questions.isVision) == model.artifactFingerprint) else {
                    throw CatalogError.invalid("The original model \(model.id) cannot be verified. Start a fresh run from the saved question set.")
                }
            }
        }
        savedManifest = manifest
        responseIndex = responses
        previewQuestions = questions.previewQuestions
        beginExecution(directory: directory, store: store, runtime: runtime, defaults: try GenerationDefaults.load(),
                       total: questions.questions.count * manifest.models.count, reuseCache: reuseCache, operation: id)
    }

    func open(directory: URL) async throws {
        guard canOpen else { throw CatalogError.invalid("Another test is open or an operation is in progress.") }
        let id = try reserveOperation()
        defer { releaseOperation(id) }
        let (manifest, questions, index, savedReportURL, savedReport) = try await Task.detached {
            let scoped = directory.startAccessingSecurityScopedResource()
            defer { if scoped { directory.stopAccessingSecurityScopedResource() } }
            guard try directory.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else {
                throw CatalogError.invalid("Choose the saved run folder containing manifest.json.")
            }
            let store = RunStore(root: directory.deletingLastPathComponent())
            let (manifest, questions) = try store.loadSnapshot(in: directory)
            let saved = try store.loadResponses(in: directory)
            let index = try RunStore.indexedResponses(saved)
            let url = try WorkReportImporter.latestReport(in: directory, manifest: manifest, responses: saved)
            let report = try url.map {
                var saved = try JSONDecoder().decode(NativeReport.self, from: Data(contentsOf: $0))
                saved.restoreGroups(from: questions)
                return saved
            }
            return (manifest, questions, index, url, report)
        }.value
        resumeIdentityWarning = manifest.models.contains { $0.provider == "lm-studio" }
            ? "LM Studio does not provide a verified model file identity. Make sure the same model files are loaded before resuming."
            : nil
        runDirectory = directory
        previewQuestions = questions.previewQuestions
        responseIndex = index
        savedManifest = manifest
        total = questions.questions.count * manifest.models.count
        currentModel = ""
        currentQuestion = ""
        warmups = Dictionary(uniqueKeysWithValues: manifest.models.compactMap { model in
            model.warmupSeconds.map { (model.id, $0) }
        })
        warmupFailures = Set(manifest.models.filter { $0.warmupError != nil }.map(\.id))
        reportURL = savedReportURL ?? manifest.reportFile.map { directory.appendingPathComponent($0) }
        nativeReport = savedReport
        switch manifest.state {
        case "complete": state = .complete; message = "Test completed."
        case "inference_complete", "scoring":
            state = .inferenceComplete
            message = isVision ? "Vision test finished." : "Inference finished."
        case "preparing", "running", "interrupted", "failed":
            state = .interrupted
            message = "This test can be resumed."
        default:
            state = .complete
            message = "This run has an unrecognized saved state."
        }
    }

    private func beginExecution(
        directory: URL, store: RunStore, runtime: LocalRuntime, defaults: GenerationDefaults,
        total: Int, reuseCache: Bool, operation id: UUID
    ) {
        runDirectory = directory
        self.total = total
        latestResponse = nil
        currentModel = ""
        currentQuestion = ""
        markdownWarning = nil
        handoffURL = nil
        reportURL = nil
        nativeReport = nil
        state = .running
        message = "Preparing test…"
        task = Task {
            defer {
                if operation == id {
                    task = nil
                    releaseOperation(id)
                }
            }
            let scoped = directory.startAccessingSecurityScopedResource()
            defer { if scoped { directory.stopAccessingSecurityScopedResource() } }
            do {
                try await coordinator.execute(directory: directory, store: store, client: runtime,
                                              defaults: defaults, cache: cacheIfEnabled(reuseCache), reuseCache: reuseCache) { event in
                    await self.handle(event, operation: id)
                }
                state = .inferenceComplete
                message = isVision ? "Vision test scored locally." : "Inference finished."
            } catch is CancellationError {
                state = .interrupted
                message = "Test stopped. Completed responses were saved."
            } catch {
                state = .failed
                message = error.localizedDescription
            }
        }
    }

    func rebuildMarkdown() async {
        guard canReset, let directory = runDirectory, let runID = savedManifest?.runID else { return }
        do {
            let id = try reserveOperation()
            defer { releaseOperation(id) }
            try await Task.detached {
                let scoped = directory.startAccessingSecurityScopedResource()
                defer { if scoped { directory.stopAccessingSecurityScopedResource() } }
                let lock = try RunLock(directory: directory)
                defer { lock.unlock() }
                let store = RunStore(root: directory.deletingLastPathComponent())
                let (manifest, set) = try store.loadSnapshot(in: directory)
                guard manifest.runID == runID else {
                    throw CatalogError.invalid("The saved run has changed. Reopen the run folder.")
                }
                let index = try RunStore.indexedResponses(store.loadResponses(in: directory))
                try store.refreshMarkdown(questions: set, manifest: manifest, responses: index, in: directory)
            }.value
            markdownWarning = nil
            message = "Markdown summaries rebuilt in by_question."
        } catch {
            markdownWarning = "Could not rebuild Markdown summaries. \(error.localizedDescription)"
        }
    }

    func stop() {
        guard canStop else { return }
        state = .stopping
        task?.cancel()
    }

    func reset() {
        guard canReset else { return }
        state = .ready
        previewQuestions = [:]
        message = ""
        currentModel = ""
        currentQuestion = ""
        total = 0
        runDirectory = nil
        markdownWarning = nil
        handoffURL = nil
        reportURL = nil
        nativeReport = nil
        responseIndex = [:]
        savedManifest = nil
        latestResponse = nil
        warmups = [:]
        warmupFailures = []
        resumeIdentityWarning = nil
    }

    private func handle(_ event: RunEvent, operation id: UUID) {
        guard operation == id else { return }
        switch event {
        case let .warming(model):
            currentModel = model
            currentQuestion = ""
            message = "Warming model…"
        case let .started(model, question, index, total):
            currentModel = model
            currentQuestion = question
            self.total = total
            message = "Question \(index) of \(total)"
        case let .modelUpdated(model):
            if let index = savedManifest?.models.firstIndex(where: { $0.id == model.id }) {
                savedManifest?.models[index] = model
            }
            warmups[model.id] = model.warmupSeconds
            if model.warmupError == nil { warmupFailures.remove(model.id) }
            else { warmupFailures.insert(model.id) }
        case let .saved(response):
            responseIndex[response.key] = response
            latestResponse = response.cached || response.error != nil ? nil : response
            if let error = response.error {
                message = ResponseFailure(modelID: response.modelID, detail: error).summary ?? error
            }
        case let .markdownWarning(warning):
            markdownWarning = warning
        case let .warning(warning):
            message = warning
        case let .report(report, url):
            nativeReport = report
            reportURL = url
        }
    }
}
