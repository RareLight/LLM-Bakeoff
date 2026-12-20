import Foundation
import Testing
import SwiftData
@testable import BenchmarkCore

@Test func scoringRubricPriorityAndDimensions() {
    let all: [String: JSONValue] = ["is_coding": .bool(true), "is_tool": .bool(true), "is_medical": .bool(true), "scoring_note": .string("custom")]
    #expect(ScoringRubrics.rubric(for: Question(fields: all)) == "tool_execution")
    #expect(ScoringRubrics.dimensions(for: "coding").map(\.1) == [10, 8, 6, 6])
    #expect(ScoringRubrics.rubric(for: Question(fields: ["is_medical": .bool(true), "is_factual": .bool(true)])) == "medical")
    #expect(ScoringRubrics.dimensions(for: "tool_execution").map(\.1).reduce(0, +) == 45)
    #expect(ScoringRubrics.rubric(for: Question(fields: ["is_tool": .bool(true), "is_agentic": .bool(true)])) == "tool_execution")
    #expect(ScoringRubrics.rubric(for: Question(fields: ["is_agentic": .bool(true)])) == "agentic_general")
    #expect(ScoringRubrics.rubric(for: Question(fields: ["scoring_note": .string("0 = none, 1 = full")])) == "scoring_note")
    #expect(ScoringRubrics.rubric(for: Question(fields: ["is_creative": .bool(true)])) == "creative")
    #expect(ScoringRubrics.rubric(for: Question(fields: ["is_factual": .bool(true)])) == "factual")
    #expect(ScoringRubrics.rubric(for: Question(fields: [:])) == "standard")
}

@Test func handoffPreservesSnapshotAndAnonymizesEachQuestion() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = RunStore(root: root.appendingPathComponent("runs"))
    let set = try makeSet(sizes: [1])
    let models = [RunModel(id: "private-model-alpha", safeID: "private-model-alpha", queried: true), RunModel(id: "private-model-beta", safeID: "private-model-beta", queried: true)]
    let provenance = QuestionSelectionProvenance(mode: "imported", sourceNames: ["fixture"], requestedCount: 1, categoryAllocation: ["c0": 1], samplingSeed: nil, samplingVersion: nil)
    let run = try store.create(questions: set, models: models, maxTokens: 100, provenance: provenance,
        validation: ["min_response_chars": .number(30), "cutoff_token_buffer": .number(10)])
    try store.saveResponse(StoredResponse(questionID: set.questions[0].id, modelID: models[0].id, text: String(repeating: "x", count: 35), finishReason: "stop", elapsedSeconds: nil, firstOutputSeconds: nil, promptTokens: nil, completionTokens: nil, outputTokens: nil, error: nil, cached: false), in: run)
    try store.saveResponse(StoredResponse(questionID: set.questions[0].id, modelID: models[1].id, text: "", finishReason: "timeout", elapsedSeconds: nil, firstOutputSeconds: nil, promptTokens: nil, completionTokens: nil, outputTokens: nil, error: "timeout", cached: false), in: run)
    let destination = root.appendingPathComponent("exports")
    try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
    let handoff = ChatGPTHandoff(rubrics: ["medical": "Medical rubric"])
    let exported = try handoff.export(runDirectory: run, to: destination)
    #expect(try Data(contentsOf: exported.appendingPathComponent("questions-snapshot.json")) == Data(contentsOf: run.appendingPathComponent("questions.json")))
    let questionData = try Data(contentsOf: exported.appendingPathComponent("questions/0001.json"))
    let raw = String(decoding: questionData, as: UTF8.self)
    #expect(!raw.contains("private-model-alpha") && !raw.contains("private-model-beta"))
    #expect(raw.contains("private scoring guidance"))
    let doc = try JSONDecoder().decode([String: JSONValue].self, from: questionData)
    #expect(doc["rubric"] == .string("medical"))
    guard case .array(let contestants) = doc["contestants"] else { Issue.record("Missing contestants"); return }
    #expect(contestants.count == 2)
    #expect(contestants.contains { if case .object(let value) = $0 { return value["skip_reason"] == .null && value["response"] == .string(String(repeating: "x", count: 35)) }; return false })
    #expect(contestants.contains { if case .object(let value) = $0 { return value["skip_reason"] == .string("TIMEOUT") && value["response"] == .null }; return false })
    let mapping = try String(contentsOf: exported.appendingPathComponent("model-mapping.json"), encoding: .utf8)
    #expect(mapping.contains("private-model-alpha") && mapping.contains("private-model-beta"))
    let prompt = try String(contentsOf: exported.appendingPathComponent("PROMPT.md"), encoding: .utf8)
    #expect(prompt.contains("Do not generate a report"))
    #expect(prompt.contains("entirely inside this handoff folder"))
    #expect(prompt.contains("ready for the user to import and stop"))
    #expect(!prompt.contains("import the entire handoff folder"))
    let second = try handoff.export(runDirectory: run, to: destination)
    #expect(exported != second)
    #expect(FileManager.default.fileExists(atPath: exported.appendingPathComponent("PROMPT.md").path))
}

