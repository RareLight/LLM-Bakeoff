import Foundation
import PDFKit
import Testing
@testable import BenchmarkCore

@Test func previousReportUsesSavedQuestionGroupsAndPreservesCategoryTotals() throws {
    let questions = ["algorithms", "testing", "testing"].enumerated().map { index, category in
        Question(fields: ["id": .string("q\(index)"), "category_slug": .string(category),
                          "is_coding": .bool(true), "is_agentic": .bool(index < 2)])
    }
    let rows = questions.map { q in
        ReportQuestion(id: q.id, text: "Prompt", category: q.category, rubric: "coding", answers: [
            ReportAnswer(model: "A", earned: q.id == "q1" ? nil : 30, possible: 30, notes: "", response: nil),
            ReportAnswer(model: "B", earned: 24, possible: 30, notes: "", response: nil)])
    }
    let original = NativeReport(runID: "test", sourceFingerprint: "", createdAt: .now, questionCount: 3,
                                models: [], questions: rows.reversed())
    var report = try JSONDecoder().decode(NativeReport.self, from: JSONEncoder().encode(original))
    report.restoreGroups(from: QuestionSet(name: nil, categories: [], questions: questions))
    let groups = ReportSlice.grouped(report.questions, byCategory: false)
    #expect(groups.map(\.title) == ["Agentic coding", "Coding"])
    let coding = try #require(groups.first)
    #expect(coding.questions.map(\.id) == ["q1", "q0"])
    #expect(coding.scores["A"]?.percent == 50)
    #expect(coding.scores["A"]?.skipped == 1)
    #expect(coding.scores["B"]?.percent == 80)
    let categories = ReportSlice.grouped(report.questions, byCategory: true)
    #expect(categories.map(\.title) == ["Algorithms", "Testing"])
    #expect(categories.last?.questions.map(\.id) == ["q2", "q1"])
    #expect(categories.last?.scores["B"]?.earned == 48)
    #expect(categories.last?.scores["B"]?.possible == 60)
}


@MainActor @Test func executiveReportPaginatesAndOmitsAnswerContent() throws {
    let models = (1...32).map { index in
        ReportModel(id: "Test model \(index)", combinedPercent: 80, earned: 24, possible: 30, scored: 1,
                    skipped: 0, categories: [], medianFirstOutput: nil, medianWallRate: nil)
    }
    let answers = models.map { ReportAnswer(model: $0.id, earned: 24, possible: 30, notes: "Private grade", response: "Secret answer") }
    let question = ReportQuestion(id: "q1", text: "Private prompt", category: "test", rubric: "coding",
                                  answers: answers, group: "Agentic coding")
    let report = NativeReport(runID: "fixture", sourceFingerprint: "", createdAt: .now, questionCount: 1,
                              models: models, questions: [question], scoringVersion: 2, rankingVersion: 1)
    let data = try ReportPDF.data(for: report)
    let document = try #require(PDFDocument(data: data))
    #expect(document.pageCount > 1)
    let text = try #require(document.string)
    #expect(text.contains("Test model 32"))
    #expect(text.contains("Agentic coding"))
    #expect(text.contains("32 tied"))
    #expect(text.contains("across runs."))
    #expect(text.contains("full denominator."))
    #expect(!text.contains("Private"))
    #expect(!text.contains("Secret"))
}

@Test func skippedSummaryPreservesDenominatorAndExcludesCutoffTiming() throws {
    let model = RunModel(id: "m", safeID: "m", queried: true, artifactFingerprint: "verified")
    let q = try question("q", "fixture")
    let row = ReportQuestion(id: q.id, text: q.text, category: q.category, rubric: "standard",
        answers: [ReportAnswer(model: model.id, earned: nil, possible: 30, notes: "CUTOFF", response: nil)])
    let sample = StoredResponse(questionID: q.id, modelID: model.id, text: "Visible answer",
        finishReason: "stop", elapsedSeconds: 3, firstOutputSeconds: 1, promptTokens: 10,
        completionTokens: 1024, outputTokens: 512, error: nil, cached: false, outputTokenizer: AnswerTokenizer.name)
    let summary = ReportAggregation.summarize(model: model, questions: [q], rows: [row],
                                               responses: [sample], maxTokens: 512)
    #expect(summary.skipped == 1 && summary.scored == 0)
    #expect(summary.possible == 30 && summary.earned == 0 && summary.combinedPercent == 0)
    #expect(summary.categories.first?.possible == 30)
    #expect(summary.medianWallRate == nil && summary.medianResponseTime == nil)
    #expect(summary.identityQualification?.contains("fingerprint") == true)
}
