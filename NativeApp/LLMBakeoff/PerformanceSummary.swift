import Foundation

struct ModelMetrics: Identifiable {
    let id: String
    let summary: PerformanceSummary

    init(id: String, responses: [StoredResponse], maxTokens: Int) {
        self.id = id
        summary = PerformanceSummary(responses: responses, maxTokens: maxTokens)
    }

    var responses: Int { summary.fresh }
    var errors: Int { summary.errors }
    var cached: Int { summary.cached }
    var truncated: Int { summary.truncated }
    var medianFirstOutput: Double? { summary.medianFirstOutput }
    var medianResponseTime: Double? { summary.medianResponseTime }
    var medianWallRate: Double? { summary.medianWallRate }
}

struct PerformanceSummary: Sendable {
    static let explanation = "Timing uses fresh responses that finished normally. Wall rate divides all reported completion tokens by elapsed time."

    let fresh: Int
    let errors: Int
    let cached: Int
    let truncated: Int
    let medianFirstOutput: Double?
    let medianResponseTime: Double?
    let medianWallRate: Double?

    init(responses: [StoredResponse], maxTokens: Int) {
        var cutoffs = 0
        let freshResponses = responses.filter { response in
            if ResponseEligibility.isVisibleCutoff(response, maxTokens: maxTokens) {
                cutoffs += 1
                return false
            }
            // Timing includes short answers and ignores the legacy scoring buffer.
            return !response.cached && ResponseEligibility.classify(response,
                validation: ["min_response_chars": .number(0)], maxTokens: 0) == .usable
        }
        fresh = freshResponses.count
        errors = responses.filter { $0.error != nil || $0.finishReason == "error" || $0.text.hasPrefix("ERROR:") }.count
        cached = responses.filter(\.cached).count
        truncated = cutoffs
        medianFirstOutput = Self.median(freshResponses.compactMap(\.firstOutputSeconds))
        medianResponseTime = Self.median(freshResponses.compactMap(\.elapsedSeconds))
        medianWallRate = Self.median(freshResponses.compactMap(Self.wallRate))
    }

    static func wallRate(_ response: StoredResponse) -> Double? {
        guard let count = response.completionTokens, count >= 0, let elapsed = response.elapsedSeconds, elapsed > 0 else { return nil }
        let rate = Double(count) / elapsed
        return rate.isFinite ? rate : nil
    }

    private static func median(_ values: [Double]) -> Double? {
        let sorted = values.filter { $0.isFinite && $0 >= 0 }.sorted()
        guard !sorted.isEmpty else { return nil }
        let middle = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? sorted[middle - 1] / 2 + sorted[middle] / 2 : sorted[middle]
    }
}
