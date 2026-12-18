import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    let run: RunViewModel
    @AppStorage("defaultProvider") private var defaultProvider = RuntimeProvider.lmStudio
    @State private var choosingFolder = false
    @AppStorage("modelContextSize") private var contextSize = 0
    @AppStorage("queryTimeoutSeconds") private var timeoutSeconds = GenerationDefaults.defaultTimeoutSeconds
    @AppStorage("responseTokenLimit") private var responseLimit = GenerationDefaults.defaultResponseLimit
    @AppStorage("lmStudioHost") private var lmStudioHost = "http://localhost:12042"
    @AppStorage("unslothHost") private var unslothHost = "http://127.0.0.1:8888"
    @AppStorage("reuseScoringReferences") private var reuseScoringReferences = false
    @AppStorage("huggingFaceCache") private var cachePath = NSHomeDirectory() + "/.cache/huggingface/hub"
    @State private var token = ""
    @State private var tokenSaved = false
    @State private var errorMessage: String?

    var body: some View {
        Form {
            Section("New tests") {
                Picker("Default API provider", selection: $defaultProvider) {
                    ForEach(RuntimeProvider.allCases, id: \.self) { provider in
                        Text(provider.displayName).tag(provider)
                    }
                }
                .accessibilityLabel("Default API provider")
                .accessibilityIdentifier("default-provider")
                Picker("Response limit", selection: $responseLimit) {
                    Text("Runtime default").tag(0)
                    ForEach(GenerationDefaults.responseLimits, id: \.self) { limit in
                        Text(GenerationDefaults.responseLimitLabel(limit)).tag(limit)
                    }
                }
                .accessibilityLabel("Response limit")
                .accessibilityIdentifier("response-limit")
                Picker("Model context", selection: $contextSize) {
                    Text("Runtime default").tag(0)
                    ForEach(GenerationDefaults.contextSizes, id: \.self) { size in
                        Text(GenerationDefaults.responseLimitLabel(size)).tag(size)
                    }
                }
                .accessibilityLabel("Model context")
                .accessibilityIdentifier("model-context")
                TextField("Time limit (seconds)", value: $timeoutSeconds, format: .number.grouping(.never))
                    .multilineTextAlignment(.trailing)
                    .accessibilityIdentifier("question-timeout")
                Text("The response limit counts visible answer tokens only. Thinking uses context and time. Each question has its own timer. Resuming keeps the saved limits.")
                    .zoomFont(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Text("If the model needs too much memory, Bakeoff retries at 75% and then 50% of the selected context.")
                    .zoomFont(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Section("App data") {
                Text(run.dataFolder.root.path(percentEncoded: false))
                    .textSelection(.enabled).lineLimit(3).truncationMode(.middle)
                HStack {
                    Button("Choose Folder…") { choosingFolder = true }
                    Button("Use Default") {
                        do { try run.setDataFolder(nil) }
                        catch { errorMessage = error.localizedDescription }
                    }
                    .disabled(run.dataFolder.root == AppDataFolder.standard)
                }
                .disabled(!run.canStart)
                Text(run.canStart
                     ? "Runs, reports, My Photos and the response cache use this folder. Switching leaves existing files in place."
                     : "Return to New Test to change folders.")
                    .zoomFont(.callout).foregroundStyle(.secondary)
                Toggle("Save and reuse scoring references", isOn: $reuseScoringReferences)
                Text("Keep scorer research in this folder and include matching guidance in future handoffs. Scores are always assessed again.")
                    .zoomFont(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Section("Local runtimes") {
                TextField("LM Studio URL", text: $lmStudioHost)
                TextField("Unsloth Studio URL", text: $unslothHost)
                TextField("Hugging Face cache", text: $cachePath)
                HStack {
                    SecureField("Unsloth API token", text: $token)
                    Button("Save") { saveToken() }.disabled(token.isEmpty)
                    Button("Remove") { removeToken() }.disabled(!tokenSaved)
                }
                Text(tokenSaved ? "An Unsloth token is saved in Keychain." : "No Unsloth token is saved.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 440, minHeight: 360)
        .background(WindowResizeAnchor())
        .fileImporter(isPresented: $choosingFolder, allowedContentTypes: [.folder]) { result in
            do { try run.setDataFolder(result.get()) }
            catch { errorMessage = error.localizedDescription }
        }
        .onAppear(perform: refreshTokenStatus)
        .onChange(of: unslothHost) { refreshTokenStatus() }
        .alert("Unable to update settings", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK") { errorMessage = nil }
        } message: { Text(errorMessage ?? "") }
    }

    private func refreshTokenStatus() {
        let store = CredentialStore()
        tokenSaved = false
        guard let endpoint = try? RuntimeEndpoint(unslothHost) else { return }
        do { tokenSaved = try store.contains(account: store.unslothAccount(for: endpoint)) }
        catch { errorMessage = error.localizedDescription }
    }

    private func saveToken() {
        do {
            let store = CredentialStore()
            let endpoint = try RuntimeEndpoint(unslothHost)
            try store.save(token, account: store.unslothAccount(for: endpoint))
            token = ""
            tokenSaved = true
        } catch { errorMessage = error.localizedDescription }
    }

    private func removeToken() {
        do {
            let store = CredentialStore()
            let endpoint = try RuntimeEndpoint(unslothHost)
            try store.save("", account: store.unslothAccount(for: endpoint))
            tokenSaved = false
        } catch { errorMessage = error.localizedDescription }
    }

}
