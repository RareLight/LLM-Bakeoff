import SwiftUI

struct RunActions: View {
    let run: RunViewModel
    let processing: Bool
    let resume: (URL) async -> Void
    let export: () -> Void
    let importScores: () -> Void
    let viewReport: () -> Void
    let repeatSet: () async -> Void

    var body: some View {
        HStack {
            Menu("Run", systemImage: "folder") {
                if let directory = run.runDirectory {
                    Button("Open Run Folder", systemImage: "folder") { NSWorkspace.shared.open(directory) }
                    Button("Rebuild Markdown Summaries", systemImage: "doc.text") {
                        Task { await run.rebuildMarkdown() }
                    }
                }
                if let handoffURL = run.handoffURL {
                    Button("Show Exported Handoff", systemImage: "folder.badge.arrow.up") {
                        NSWorkspace.shared.activateFileViewerSelecting([handoffURL])
                    }
                }
                if let report = run.reportURL {
                    Button("Show Report Folder", systemImage: "folder") {
                        NSWorkspace.shared.activateFileViewerSelecting([report.deletingLastPathComponent()])
                    }
                }
                Divider()
                if run.canResume, run.reportURL != nil, let directory = run.runDirectory {
                    resumeButton(directory)
                }
                Button("Run This Question Set Again", systemImage: "arrow.clockwise") {
                    Task { await repeatSet() }
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])
            }
            .fixedSize()
            Button("New Test", systemImage: "plus") { run.reset() }
            Spacer()
            if processing {
                ProgressView("Processing handoff…").controlSize(.small)
            } else {
                if !run.isVision {
                    Menu("Scoring", systemImage: "checklist") {
                        Button("Export ChatGPT Work Handoff…", systemImage: "square.and.arrow.up", action: export)
                        Button("Import Scored Handoff and Generate Report…", systemImage: "square.and.arrow.down", action: importScores)
                    }
                    .fixedSize()
                    .disabled(!run.canHandoff)
                }
                Group {
                    if run.reportURL != nil {
                        Button("View Report", systemImage: "chart.bar", action: viewReport)
                    } else if let directory = run.runDirectory, run.canResume {
                        resumeButton(directory)
                    } else if run.canHandoff {
                        if run.handoffURL == nil {
                            Button("Export Handoff…", systemImage: "square.and.arrow.up", action: export)
                        } else {
                            Button("Import Scores…", systemImage: "square.and.arrow.down", action: importScores)
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .disabled(!run.canReset)
    }

    private func resumeButton(_ directory: URL) -> some View {
        Button(run.state == .interrupted ? "Resume Test" : "Retry Failed Responses", systemImage: "play.fill") {
            Task { await resume(directory) }
        }
    }
}
