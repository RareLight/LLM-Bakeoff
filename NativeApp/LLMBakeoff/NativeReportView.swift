import SwiftUI
import Charts

struct NativeReportView: View {
    let report: NativeReport
    let previewQuestions: [String: Question]
    @Environment(\.textZoom) private var zoom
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

    private enum Page: String, CaseIterable {
        case overview = "Overview", categories = "Categories", answers = "Answers", method = "Scoring"
    }
    @State private var page = Page.overview
    @State private var byCategory = true
    @State private var filter = AnswerFilter.all
    @State private var search = ""
    private let categories: [ReportSlice]
    private let groups: [ReportSlice]

    init(report: NativeReport, previewQuestions: [String: Question]) {
        self.previewQuestions = previewQuestions
        self.report = report
        categories = ReportSlice.grouped(report.questions, byCategory: true)
        groups = ReportSlice.grouped(report.questions, byCategory: false)
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Report section", selection: $page) {
                ForEach(Page.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .labelsHidden().pickerStyle(.segmented).padding(.horizontal, 20).padding(.vertical, 12)
            Divider()
            switch page {
            case .overview:
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text("LLM Bakeoff Report").zoomFont(.largeTitle.bold())
                        Text("\(reportCount(report.questionCount, "question")) · \(reportCount(report.models.count, "model")) · \(report.createdAt.formatted())")
                            .foregroundStyle(.secondary)
                        Text(report.overview).frame(idealWidth: 850 * zoom, alignment: .leading)
                        Divider()
                        ViewThatFits(in: .horizontal) {
                            HStack { rankingsHeading; Spacer(); sortPicker }
                            VStack(alignment: .leading) { rankingsHeading; sortPicker }
                        }
                        ReportRankings(models: sortedModels)
                        Text(report.scoringDescription)
                            .frame(idealWidth: 850 * zoom, alignment: .leading)
                            .foregroundStyle(.secondary)
                        if report.isVision {
                            ForEach(report.models, id: \.id) { model in
                                if let vision = model.vision {
                                    Text("\(model.id) · \(vision.summary)")
                                }
                            }
                        }
                        performance
                    }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
                }
            case .categories:
                ReportComparison(models: report.models, rows: byCategory ? categories : groups,
                                 byCategory: $byCategory, showGroups: !report.isVision) { row in
                    filter = byCategory ? .category(row.id) : .group(row.id)
                    search = ""
                    page = .answers
                }
            case .answers:
                ReportAnswers(report: report, previewQuestions: previewQuestions,
                              groups: groups, categories: categories, filter: $filter, search: $search)
            case .method:
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("How scores are calculated").zoomFont(.title2.bold())
                        Text(report.scoringDescription)
                        if let version = report.scoringVersion { Text("Scoring version \(version)") }
                        if let version = report.rankingVersion {
                            Text("Combined score · Ranking version \(version)").zoomFont(.headline)
                            Text(RankingPolicy.explanation)
                            Text("Category and question group percentages use total points earned divided by points possible. These can differ from the combined score.")
                            ForEach(report.models, id: \.id) { model in
                                Divider()
                                Text(model.id).zoomFont(.headline)
                                if let identity = model.identityQualification { Text(identity).foregroundStyle(.secondary) }
                                ForEach(model.rankingBuckets ?? [], id: \.name) { bucket in
                                    LabeledContent(ReportQuestion.title(bucket.name)) {
                                        Text("\(reportPoints(bucket.earned)) / \(bucket.possible)")
                                    }
                                }
                            }
                        }
                        Divider()
                        Text("Run \(report.runID)").textSelection(.enabled)
                        Text("Results describe these questions and this run. Small score differences may change with another sample.")
                            .foregroundStyle(.secondary)
                    }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private var rankingsHeading: some View { Text("Rankings").zoomFont(.title2.bold()) }

    private var sortPicker: some View {
        Picker("Sort rankings", selection: $rankingSort) {
            ForEach(RankingSort.allCases, id: \.self) { option in Text(option.rawValue).tag(option) }
        }.fixedSize()
    }

