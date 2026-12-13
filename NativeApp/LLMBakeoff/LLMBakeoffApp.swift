import SwiftUI

@main
struct LLMBakeoffApp: App {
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
            if let endpoint = environment["BAKEOFF_UI_TEST_LM_STUDIO_HOST"] {
                isolated.set(endpoint, forKey: "lmStudioHost")
            }
            restoreWindows = false
            _run = State(initialValue: RunViewModel(inMemory: true, runsRoot: URL(filePath: directory)))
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
                .defaultAppStorage(preferences)
                .frame(minWidth: 720, minHeight: 520)
        }
        .defaultLaunchBehavior(.presented)
        .restorationBehavior(restoreWindows ? .automatic : .disabled)
        Settings { SettingsView().defaultAppStorage(preferences) }
    }
}

