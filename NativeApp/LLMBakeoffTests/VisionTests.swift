import Foundation
import SwiftData
import Testing
@testable import BenchmarkCore

private actor ImageClient: CompletionClient {
    let answers: [[Data]: String]
    private(set) var calls = 0

    init(questions: [Question]) {
        answers = Dictionary(uniqueKeysWithValues: questions.compactMap { question in
            guard let answer = question.visionAnswer else { return nil }
            return (question.images, answer)
        })
    }

    func load(model: String, context: Int, isUnsloth: Bool, vision: Bool) async throws -> ModelLoad {
        #expect(vision)
        return ModelLoad(queryID: model, context: nil, isUnsloth: isUnsloth)
    }

    func complete(model: String, messages: [ChatMessage], parameters: [String: JSONValue],
                  isUnsloth: Bool, purpose: CompletionPurpose) async throws -> CompletionResult {
        if messages.last?.text == "Reply with OK." { return CompletionResult() }
        let message = try #require(messages.last)
        let expected = try #require(answers[message.images])
        let content = try JSONEncoder().encode(messages.map(\.payload))
        let json = try #require(JSONSerialization.jsonObject(with: content) as? [[String: Any]])
        let parts = try #require(json.last?["content"] as? [[String: Any]])
        try #require(parts.count == message.images.count + 1)
        for (index, image) in message.images.enumerated() {
            let url = try #require((parts[index]["image_url"] as? [String: String])?["url"])
            let mime = image.starts(with: [0xff, 0xd8]) ? "jpeg" : "png"
            #expect(url == "data:image/\(mime);base64," + image.base64EncodedString())
        }
        #expect(parts.last?["text"] as? String == message.text)
        #expect(json.first?["content"] as? String == messages.first?.text)
        #expect(!String(decoding: content, as: UTF8.self).contains("vision_answer"))
        calls += 1
        var result = CompletionResult()
        result.content = expected
        result.finishReason = "stop"
        result.model = model
        result.elapsedSeconds = 1
        return result
    }
}

struct VisionTests {
    let pool: QuestionSet

    init() throws {
        let catalog = try VisionCorpus.catalog()
        pool = try catalog.pool(selected: Set(catalog.sets.compactMap(\.name))).runnable()
    }

