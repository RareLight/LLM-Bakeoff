import SwiftUI

struct InterruptedRunsView: View {
    let run: RunViewModel
    let open: (URL) async -> Void
    @Binding var errorMessage: String?
    @State private var confirmedRuns: [RecoverableRun] = []
    @State private var confirmingClear = false

    var body: some View {
        GroupBox {
            VStack(alignment: .leading) {
                HStack {
                    Label("Interrupted tests", systemImage: "clock.arrow.circlepath").zoomFont(.headline)
                    Spacer()
                    Button("Clear", role: .destructive) {
                        confirmedRuns = run.recoverableRuns
                        confirmingClear = true
                    }
                    .buttonStyle(.borderless)
                    .confirmationDialog("Clear all interrupted tests?", isPresented: $confirmingClear, titleVisibility: .visible) {
                        Button("Move to Trash", role: .destructive) {
                            let saved = confirmedRuns
                            Task {
                                do { try await run.clearInterruptedRuns(saved) }
                                catch { errorMessage = error.localizedDescription }
                            }
                        }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("This moves \(confirmedRuns.count) unfinished run folders to the Trash, including their questions, responses and reports. Completed runs stay in place.")
                    }
                }
                Divider()
                ForEach(run.recoverableRuns) { saved in
                    HStack {
                        VStack(alignment: .leading) {
                            Text("\(saved.manifest.questionCount) questions · \(saved.manifest.models.count) models")
                            Text(saved.manifest.startedAt).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Open") { Task { await open(saved.directory) } }
                            .accessibilityHint("Open the test started at \(saved.manifest.startedAt)")
                    }
                }
            }
            .padding(6)
        }
        .disabled(!run.canOpen)
    }
}