    @ViewBuilder private var performance: some View {
        let plotted = report.models.filter { $0.medianWallRate != nil }
        if !plotted.isEmpty {
            Divider()
            Text("Speed and score").zoomFont(.title2.bold())
            Text(PerformanceSummary.explanation).foregroundStyle(.secondary)
            Chart(plotted, id: \.id) { model in
                PointMark(x: .value("Median tokens/s", model.medianWallRate ?? 0),
                          y: .value("Combined score", model.combinedPercent))
                    .foregroundStyle(by: .value("Model", model.id))
                    .symbolSize(70)
            }
            .chartYScale(domain: 0...100)
            .chartXAxisLabel("Median tokens/s")
            .chartYAxisLabel("Combined score (%)")
            .frame(height: 240 * zoom)
            .accessibilityLabel("Combined score versus median completion tokens per second")
        }
    }
}

private struct ReportRankings: View {
    let models: [ReportModel]
    @Environment(\.textZoom) private var zoom

    private enum Metric: String, CaseIterable {
        case combined = "Combined", points = "Points", counts = "Scored / skipped"
        case first = "First output", response = "Response", rate = "Wall rate"

        func value(for model: ReportModel) -> Text {
            switch self {
            case .combined: Text("\(model.combinedPercent, format: .number.precision(.fractionLength(1)))%")
            case .points: Text("\(reportPoints(model.earned)) / \(model.possible)")
            case .counts: Text("\(model.scored) / \(model.skipped)")
            case .first: seconds(model.medianFirstOutput)
            case .response: seconds(model.medianResponseTime)
            case .rate: model.medianWallRate.map { Text("\($0, format: .number.precision(.fractionLength(1))) tok/s") } ?? Text("—")
            }
        }

        private func seconds(_ value: Double?) -> Text {
            value.map { Text("\($0, format: .number.precision(.fractionLength(2))) s") } ?? Text("—")
        }
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 8) {
                GridRow {
                    Text("Model")
                    ForEach(Metric.allCases, id: \.self) { Text($0.rawValue) }
                }.zoomFont(.headline)
                Divider().gridCellUnsizedAxes(.horizontal)
                ForEach(models, id: \.id) { model in
                    GridRow {
                        Text(model.id).textSelection(.enabled)
                        ForEach(Metric.allCases, id: \.self) { $0.value(for: model) }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 12) {
                ForEach(models, id: \.id) { model in
                    Divider()
                    Text(model.id).zoomFont(.headline).textSelection(.enabled)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 128 * zoom), alignment: .leading)], spacing: 10) {
                        ForEach(Metric.allCases, id: \.self) { metric in
                            VStack(alignment: .leading) {
                                Text(metric.rawValue).zoomFont(.callout).foregroundStyle(.secondary)
                                metric.value(for: model)
                            }
                        }
                    }
                }
            }
        }
        .monospacedDigit()
    }
}

struct VisionPreview: View {
    let question: Question?
    let height: CGFloat
    @State private var images: [NSImage] = []
    @State private var unavailable = false

    var body: some View {
        HStack(alignment: .top) {
            if unavailable { Label("Image unavailable", systemImage: "photo") }
            ForEach(images.indices, id: \.self) { index in
                VStack {
                    if images.count > 1 { Text("Image \(index + 1)").zoomFont(.caption) }
                    Image(nsImage: images[index])
                        .resizable().scaledToFit()
                        .frame(maxHeight: height)
                        .accessibilityLabel("Vision sample \(question?.id ?? ""), image \(index + 1)")
                }
            }
        }
        .task(id: question?.id) {
            images = []
            unavailable = false
            let data = await Task.detached { [question] in question?.images ?? [] }.value
            guard !Task.isCancelled else { return }
            let decoded = data.compactMap { NSImage(data: $0) }
            let expected = question?.fields["second_vision_data"] == nil ? 1 : 2
            if decoded.count == expected { images = decoded }
            else { unavailable = true }
        }
    }
}

