import SwiftUI

@main
struct LLMBakeoffApp: App {
    @AppStorage("textZoomPercent") private var textZoomPercent = 100
    private static let zoomRange = 80...200
    private var zoom: CGFloat { CGFloat(textZoomPercent) / 100 }
    @State private var run: RunViewModel
    private let preferences: UserDefaults
    private let mainWindowID: String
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
            // Keep macOS frame autosaving out of user preferences and relaunch tests.
            mainWindowID = UUID().uuidString
            restoreWindows = false
            isolated.register(defaults: [AppDataFolder.preference: URL(filePath: directory).deletingLastPathComponent().path])
            _run = State(initialValue: RunViewModel(inMemory: true, preferences: isolated))
            return
        }
        #endif
        preferences = .standard
        mainWindowID = "bakeoff-main"
        restoreWindows = true
        _run = State(initialValue: RunViewModel())
    }

    var body: some Scene {
        WindowGroup(id: mainWindowID) {
            ContentView(run: run)
                .zoomFont(.body)
                .environment(\.textZoom, zoom)
                .defaultAppStorage(preferences)
                .frame(minWidth: 720, minHeight: 520)
                .background(MainWindowSize(preferences: preferences))
        }
        .windowResizability(.contentMinSize)
        .defaultWindowPlacement { content, context in
            MainWindowSize.placement(content, context, preferences: preferences)
        }
        .windowIdealPlacement { content, context in
            MainWindowSize.placement(content, context)
        }
        .defaultLaunchBehavior(.presented)
        .restorationBehavior(restoreWindows ? .automatic : .disabled)
        .commands {
            CommandGroup(after: .toolbar) {
                Divider()
                Button("Zoom In") { textZoomPercent += 10 }
                    .keyboardShortcut("=")
                    .modifierKeyAlternate(.shift) {
                        Button("Zoom In") { textZoomPercent += 10 }
                            .keyboardShortcut("=", modifiers: [.command, .shift])
                    }
                    .disabled(textZoomPercent >= Self.zoomRange.upperBound)
                Button("Zoom Out") { textZoomPercent -= 10 }
                    .keyboardShortcut("-")
                    .disabled(textZoomPercent <= Self.zoomRange.lowerBound)
                Button("Actual Size") { textZoomPercent = 100 }
                    .keyboardShortcut("0")
                    .disabled(textZoomPercent == 100)
            }
        }
        WindowGroup("Results", id: "report", for: URL.self) { $url in
            if let url {
                ReportWindow(url: url, report: run.reportURL == url ? run.nativeReport : nil,
                             previewQuestions: run.reportURL == url ? run.previewQuestions : [:])
                    .zoomFont(.body)
                    .environment(\.textZoom, zoom)
                    .frame(minWidth: 480, minHeight: 360)
            }
        }
        .commandsRemoved()
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
        .windowResizability(.contentMinSize)
        .defaultWindowPlacement { content, context in
            ReportWindow.placement(content, context)
        }
        .windowIdealPlacement { content, context in
            ReportWindow.placement(content, context)
        }

        Settings {
            SettingsView(run: run)
                .zoomFont(.body)
                .environment(\.textZoom, zoom)
                .defaultAppStorage(preferences)
        }
        .defaultSize(width: 620, height: 740)
        .windowResizability(.contentMinSize)
    }
}

private struct MainWindowSize: NSViewRepresentable {
    let preferences: UserDefaults
    static let key = "mainWindowSize"

    static func placement(_ content: WindowLayoutRoot, _ context: WindowPlacementContext,
                          preferences: UserDefaults? = nil) -> WindowPlacement {
        let visible = context.defaultDisplay.visibleRect
        if let value = preferences?.string(forKey: key) {
            let saved = NSSizeFromString(value)
            if saved.width > 0, saved.height > 0 {
                return WindowPlacement(size: CGSize(width: min(saved.width, visible.width),
                                                    height: min(saved.height, visible.height)))
            }
        }
        let width = min(max(content.sizeThatFits(.unspecified).width, 900), visible.width)
        let fitted = content.sizeThatFits(ProposedViewSize(width: width, height: nil))
        let frame = NSWindow.frameRect(forContentRect: CGRect(origin: .zero, size: fitted), styleMask: .titled)
        // Leave room for the interrupted-test section, which loads after placement.
        let height = max(frame.height.rounded(.up), 820)
        return WindowPlacement(size: CGSize(width: width, height: min(height, visible.height)))
    }

    final class ResizeObserver: NSView {
        var preferences: UserDefaults?

        override func viewDidEndLiveResize() {
            super.viewDidEndLiveResize()
            guard let window, !window.styleMask.contains(.fullScreen) else { return }
            preferences?.set(NSStringFromSize(window.frame.size), forKey: MainWindowSize.key)
        }
    }

    func makeNSView(context: Context) -> ResizeObserver { ResizeObserver() }
    func updateNSView(_ view: ResizeObserver, context: Context) { view.preferences = preferences }
}

// SwiftUI can omit the resizable style for Settings and sheet windows even with flexible frames.
struct WindowResizeAnchor: NSViewRepresentable {
    final class WindowAnchor: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, !window.styleMask.contains(.resizable) else { return }
            window.styleMask.insert(.resizable)
        }
    }

    func makeNSView(context: Context) -> WindowAnchor { WindowAnchor() }
    func updateNSView(_ view: WindowAnchor, context: Context) {}
}
