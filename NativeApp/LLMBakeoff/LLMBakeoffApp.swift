import SwiftUI

@main
struct LLMBakeoffApp: App {
    @AppStorage("textZoomPercent") private var textZoomPercent = 100
    private static let zoomRange = 80...200
    private var zoom: CGFloat { CGFloat(textZoomPercent) / 100 }
    @State private var run: RunViewModel
    private let preferences: UserDefaults
    private let restoreWindows: Bool

    init() {
        #if DEBUG
        let environment = ProcessInfo.processInfo.environment
        if let directory = environment["BAKEOFF_UI_TEST_RUNS"],
           let suite = environment["BAKEOFF_UI_TEST_PREFERENCES"],
           let isolated = UserDefaults(suiteName: suite) {
            preferences = isolated
            _textZoomPercent = AppStorage(wrappedValue: 100, "textZoomPercent", store: isolated)
            isolated.set("http://bakeoff-ui.invalid", forKey: "unslothHost")
            if let endpoint = environment["BAKEOFF_UI_TEST_LM_STUDIO_HOST"] {
                isolated.set(endpoint, forKey: "lmStudioHost")
            }
            restoreWindows = false
            isolated.register(defaults: [AppDataFolder.preference: URL(filePath: directory).deletingLastPathComponent().path])
            _run = State(initialValue: RunViewModel(inMemory: true, preferences: isolated))
            return
        }
        #endif
        preferences = .standard
        restoreWindows = true
        _run = State(initialValue: RunViewModel())
    }

    var body: some Scene {
        WindowGroup {
            ContentView(run: run)
                .zoomFont(.body)
                .environment(\.textZoom, zoom)
                .defaultAppStorage(preferences)
                .frame(minWidth: 720, minHeight: 520)
        }
        .defaultLaunchBehavior(.presented)
        .restorationBehavior(restoreWindows ? .automatic : .disabled)
        .commands {
            CommandGroup(after: .toolbar) {
                Divider()
                Button("Zoom In") { textZoomPercent += 10 }
                    .keyboardShortcut("=")
                    .disabled(textZoomPercent >= Self.zoomRange.upperBound)
                Button("Zoom Out") { textZoomPercent -= 10 }
                    .keyboardShortcut("-")
                    .disabled(textZoomPercent <= Self.zoomRange.lowerBound)
                Button("Actual Size") { textZoomPercent = 100 }
                    .keyboardShortcut("0")
                    .disabled(textZoomPercent == 100)
            }
        }
        Settings {
            SettingsView(run: run)
                .zoomFont(.body)
                .environment(\.textZoom, zoom)
                .defaultAppStorage(preferences)
        }
    }
}