private struct ReportComparison: View {
    let models: [ReportModel]
    let rows: [ReportSlice]
    @Binding var byCategory: Bool
    let showGroups: Bool
    let open: (ReportSlice) -> Void
    @Environment(\.textZoom) private var zoom
    @State private var firstColumn = 0

    var body: some View {
        GeometryReader { geometry in
            let width = max(1, geometry.size.width - 48)
            let labelWidth = min(width * 0.39, 265 * zoom)
            let capacity = max(1, Int((width - labelWidth) / (146 * zoom)))
            let start = min(firstColumn, max(0, models.count - capacity))
            let columns = models.dropFirst(start).prefix(capacity)
            VStack(alignment: .leading, spacing: 12) {
                if showGroups {
                    Picker("Compare by", selection: $byCategory) {
                        Text("Category").tag(true)
                        Text("Question group").tag(false)
                    }.fixedSize()
                }
                Text("Select a row name to see answers. Percentages use earned points out of all possible points, including skips.")
                    .foregroundStyle(.secondary)
                if models.count > capacity {
                    HStack {
                        Button("Previous models", systemImage: "chevron.left") { firstColumn = max(0, start - capacity) }
                            .disabled(start == 0)
                        Text("Models \(start + 1)–\(start + columns.count) of \(models.count)")
                        Button("Next models", systemImage: "chevron.right") { firstColumn = start + capacity }
                            .disabled(start + columns.count == models.count)
                    }.labelStyle(.iconOnly)
                }
                HStack(spacing: 0) {
                    Text(byCategory ? "Category" : "Question group").frame(width: labelWidth, alignment: .leading)
                    ForEach(columns, id: \.id) { model in
                        Text(model.id).lineLimit(3).truncationMode(.middle).help(model.id)
                            .padding(.horizontal, 4).frame(maxWidth: .infinity)
                    }
                }.zoomFont(.headline)
                Divider()
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(rows) { row in
                            HStack(spacing: 0) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Button { open(row) } label: {
                                        Text(row.title).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                                    }.buttonStyle(.link).accessibilityIdentifier("report-row-" + row.id)
                                    Text(reportCount(row.questions.count, "question")).zoomFont(.caption).foregroundStyle(.secondary)
                                }.padding(.trailing, 8).frame(width: labelWidth, alignment: .leading)
                                ForEach(columns, id: \.id) { model in
                                    VStack(spacing: 3) {
                                        if let score = row.scores[model.id], let percent = score.percent {
                                            Text("\(percent, format: .number.precision(.fractionLength(1)))%").zoomFont(.headline)
                                            ProgressView(value: percent, total: 100)
                                                .frame(maxWidth: 108).padding(.horizontal, 8).accessibilityHidden(true)
                                            Text("\(reportPoints(score.earned)) / \(score.possible)").zoomFont(.callout).foregroundStyle(.secondary)
                                            if score.skipped > 0 { Text("\(score.skipped) skipped").zoomFont(.caption) }
                                        } else { Text("—") }
                                    }.monospacedDigit().frame(maxWidth: .infinity)
                                }
                            }.padding(.vertical, 10)
                            Divider()
                        }
                    }
                }.id(byCategory)
            }.padding(.horizontal, 24).padding(.top, 16)
        }
    }
}

private enum AnswerFilter: Hashable {
    case all, group(String), category(String)
}

private struct ReportAnswers: View {
    let report: NativeReport
    let previewQuestions: [String: Question]
    let groups: [ReportSlice]
    let categories: [ReportSlice]
    @Binding var filter: AnswerFilter
    @Binding var search: String

