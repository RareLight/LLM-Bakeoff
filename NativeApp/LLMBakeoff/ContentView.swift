import SwiftUI
import UniformTypeIdentifiers
import AppKit

struct ContentView: View {
    @AppStorage("modelContextSize") private var contextSize = 0
    @AppStorage("queryTimeoutSeconds") private var timeoutSeconds = GenerationDefaults.defaultTimeoutSeconds
    @AppStorage("responseTokenLimit") private var responseLimit = GenerationDefaults.defaultResponseLimit
    @AppStorage("lmStudioHost") private var lmStudioHost = "http://localhost:12042"
    @AppStorage("unslothHost") private var unslothHost = "http://127.0.0.1:8888"
    @AppStorage("reuseScoringReferences") private var reuseScoringReferences = false
    @AppStorage("huggingFaceCache") private var cachePath = NSHomeDirectory() + "/.cache/huggingface/hub"
    @AppStorage("reuseCache") private var reuseCache = false
    @AppStorage("selectedQuestionSets") private var savedQuestionSets = ""
    @State private var catalog: QuestionCatalog?
    @State private var selected = Set<String>()
    @State private var count = 20
    @State private var visionMode = false
    @State private var visionCatalog: QuestionCatalog?
    @State private var personalPhotos = false
    @State private var visionSelected = Set<String>()
    @State private var visionCount = 20
    @State private var imported: QuestionSet?
    @State private var importedName = ""
    @State private var showingCustomize = false
    @State private var showingImporter = false
    @State private var errorMessage: String?
    @AppStorage("defaultProvider") private var defaultProvider = RuntimeProvider.lmStudio
    @State private var provider = RuntimeProvider.lmStudio
    @State private var models: [LocalModel] = []
    @State private var selectedModels = Set<String>()
    @State private var discoveryTask: Task<Void, Never>?
    @State private var discoveryID: UUID?
    @State private var discoveredConfiguration: DiscoveryConfiguration?

    private struct DiscoveryConfiguration: Equatable {
        let provider: RuntimeProvider
        let host: String
        let cachePath: String

        var cacheRoot: URL { URL(filePath: NSString(string: cachePath).expandingTildeInPath) }
    }

    private var discoveryConfiguration: DiscoveryConfiguration {
        let unsloth = provider == .unsloth
        return DiscoveryConfiguration(provider: provider,
            host: unsloth ? unslothHost : lmStudioHost, cachePath: unsloth ? cachePath : "")
    }

    private var loadingModels: Bool { discoveryID != nil }
    @Bindable var run: RunViewModel
    @State private var confirmStop = false
    @Environment(\.openWindow) private var openWindow
    @Environment(\.textZoom) private var zoom
    @State private var showingHandoffDestination = false
    @State private var showingScoredHandoff = false
    @State private var processingHandoff = false

    private var activeCatalog: QuestionCatalog? { visionMode ? visionCatalog : catalog }
    private var activeSelection: Set<String> { visionMode ? visionSelected : selected }
    private var pool: QuestionSet? { try? activeCatalog?.pool(selected: activeSelection) }
    private var usingVision: Bool { imported?.isVision ?? visionMode }
    private var requestedCount: Int { visionMode ? visionCount : count }
    private var pairsOnly: Bool { visionMode && visionSelected == ["Presence"] }
    private var validSelection: Bool {
        if imported != nil { return true }
        return requestedCount > 0 && requestedCount <= (pool?.questions.count ?? 0)
            && (!pairsOnly || requestedCount.isMultiple(of: 2))
    }

    private var referenceDirectory: URL? {
        reuseScoringReferences ? run.dataFolder.root.appendingPathComponent("Scoring References", isDirectory: true) : nil
    }