@Test func scoredHandoffProducesNativeReportAndRejectsInvalidInputs() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let store = RunStore(root: root.appendingPathComponent("runs"))
    let base = try makeSet(sizes: [2])
    var firstFields = base.questions[0].fields
    firstFields["is_medical"] = .bool(false)
    let set = QuestionSet(name: "Fixture", categories: base.categories, questions: [Question(fields: firstFields), base.questions[1]])
    let models = [RunModel(id: "model<script>", safeID: "model_script_", queried: true), RunModel(id: "model-b", safeID: "model-b", queried: true)]
    let provenance = QuestionSelectionProvenance(mode: "imported", sourceNames: ["fixture"], requestedCount: 2, categoryAllocation: ["c0": 2], samplingSeed: nil, samplingVersion: nil)
    let run = try store.create(questions: set, models: models, maxTokens: 1000, provenance: provenance,
        validation: ["min_response_chars": .number(30), "cutoff_token_buffer": .number(10)])
    for (index, question) in set.questions.enumerated() {
        for (modelIndex, model) in models.enumerated() where !(index == 1 && modelIndex == 1) {
            let response = StoredResponse(questionID: question.id, modelID: model.id, text: String(repeating: "A response. ", count: 5), finishReason: "stop", elapsedSeconds: 2, firstOutputSeconds: 0.4, promptTokens: 10, completionTokens: 20, outputTokens: nil, error: nil, cached: false)
            try store.saveResponse(response, in: run)
        }
    }
    let handoff = ChatGPTHandoff(rubrics: ["standard": "Standard rubric", "medical": "Medical rubric"])
    let folder = try handoff.export(runDirectory: run, to: root)
    let importer = WorkReportImporter()
    #expect(throws: CatalogError.self) { try importer.importResults(handoffDirectory: folder, runDirectory: run) }
    #expect(!FileManager.default.fileExists(atPath: run.appendingPathComponent("native-reports").path))
    let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
    for index in 1...2 {
        let filename = String(format: "%04d.json", index)
        let input = try JSONDecoder().decode([String: JSONValue].self, from: Data(contentsOf: folder.appendingPathComponent("questions/" + filename)))
        guard case .array(let contestants) = input["contestants"] else { Issue.record("Missing contestants"); return }
        var scores: [String: JSONValue] = [:]
        for item in contestants {
            guard case .object(let contestant) = item, let label = contestant["contestant"]?.string else { Issue.record("Invalid contestant"); return }
            if let reason = contestant["skip_reason"]?.string { scores[label] = .object(["error": .string(reason)]) }
            else {
                let penalty = index == 2 ? -30 : 0
                scores[label] = .object(["completeness": .number(8), "accuracy": .number(9), "clarity": .number(7), "penalty": .number(Double(penalty)), "composite": .number(Double(max(0, 24 + penalty))), "notes": .string("Fixture grade")])
            }
        }
        var result = input.filter { ChatGPTHandoff.bindingKeys.contains($0.key) }
        result["scores"] = .object(scores)
        try encoder.encode(result).write(to: folder.appendingPathComponent("results/" + filename))
    }
    let secondFile = folder.appendingPathComponent("results/0002.json")
    let original = try Data(contentsOf: secondFile)
    try Data("{}".utf8).write(to: secondFile)
    #expect(throws: CatalogError.self) { try importer.importResults(handoffDirectory: folder, runDirectory: run) }
    #expect(!FileManager.default.fileExists(atPath: run.appendingPathComponent("native-reports").path))
    try original.write(to: secondFile)
    let firstFile = folder.appendingPathComponent("results/0001.json")
    let firstOriginal = try Data(contentsOf: firstFile)
    var invalidScore = try JSONDecoder().decode([String: JSONValue].self, from: firstOriginal)
    guard case .object(var invalidScores) = invalidScore["scores"], let label = invalidScores.keys.first,
          case .object(var invalidEntry) = invalidScores[label] else { Issue.record("Invalid fixture scores"); return }
    invalidEntry["accuracy"] = .number(11)
    invalidScores[label] = .object(invalidEntry)
    invalidScore["scores"] = .object(invalidScores)
    try encoder.encode(invalidScore).write(to: firstFile)
    #expect(throws: CatalogError.self) { try importer.importResults(handoffDirectory: folder, runDirectory: run) }
    try firstOriginal.write(to: firstFile)
    let inputFile = folder.appendingPathComponent("questions/0001.json")
    let originalInput = try Data(contentsOf: inputFile)
    try Data("{}".utf8).write(to: inputFile)
    #expect(throws: CatalogError.self) { try importer.importResults(handoffDirectory: folder, runDirectory: run) }
    try originalInput.write(to: inputFile)
    let compact = folder.appendingPathComponent("grading/0001.json")
    let originalCompact = try Data(contentsOf: compact)
    try Data("{}".utf8).write(to: compact)
    #expect(throws: CatalogError.self) { try importer.importResults(handoffDirectory: folder, runDirectory: run) }
    try originalCompact.write(to: compact)
    let (report, output) = try importer.importResults(handoffDirectory: folder, runDirectory: run)
    let first = try #require(report.models.first { $0.id == models[0].id })
    let second = try #require(report.models.first { $0.id == models[1].id })
    #expect(first.earned == 24 && first.possible == 60 && first.scored == 2)
    #expect(second.earned == 24 && second.possible == 60 && second.skipped == 1)
    #expect(first.combinedPercent == 40 && first.medianFirstOutput == 0.4 && first.medianWallRate == 10)
    #expect(!FileManager.default.fileExists(atPath: output.appendingPathComponent("report.html").path))
    let saved = try JSONDecoder().decode(NativeReport.self, from: Data(contentsOf: output.appendingPathComponent("report.json")))
    #expect(saved.models.contains { $0.id == "model<script>" })
    #expect(saved.questions.flatMap(\.answers).contains { $0.notes.contains("Fixture grade") })
    #expect(FileManager.default.fileExists(atPath: output.appendingPathComponent("imported-results/0001.json").path))
    let (manifest, _) = try store.loadSnapshot(in: run)
    let foundReport = try WorkReportImporter.latestReport(in: run, manifest: manifest, responses: store.loadResponses(in: run))
    #expect(foundReport?.resolvingSymlinksInPath().path == output.appendingPathComponent("report.json").resolvingSymlinksInPath().path)
    let changed = StoredResponse(questionID: set.questions[0].id, modelID: models[0].id, text: "Changed answer", finishReason: "stop", elapsedSeconds: nil, firstOutputSeconds: nil, promptTokens: nil, completionTokens: nil, outputTokens: nil, error: nil, cached: false)
    try store.saveResponse(changed, in: run)
    #expect(try WorkReportImporter.latestReport(in: run, manifest: manifest, responses: store.loadResponses(in: run)) == nil)
    #expect(throws: CatalogError.self) { try importer.importResults(handoffDirectory: folder, runDirectory: run) }
}