    private var matching: [(group: String, questions: [ReportQuestion])] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return groups.compactMap { group in
            if case .group(let id) = filter, id != group.id { return nil }
            let questions = group.questions.filter { question in
                if case .category(let id) = filter, id != question.category { return false }
                return query.isEmpty || question.id.localizedStandardContains(query) ||
                    question.text.localizedStandardContains(query) || question.categoryTitle.localizedStandardContains(query)
            }
            return questions.isEmpty ? nil : (group.title, questions)
        }
    }

    var body: some View {
        let sections = matching
        VStack(alignment: .leading, spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack { filterPicker; searchField.frame(minWidth: 220) }
                VStack(alignment: .leading) { filterPicker; searchField }
            }
            if sections.isEmpty {
                ContentUnavailableView.search(text: search)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10, pinnedViews: [.sectionHeaders]) {
                        ForEach(sections, id: \.group) { section in
                            Section {
                                ForEach(section.questions, id: \.id) { question in
                                    ReportQuestionDetail(question: question, models: report.models,
                                                         vision: report.isVision, preview: previewQuestions[question.id])
                                    Divider()
                                }
                            } header: {
                                HStack {
                                    Text(section.group).zoomFont(.title3.bold())
                                    Spacer()
                                    Text(reportCount(section.questions.count, "question")).foregroundStyle(.secondary)
                                }.padding(.vertical, 8).background(.background)
                            }
                        }
                    }
                }.id(filter)
            }
        }.padding(.horizontal, 24).padding(.top, 16)
    }

    private var filterPicker: some View {
        Picker("Show", selection: $filter) {
            Text("All questions").tag(AnswerFilter.all)
            if !report.isVision {
                Section("Question groups") {
                    ForEach(groups) { Text($0.title).tag(AnswerFilter.group($0.id)) }
                }
            }
            Section("Categories") {
                ForEach(categories) { Text($0.title).tag(AnswerFilter.category($0.id)) }
            }
        }
    }

    private var searchField: some View {
        TextField("Search questions, IDs or categories", text: $search)
            .textFieldStyle(.roundedBorder)
            .accessibilityIdentifier("report-search")
    }
}

private struct ReportQuestionDetail: View {
    let question: ReportQuestion
    let models: [ReportModel]
    let vision: Bool
    let preview: Question?
    var body: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 10) {
                Text(question.text).textSelection(.enabled)
                Text("Rubric · \(ReportQuestion.title(question.rubric))").foregroundStyle(.secondary)
                if vision { VisionPreview(question: preview, height: 420) }
                ForEach(models, id: \.id) { model in
                    if let answer = question.answers.first(where: { $0.model == model.id }) {
                        Divider()
                        HStack {
                            Text(answer.model).zoomFont(.headline)
                            Spacer()
                            if let earned = answer.earned { Text("\(reportPoints(earned)) / \(answer.possible)") }
                            else {
                                Text("Skipped · 0 / \(answer.possible)")
                                    .accessibilityIdentifier("report-skip-" + answer.model)
                            }
                        }
                        Text(answer.notes).foregroundStyle(.secondary).textSelection(.enabled)
                        if let response = answer.response, !response.isEmpty {
                            DisclosureGroup("Response") { Text(response).textSelection(.enabled) }
                                .disclosureGroupStyle(ReportDisclosureStyle(identifier: "report-response-" + answer.model))
                        }
                    }
                }
            }.padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(question.id) · \(question.categoryTitle)").zoomFont(.headline)
                Text(question.text).lineLimit(2).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .disclosureGroupStyle(ReportDisclosureStyle(identifier: "report-question-" + question.id))
        .padding(.leading, 8)
    }
}

private struct ReportDisclosureStyle: DisclosureGroupStyle {
    let identifier: String

    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                configuration.isExpanded.toggle()
            } label: {
                HStack(spacing: 0) {
                    Image(systemName: configuration.isExpanded ? "chevron.down" : "chevron.right")
                        .font(.caption.bold())
                        .foregroundStyle(.secondary)
                        .frame(width: 32)
                        .accessibilityHidden(true)
                    configuration.label
                }
                .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier(identifier)
            .accessibilityValue(configuration.isExpanded ? "Expanded" : "Collapsed")

            if configuration.isExpanded {
                configuration.content.padding(.leading, 16)
            }
        }
    }
}
