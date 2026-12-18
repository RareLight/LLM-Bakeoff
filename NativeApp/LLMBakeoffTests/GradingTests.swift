import Foundation
import Testing
@testable import BenchmarkCore

private struct Batch: Decodable {
    let rubric: String
    let questions: [String]
    let tokens: Int
    let oversized: Bool
}

private let sample = String(repeating: "α é e\u{301} \n🐕 / \"hello\" ", count: 5)

private func gradingFixture(_ root: URL, scales: [String] = [], count: Int = 1, answer: String = sample,
                            cache: URL? = nil, instructions: String = "Medical", note: String = "private scoring guidance") throws -> (URL, URL) {
    let store = RunStore(root: root.appendingPathComponent("runs"))
    var set = try makeSet(sizes: [scales.isEmpty ? count : scales.count])
    for i in set.questions.indices {
        var fields = set.questions[i].fields
        fields["grading_note"] = .string(note)
        if !scales.isEmpty {
            fields["rubric"] = .string("scoring_note")
            fields["scoring_note"] = .string(scales[i])
        }
        set.questions[i] = Question(fields: fields)
    }
    let models = ["hidden-A", "hidden-B"].map { RunModel(id: $0, safeID: $0, queried: true) }
    let provenance = QuestionSelectionProvenance(mode: "imported", sourceNames: [], requestedCount: set.questions.count,
                                                 categoryAllocation: [:], samplingSeed: nil, samplingVersion: nil)
    let run = try store.create(questions: set, models: models, maxTokens: 100000, provenance: provenance)
    for q in set.questions {
        try store.saveResponse(StoredResponse(questionID: q.id, modelID: models[0].id, text: answer, finishReason: "stop",
            elapsedSeconds: 1, firstOutputSeconds: nil, promptTokens: nil, completionTokens: 50, outputTokens: nil,
            error: nil, cached: false), in: run)
    }
    let handoff = ChatGPTHandoff(rubrics: ["medical": instructions, "scoring_note": "{maximum} {scoring_note}"], referenceDirectory: cache)
    return (run, try handoff.export(runDirectory: run, to: root))
}

private func batches(_ folder: URL) throws -> [Batch] {
    try JSONDecoder().decode([Batch].self, from: Data(contentsOf: folder.appendingPathComponent("grading/index.json")))
}

@Test func compactGradingPackage() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let a = "0 = wrong, 1 = good", b = "0 = incomplete, 1 = complete"
    let (_, folder) = try gradingFixture(root, scales: [a,b,a])
    let index = try batches(folder)
    #expect(index.map(\.questions) == [["0001","0003"],["0002"]])
    #expect(Set(index.map(\.rubric)).count == 2)
    let first = try #require(index.first)
    let rubric = try String(contentsOf: folder.appendingPathComponent("grading/\(first.rubric).json"), encoding: .utf8)
    #expect(rubric.contains(a) && !rubric.contains(b))
    let data = try Data(contentsOf: folder.appendingPathComponent("grading/0001.json"))
    let json = try JSONDecoder().decode([String:JSONValue].self, from: data)
    guard case .object(let answers) = json["answers"] else { Issue.record("No answers"); return }
    #expect(answers.count == 1)
    let text = try #require(answers.values.first?.string)
    #expect(Data(text.utf8) == Data(sample.utf8))
    let raw = String(decoding: data, as: UTF8.self)
    #expect(raw.contains("private scoring guidance"))
    for field in ["performance","hidden-A","run_id","export_id","question_digest","start_line","skip_reason"] {
        #expect(!raw.contains(field))
    }
}

@Test func gradingBatchLimits() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let (_, small) = try gradingFixture(root, count: 5)
    let groups = try batches(small)
    #expect(groups.map { $0.questions.count } == [4,1])
    #expect(groups.allSatisfy { $0.tokens <= 16000 && !$0.oversized })
    #expect(Set(groups.map(\.rubric)).count == 1)
    let (_, large) = try gradingFixture(root, count: 2, answer: String(repeating: " item", count: 8200))
    #expect(try batches(large).map { $0.questions.count } == [1,1])
    let (_, huge) = try gradingFixture(root, answer: String(repeating: " item", count: 17000))
    #expect(try batches(huge).first?.oversized == true)
    let raw = try String(contentsOf: huge.appendingPathComponent("grading/0001.json"), encoding: .utf8)
    #expect(raw.contains(String(repeating: " item", count: 17000)))
}

