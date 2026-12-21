import SwiftUI
import WebKit
import UniformTypeIdentifiers

struct ReportWindow: View {
    let url: URL
    // Keep this report visible when the main window switches to a different run.
    @State var report: NativeReport?
    @State var previewQuestions: [String: Question]
    @State private var exporting = false
    @State private var document: SummaryDocument?
    @State private var exportError: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Group {
            if let report {
                NativeReportView(report: report, previewQuestions: previewQuestions)
            } else if url.pathExtension == "json" {
                ContentUnavailableView("Report unavailable", systemImage: "doc.questionmark")
            } else {
                ReportView(url: url)
                    .frame(idealWidth: 1140, idealHeight: 840)
            }
        }
        .toolbar {
            if let report {
                ToolbarItem {
                    Button("Export Summary PDF…", systemImage: "square.and.arrow.up") {
                        do {
                            document = try SummaryDocument(data: ReportPDF.data(for: report))
                            exporting = true
                        } catch { exportError = error.localizedDescription }
                    }.labelStyle(.titleAndIcon)
                }
            }
            ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
        }
        .fileExporter(isPresented: $exporting, document: document, contentType: .pdf,
                      defaultFilename: "Bakeoff Summary") { result in
            if case .failure(let error) = result { exportError = error.localizedDescription }
        }
        .alert("Couldn’t export summary", isPresented: Binding(
            get: { exportError != nil }, set: { if !$0 { exportError = nil } }
        )) { Button("OK") {} } message: { Text(exportError ?? "") }
    }

    static func placement(_ content: WindowLayoutRoot, _ context: WindowPlacementContext) -> WindowPlacement {
        let visible = context.defaultDisplay.visibleRect
        let width = min(max(content.sizeThatFits(.unspecified).width, 900), visible.width - 40)
        let fitted = content.sizeThatFits(ProposedViewSize(width: width, height: nil))
        let height = min(max(fitted.height, 640), visible.height - 80)
        return WindowPlacement(size: CGSize(width: width, height: height))
    }
}

struct ReportView: NSViewRepresentable {
    @Environment(\.textZoom) private var zoom
    let url: URL

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        if view.pageZoom != zoom { view.pageZoom = zoom }
    }
}

private struct SummaryDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.pdf]
    let data: Data

    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