@Test func nativeReportUsesBenchmarkCategoryWeighting() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let base = try makeSet(sizes: [4])
    let flags: [[String: JSONValue]] = [[:], ["is_coding": .bool(true)], ["is_agentic": .bool(true)], ["is_tool": .bool(true), "is_agentic": .bool(true)]]
    let questions = zip(base.questions, flags).map { question, flags in
        var fields = question.fields; fields["is_medical"] = .bool(false)
        for (key, value) in flags { fields[key] = value }
        return Question(fields: fields)
    }
    let set = QuestionSet(name: "Weighting", categories: base.categories, questions: questions)
    let store = RunStore(root: root.appendingPathComponent("runs"))
    let model = RunModel(id: "model", safeID: "model", queried: true)
    let provenance = QuestionSelectionProvenance(mode: "imported", sourceNames: [], requestedCount: 4, categoryAllocation: ["c0": 4], samplingSeed: nil, samplingVersion: nil)
    let run = try store.create(questions: set, models: [model], maxTokens: 1000, provenance: provenance)
    for question in questions {
        try store.saveResponse(StoredResponse(questionID: question.id, modelID: model.id, text: String(repeating: "Valid answer. ", count: 5), finishReason: "stop", elapsedSeconds: 2, firstOutputSeconds: 0.5, promptTokens: nil, completionTokens: 20, outputTokens: nil, error: nil, cached: false), in: run)
    }
    let rubricNames = ["standard", "coding", "agentic_general", "tool_execution"]
    let handoff = ChatGPTHandoff(rubrics: Dictionary(uniqueKeysWithValues: rubricNames.map { ($0, "Rubric") }))
    let folder = try handoff.export(runDirectory: run, to: root)
    let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
    for index in 0..<questions.count {
        let filename = String(format: "%04d.json", index + 1)
        let input = try JSONDecoder().decode([String: JSONValue].self, from: Data(contentsOf: folder.appendingPathComponent("questions/" + filename)))
        guard case .array(let contestants) = input["contestants"], case .object(let contestant) = contestants.first,
              let label = contestant["contestant"]?.string else { Issue.record("Invalid contestant"); return }
        let rubric = rubricNames[index]
        var score: [String: JSONValue] = ["notes": .string("Fixture"), "penalty": .number(0)]
        var total = 0
        for (name, maximum) in ScoringRubrics.dimensions(for: rubric) {
            let value = index == 0 ? maximum / 2 : index == 3 ? 0 : maximum
            score[name] = .number(Double(value)); total += value
        }
        score["composite"] = .number(Double(total))
        var result = input.filter { ChatGPTHandoff.bindingKeys.contains($0.key) }
        result["scores"] = .object([label: .object(score)])
        try encoder.encode(result).write(to: folder.appendingPathComponent("results/" + filename))
    }
    let (report, _) = try WorkReportImporter().importResults(handoffDirectory: folder, runDirectory: run)
    let result = try #require(report.models.first)
    #expect(result.earned == 75 && result.possible == 120)
    #expect(result.combinedPercent == 50)
    #expect(result.medianWallRate == 10)
    #expect(report.questions.map(\.groupTitle) == ["C0", "Coding", "Agentic reasoning", "Tool execution"])
}