    @Test func samplesWholePairsAndRejectsDamagedImports() throws {
        #expect(pool.questions.count == 200)
        #expect(Dictionary(grouping: pool.questions, by: \.category).mapValues(\.count) == [
            "presence": 20, "recognition": 20, "counting": 10, "spatial": 10, "ocr": 25,
            "charts": 20, "documents": 20, "interface": 20, "quality": 20, "reasoning": 20, "comparison": 15
        ])
        var rng = SamplingGenerator(seed: 123)
        for count in 1...200 {
            let set = try QuestionSampler.sample(from: pool, count: count, using: &rng).runnable()
            #expect(set.questions.count == count)
            if count == 20 {
                let groups = Dictionary(grouping: set.questions, by: \.category)
                #expect(groups.count == 11)
                #expect(groups.values.allSatisfy { (1...2).contains($0.count) })
                #expect(groups["presence"]?.count == 2)
            }
        }
        let presence = try VisionCorpus.catalog().pool(selected: ["Presence"])
        #expect(throws: CatalogError.self) { try QuestionSampler.sample(from: presence, count: 3, using: &rng) }
        var damaged = presence
        damaged.questions.removeLast()
        #expect(throws: CatalogError.self) { try damaged.runnable() }
        for key in ["vision_data", "image_sha256", "vision_answer", "text"] {
            var altered = pool
            var fields = altered.questions[0].fields
            fields[key] = .string("modified")
            altered.questions[0] = Question(fields: fields)
            #expect(throws: CatalogError.self) { try altered.runnable() }
        }
        var mixed = try makeSet(sizes: [1])
        mixed.categories += pool.categories
        mixed.questions += pool.questions
        #expect(throws: CatalogError.self) { try mixed.runnable() }
    }

    @Test func pilotReplayAndOrderedImageIntegrity() throws {
        let pilot = pool.questions.filter { $0.id <= "v024" }
        let categories = Set(pilot.map(\.category))
        let original = QuestionSet(name: "Vision Pilot", categories: pool.categories.filter {
            categories.contains($0["slug"]?.string ?? "")
        }, questions: pilot)
        let saved = try JSONEncoder().encode(original)
        let replay = try JSONDecoder().decode(QuestionSet.self, from: saved).runnable()
        #expect(replay.version == 2)
        #expect(replay.questions.count == 24)
        #expect(replay.questions == pilot)
        var comparisons = try VisionCorpus.catalog().pool(selected: ["Comparison"])
        for q in pool.questions {
            #expect(q.images.count == (q.category == "comparison" ? 2 : 1))
        }
        let first = comparisons.questions[0]
        #expect(first.images[0] != first.images[1])
        #expect(first.identityFields["second_vision_data"] == nil)
        #expect(first.identityFields["second_image_sha256"] != nil)
        for key in ["second_vision_data", "second_image_sha256"] {
            var fields = first.fields
            fields[key] = nil
            comparisons.questions[0] = Question(fields: fields)
            #expect(throws: CatalogError.self) { try comparisons.runnable() }
        }
        var swapped = first.fields
        for key in ["vision_data", "image_sha256"] {
            swapped[key] = first.fields["second_" + key]
            swapped["second_" + key] = first.fields[key]
        }
        comparisons.questions[0] = Question(fields: swapped)
        #expect(throws: CatalogError.self) { try comparisons.runnable() }
    }

    @Test func personalTemplateChecksEvidenceAndKeepsNotesPrivate() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try PersonalPhotos.prepare(at: folder)
        let url = folder.appending(path: "metadata.json")
        var source = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        var item = try #require((source["items"] as? [[String: Any]])?.first)
        let dog = try #require(pool.questions.first { $0.id == "v001" })
        let other = try #require(pool.questions.first { $0.id == "v005" })
        try dog.images[0].write(to: folder.appending(path: "images/001.jpg"))
        try other.images[0].write(to: folder.appending(path: "images/002.jpg"))
        item["sha256"] = try #require(dog.fields["image_sha256"]?.string)
        item["category_slug"] = "recognition"
        item["text"] = "Which animal is shown, a dog or a fox? Reply with one word."
        item["answer"] = "dog"
        func load(_ items: [[String: Any]]) throws -> [String: Question] {
            source["items"] = items
            try JSONSerialization.data(withJSONObject: source).write(to: url)
            return try PersonalPhotos.load(from: folder)
        }
        #expect(throws: CatalogError.self) { try load([item]) }
        item["evidence"] = ["human_verified": true, "facts": ["private fact"], "verified_by": "private reviewer"] as [String: Any]
        let id = try #require(item["id"] as? String)
        let question = try #require(try load([item])[id])
        #expect(question.images == dog.images)
        #expect(question.visionAnswer == "dog")
        #expect(question.fields["evidence"] == nil)
        let edited = try Data(contentsOf: url)
        try PersonalPhotos.prepare(at: folder)
        #expect(try Data(contentsOf: url) == edited)
        #expect(throws: CatalogError.self) { try load([item, item]) }
        for (key, value) in [("image", "../001.jpg"), ("sha256", "invalid"), ("id", "v001"),
                             ("category_slug", "other"), ("answer", " ")] {
            var bad = item
            bad[key] = value
            #expect(throws: CatalogError.self) { try load([bad]) }
        }
        item["category_slug"] = "comparison"
        #expect(throws: CatalogError.self) { try load([item]) }
        item["second_image"] = "002.jpg"
        item["second_sha256"] = other.fields["image_sha256"]?.string
        item["text"] = "Which image shows a dog? Reply only first or second."
        item["answer"] = "first"
        #expect(try load([item])[id]?.images == dog.images + other.images)
        item["second_image"] = nil
        item["second_sha256"] = nil
        item["category_slug"] = "presence"
        item["pair"] = "desk"
        item["text"] = "Is a dog visible? Answer only yes or no."
        item["answer"] = "yes"
        #expect(throws: CatalogError.self) { try load([item]) }
        var negative = item
        negative["id"] = "photo-002"
        negative["answer"] = "no"
        #expect(throws: CatalogError.self) { try load([item, negative]) }
        negative["image"] = "002.jpg"
        negative["sha256"] = other.fields["image_sha256"]?.string
        #expect(try load([item, negative]).count == 2)
        negative["text"] = "Is a fox visible?"
        #expect(throws: CatalogError.self) { try load([item, negative]) }
    }

    @Test func reportPreviewUsesSnapshotImagesInOrder() throws {
        let sample = try #require(pool.questions.first { $0.category == "comparison" })
        let first = try #require(sample.fields["vision_data"]?.string)
        let second = try #require(sample.fields["second_vision_data"]?.string)
        let expected = try [#require(Data(base64Encoded: first)), #require(Data(base64Encoded: second))]
        let source = pool.previewQuestions
        #expect(source[sample.id]?.images == expected)
        let empty = try makeSet(sizes: [1]).previewQuestions
        #expect(empty.isEmpty)
        #expect(source["photo-unknown"] == nil)
    }

    @Test func matchingRespectsPunctuationAndShortAnswers() {
        #expect(VisionScoring.matches("  GIOCONDA\n belli ", expected: "gioconda belli"))
        #expect(VisionScoring.matches("0.570", expected: "0.57"))
        #expect(!VisionScoring.matches("0.57 points", expected: "0.57"))
        #expect(!VisionScoring.matches("0.58", expected: "0.57"))
        #expect(VisionScoring.matches("ON/C", expected: "on/c"))
        #expect(!VisionScoring.matches("ONC", expected: "on/c"))
        #expect(!VisionScoring.matches("yes or no", expected: "yes"))
    }

    @Test @MainActor func visionRunScoresReopensAndReusesExactSnapshot() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = RunStore(root: root)
        let model = RunModel(id: "fixture", safeID: "fixture", queried: false,
                             provider: "unsloth", artifactFingerprint: "model-and-projector")
        let provenance = QuestionSelectionProvenance(mode: "sampled", sourceNames: ["Vision"],
            requestedCount: 200, categoryAllocation: [:], samplingSeed: nil, samplingVersion: 1)
        let defaults: GenerationDefaults = try decodeFixture("generation-defaults")
        let schema = Schema([ResponseCacheEntry.self])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
        let cache = ResponseCache(modelContainer: container)
        let sample = try #require(pool.questions.first { $0.category == "comparison" })
        var changed = sample.fields
        changed["second_image_sha256"] = .string("other-image")
        let originalKey = try await cache.key(provider: "unsloth", model: model.id, question: sample,
                                              systemPrompt: "", parameters: [:])
        let otherKey = try await cache.key(provider: "unsloth", model: model.id, question: Question(fields: changed),
                                           systemPrompt: "", parameters: [:])
        #expect(originalKey != otherKey)
        let client = ImageClient(questions: pool.questions)
        let coordinator = RunCoordinator()
        func create(_ set: QuestionSet) throws -> URL {
            try store.create(questions: set, models: [model], maxTokens: 8192, provenance: provenance,
                             systemPrompts: defaults.systemPrompts, validation: defaults.validation)
        }
        let first = try create(pool)
        try await coordinator.execute(directory: first, store: store, client: client, defaults: defaults, cache: cache) { _ in }
        let viewModel = RunViewModel(inMemory: true, runsRoot: root)
        try await viewModel.open(directory: first)
        let report = try #require(viewModel.nativeReport)
        #expect(report.models.first?.earned == 6000)
        #expect(report.models.first?.vision?.pairsCorrect == 10)
        #expect(!viewModel.canHandoff)
        #expect(!viewModel.canResume)
        let url = try #require(viewModel.reportURL)
        #expect(url.lastPathComponent == "report.json")
        #expect(!FileManager.default.fileExists(atPath: url.deletingLastPathComponent().appending(path: "report.html").path))
        let pair = try #require(report.questions.first { $0.id == "v186" })
        let window = viewModel.previewQuestions
        let original = try #require(pool.questions.first { $0.id == pair.id })
        #expect(window[pair.id]?.images.count == 2)
        #expect(window[pair.id]?.images == original.images)
        let savedReport = try String(contentsOf: url, encoding: .utf8)
        #expect(!savedReport.contains("vision_data"))
        #expect(!savedReport.contains(String(original.images[0].base64EncodedString().prefix(100))))
        viewModel.reset()
        #expect(viewModel.previewQuestions.isEmpty)
        #expect(window[pair.id]?.images == original.images)
        #expect(!report.scoringDescription.contains("ChatGPT Work"))
        let firstSnapshot = try Data(contentsOf: first.appending(path: "questions.json"))
        let imported = try JSONDecoder().decode(QuestionSet.self, from: firstSnapshot).runnable()
        let second = try create(imported)
        #expect(try Data(contentsOf: second.appending(path: "questions.json")) == firstSnapshot)
        try await coordinator.execute(directory: second, store: store, client: client, defaults: defaults, cache: cache) { _ in }
        #expect(await client.calls == 200)
        #expect(try store.loadResponses(in: second).filter(\.cached).count == 200)
        let (manifest, set) = try store.loadSnapshot(in: second)
        let responses = set.questions.filter { $0.visionPair != nil && $0.id != "v002" }.map { q in
            StoredResponse(questionID: q.id, modelID: model.id, text: "yes", finishReason: "stop",
                           elapsedSeconds: nil, firstOutputSeconds: nil, promptTokens: nil, completionTokens: nil,
                           outputTokens: nil, error: nil, cached: false, answerProcessingVersion: ThinkingFilter.version)
        }
        let partial = try create(set)
        for response in responses { try store.saveResponse(response, in: partial) }
        let partialManifest = try store.loadSnapshot(in: partial).0
        let (rescored, _) = try VisionScoring.generate(in: partial, manifest: partialManifest, set: set, responses: responses)
        let summary = try #require(rescored.models.first)
        #expect(summary.vision?.falsePositives == 9)
        #expect(summary.vision?.missingNegatives == 1)
        #expect(summary.vision?.pairsCorrect == 0)
        #expect(summary.possible == 6000)
        #expect(summary.earned == 300)
        #expect(manifest.validation?["min_response_chars"] == .number(1))
    }
}