    var body: some View {
        ScrollView {
        VStack(alignment: .leading, spacing: usingVision && run.state == .ready ? 12 : 20) {
            HStack {
                if run.state == .ready {
                    Text("New Test").zoomFont(.largeTitle.bold())
                } else {
                    Text(run.isVision ? "Vision Test" : "Text Test").zoomFont(.largeTitle.bold())
                }
                Spacer()
                if run.state == .ready, imported == nil {
                    Picker("Benchmark", selection: $visionMode) {
                        Text("Text").tag(false)
                        Text("Vision").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 360)
                    .disabled(!run.canStart || visionCatalog == nil)
                }
            }
            if run.state == .ready, usingVision {
                if imported == nil {
                    HStack {
                        Text(personalPhotos ? "My Photos" : "Public benchmark").zoomFont(.headline)
                        Spacer()
                        Button(personalPhotos ? "Use Public Benchmark" : "Use My Photos") {
                            Task { await switchVisionSource() }
                        }
                        Button("My Photos Folder…") {
                            do {
                                try run.dataFolder.checkAccess()
                                try PersonalPhotos.prepare(at: PersonalPhotos.folder)
                                NSWorkspace.shared.open(PersonalPhotos.folder)
                            } catch { errorMessage = error.localizedDescription }
                        }
                    }
                    .disabled(!run.canStart)
                }
                VStack(alignment: .leading, spacing: 4) {
                    if imported?.questions.first?.isPersonalPhoto ?? personalPhotos {
                        let destination = (try? RuntimeEndpoint(discoveryConfiguration.host).origin) ?? "the configured runtime"
                        Text("Original files go to \(destination). Runs and reports include copies. Each local match earns 30 points.")
                    } else {
                        Text("Images are sent to the selected runtime. Answers are scored locally, with 30 points per match.")
                    }
                    if imported?.questions.contains(where: { $0.category == "comparison" }) ?? visionSelected.contains("Comparison") {
                        Text("Comparison questions require a model that accepts two images per request.")
                    }
                }
                .zoomFont(.callout).foregroundStyle(.secondary)
            }
            if run.state == .ready {
                if let imported {
                    GroupBox("Saved question set") {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(importedName).zoomFont(.headline)
                                Text("\(imported.questions.count) questions · \(imported.categories.count) categories")
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Use Sampling") { self.imported = nil }
                        }
                        .padding(6)
                    }
                    .disabled(!run.canStart)
                } else {
                    GroupBox("Questions") {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Text("Number of questions")
                                TextField("Number of questions", value: visionMode ? $visionCount : $count, format: .number)
                                    .labelsHidden().frame(width: 70 * zoom)
                                Stepper("Number of questions", value: visionMode ? $visionCount : $count,
                                        in: (pairsOnly ? 2 : 1)...max(pool?.questions.count ?? 1, pairsOnly ? 2 : 1), step: pairsOnly ? 2 : 1)
                                    .labelsHidden()
                                if visionMode, let available = pool?.questions.count, available > 0 {
                                    Button("Use All \(available)") { visionCount = available }
                                }
                                if pairsOnly { Text("Choose an even number for presence pairs.") }
                            }
                            HStack {
                                Text("\(pool?.questions.count ?? 0) available · \(pool?.categories.count ?? 0) categories")
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Button("Customize…") { showingCustomize = true }
                            }
                        }.padding(6)
                    }
                    .disabled(!run.canStart)
                }
                HStack {
                    Button("Use Saved Question Set…", systemImage: "doc", action: { showingImporter = true })
                    Button("Open Saved Run…", systemImage: "folder", action: chooseSavedRun)
                        .keyboardShortcut("o")
                }
                .disabled(!run.canOpen)
                if !run.recoverableRuns.isEmpty {
                    InterruptedRunsView(run: run, open: openRun, errorMessage: $errorMessage)
                }
                GroupBox("Models") {
                    VStack(alignment: .leading) {
                        HStack {
                            Picker("Runtime", selection: $provider) {
                                ForEach(RuntimeProvider.allCases, id: \.self) { option in
                                    Text(option.displayName).tag(option)
                                }
                            }
                            .accessibilityIdentifier("runtime-provider")
                            .fixedSize()
                            Spacer()
                            if loadingModels { ProgressView().controlSize(.small) }
                            Button("Refresh Models", action: refreshModels)
                                .disabled(loadingModels)
                        }
                        List(models) { model in
                            Toggle(isOn: Binding(get: { selectedModels.contains(model.id) }, set: { enabled in
                                if enabled { selectedModels.insert(model.id) } else { selectedModels.remove(model.id) }
                            })) {
                                HStack {
                                    Text(model.id).zoomFont(.body)
                                    if usingVision {
                                        Spacer()
                                        Text(model.visionLabel).foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .disabled(usingVision && model.supportsVision != true)
                            .accessibilityIdentifier("runtime-model-\(model.id)")
                        }
                        .frame(minHeight: 200, maxHeight: 360)
                        .accessibilityIdentifier("models-list")
                    }.padding(6)
                }
                .disabled(!run.canStart)
                Text("Before each load, Bakeoff unloads all models on the selected server, including models loaded by other apps.")
                    .zoomFont(.caption).foregroundStyle(.secondary)
                Toggle("Reuse compatible cached responses", isOn: $reuseCache)
                if reuseCache {
                    Text("Reuse assumes the server has loaded the current cached model files. Restart or reload the model after changing them.")
                        .zoomFont(.caption).foregroundStyle(.secondary)
                }
                if discoveryConfiguration.provider == .unsloth,
                   models.contains(where: { selectedModels.contains($0.id) && $0.fingerprint(vision: usingVision) == nil }) {
                    Text("Some selected models have no verified artifact identity. Their pending responses cannot resume or use the cache.")
                        .zoomFont(.caption).foregroundStyle(.secondary)
                }
                if let warning = run.cacheMessage { Text(warning).foregroundStyle(.secondary) }
            } else {
                GroupBox("Test Progress") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(run.message)
                        if let warning = run.markdownWarning {
                            Label(warning, systemImage: "exclamationmark.triangle")
                                .foregroundStyle(.orange).textSelection(.enabled)
                        }
                        if let limit = run.responseLimit {
                            Text("Response limit: \(GenerationDefaults.responseLimitLabel(limit))")
                                .foregroundStyle(.secondary)
                        }
                        if let seconds = run.questionTimeout, seconds > 0 {
                            Text("Time limit · \(seconds.formatted()) seconds per question").foregroundStyle(.secondary)
                        }
                        if let requested = run.requestedContext {
                            Text("Requested context · \(requested.formatted()) tokens").foregroundStyle(.secondary)
                        }
                        ForEach(run.checkedModels, id: \.id) { model in
                            if let warning = model.truncationWarning {
                                Label("\(model.id) — \(warning)", systemImage: "exclamationmark.triangle")
                                    .foregroundStyle(.orange)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .textSelection(.enabled)
                            }
                            if let attempts = model.attemptedContextTokens, attempts.count > 1 {
                                let sizes = attempts.map { $0.formatted() }.joined(separator: " → ")
                                Label("\(model.id) · Memory limit · \(sizes) tokens", systemImage: "memorychip")
                                    .foregroundStyle(.secondary)
                            }
                            if model.id == run.currentModel || !run.isBusy {
                                let context = model.loadedContextTokens.map { "\($0.formatted()) tokens" } ?? "Unavailable"
                                Text("\(model.id) · Loaded context: \(context)")
                                    .zoomFont(.caption).foregroundStyle(.secondary)
                            }
                        }
                        ProgressView(value: Double(run.completed), total: Double(max(run.total, 1)))
                        Text("\(run.completed) / \(run.total) responses")
                        if !run.currentModel.isEmpty {
                            Text("\(run.currentModel) · \(run.currentQuestion)").foregroundStyle(.secondary)
                        }
                        if run.isVision, run.state == .running, !run.currentQuestion.isEmpty {
                            VisionPreview(question: run.previewQuestions[run.currentQuestion], height: 160)
                        }
                        if let report = run.nativeReport, report.isVision {
                            ForEach(report.models, id: \.id) { model in
                                Text("\(model.id) · \(model.vision?.summary ?? "")").zoomFont(.headline)
                            }
                        }
                        if let latest = run.latestResponse {
                            HStack(spacing: 16) {
                                if let first = latest.firstOutputSeconds {
                                    Text("First output: \(first, format: .number.precision(.fractionLength(2))) s")
                                }
                                if let elapsed = latest.elapsedSeconds {
                                    Text("Response: \(elapsed, format: .number.precision(.fractionLength(2))) s")
                                    if let rate = PerformanceSummary.wallRate(latest) {
                                        Text("Completion rate: \(rate, format: .number.precision(.fractionLength(1))) tok/s (wall time)")
                                    }
                                }
                            }.foregroundStyle(.secondary)
                        }
                        ForEach(run.summaries) { summary in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(summary.id).zoomFont(.headline)
                                HStack(spacing: 14) {
                                    Text("\(summary.responses) fresh · \(summary.cached) cached · \(summary.truncated) truncated · \(summary.errors) errors")
                                    if let value = run.warmups[summary.id] {
                                        Text("Warmup: \(value, format: .number.precision(.fractionLength(2))) s")
                                    }
                                    if run.warmupFailures.contains(summary.id) {
                                        Text("Load or warmup failed")
                                    }
                                    if let value = summary.medianFirstOutput {
                                        Text("Median first output: \(value, format: .number.precision(.fractionLength(2))) s")
                                    }
                                    if let value = summary.medianResponseTime {
                                        Text("Median response: \(value, format: .number.precision(.fractionLength(2))) s")
                                    }
                                    if let value = summary.medianWallRate {
                                        Text("Median wall rate: \(value, format: .number.precision(.fractionLength(1))) tok/s")
                                    }
                                }.foregroundStyle(.secondary)
                            }
                        }
                        if run.state == .complete || run.state == .inferenceComplete || run.state == .interrupted || run.state == .failed {
                            let errors = run.responses.filter { $0.error != nil }.count
                            Text("\(run.responses.count - errors) responses · \(errors) errors")
                            ForEach(run.failures.prefix(5), id: \.self) { failure in
                                if let summary = failure.summary {
                                    DisclosureGroup {
                                        Text(failure.diagnostic).zoomFont(.caption).textSelection(.enabled)
                                    } label: {
                                        let model = failure.modelID.split(separator: "/").last ?? ""
                                        Text("\(model) — \(summary)").zoomFont(.caption).foregroundStyle(.red)
                                    }
                                } else {
                                    Text(failure.diagnostic).zoomFont(.caption).foregroundStyle(.red).textSelection(.enabled)
                                }
                            }
                            if run.canResume, let warning = run.resumeIdentityWarning {
                                Text(warning).zoomFont(.callout).foregroundStyle(.secondary)
                            }
                            if !run.isVision, run.reportURL == nil {
                                Divider()
                                Label("Text scoring", systemImage: "checklist").zoomFont(.headline)
                                Text(run.handoffURL == nil
                                     ? "Export the handoff for scoring. Use Scoring to import an existing handoff and generate the report."
                                     : "Share PROMPT.md, score.py and grading with the scorer. Put returned JSON files in results, then import the original handoff folder.")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(6)
                }
            }
        }
        .padding(24)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Group {
                if run.state == .ready {
                    HStack {
                        SettingsLink { Label("Settings", systemImage: "gearshape") }
                            .labelStyle(.iconOnly).help("Test settings and data folder")
                        VStack(alignment: .leading) {
                            Text("Response limit: \(GenerationDefaults.responseLimitLabel(responseLimit))")
                            Text("Context · \(GenerationDefaults.responseLimitLabel(contextSize))   Time · \(timeoutSeconds.formatted()) s")
                        }
                        .foregroundStyle(.secondary)
                        Spacer()
                        Button("Start Test", systemImage: "play.fill") { Task { await startRun() } }
                            .buttonStyle(.borderedProminent)
                            .keyboardShortcut("r")
                            .disabled(!run.canStart || discoveredConfiguration != discoveryConfiguration || selectedModels.isEmpty || !validSelection)
                    }
                } else if run.state == .running || run.state == .stopping {
                    HStack {
                        Spacer()
                        Button("Stop Test", systemImage: "stop.fill") { confirmStop = true }
                            .disabled(!run.canStop)
                    }
                } else {
                    RunActions(run: run, processing: processingHandoff,
                               resume: resumeRun, export: { showingHandoffDestination = true },
                               importScores: { showingScoredHandoff = true },
                               viewReport: { if let url = run.reportURL { openWindow(id: "report", value: url) } }, repeatSet: repeatQuestionSet)
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
            .background(.bar)
        }
        .task {
            do {
                let loaded = try QuestionCatalog.load()
                catalog = loaded
                let allSets = Set(loaded.sets.compactMap(\.name))
                if let data = savedQuestionSets.data(using: .utf8),
                   let saved = try? JSONDecoder().decode([String].self, from: data) {
                    selected = Set(saved).intersection(allSets)
                } else {
                    selected = allSets
                }
                await run.findInterruptedRuns()
                let vision = try await Task.detached { try VisionCorpus.catalog() }.value
                visionCatalog = vision
                visionSelected = Set(vision.sets.compactMap(\.name))
            } catch { errorMessage = error.localizedDescription }
        }
        .onChange(of: run.dataFolder) {
            if personalPhotos {
                personalPhotos = false
                visionCatalog = try? VisionCorpus.catalog()
                visionSelected = Set(visionCatalog?.sets.compactMap(\.name) ?? [])
            }
            if imported?.questions.first?.isPersonalPhoto == true { imported = nil }
            Task { await run.findInterruptedRuns() }
        }
        .onChange(of: defaultProvider, initial: true) { provider = defaultProvider }
        .onChange(of: discoveryConfiguration) { invalidateDiscovery() }
        .onChange(of: usingVision) {
            if usingVision {
                selectedModels.subtract(models.filter { $0.supportsVision != true }.map(\.id))
            }
        }
        .onChange(of: visionSelected) {
            if visionMode, let pool, !pool.questions.isEmpty {
                visionCount = min(visionCount, pool.questions.count)
                if pairsOnly { visionCount = max(2, visionCount - visionCount % 2) }
            }
        }
        .onChange(of: selected) {
            if catalog != nil, let data = try? JSONEncoder().encode(selected.sorted()) {
                savedQuestionSets = String(decoding: data, as: UTF8.self)
            }
        }
        .onChange(of: run.state) {
            if run.state == .ready { Task { await run.findInterruptedRuns() } }
        }
        .sheet(isPresented: $showingCustomize) {
            if let activeCatalog {
                CustomizeView(catalog: activeCatalog, selected: visionMode ? $visionSelected : $selected)
            }
        }
        .fileImporter(isPresented: $showingImporter, allowedContentTypes: [.json]) { result in
            do {
                let url = try result.get()
                let operation = try run.reserveOperation()
                Task {
                    defer { run.releaseOperation(operation) }
                    do {
                        imported = try await Task.detached {
                            let accessed = url.startAccessingSecurityScopedResource()
                            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                            return try JSONDecoder().decode(QuestionSet.self, from: Data(contentsOf: url)).runnable()
                        }.value
                        importedName = url.lastPathComponent
                    } catch { errorMessage = error.localizedDescription }
                }
            } catch { errorMessage = error.localizedDescription }
        }
        .fileImporter(isPresented: $showingHandoffDestination, allowedContentTypes: [.folder]) { result in
            do {
                guard run.canHandoff, let runDirectory = run.runDirectory else { throw CatalogError.invalid("Open a saved run first.") }
                let destination = try result.get()
                let exporter = try ChatGPTHandoff.bundled(referenceDirectory: referenceDirectory)
                let operation = try run.reserveOperation()
                let accessed = destination.startAccessingSecurityScopedResource()
                processingHandoff = true
                Task {
                    defer { if accessed { destination.stopAccessingSecurityScopedResource() }; processingHandoff = false; run.releaseOperation(operation) }
                    do {
                        let exported = try await Task.detached {
                            let scoped = runDirectory.startAccessingSecurityScopedResource()
                            defer { if scoped { runDirectory.stopAccessingSecurityScopedResource() } }
                            return try exporter.export(runDirectory: runDirectory, to: destination)
                        }.value
                        if run.operation == operation, run.runDirectory == runDirectory {
                            run.recordHandoff(exported, directory: runDirectory, operation: operation)
                            NSWorkspace.shared.activateFileViewerSelecting([exported])
                        }
                    } catch { if run.operation == operation, run.runDirectory == runDirectory { errorMessage = error.localizedDescription } }
                }
            } catch { errorMessage = error.localizedDescription }
        }
        .fileImporter(isPresented: $showingScoredHandoff, allowedContentTypes: [.folder]) { result in
            do {
                guard run.canHandoff, let runDirectory = run.runDirectory else { throw CatalogError.invalid("Open a saved run first.") }
                let folder = try result.get()
                let importer = WorkReportImporter(referenceDirectory: referenceDirectory)
                let operation = try run.reserveOperation()
                let accessed = folder.startAccessingSecurityScopedResource()
                processingHandoff = true
                Task {
                    defer { if accessed { folder.stopAccessingSecurityScopedResource() }; processingHandoff = false; run.releaseOperation(operation) }
                    do {
                        let (report, reportFolder) = try await Task.detached {
                            let scoped = runDirectory.startAccessingSecurityScopedResource()
                            defer { if scoped { runDirectory.stopAccessingSecurityScopedResource() } }
                            return try importer.importResults(handoffDirectory: folder, runDirectory: runDirectory)
                        }.value
                        if run.operation == operation, run.runDirectory == runDirectory {
                            run.nativeReport = report
                            let url = reportFolder.appendingPathComponent("report.json")
                            run.reportURL = url
                            run.message = "Report generated from the scored handoff."
                            openWindow(id: "report", value: url)
                        }
                    } catch { if run.operation == operation, run.runDirectory == runDirectory { errorMessage = error.localizedDescription } }
                }
            } catch { errorMessage = error.localizedDescription }
        }
        .alert("Unable to continue", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK") { errorMessage = nil }
        } message: { Text(errorMessage ?? "") }
        .confirmationDialog("Stop this test?", isPresented: $confirmStop) {
            Button("Stop and Save", role: .destructive) { run.stop() }
        } message: { Text("Completed responses will be saved.") }
    }

    private func switchVisionSource() async {
        do {
            let operation = try run.reserveOperation()
            defer { run.releaseOperation(operation) }
            let personal = !personalPhotos
            if personal && !FileManager.default.fileExists(atPath: PersonalPhotos.folder.appending(path: "metadata.json").path) {
                throw CatalogError.invalid("Choose My Photos Folder… to create your template. Add images and complete metadata.json first.")
            }
            let source = try await Task.detached { try VisionCorpus.catalog(personal: personal) }.value
            visionCatalog = source
            visionSelected = Set(source.sets.compactMap(\.name))
            visionCount = min(20, source.sets.reduce(0) { $0 + $1.questions.count })
            personalPhotos = personal
        } catch { errorMessage = error.localizedDescription }
    }

    private func startRun() async {
        guard run.canStart else { return }
        do {
            let operation = try run.reserveOperation()
            var launched = false
            defer {
                if !launched { run.releaseOperation(operation) }
            }
            let questionSet: QuestionSet
            let provenance: QuestionSelectionProvenance
            if let imported {
                questionSet = imported
                provenance = QuestionSelectionProvenance(mode: "imported", sourceNames: [importedName],
                    requestedCount: imported.questions.count,
                    categoryAllocation: Dictionary(grouping: imported.questions, by: \.category).mapValues(\.count),
                    samplingSeed: nil, samplingVersion: nil)
            } else {
                guard let activeCatalog else { throw CatalogError.invalid("The question catalog is unavailable.") }
                let pool = try activeCatalog.pool(selected: activeSelection)
                let seed = UInt64.random(in: UInt64.min...UInt64.max)
                var generator = SamplingGenerator(seed: seed)
                questionSet = try QuestionSampler.sample(from: pool, count: requestedCount, using: &generator)
                let sources = activeSelection.sorted().map { visionMode && personalPhotos ? "My Photos · \($0)" : $0 }
                provenance = QuestionSelectionProvenance(mode: "sampled", sourceNames: sources,
                    requestedCount: requestedCount,
                    categoryAllocation: Dictionary(grouping: questionSet.questions, by: \.category).mapValues(\.count),
                    samplingSeed: String(seed), samplingVersion: 1)
            }
            let configuration = discoveryConfiguration
            guard discoveredConfiguration == configuration else {
                throw CatalogError.invalid("Refresh models for the current runtime first.")
            }
            let runtime = try runtime(for: configuration)
            let chosen = models.filter { selectedModels.contains($0.id) }
            if configuration.provider == .unsloth {
                let current = try await UnslothDiscovery(runtime: runtime, cacheRoot: configuration.cacheRoot).models()
                guard configuration == discoveryConfiguration, discoveredConfiguration == configuration else {
                    throw CatalogError.invalid("The runtime changed. Refresh models and try again.")
                }
                for model in chosen {
                    guard let match = current.first(where: { $0.id == model.id }),
                          match.fingerprint(vision: questionSet.isVision) == model.fingerprint(vision: questionSet.isVision),
                          !questionSet.isVision || match.supportsVision == true else {
                        throw CatalogError.invalid("A selected model changed or is unavailable. Refresh the model list.")
                    }
                }
            }
            try await run.start(questionSet: questionSet, models: chosen,
                          provider: configuration.provider.rawValue, runtime: runtime, provenance: provenance,
                          responseLimit: responseLimit, contextSize: contextSize,
                          timeoutSeconds: timeoutSeconds, reuseCache: reuseCache, operation: operation)
            launched = true
        } catch { errorMessage = error.localizedDescription }
    }

    static func savedRunPanel() -> NSOpenPanel {
        let panel = NSOpenPanel()
        panel.message = "Choose the saved run folder containing manifest.json."
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        return panel
    }

    private func chooseSavedRun() {
        guard let window = NSApp.keyWindow else { return }
        let panel = Self.savedRunPanel()
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let directory = panel.url else { return }
            Task { await openRun(directory) }
        }
    }

    private func openRun(_ directory: URL) async {
        do { try await run.open(directory: directory) }
        catch { errorMessage = error.localizedDescription }
    }

    private func resumeRun(_ directory: URL) async {
        let accessed = directory.startAccessingSecurityScopedResource()
        defer { if accessed { directory.stopAccessingSecurityScopedResource() } }
        do {
            try await run.resume(directory: directory, reuseCache: reuseCache,
                cacheRoot: URL(filePath: NSString(string: cachePath).expandingTildeInPath), lmStudioHost: lmStudioHost, unslothHost: unslothHost)
        } catch { errorMessage = error.localizedDescription }
    }

    private func repeatQuestionSet() async {
        do {
            guard run.canReset, let directory = run.runDirectory else { return }
            let operation = try run.reserveOperation()
            do {
                defer { run.releaseOperation(operation) }
                imported = try await Task.detached {
                    let store = RunStore(root: directory.deletingLastPathComponent())
                    return try store.loadSnapshot(in: directory).1.runnable()
                }.value
            }
            importedName = directory.lastPathComponent + "/questions.json"
            run.reset()
        } catch { errorMessage = error.localizedDescription }
    }

    private func runtime(for configuration: DiscoveryConfiguration) throws -> LocalRuntime {
        let endpoint = try RuntimeEndpoint(configuration.host)
        let token = configuration.provider == .unsloth ? try CredentialStore().unslothToken(for: endpoint) : nil
        if configuration.provider == .unsloth, token?.isEmpty != false {
            throw CatalogError.invalid("Save your Unsloth API token for this endpoint in Settings.")
        }
        return LocalRuntime(baseURL: endpoint.url, token: token)
    }

    private func invalidateDiscovery() {
        discoveryTask?.cancel()
        discoveryTask = nil
        discoveryID = nil
        discoveredConfiguration = nil
        models = []
        selectedModels = []
    }

    private func refreshModels() {
        let configuration = discoveryConfiguration
        let id = UUID()
        invalidateDiscovery()
        discoveryID = id
        discoveryTask = Task {
            defer {
                if discoveryID == id {
                    discoveryID = nil
                    discoveryTask = nil
                }
            }
            do {
                let runtime = try runtime(for: configuration)
                let available = if configuration.provider == .unsloth {
                    try await UnslothDiscovery(runtime: runtime, cacheRoot: configuration.cacheRoot).models()
                } else {
                    try await runtime.lmStudioModels()
                }
                guard discoveryID == id, discoveryConfiguration == configuration, !Task.isCancelled else { return }
                models = available
                discoveredConfiguration = configuration
            } catch {
                guard discoveryID == id, discoveryConfiguration == configuration, !Task.isCancelled else { return }
                errorMessage = error.localizedDescription
            }
        }
    }
}

struct CustomizeView: View {
    let catalog: QuestionCatalog
    @Binding var selected: Set<String>
    @Environment(\.dismiss) private var dismiss
    @State private var draft = Set<String>()

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Customize Question Sets").zoomFont(.title2.bold())
            Text(catalog.sets.first?.isVision == true
                 ? "Presence tests keep both images for each prompt together."
                 : "Questions that require tools are unavailable for text-only runs.")
                .foregroundStyle(.secondary)
            List(catalog.sets, id: \.name) { set in
                if let name = set.name {
                    Toggle(isOn: Binding(get: { draft.contains(name) }, set: { enabled in
                        if enabled { draft.insert(name) } else { draft.remove(name) }
                    })) {
                        HStack {
                            Text(name == "OCR" ? name : name.capitalized)
                            Spacer()
                            Text("\(set.questions.filter { !ScoringRubrics.requiresTools($0) }.count) available").foregroundStyle(.secondary)
                        }
                    }
                }
            }
            HStack {
                Button("Select All") { draft = Set(catalog.sets.compactMap(\.name)) }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Apply") { selected = draft; dismiss() }
                    .keyboardShortcut(.defaultAction).disabled((try? catalog.pool(selected: draft).questions.isEmpty) != false)
            }
        }
        .zoomFont(.body)
        .padding(20).frame(minWidth: 390, idealWidth: 520, maxWidth: .infinity,
                           minHeight: 300, idealHeight: 480, maxHeight: .infinity)
        .background(WindowResizeAnchor())
        .presentationSizing(.fitted)
        .onAppear { draft = selected }
    }
}
