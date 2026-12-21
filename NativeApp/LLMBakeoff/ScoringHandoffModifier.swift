import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ScoringHandoffModifier: ViewModifier {
    let run: RunViewModel
    let referenceDirectory: URL?
    @Binding var showingDestination: Bool
    @Binding var showingScores: Bool
    @Binding var processing: Bool
    @Binding var errorMessage: String?
    @Environment(\.openWindow) private var openWindow

    func body(content: Content) -> some View {
        content
            .fileImporter(isPresented: $showingDestination, allowedContentTypes: [.folder]) {
                perform(.export, selection: $0)
            }
            .fileImporter(isPresented: $showingScores, allowedContentTypes: [.folder]) {
                perform(.importScores, selection: $0)
            }
    }

    private enum Action: Sendable { case export, importScores }
    private enum Outcome: Sendable {
        case exported(URL)
        case imported(NativeReport, URL)
    }

    private func perform(_ action: Action, selection: Result<URL, Error>) {
        do {
            let folder = try selection.get()
            guard run.canHandoff, let directory = run.runDirectory else {
                throw CatalogError.invalid("Open a saved run first.")
            }
            let operation = try run.reserveOperation()
            let accessed = folder.startAccessingSecurityScopedResource()
            processing = true
            Task {
                defer {
                    if accessed { folder.stopAccessingSecurityScopedResource() }
                    processing = false
                    run.releaseOperation(operation)
                }
                let result = await Task.detached { [referenceDirectory] () throws -> Outcome in
                    let scoped = directory.startAccessingSecurityScopedResource()
                    defer { if scoped { directory.stopAccessingSecurityScopedResource() } }
                    switch action {
                    case .export:
                        let exporter = try ChatGPTHandoff.bundled(referenceDirectory: referenceDirectory)
                        return .exported(try exporter.export(runDirectory: directory, to: folder))
                    case .importScores:
                        let importer = WorkReportImporter(referenceDirectory: referenceDirectory)
                        let (report, output) = try importer.importResults(handoffDirectory: folder, runDirectory: directory)
                        return .imported(report, output.appendingPathComponent("report.json"))
                    }
                }.result
                guard run.operation == operation, run.runDirectory == directory else { return }
                switch result {
                case .success(.exported(let url)):
                    run.recordHandoff(url, directory: directory, operation: operation)
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                case .success(.imported(let report, let url)):
                    run.nativeReport = report
                    run.reportURL = url
                    run.message = "Report generated from the scored handoff."
                    openWindow(id: "report", value: url)
                case .failure(let error):
                    errorMessage = error.localizedDescription
                }
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
