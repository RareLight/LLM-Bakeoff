import SwiftUI
import Charts

struct NativeReportView: View {
    let report: NativeReport
    @Environment(\.dismiss) private var dismiss
    private enum RankingSort: String, CaseIterable {
        case combined = "Combined score", points = "Total points", model = "Model name", speed = "Wall rate", latency = "First output"
    }
    @State private var rankingSort = RankingSort.combined

    private var sortedModels: [ReportModel] {
        report.models.sorted { first, second in
            switch rankingSort {
            case .combined:
                if first.combinedPercent != second.combinedPercent { return first.combinedPercent > second.combinedPercent }
            case .points:
                if first.earned != second.earned { return first.earned > second.earned }
            case .model: break
            case .speed:
                if first.medianWallRate != second.medianWallRate { return (first.medianWallRate ?? -.infinity) > (second.medianWallRate ?? -.infinity) }
            case .latency:
                if first.medianFirstOutput != second.medianFirstOutput { return (first.medianFirstOutput ?? .infinity) < (second.medianFirstOutput ?? .infinity) }
            }
            return first.id.localizedStandardCompare(second.id) == .orderedAscending
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text("LLM Bakeoff Report").zoomFont(.largeTitle.bold())
                    Text("\(report.questionCount) questions · \(report.models.count) models")
                        .foregroundStyle(.secondary)
                    Text("Summary").zoomFont(.title2.bold())
                    Text(report.overview)
                    Text(report.scoringDescription)
                        .foregroundStyle(.secondary)
                    Text("Rankings").zoomFont(.title2.bold())
                    Picker("Sort rankings", selection: $rankingSort) {
                        ForEach(RankingSort.allCases, id: \.self) { option in Text(option.rawValue).tag(option) }
                    }.frame(maxWidth: 300)
                    ScrollView(.horizontal) {
                        Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 8) {
                            GridRow {
                                Text("Model"); Text("Combined"); Text("Points"); Text("Scored / skipped"); Text("First output"); Text("Response"); Text("Wall rate")
                            }.zoomFont(.headline)
                            Divider().gridCellColumns(7)
                            ForEach(sortedModels, id: \.id) { model in
                                GridRow {
                                    Text(model.id).textSelection(.enabled)
                                    Text("\(model.combinedPercent, format: .number.precision(.fractionLength(1)))%")
                                    Text("\(reportPoints(model.earned)) / \(model.possible)")
                                    Text("\(model.scored) / \(model.skipped)")
                                    if let first = model.medianFirstOutput { Text("\(first, format: .number.precision(.fractionLength(2))) s") } else { Text("—") }
                                    if let elapsed = model.medianResponseTime { Text("\(elapsed, format: .number.precision(.fractionLength(2))) s") } else { Text("—") }
                                    if let rate = model.medianWallRate { Text("\(rate, format: .number.precision(.fractionLength(1))) tok/s") } else { Text("—") }
                                }
                            }
                        }
                    }
                    let plotted = report.models.filter { $0.medianWallRate != nil }
                    if !plotted.isEmpty {
                        Text("Performance efficiency").zoomFont(.title2.bold())
                        Text(PerformanceSummary.explanation)
                            .foregroundStyle(.secondary)
                        Chart(plotted, id: \.id) { model in
                            PointMark(x: .value("Median tokens/s", model.medianWallRate ?? 0),
                                      y: .value("Combined score", model.combinedPercent))
                                .foregroundStyle(by: .value("Model", model.id))
                                .symbolSize(70)
                        }
                        .chartYScale(domain: 0...100)
                        .frame(height: 240)
                        .accessibilityLabel("Combined score versus median completion tokens per second")
                    }
                    if let scoring = report.scoringVersion, let ranking = report.rankingVersion {
                        Text("Ranking policy").zoomFont(.title2.bold())
                        Text("Scoring version \(scoring) · Ranking version \(ranking)")
                        Text(RankingPolicy.explanation).foregroundStyle(.secondary)
                        ForEach(report.models, id: \.id) { model in
                            DisclosureGroup(model.id) {
                                if let identity = model.identityQualification { Text(identity) }
                                ForEach(model.rankingBuckets ?? [], id: \.name) { bucket in
                                    Text("\(bucket.name) · \(reportPoints(bucket.earned)) / \(bucket.possible)")
                                }
                            }
                        }
                    }
                    Text("Categories").zoomFont(.title2.bold())
                    ForEach(report.models, id: \.id) { model in
                        DisclosureGroup(model.id) {
                            if let vision = model.vision { Text(vision.summary) }
                            ForEach(model.categories, id: \.name) { category in
                                HStack {
                                    Text(category.name)
                                    Spacer()
                                    Text("\(reportPoints(category.earned)) / \(category.possible)")
                                    if category.possible > 0 {
                                        Text("\(Double(category.earned) / Double(category.possible) * 100, format: .number.precision(.fractionLength(1)))%")
                                    }
                                }.padding(.vertical, 2)
                            }
                        }
                    }
                    Text("Questions").zoomFont(.title2.bold())
                    ForEach(report.questions, id: \.id) { question in
                        DisclosureGroup("\(question.id) · \(question.category) · \(question.rubric)") {
                            VStack(alignment: .leading, spacing: 10) {
                                Text(question.text).textSelection(.enabled)
                                if report.isVision { VisionPreview(id: question.id, height: 420) }
                                ForEach(question.answers, id: \.model) { answer in
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack {
                                            Text(answer.model).zoomFont(.headline)
                                            Spacer()
                                            if let earned = answer.earned { Text("\(reportPoints(earned)) / \(answer.possible)") }
                                            else { Text("Skipped · 0 / \(answer.possible)") }
                                        }
                                        Text(answer.notes).foregroundStyle(.secondary)
                                        if let response = answer.response, !response.isEmpty {
                                            DisclosureGroup("Response") { Text(response).textSelection(.enabled) }
                                        }
                                    }.padding(.vertical, 4)
                                }
                            }.padding(.vertical, 8)
                        }
                    }
                }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
            }
            .zoomFont(.body)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

struct VisionPreview: View {
    let id: String
    let height: CGFloat
    @State private var images: [NSImage] = []

    var body: some View {
        HStack(alignment: .top) {
            ForEach(images.indices, id: \.self) { index in
                VStack {
                    if images.count > 1 { Text("Image \(index + 1)").zoomFont(.caption) }
                    Image(nsImage: images[index])
                        .resizable().scaledToFit()
                        .frame(maxHeight: height)
                        .accessibilityLabel("Vision sample \(id), image \(index + 1)")
                }
            }
        }
        .task(id: id) {
            images = []
            let data = await Task.detached { VisionCorpus.images(for: id) }.value
            if !Task.isCancelled { images = data.compactMap { NSImage(data: $0) } }
        }
    }
}
