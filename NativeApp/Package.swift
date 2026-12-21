// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "BenchmarkCore",
    platforms: [.macOS("27.0")],
    products: [.library(name: "BenchmarkCore", targets: ["BenchmarkCore"])],
    targets: [
        .target(name: "BenchmarkCore", path: "LLMBakeoff", exclude: ["ZoomFont.swift", "RunActions.swift", "ScoringHandoffModifier.swift", "InterruptedRunsView.swift", "ContentView.swift", "LLMBakeoffApp.swift", "SettingsView.swift", "ReportView.swift", "NativeReportView.swift", "UITestRuntime.swift"], sources: ["AnswerTokenizer.swift", "AppDataFolder.swift", "QuestionCatalog.swift", "QuestionSampler.swift", "RunStore.swift", "RunLock.swift", "LocalRuntime.swift", "ModelLoad.swift", "GenerationDefaults.swift", "ThinkingFilter.swift", "RunIndex.swift", "RunCoordinator.swift", "CredentialStore.swift", "UnslothDiscovery.swift", "ResponseCache.swift", "ScoringRubrics.swift", "ChatGPTHandoff.swift", "GradingPackage.swift", "ScoringReference.swift", "ResponseEligibility.swift", "NativeReport.swift", "ReportAggregation.swift", "ReportPDF.swift", "RunViewModel.swift", "PerformanceSummary.swift", "VisionCorpus.swift", "PersonalPhotos.swift", "VisionScoring.swift"], resources: [.copy("medical-sources.json"), .copy("score.py.txt"), .copy("cl100k_base.tiktoken.gz"), .copy("tiktoken-license.txt")]),
        .testTarget(name: "BenchmarkCoreTests", dependencies: ["BenchmarkCore"], path: "LLMBakeoffTests")
    ]
)
