/// Shared scoring and timing totals for imported and locally scored reports.
enum ReportAggregation {
    static func summarize(model: RunModel, questions: [Question], rows: [ReportQuestion], responses: [StoredResponse],
                          maxTokens: Int) -> ReportModel {
        var categories: [String: (Double, Int)] = [:]
        var buckets: [String: (Double, Int)] = [:]
        var earned = 0.0; var possible = 0; var scored = 0
        for (q, row) in zip(questions, rows) {
            guard let answer = row.answers.first(where: { $0.model == model.id }) else { continue }
            let value = answer.earned ?? 0
            earned += value; possible += answer.possible
            if answer.earned != nil { scored += 1 }
            let previous = categories[row.category, default: (0, 0)]
            categories[row.category] = (previous.0 + value, previous.1 + answer.possible)
            for name in RankingPolicy.buckets(for: q) {
                let old = buckets[name, default: (0, 0)]
                buckets[name] = (old.0 + value, old.1 + answer.possible)
            }
        }
        let bucketRows = buckets.keys.sorted().compactMap { name in
            buckets[name].map { ReportCategory(name: name, earned: $0.0, possible: $0.1) }
        }
        let samples = responses.filter { $0.modelID == model.id }
        let speed = PerformanceSummary(responses: samples, maxTokens: maxTokens)
        let identity = if model.artifactFingerprint != nil {
            "Local artifact fingerprint recorded. Server-loaded bytes were not independently verified."
        } else if samples.contains(where: { $0.modelIdentityVerified == true }) {
            "Server model ID matched. The underlying artifact was not independently verified."
        } else {
            "Model identity was not independently verified."
        }
        return ReportModel(id: model.id, combinedPercent: RankingPolicy.combined(bucketRows),
                           earned: earned, possible: possible, scored: scored, skipped: rows.count - scored,
                           categories: categories.keys.sorted().compactMap { name in
                               categories[name].map { ReportCategory(name: name, earned: $0.0, possible: $0.1) }
                           }, medianFirstOutput: speed.medianFirstOutput, medianWallRate: speed.medianWallRate,
                           medianResponseTime: speed.medianResponseTime, rankingBuckets: bucketRows,
                           identityQualification: identity)
    }
}
