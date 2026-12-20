import Foundation

struct VisionMetrics: Codable, Sendable {
    var correct = 0
    var total = 0
    var pairsCorrect = 0
    var pairs = 0
    var falsePositives = 0
    var missingNegatives = 0

    var summary: String {
        var result = "\(correct) / \(total) correct"
        if pairs > 0 {
            result += " · \(pairsCorrect) / \(pairs) pairs correct · \(falsePositives) / \(pairs) false positives · \(missingNegatives) missing negatives"
        }
        return result
    }
}

enum VisionScoring {
    static func normalized(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
    }

    static func matches(_ text: String, expected: String) -> Bool {
        let answer = normalized(text)
        if expected.contains("."), let number = Decimal(string: expected),
           answer.wholeMatch(of: /[0-9]*\.[0-9]+/) != nil {
            return Decimal(string: answer, locale: Locale(identifier: "en_US_POSIX")) == number
        }
        return answer == normalized(expected)
    }

    static func generate(in directory: URL, manifest: RunManifest, set: QuestionSet,
                         responses: [StoredResponse]) throws -> (NativeReport, URL) {
        guard set.isVision else { throw CatalogError.invalid("Select a vision run for local scoring.") }
        let index = try RunStore.indexedResponses(responses)
        var metrics = Dictionary(uniqueKeysWithValues: manifest.models.map { ($0.id, VisionMetrics()) })
        var rows: [ReportQuestion] = []
        for question in set.questions {
            guard let expected = question.visionAnswer else { throw CatalogError.invalid("Missing vision reference.") }
            var answers: [ReportAnswer] = []
            for model in manifest.models {
                let response = index[ResponseKey(question: question.id, model: model.id)]
                let disposition = ResponseEligibility.classify(response, validation: manifest.validation,
                    maxTokens: ResponseEligibility.maxTokens(for: model, manifest: manifest),
                    requireCurrentProcessing: model.provider != nil)
                let text = disposition == .usable ? response?.text : nil
                let points = text.map { matches($0, expected: expected) ? 30.0 : 0.0 }
                var notes = "Expected “\(expected)”"
                if let reason = disposition.skipReason { notes += " · \(reason)" }
                answers.append(ReportAnswer(model: model.id, earned: points, possible: 30,
                                            notes: notes, response: text))
                metrics[model.id]?.total += 1
                if points == 30 { metrics[model.id]?.correct += 1 }
                if question.visionPair != nil && expected == "no" {
                    if let text {
                        if normalized(text) == "yes" { metrics[model.id]?.falsePositives += 1 }
                    } else {
                        metrics[model.id]?.missingNegatives += 1
                    }
                }
            }
            rows.append(ReportQuestion(id: question.id, text: question.text, category: question.category,
                                       rubric: "Exact answer", answers: answers))
        }
        let paired = set.questions.filter { $0.visionPair != nil }
        let pairs = Dictionary(grouping: paired, by: \.visionPair)
        var models = manifest.models.map { model in
            let correctIDs = Set(rows.filter { row in
                row.answers.contains { $0.model == model.id && $0.earned == 30 }
            }.map(\.id))
            metrics[model.id]?.pairs = pairs.count
            metrics[model.id]?.pairsCorrect = pairs.values.filter { pair in
                pair.allSatisfy { correctIDs.contains($0.id) }
            }.count
            var result = WorkReportImporter.summarize(model: model, questions: set.questions,
                                                       rows: rows, responses: responses,
                                                       maxTokens: ResponseEligibility.maxTokens(for: model, manifest: manifest))
            result.vision = metrics[model.id]
            return result
        }
        models.sort { $0.earned == $1.earned ? $0.id < $1.id : $0.earned > $1.earned }
        let fingerprint = try WorkReportImporter.sourceFingerprint(manifest: manifest, responses: responses)
        let report = NativeReport(runID: manifest.runID, sourceFingerprint: fingerprint, createdAt: .now,
                                  questionCount: rows.count, models: models, questions: rows, scoringVersion: 1)
        return try WorkReportImporter.publish(report, in: directory) { _ in }
    }
}
