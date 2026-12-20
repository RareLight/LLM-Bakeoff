import Foundation
import CryptoKit

struct QuestionSelectionProvenance: Codable, Sendable {
    let mode: String
    let sourceNames: [String]
    let requestedCount: Int
    let categoryAllocation: [String: Int]
    let samplingSeed: String?
    let samplingVersion: Int?

    enum CodingKeys: String, CodingKey {
        case mode
        case sourceNames = "source_names", requestedCount = "requested_count"
        case categoryAllocation = "category_allocation", samplingSeed = "sampling_seed"
        case samplingVersion = "sampling_version"
    }
}

struct RunManifest: Codable, Sendable {
    let version: Int
    let runID: String
    let startedAt: String
    var completedAt: String?
    let questionsFile: String
    let questionCount: Int
    var models: [RunModel]
    let byQuestionDir: String
    let scoresDir: String
    let reportsDir: String
    let generationMaxTokens: Int
    let queryTimeoutSeconds: Int
    let questionFingerprint: String
    let questionSelection: QuestionSelectionProvenance
    let providerHost: String?
    let systemPrompts: [String: String]?
    var reportFile: String?
    var state: String
    var requestedContextTokens: Int? = nil
    var validation: [String: JSONValue]? = nil

    enum CodingKeys: String, CodingKey {
        case version, models, state, validation
        case runID = "run_id", startedAt = "started_at", completedAt = "completed_at"
        case questionsFile = "questions_file", questionCount = "question_count"
        case byQuestionDir = "by_question_dir", scoresDir = "scores_dir", reportsDir = "reports_dir"
        case requestedContextTokens = "requested_context_tokens"
        case generationMaxTokens = "generation_max_tokens"
        case queryTimeoutSeconds = "query_timeout_seconds"
        case questionFingerprint = "question_fingerprint", questionSelection = "question_selection"
        case providerHost = "provider_host"
        case systemPrompts = "system_prompts"
        case reportFile = "report_file"
    }
}

struct RunModel: Codable, Sendable {
    let id: String
    let safeID: String
    var queried: Bool
    var queryID: String? = nil
    var provider: String? = nil
    var generationParameters: [String: JSONValue]? = nil
    var warmupSeconds: Double? = nil
    var warmupError: String? = nil
    var attemptedContextTokens: [Int]? = nil
    var loadedContextTokens: Int? = nil
    var truncationWarning: String? = nil
    var artifactFingerprint: String? = nil

    enum CodingKeys: String, CodingKey {
        case id, queried, provider
        case safeID = "safe_id"
        case queryID = "query_id", generationParameters = "generation_params"
        case warmupSeconds = "warmup_seconds", warmupError = "warmup_error"
        case artifactFingerprint = "artifact_fingerprint"
        case attemptedContextTokens = "attempted_context_tokens"
        case loadedContextTokens = "loaded_context_tokens", truncationWarning = "truncation_warning"
    }
}

struct StoredResponse: Codable, Sendable {
    let questionID: String
    let modelID: String
    let text: String
    let finishReason: String?
    let elapsedSeconds: Double?
    let firstOutputSeconds: Double?
    let promptTokens: Int?
    let completionTokens: Int?
    let outputTokens: Int?
    let error: String?
    let cached: Bool
    var outputTokenizer: String? = nil
    var reportedModelID: String? = nil
    var modelIdentityVerified: Bool? = nil
    var answerProcessingVersion: Int? = nil

    var key: ResponseKey { ResponseKey(question: questionID, model: modelID) }
}

struct ResponseKey: Hashable, Sendable {
    let question: String
    let model: String
}

struct RunStore: Sendable {
    let root: URL

    /// Discover recoverable runs from their authoritative manifests, including after a crash.
    func interruptedRuns() throws -> [(directory: URL, manifest: RunManifest)] {
        guard FileManager.default.fileExists(atPath: root.path) else { return [] }
        let directories = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        return directories.compactMap { directory in
            guard let manifest = recoverableManifest(in: directory) else { return nil }
            return (directory, manifest)
        }.sorted { $0.manifest.startedAt > $1.manifest.startedAt }
    }

    private func recoverableManifest(in directory: URL) -> RunManifest? {
        guard let values = try? directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
              values.isDirectory == true, values.isSymbolicLink != true,
              let manifest = try? loadManifest(in: directory),
              ["preparing", "running", "interrupted", "failed", "scoring"].contains(manifest.state),
              (try? loadQuestions(in: directory, manifest: manifest)) != nil else { return nil }
        return manifest
    }

