import SwiftUI

struct SettingsView: View {
    @AppStorage("lmStudioHost") private var lmStudioHost = "http://localhost:12042"
    @AppStorage("unslothHost") private var unslothHost = "http://127.0.0.1:8888"
    @AppStorage("huggingFaceCache") private var cachePath = NSHomeDirectory() + "/.cache/huggingface/hub"
    @State private var token = ""
    @State private var tokenSaved = false
    @State private var errorMessage: String?

    var body: some View {
        Form {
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
        .padding()
        .frame(width: 560)
        .onAppear(perform: refreshTokenStatus)
        .onChange(of: unslothHost) { refreshTokenStatus() }
        .alert("Keychain error", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK") { errorMessage = nil }
        } message: { Text(errorMessage ?? "") }
    }

    private func refreshTokenStatus() {
        let store = CredentialStore()
        tokenSaved = false
        guard let endpoint = try? RuntimeEndpoint(unslothHost) else { return }
        do { tokenSaved = try store.read(account: store.unslothAccount(for: endpoint)) != nil }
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