#if SWIFT_PACKAGE
@Test func gradingHelperRoundTrip() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let (run, folder) = try gradingFixture(root)
    let view = try JSONDecoder().decode([String: JSONValue].self, from: Data(contentsOf: folder.appendingPathComponent("grading/0001.json")))
    guard case .object(let answers) = view["answers"] else { Issue.record("Missing answers"); return }
    let label = try #require(answers.keys.first)
    let process = Process()
    process.executableURL = URL(filePath: "/usr/bin/python3")
    process.arguments = ["-I", "score.py", "write", "0001"]
    process.currentDirectoryURL = folder
    let pipe = Pipe()
    process.standardInput = pipe
    try process.run()
    let grade = #"{"\#(label)":{"completeness":8,"accuracy":9,"clarity":7,"penalty":-2,"notes":"Test"}}"#
    try pipe.fileHandleForWriting.write(contentsOf: Data(grade.utf8))
    try pipe.fileHandleForWriting.close()
    process.waitUntilExit()
    try #require(process.terminationStatus == 0)
    let (report, _) = try WorkReportImporter().importResults(handoffDirectory: folder, runDirectory: run)
    #expect(report.models.map(\.earned).sorted() == [0,22])
    #expect(report.models.map(\.skipped).sorted() == [0,1])
    let fallback = try ChatGPTHandoff(rubrics: ["medical":"Medical"]).export(runDirectory: run, to: root)
    try writeGrades(fallback, number: "0001")
    let (manual, _) = try WorkReportImporter().importResults(handoffDirectory: fallback, runDirectory: run)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    #expect(try encoder.encode(report.models) == encoder.encode(manual.models))
    #expect(try encoder.encode(report.questions) == encoder.encode(manual.questions))
}
#endif

private func writeGrades(_ folder: URL, number: String, reference: [String:JSONValue]? = nil) throws {
    let file = number + ".json"
    let data = try Data(contentsOf: folder.appendingPathComponent("questions/" + file))
    let original = try JSONDecoder().decode([String: JSONValue].self, from: data)
    var result = original.filter { ChatGPTHandoff.bindingKeys.contains($0.key) }
    var scores: [String:JSONValue] = [:]
    guard case .array(let entries) = original["contestants"] else { Issue.record("Missing entries"); return }
    for case .object(let entry) in entries {
        let label = try #require(entry["contestant"]?.string)
        if let reason = entry["skip_reason"]?.string {
            scores[label] = .object(["error":.string(reason)])
        } else {
            scores[label] = .object(["completeness":.number(8), "clarity":.number(7), "accuracy":.number(9),
                                     "penalty":.number(-2), "composite":.number(22), "notes":.string(reference == nil ? "Test" : "Private answer notes")])
        }
    }
    result["scores"] = .object(scores)
    if let reference { result["reference"] = .object(reference) }
    try JSONEncoder().encode(result).write(to: folder.appendingPathComponent("results/" + file))
}

