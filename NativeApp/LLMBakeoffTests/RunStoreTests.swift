import Foundation
import Testing
import SwiftData
@testable import BenchmarkCore

@Test func runStoreWritesCompleteQuestionSnapshot() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let input = try makeSet(sizes: [2, 1])
    let model = RunModel(id: "example/model", safeID: "example_model", queried: false)
    let provenance = QuestionSelectionProvenance(mode: "imported", sourceNames: ["fixture.json"],
        requestedCount: 3, categoryAllocation: ["c0": 2, "c1": 1], samplingSeed: nil, samplingVersion: nil)
    let directory = try RunStore(root: root).create(
        questions: input, models: [model], maxTokens: 1024, provenance: provenance)
    let saved = try JSONDecoder().decode(QuestionSet.self, from: Data(contentsOf: directory.appendingPathComponent("questions.json")))
    let manifest = try JSONDecoder().decode(RunManifest.self, from: Data(contentsOf: directory.appendingPathComponent("manifest.json")))
    #expect(saved.questions == input.questions)
    #expect(manifest.questionCount == 3)
    #expect(manifest.questionsFile == "questions.json")
    #expect(manifest.state == "preparing")
    #expect(manifest.questionFingerprint.count == 64)
    #expect(manifest.questionSelection.mode == "imported")
    let (_, restoredQuestions) = try RunStore(root: root).loadSnapshot(in: directory)
    #expect(restoredQuestions.questions == input.questions)
    let response = StoredResponse(questionID: input.questions[0].id, modelID: model.id,
        text: "An answer with enough detail to pass the benchmark length check.", finishReason: "stop", elapsedSeconds: 1.5, firstOutputSeconds: 0.2,
        promptTokens: 10, completionTokens: 5, outputTokens: 5, error: nil, cached: false)
    try RunStore(root: root).saveResponse(response, in: directory)
    let files = try FileManager.default.contentsOfDirectory(at: directory.appendingPathComponent("responses"),
        includingPropertiesForKeys: nil)
    #expect(files.count == 1)
    let savedResponse = try JSONDecoder().decode(StoredResponse.self, from: Data(contentsOf: try #require(files.first)))
    #expect(savedResponse.text == response.text)
    #expect(savedResponse.firstOutputSeconds == 0.2)
    #expect(try RunStore(root: root).loadResponses(in: directory).count == 1)
    var updated = manifest
    updated.state = "interrupted"
    try RunStore(root: root).saveManifest(updated, in: directory)
    let found = try RunStore(root: root).interruptedRuns()
    #expect(found.count == 1)
    #expect(found.first?.manifest.runID == manifest.runID)
    let recovered = try JSONDecoder().decode(RunManifest.self, from: Data(contentsOf: directory.appendingPathComponent("manifest.json")))
    #expect(recovered.state == "interrupted")
    try RunStore(root: root).writeScoringInput(
        question: input.questions[0], manifest: manifest, responses: [response], in: directory)
    let markdownFiles = try FileManager.default.contentsOfDirectory(at: directory.appendingPathComponent("by_question"), includingPropertiesForKeys: nil)
    let markdown = try String(contentsOf: try #require(markdownFiles.first), encoding: .utf8)
    #expect(markdown.contains("### Model: example/model"))
    #expect(markdown.contains("An answer"))
    #expect(!markdown.contains("private scoring guidance"))
    let folder = directory.appending(path: "by_question")
    let personal = folder.appending(path: "notes.md")
    try Data("untouched".utf8).write(to: personal)
    let store = RunStore(root: root)
    try store.refreshMarkdown(questions: input, manifest: updated, responses: [:], in: directory)
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["notes.md"])
    try store.refreshMarkdown(questions: input, manifest: updated, responses: [response.key: response], in: directory)
    #expect(try String(contentsOf: #require(markdownFiles.first), encoding: .utf8) == markdown)
    #expect(try String(contentsOf: personal, encoding: .utf8) == "untouched")
    try Data("{}".utf8).write(to: directory.appendingPathComponent("questions.json"))
    #expect(throws: CatalogError.self) { try RunStore(root: root).loadSnapshot(in: directory) }
    #expect(try RunStore(root: root).interruptedRuns().isEmpty)
}

@Test @MainActor func dataFolderSwitchIsPersistentAndLeavesExistingRunsAlone() async throws {
    let suite = "bakeoff-test-" + UUID().uuidString
    let preferences = try #require(UserDefaults(suiteName: suite))
    defer { preferences.removePersistentDomain(forName: suite) }
    let view = RunViewModel(inMemory: true, preferences: preferences)
    #expect(view.dataFolder.root == AppDataFolder.standard)
    let root = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: root) }
    try view.setDataFolder(root)
    let restored = RunViewModel(inMemory: true, preferences: preferences)
    #expect(restored.dataFolder.runs.path == root.appending(path: "Runs").path)
    #expect(restored.dataFolder.photos.path == root.appending(path: "My Photos").path)
    #expect(restored.dataFolder.cache.path == root.appending(path: "Responses.store").path)
    #expect(throws: (any Error).self) { try view.setDataFolder(root.appending(path: "unavailable")) }
    let store = RunStore(root: restored.dataFolder.runs)
    let directory = try makeInterrupted(store)
    await restored.findInterruptedRuns()
    #expect(restored.recoverableRuns.count == 1)
    let operation = try restored.reserveOperation()
    #expect(throws: CatalogError.self) { try restored.setDataFolder(nil) }
    restored.releaseOperation(operation)
    try restored.setDataFolder(nil)
    #expect(restored.recoverableRuns.isEmpty)
    #expect(AppDataFolder(preferences: preferences).root == AppDataFolder.standard)
    #expect(try store.loadManifest(in: directory).state == "preparing")
}