    // Only act on the confirmed list. A different window or process may have resumed a run.
    func clearInterrupted(_ confirmed: [RecoverableRun],
                          trash: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }) throws {
        var skipped = 0
        for saved in confirmed {
            let directory = root.appending(component: saved.directory.lastPathComponent, directoryHint: .isDirectory)
            guard directory.standardizedFileURL.path == saved.directory.standardizedFileURL.path,
                  let lock = try? RunLock(directory: directory) else {
                skipped += 1
                continue
            }
            defer { lock.unlock() }
            guard let current = recoverableManifest(in: directory),
                  current.runID == saved.manifest.runID, current.questionFingerprint == saved.manifest.questionFingerprint,
                  current.state == saved.manifest.state else {
                skipped += 1
                continue
            }
            try trash(directory)
        }
        if skipped > 0 {
            throw CatalogError.invalid("Skipped \(skipped) runs that changed, are active or are no longer available.")
        }
    }

    func create(
        questions: QuestionSet, models: [RunModel], maxTokens: Int,
        provenance: QuestionSelectionProvenance, timeoutSeconds: Int = GenerationDefaults.defaultTimeoutSeconds, providerHost: String? = nil,
        systemPrompts: [String: String]? = nil, validation: [String: JSONValue]? = nil,
        contextTokens: Int? = nil, started: Date = .now
    ) throws -> URL {
        _ = try questions.validated()
        guard !models.isEmpty else { throw CatalogError.invalid("Select at least one model.") }
        let id = UUID().uuidString.lowercased()
        let timestamp = started.ISO8601Format(.init(includingFractionalSeconds: true))
        // Finder displays colons as slashes. Keep the ISO timestamp intact in the manifest.
        let folderName = timestamp.replacingOccurrences(of: ":", with: "-").replacingOccurrences(of: "/", with: "-")
        let manager = FileManager.default
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        var dir = root.appending(component: folderName, directoryHint: .isDirectory)
        do {
            try manager.createDirectory(at: dir, withIntermediateDirectories: false)
        } catch CocoaError.fileWriteFileExists {
            dir = root.appending(component: folderName + "-" + id, directoryHint: .isDirectory)
            try manager.createDirectory(at: dir, withIntermediateDirectories: false)
        }
        do {
            for folder in ["by_question", "responses", "scores", "reports", "logs"] {
                try manager.createDirectory(at: dir.appendingPathComponent(folder), withIntermediateDirectories: true)
            }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let snapshot = try encoder.encode(questions)
            try snapshot.write(to: dir.appendingPathComponent("questions.json"), options: .atomic)
            let fingerprint = SHA256.hash(data: snapshot).map { String(format: "%02x", $0) }.joined()
            var rules = validation ?? [:]
            if questions.isVision { rules["min_response_chars"] = .number(1) }
            let manifest = RunManifest(version: 2, runID: id, startedAt: timestamp,
                questionsFile: "questions.json", questionCount: questions.questions.count, models: models,
                byQuestionDir: "by_question", scoresDir: "scores", reportsDir: "reports",
                generationMaxTokens: maxTokens, queryTimeoutSeconds: timeoutSeconds, questionFingerprint: fingerprint,
                questionSelection: provenance, providerHost: providerHost, systemPrompts: systemPrompts,
                reportFile: nil, state: "preparing", requestedContextTokens: contextTokens,
                validation: questions.isVision ? rules : validation)
            try encoder.encode(manifest).write(to: dir.appendingPathComponent("manifest.json"), options: .atomic)
        } catch {
            try? manager.removeItem(at: dir)
            throw error
        }
        return dir
    }

    func saveResponse(_ response: StoredResponse, in directory: URL) throws {
        let identity = try JSONEncoder().encode([response.questionID, response.modelID])
        let name = SHA256.hash(data: identity).map { String(format: "%02x", $0) }.joined()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(response).write(
            to: directory.appendingPathComponent("responses").appendingPathComponent("\(name).json"),
            options: .atomic
        )
    }

    func loadResponses(in directory: URL) throws -> [StoredResponse] {
        let responseDir = directory.appendingPathComponent("responses", isDirectory: true)
        let files = try FileManager.default.contentsOfDirectory(
            at: responseDir, includingPropertiesForKeys: nil
        ).filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        return try files.map { try JSONDecoder().decode(StoredResponse.self, from: Data(contentsOf: $0)) }
    }

    static func indexedResponses(_ responses: [StoredResponse]) throws -> [ResponseKey: StoredResponse] {
        try responses.reduce(into: [:]) { index, response in
            guard index.updateValue(response, forKey: response.key) == nil else {
                throw CatalogError.invalid("This run contains duplicate response records.")
            }
        }
    }

    func loadSnapshot(in directory: URL) throws -> (RunManifest, QuestionSet) {
        let manifest = try loadManifest(in: directory)
        return (manifest, try loadQuestions(in: directory, manifest: manifest))
    }

    func loadManifest(in directory: URL) throws -> RunManifest {
        let manifest = try JSONDecoder().decode(
            RunManifest.self, from: Data(contentsOf: directory.appendingPathComponent("manifest.json"))
        )
        guard (1...2).contains(manifest.version),
              manifest.requestedContextTokens.map({ GenerationDefaults.contextSizes.contains($0) }) ?? true,
              manifest.questionCount > 0, !manifest.models.isEmpty,
              Set(manifest.models.map(\.id)).count == manifest.models.count,
              Set(manifest.models.map(\.safeID)).count == manifest.models.count else {
            throw CatalogError.invalid("The saved run has an unsupported or inconsistent manifest.")
        }
        return manifest
    }

    private func loadQuestions(in directory: URL, manifest: RunManifest) throws -> QuestionSet {
        let data = try Data(contentsOf: directory.appendingPathComponent("questions.json"))
        let fingerprint = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard fingerprint == manifest.questionFingerprint else {
            throw CatalogError.invalid("The saved question snapshot does not match its manifest.")
        }
        let questions = try JSONDecoder().decode(QuestionSet.self, from: data).validated()
        guard questions.questions.count == manifest.questionCount else {
            throw CatalogError.invalid("The saved run has an inconsistent question count.")
        }
        return questions
    }

    func saveManifest(_ manifest: RunManifest, in directory: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(manifest).write(to: directory.appendingPathComponent("manifest.json"), options: .atomic)
    }

    func refreshMarkdown(questions: QuestionSet, manifest: RunManifest,
                         responses: [ResponseKey: StoredResponse], in directory: URL) throws {
        let folder = directory.appendingPathComponent("by_question", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard try folder.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else {
            throw CatalogError.invalid("Use a local by_question folder inside the run.")
        }
        for question in questions.questions {
            let related = manifest.models.compactMap { responses[ResponseKey(question: question.id, model: $0.id)] }
            try writeScoringInput(question: question, manifest: manifest, responses: related, in: directory)
        }
    }

    func writeScoringInput(
        question: Question, manifest: RunManifest, responses: [StoredResponse], in directory: URL
    ) throws {
        let digest = SHA256.hash(data: Data(question.id.utf8)).map { String(format: "%02x", $0) }.joined()
        let file = directory.appendingPathComponent("by_question").appendingPathComponent(digest + ".md")
        let related = responses.filter { response in
            guard response.questionID == question.id,
                  let model = manifest.models.first(where: { $0.id == response.modelID }) else { return false }
            return ResponseEligibility.isUsable(response, model: model, manifest: manifest)
        }
        if related.isEmpty {
            if FileManager.default.fileExists(atPath: file.path),
               try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true {
                try FileManager.default.removeItem(at: file)
            }
            return
        }
        let matchingModels = manifest.models.filter { model in related.contains { $0.modelID == model.id } }
        let scoringNote = question.fields["scoring_note"]?.string ?? "null"
        let categoryLabel = question.fields["category_label"]?.string ?? ""
        var lines = [
            "---", "question_id: \(question.id)", "category: \(question.category)",
            "category_label: \(categoryLabel)", "slug: \(question.slug)",
            "run_id: \(manifest.runID)", "models:"
        ]
        lines += matchingModels.map { "  - \($0.safeID)" }
        lines += ["scoring_note: \(scoringNote)", "---", "", "## Question", "", question.text,
                  "", "---", "", "## Responses"]
        for model in matchingModels {
            guard let response = related.first(where: { $0.modelID == model.id }) else { continue }
            lines += ["", "### Model: \(model.id)"]
            var metrics: [String] = response.cached ? ["(cached)"] : []
            if !response.cached, let tokens = response.outputTokens { metrics.append("\(tokens) tokens") }
            if !response.cached, let elapsed = response.elapsedSeconds { metrics.append(String(format: "%.1fs", elapsed)) }
            if response.finishReason == "length" { metrics.append("finish_reason=length") }
            if !metrics.isEmpty { lines.append("*\(metrics.joined(separator: " · "))*") }
            lines += ["", response.text, "", "---"]
        }
        try (lines.joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8)
    }
}
