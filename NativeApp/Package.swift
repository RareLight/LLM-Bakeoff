// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "BenchmarkCore",
    platforms: [.macOS("27.0")],
    products: [.library(name: "BenchmarkCore", targets: ["BenchmarkCore"])],
    targets: [
        .target(name: "BenchmarkCore", path: "LLMBakeoff", exclude: ["ContentView.swift", "LLMBakeoffApp.swift", "SettingsView.swift", "ReportView.swift", "NativeReportView.swift", "UITestRuntime.swift"], sources: ["QuestionCatalog.swift", "QuestionSampler.swift", "RunStore.swift", "LocalRuntime.swift", "GenerationDefaults.swift", "ThinkingFilter.swift", "RunIndex.swift", "RunCoordinator.swift", "CredentialStore.swift", "UnslothDiscovery.swift", "ResponseCache.swift", "ScoringRubrics.swift", "ChatGPTHandoff.swift", "ResponseEligibility.swift", "NativeReport.swift", "RunViewModel.swift", "PerformanceSummary.swift", "VisionCorpus.swift", "PersonalPhotos.swift", "VisionScoring.swift"]),
        .testTarget(name: "BenchmarkCoreTests", dependencies: ["BenchmarkCore"], path: "LLMBakeoffTests")
    ]
)