@Test func categoricalMaximumMustBeAttainable() throws {
    let note = JSONValue.string("0 = missing, 1 = partial, 2 = sound, 3 = complete")
    let question = Question(fields: ["id": .string("q"), "rubric": .string("scoring_note"),
        "scoring_note": note, "rubric_maximum": .number(3)])
    #expect(try ScoringRubrics.contract(for: question).first?.1 == 3)
    var fields = question.fields
    fields["question_count"] = .number(3)
    #expect(throws: CatalogError.self) { try ScoringRubrics.contract(for: Question(fields: fields)) }
    fields.removeValue(forKey: "question_count")
    fields["rubric_maximum"] = .number(5)
    #expect(throws: CatalogError.self) { try ScoringRubrics.contract(for: Question(fields: fields)) }
}

@Test func rejectsScoresFromAnotherRunAndAnotherExport() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = RunStore(root: root)
    let set = try makeSet(sizes: [1])
    let provenance = QuestionSelectionProvenance(mode: "imported", sourceNames: [], requestedCount: 1,
        categoryAllocation: ["c0": 1], samplingSeed: nil, samplingVersion: nil)
    let handoff = ChatGPTHandoff(rubrics: ["medical": "Fixture rubric"])
    let importer = WorkReportImporter()
    func fixture(_ model: String) throws -> (URL, URL) {
        let run = try store.create(questions: set, models: [RunModel(id: model, safeID: model, queried: true)],
                                   maxTokens: 100, provenance: provenance)
        return (run, try handoff.export(runDirectory: run, to: root))
    }
    let (firstRun, firstExport) = try fixture("first")
    let (otherRun, otherExport) = try fixture("second")
    let repeated = try handoff.export(runDirectory: firstRun, to: root)
    let input = try JSONDecoder().decode([String: JSONValue].self,
        from: Data(contentsOf: firstExport.appendingPathComponent("questions/0001.json")))
    var score = input.filter { ChatGPTHandoff.bindingKeys.contains($0.key) }
    score["scores"] = .object(["contestant_01": .object(["error": .string("ERROR")])])
    let result = try JSONEncoder().encode(score)
    for directory in [firstExport, otherExport, repeated] {
        try result.write(to: directory.appendingPathComponent("results/0001.json"))
    }
    #expect(throws: CatalogError.self) { try importer.importResults(handoffDirectory: otherExport, runDirectory: otherRun) }
    #expect(throws: CatalogError.self) { try importer.importResults(handoffDirectory: repeated, runDirectory: firstRun) }
    let (report, _) = try importer.importResults(handoffDirectory: firstExport, runDirectory: firstRun)
    #expect(report.models.first?.possible == 30)
    #expect(report.models.first?.earned == 0)
}