private func makeInterrupted(_ store: RunStore, started: Date = .now) throws -> URL {
    let source = QuestionSelectionProvenance(mode: "imported", sourceNames: [], requestedCount: 1,
        categoryAllocation: ["c0": 1], samplingSeed: nil, samplingVersion: nil)
    return try store.create(questions: makeSet(sizes: [1]), models: [RunModel(id: "test", safeID: "test", queried: false)],
                            maxTokens: 512, provenance: source, started: started)
}

@Test func sortableUTCFoldersAreUniqueEvenWithinTheSameMillisecond() throws {
    let store = RunStore(root: URL.temporaryDirectory.appending(path: UUID().uuidString))
    defer { try? FileManager.default.removeItem(at: store.root) }
    let time = Date(timeIntervalSince1970: 1_700_000_000.125)
    let first = try makeInterrupted(store, started: time)
    let other = try makeInterrupted(store, started: time)
    let next = try makeInterrupted(store, started: time.addingTimeInterval(1))
    #expect(first.lastPathComponent == "2023-11-14T22-13-20.125Z")
    #expect(other.lastPathComponent.hasPrefix("2023-11-14T22-13-20.125Z-"))
    #expect(try store.loadManifest(in: first).startedAt == "2023-11-14T22:13:20.125Z")
    #expect(first != other && other.lastPathComponent < next.lastPathComponent)
    #expect(try store.loadManifest(in: first).runID != store.loadManifest(in: other).runID)
}

@Test @MainActor func savedRunOpensLegacyDirectoryAndRejectsIndividualFiles() async throws {
    let store = RunStore(root: URL.temporaryDirectory.appending(path: UUID().uuidString))
    defer { try? FileManager.default.removeItem(at: store.root) }
    let directory = try makeInterrupted(store)
    let legacy = store.root.appending(component: "2023-11-14T22:13:20.125Z", directoryHint: .isDirectory)
    try FileManager.default.moveItem(at: directory, to: legacy)
    let view = RunViewModel(inMemory: true, runsRoot: store.root)
    await #expect(throws: CatalogError.self) {
        try await view.open(directory: legacy.appending(component: "manifest.json"))
    }
    #expect(view.canOpen)
    try await view.open(directory: legacy)
    #expect(view.runDirectory == legacy)
}

#if !SWIFT_PACKAGE
@Test @MainActor func savedRunPanelOnlyAcceptsOneDirectory() {
    let panel = ContentView.savedRunPanel()
    #expect(panel.canChooseDirectories)
    #expect(!panel.canChooseFiles)
    #expect(!panel.allowsMultipleSelection)
}
#endif

@Test func clearOnlyTrashesConfirmedInactiveUnfinishedRuns() throws {
    let store = RunStore(root: URL.temporaryDirectory.appending(path: UUID().uuidString))
    defer { try? FileManager.default.removeItem(at: store.root) }
    let partial = try makeInterrupted(store)
    let active = try makeInterrupted(store)
    let changed = try makeInterrupted(store)
    let completed = try makeInterrupted(store)
    var done = try store.loadManifest(in: completed)
    done.state = "inference_complete"
    try store.saveManifest(done, in: completed)
    try FileManager.default.createSymbolicLink(at: store.root.appending(path: "link"), withDestinationURL: partial)
    let list = try store.interruptedRuns().map { RecoverableRun(directory: $0.directory, manifest: $0.manifest) }
    #expect(list.count == 3)
    var manifest = try store.loadManifest(in: changed)
    manifest.state = "complete"
    try store.saveManifest(manifest, in: changed)
    let new = try makeInterrupted(store)
    let lock = try RunLock(directory: active)
    defer { lock.unlock() }
    var trashed = [String]()
    #expect(throws: CatalogError.self) {
        try store.clearInterrupted(list) { url in
            trashed.append(url.path)
            try FileManager.default.removeItem(at: url)
        }
    }
    #expect(trashed == [partial.path])
    for directory in [new, changed, completed, active] {
        #expect(FileManager.default.fileExists(atPath: directory.path))
    }
}