@Test func gradingReferenceReuse() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let cache = root.appendingPathComponent("refs")
    let (run, folder) = try gradingFixture(root, count: 2, cache: cache)
    let importer = WorkReportImporter(referenceDirectory: cache)
    let today = String(Date.now.ISO8601Format().prefix(10))
    let reference: [String: JSONValue] = ["criteria":.string("A priority"), "sources":.array([.string("https://example.org/guide")]),
                                          "verified":.string(today), "freshness":.string("recheck")]
    try writeGrades(folder, number: "0001", reference: reference)
    #expect(throws: CatalogError.self) { try importer.importResults(handoffDirectory: folder, runDirectory: run) }
    #expect(!FileManager.default.fileExists(atPath: cache.path))
    for invalid in [["sources":JSONValue.array([.string("file:///tmp/private")])], ["verified":.string("2999-01-01")],
                    ["criteria":.string(String(repeating: "x", count: 4097))], ["verified":.string("2024-02-31")]] {
        try writeGrades(folder, number: "0002", reference: reference.merging(invalid) { _, new in new })
        #expect(throws: CatalogError.self) { try importer.importResults(handoffDirectory: folder, runDirectory: run) }
    }
    #expect(!FileManager.default.fileExists(atPath: cache.path))
    try writeGrades(folder, number: "0002", reference: reference.merging(["verified": .string("2020-01-01")]) { _, new in new })
    let (report, _) = try importer.importResults(handoffDirectory: folder, runDirectory: run)
    #expect(report.models.map(\.earned).sorted() == [0,44])
    func view(_ dir: URL, _ n: String = "0001") throws -> String {
        try String(contentsOf: dir.appendingPathComponent("grading/\(n).json"), encoding: .utf8)
    }
    let (_, again) = try gradingFixture(root, count: 2, answer: sample + "changed", cache: cache)
    let fresh = try view(again)
    #expect(fresh.contains("A priority") && fresh.contains("recheck") && !fresh.contains("Private answer notes"))
    #expect(try !view(again, "0002").contains("A priority"))
    for (_, miss) in [try gradingFixture(root), try gradingFixture(root, cache: cache, instructions: "New rubric"),
                      try gradingFixture(root, cache: cache, note: "New guidance")] {
        #expect(try !view(miss).contains("A priority"))
    }
}

@Test func gradingSourceSelection() throws {
    let sets: [QuestionSet] = try decodeFixture("catalog")
    let questions = try #require(sets.first { $0.name == "medical" }?.questions)
    let q = try #require(questions.first { $0.id == "m35" })
    let sources = try #require(MedicalSources.links(for: q))
    #expect(sources.contains { $0.contains("cdc.gov") })
    #expect(!sources.contains { $0.contains("lyme") })
    var altered = q.fields
    altered["text"] = .string("Unrelated case")
    #expect(MedicalSources.links(for: Question(fields: altered)) == nil)
    #expect(questions.filter { MedicalSources.links(for: $0) != nil }.count == 88)
}

@Test func gradingLegacyImport() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let (run, folder) = try gradingFixture(root)
    var metadata = try JSONDecoder().decode([String:JSONValue].self, from: Data(contentsOf: folder.appendingPathComponent("model-mapping.json")))
    let id = try #require(metadata["export_id"]?.string)
    metadata["prompt_version"] = .number(3)
    let bytes = try JSONEncoder().encode(metadata)
    for copy in [folder, run.appendingPathComponent("issued-handoffs/" + id)] {
        try bytes.write(to: copy.appendingPathComponent("model-mapping.json"))
        try FileManager.default.removeItem(at: copy.appendingPathComponent("grading"))
        try FileManager.default.removeItem(at: copy.appendingPathComponent("score.py"))
    }
    try writeGrades(folder, number: "0001")
    let (report, _) = try WorkReportImporter().importResults(handoffDirectory: folder, runDirectory: run)
    #expect(report.models.map(\.earned).sorted() == [0,22])
}

@Test func gradingStableReferenceInvalidation() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    var input: [String:JSONValue] = ["rubric": .string("standard"), "question": .object(["text": .string("Question")])]
    let value = JSONValue.object(["criteria":.string("Stable solution"), "sources":.array([]),
                                  "verified":.string("2020-01-01"), "freshness":.string("stable")])
    let ref = try ScoringReference(value, input: input)
    try ref.save(in: root, input: input)
    #expect(ScoringReference.cached(for: input, in: root) != nil)
    try Data("broken".utf8).write(to: root.appendingPathComponent(ref.key + ".json"))
    #expect(ScoringReference.cached(for: input, in: root) == nil)
    try ref.save(in: root, input: input)
    input["question"] = .object(["text": .string("Changed")])
    #expect(ScoringReference.cached(for: input, in: root) == nil)
    input["rubric"] = .string("medical")
    let medical = try ScoringReference(value, input: input)
    try medical.save(in: root, input: input)
    #expect(ScoringReference.cached(for: input, in: root) == nil)
}