@Test func weightingAndMetricsUseAvailableValues() {
    let buckets = [ReportCategory(name: "standard", earned: 15, possible: 30),
        ReportCategory(name: "coding", earned: 30, possible: 30),
        ReportCategory(name: "agentic", earned: 7.5, possible: 30)]
    #expect(RankingPolicy.combined(buckets) == 50)
    #expect(RankingPolicy.combined(Array(buckets.suffix(1))) == 25)
    #expect(RankingPolicy.combined(Array(buckets.prefix(2))) == 75)
    func response(_ n: Int, _ elapsed: Double, _ tokens: Int?, cached: Bool = false, reason: String = "stop") -> StoredResponse {
        StoredResponse(questionID: "\(n)", modelID: "m", text: "A visible response", finishReason: reason,
            elapsedSeconds: elapsed, firstOutputSeconds: nil, promptTokens: nil, completionTokens: tokens,
            outputTokens: nil, error: nil, cached: cached)
    }
    let result = PerformanceSummary(responses: [response(1, 2, 20), response(2, 1, 30), response(3, 0, nil),
        response(4, 1, 1000, cached: true), response(5, 1, 1000, reason: "length")], maxTokens: 0)
    #expect(result.medianWallRate == 20)
    #expect(result.medianResponseTime == 1)
    #expect(result.medianFirstOutput == nil)
    #expect(result.cached == 1 && result.truncated == 1)
}

@Test func scoreJSONRejectsRepeatedKeysEvenWhenEscaped() throws {
    let valid = Data(#"{"scores":{"contestant_01":{"notes":"Quote: \"score\""},"contestant_02":{"notes":"{ok}"}}}"#.utf8)
    #expect(try WorkReportImporter.decodeScore(valid, filename: "0001.json")["scores"] != nil)
    let invalid = Data(#"{"scores":{"contestant_01":{"notes":"one"},"contestant_\u00301":{"notes":"two"}}}"#.utf8)
    #expect(throws: CatalogError.self) { try WorkReportImporter.decodeScore(invalid, filename: "0001.json") }
    let utf16 = try #require(String(decoding: invalid, as: UTF8.self).data(using: .utf16LittleEndian))
    for prefix in [Data(), Data([0xff, 0xfe])] {
        #expect(throws: CatalogError.self) { try WorkReportImporter.decodeScore(prefix + utf16, filename: "0001.json") }
    }
}


@Test func factualRubricDoesNotExportACompetingCategoricalScale() throws {
    let note = JSONValue.string("0 = missing, 1 = partial, 2 = sound, 3 = complete")
    let question = Question(fields: ["id": .string("q"), "is_factual": .bool(true), "scoring_note": note])
    #expect(ScoringRubrics.rubric(for: question) == "factual")
    #expect(ScoringRubrics.graderFields(for: question)["scoring_note"] == nil)
    #expect(question.fields["scoring_note"] == note)
}

@Test func performanceUsesSavedVisibleLimit() {
    func sample(_ count: Int?, _ time: Double = 20, cached: Bool = false, reason: String = "stop",
                tokenizer: String? = AnswerTokenizer.name) -> StoredResponse {
        StoredResponse(questionID: "q", modelID: "m", text: "yes", finishReason: reason,
            elapsedSeconds: time, firstOutputSeconds: time / 2, promptTokens: 20, completionTokens: 1024,
            outputTokens: count, error: nil, cached: cached, outputTokenizer: tokenizer)
    }
    let records = [sample(511, 2), sample(512), sample(513), sample(0, reason: "length"), sample(512, cached: true)]
    let timing = PerformanceSummary(responses: records, maxTokens: 512)
    #expect(timing.fresh == 1 && timing.truncated == 4 && timing.cached == 1)
    #expect(timing.medianResponseTime == 2)
    #expect(timing.medianFirstOutput == 1)
    #expect(timing.medianWallRate == 512)
    let unlimited = PerformanceSummary(responses: records, maxTokens: 0)
    #expect(unlimited.fresh == 3 && unlimited.truncated == 1)
    let legacy = PerformanceSummary(responses: [sample(nil), sample(512, tokenizer: nil)], maxTokens: 512)
    #expect(legacy.fresh == 2 && legacy.truncated == 0)
}

@MainActor @Test func reopenedRunUsesModelLimitAndRetainsHandoffAfterRejectedResume() async throws {
    let store = RunStore(root: URL.temporaryDirectory.appending(path: UUID().uuidString))
    defer { try? FileManager.default.removeItem(at: store.root) }
    let set = try makeSet(sizes: [1])
    let model = RunModel(id: "m", safeID: "m", queried: true, generationParameters: ["max_tokens": .number(512)])
    let directory = try store.create(questions: set, models: [model], maxTokens: 1024,
        provenance: QuestionSelectionProvenance(mode: "imported", sourceNames: [], requestedCount: 1,
            categoryAllocation: ["c0": 1], samplingSeed: nil, samplingVersion: nil))
    try store.saveResponse(StoredResponse(questionID: set.questions[0].id, modelID: "m",
        text: String(repeating: " hello", count: 512), finishReason: "stop", elapsedSeconds: 20,
        firstOutputSeconds: 1, promptTokens: nil, completionTokens: 512, outputTokens: 512,
        error: nil, cached: false, outputTokenizer: AnswerTokenizer.name), in: directory)
    let run = RunViewModel(inMemory: true)
    try await run.open(directory: directory)
    #expect(run.summaries.first?.truncated == 1)
    #expect(run.summaries.first?.medianResponseTime == nil)
    let operation = try run.reserveOperation()
    let url = directory.appending(path: "export")
    run.recordHandoff(url, directory: directory, operation: operation)
    run.releaseOperation(operation)
    // The legacy fixture has no provider and must fail before any network request.
    do {
        try await run.resume(directory: directory, reuseCache: false, cacheRoot: store.root,
                             lmStudioHost: "", unslothHost: "")
        Issue.record("Expected resume validation failure")
    } catch is CatalogError {}
    #expect(run.handoffURL == url && !run.isBusy)
    run.reset()
    #expect(run.handoffURL == nil)
}
