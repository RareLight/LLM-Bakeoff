import Foundation
import CryptoKit

func reportPoints(_ value: Double) -> String {
    value.formatted(.number.grouping(.never).precision(.fractionLength(0...2)))
}

struct ReportCategory: Codable, Sendable {
    let name: String
    let earned: Double
    let possible: Int
}
struct ReportModel: Codable, Sendable {
    let id: String
    let combinedPercent: Double
    let earned: Double
    let possible: Int
    let scored: Int
    let skipped: Int
    let categories: [ReportCategory]
    let medianFirstOutput: Double?
    let medianWallRate: Double?
    var medianResponseTime: Double? = nil
    var rankingBuckets: [ReportCategory]? = nil
    var identityQualification: String? = nil
    var vision: VisionMetrics? = nil
}
struct ReportAnswer: Codable, Sendable {
    let model: String
    let earned: Double?
    let possible: Int
    let notes: String
    let response: String?
}
struct ReportQuestion: Codable, Sendable {
    let id: String
    let text: String
    let category: String
    let rubric: String
    let answers: [ReportAnswer]
}
struct NativeReport: Codable, Sendable {
    let runID: String
    let sourceFingerprint: String
    let createdAt: Date
    let questionCount: Int
    let models: [ReportModel]
    let questions: [ReportQuestion]
    var scoringVersion: Int? = nil
    var rankingVersion: Int? = nil
    var exportID: String? = nil

    var isVision: Bool { models.first?.vision != nil }
    var scoringDescription: String {
        if isVision {
            let source = questions.first?.id.hasPrefix("photo-") == true ? "Vision · My Photos" : "Vision"
            return "\(source) · Scored locally. Each exact answer earns 30 points. Missing, failed and incorrect answers earn zero."
        }
        return "All questions count in each model’s denominator. Missing and failed responses earn zero. Scores were imported from ChatGPT Work; the grader model is not independently verified."
    }

    var overview: String {
        guard let best = models.map(\.combinedPercent).max() else { return "No models were recorded." }
        let leaders = models.filter { abs($0.combinedPercent - best) < 0.005 }.map(\.id).joined(separator: ", ")
        let lead = models.filter { abs($0.combinedPercent - best) < 0.005 }.count == 1 ? "Leading model" : "Tied leaders"
        let skipped = models.reduce(0) { $0 + $1.skipped }
        return "\(lead): \(leaders) at \(String(format: "%.2f", best))%. \(skipped) model responses were skipped and count as zero."
    }
}

struct WorkReportImporter: Sendable {

    static func sourceFingerprint(manifest: RunManifest, responses: [StoredResponse]) throws -> String {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        var fields = try ["questions": Data(manifest.questionFingerprint.utf8),
            "models": try encoder.encode(manifest.models.map { [$0.id, $0.safeID, String($0.queried)] }),
            "validation": try encoder.encode(manifest.validation ?? [:]),
            "maxTokens": try encoder.encode(manifest.generationMaxTokens),
            "responses": encoder.encode(responses.sorted { ($0.questionID, $0.modelID) < ($1.questionID, $1.modelID) })]
        if manifest.version >= 2 {
            fields["run"] = Data(manifest.runID.utf8)
            fields["generation"] = try encoder.encode(manifest.models.map(\.generationParameters))
            if let context = manifest.requestedContextTokens {
                fields["context"] = try encoder.encode(context)
            }
            fields["prompts"] = try encoder.encode(manifest.systemPrompts)
        }
        return SHA256.hash(data: try encoder.encode(fields)).map { String(format: "%02x", $0) }.joined()
    }

    static func latestReport(in directory: URL, manifest: RunManifest, responses: [StoredResponse]) throws -> URL? {
        let root = directory.appendingPathComponent("native-reports", isDirectory: true)
        guard FileManager.default.fileExists(atPath: root.path) else { return nil }
        let fingerprint = try sourceFingerprint(manifest: manifest, responses: responses)
        let folders = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        let candidates: [(Date, URL)] = folders.compactMap { folder in
            guard let data = try? Data(contentsOf: folder.appendingPathComponent("report.json")),
                  let report = try? JSONDecoder().decode(NativeReport.self, from: data),
                  report.runID == manifest.runID, report.sourceFingerprint == fingerprint,
                  FileManager.default.fileExists(atPath: folder.appendingPathComponent("complete").path),
                  FileManager.default.fileExists(atPath: folder.appendingPathComponent("report.html").path) else { return nil }
            return (report.createdAt, folder.appendingPathComponent("report.html"))
        }
        return candidates.sorted { $0.0 > $1.0 }.first?.1
    }

    func importResults(handoffDirectory: URL, runDirectory: URL) throws -> (NativeReport, URL) {
        let store = RunStore(root: runDirectory.deletingLastPathComponent())
        let (manifest, questions) = try store.loadSnapshot(in: runDirectory)
        guard !questions.isVision else { throw CatalogError.invalid("Vision answers are scored locally.") }
        let responses = try store.loadResponses(in: runDirectory)
        let reportableModels = manifest.models.filter(\.queried)
        guard !reportableModels.isEmpty else { throw CatalogError.invalid("This run has no queried models to report.") }
        let reportableIDs = Set(reportableModels.map(\.id))
        let decoder = JSONDecoder()
        let mappingFile = "model-mapping.json"
        let supplied = try decoder.decode([String: JSONValue].self, from: Data(contentsOf: handoffDirectory.appendingPathComponent(mappingFile)))
        guard supplied["version"] == .number(Double(ChatGPTHandoff.schemaVersion)),
              let exportID = supplied["export_id"]?.string,
              let uuid = UUID(uuidString: exportID), uuid.uuidString.lowercased() == exportID else {
            throw CatalogError.invalid("This handoff lacks verified result bindings. Export the run again and grade the new handoff.")
        }
        let expected = runDirectory.appendingPathComponent("issued-handoffs").appendingPathComponent(exportID)
        guard FileManager.default.fileExists(atPath: expected.appendingPathComponent("complete").path) else {
            throw CatalogError.invalid("This handoff was not issued for the open run.")
        }
        let fingerprint = try Self.sourceFingerprint(manifest: manifest, responses: responses)
        guard supplied["source_fingerprint"] == .string(fingerprint), supplied["run_id"] == .string(manifest.runID) else {
            throw CatalogError.invalid("The run changed after export. Export it again before grading.")
        }
        for name in ["questions-snapshot.json", mappingFile] {
            guard try Data(contentsOf: expected.appendingPathComponent(name)) == Data(contentsOf: handoffDirectory.appendingPathComponent(name)) else {
                throw CatalogError.invalid("The handoff file \(name) differs from the issued copy.")
            }
        }
        guard case .object(let mappings) = supplied["contestants_by_file"],
              case .number(let scoringVersion) = supplied["scoring_version"],
              case .number(let rankingVersion) = supplied["ranking_version"],
              scoringVersion == 2, rankingVersion == Double(RankingPolicy.version) else {
            throw CatalogError.invalid("This handoff uses an unsupported scoring or ranking policy.")
        }
        let actualNames = try FileManager.default.contentsOfDirectory(atPath: handoffDirectory.appendingPathComponent("results").path)
        let unexpected = Set(actualNames.filter { !$0.hasPrefix(".") }).subtracting(mappings.keys).sorted()
        guard unexpected.isEmpty else { throw CatalogError.invalid("Unexpected score files: \(unexpected.joined(separator: ", ")).") }
        var rows: [ReportQuestion] = []
        var allResults: [String: Data] = [:]
        for (index, question) in questions.questions.enumerated() {
            let filename = String(format: "%04d.json", index + 1)
            let expectedFile = expected.appendingPathComponent("questions/" + filename)
            guard try Data(contentsOf: expectedFile) == Data(contentsOf: handoffDirectory.appendingPathComponent("questions/" + filename)) else { throw CatalogError.invalid("Question file \(filename) was changed or does not match this run.") }
            let input = try decoder.decode([String: JSONValue].self, from: Data(contentsOf: expectedFile))
            guard case .array(let contestants) = input["contestants"], case .object(let mapping) = mappings[filename] else { throw CatalogError.invalid("Invalid handoff data for \(filename).") }
            let resultURL = handoffDirectory.appendingPathComponent("results/" + filename)
            guard FileManager.default.fileExists(atPath: resultURL.path) else { throw CatalogError.invalid("Missing score file results/\(filename). Complete scoring before importing.") }
            let properties = try resultURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard properties.isRegularFile == true, properties.isSymbolicLink != true else {
                throw CatalogError.invalid("Score file \(filename) must be a regular file.")
            }
            let file = try FileHandle(forReadingFrom: resultURL)
            let data: Data = try {
                defer { try? file.close() }
                return try file.read(upToCount: 2_000_001) ?? Data()
            }()
            guard data.count <= 2_000_000 else { throw CatalogError.invalid("Score file \(filename) is too large.") }
            let result = try Self.decodeScore(data, filename: filename)
            guard ChatGPTHandoff.bindingKeys.allSatisfy({ input[$0] != nil && result[$0] == input[$0] }),
                  let rubric = input["rubric"]?.string,
                  case .object(let scores) = result["scores"], scores.count == contestants.count, mapping.count == contestants.count,
                  case .array(let rawDimensions) = input["dimensions"],
                  case .number(let maximum) = input["raw_maximum"],
                  input["reporting_maximum"] == .number(30) else {
                throw CatalogError.invalid("Score file \(filename) is bound to a different export, question, or set of contestants.")
            }
            let dimensions: [(String, Int)] = try rawDimensions.map { entry in
                guard case .object(let item) = entry, let name = item["name"]?.string,
                      case .number(let value) = item["maximum"], (1...45).contains(value), value.rounded() == value else {
                    throw CatalogError.invalid("Invalid issued rubric for \(filename).")
                }
                return (name, Int(value))
            }
            guard maximum > 0, maximum == Double(dimensions.map(\.1).reduce(0, +)) else {
                throw CatalogError.invalid("Invalid issued point maximum for \(filename).")
            }
            let possible = 30
            var answers: [ReportAnswer] = []
            for contestant in contestants {
                guard case .object(let inputEntry) = contestant, let label = inputEntry["contestant"]?.string,
                      case .object(let mapped) = mapping[label], let modelID = mapped["model_id"]?.string,
                      manifest.models.contains(where: { $0.id == modelID && mapped["safe_id"] == .string($0.safeID) }),
                      case .object(let score) = scores[label] else { throw CatalogError.invalid("Missing or invalid contestant in \(filename).") }
                if let reason = inputEntry["skip_reason"]?.string {
                    guard score == ["error": .string(reason)] else { throw CatalogError.invalid("Skipped response \(label) in \(filename) must retain its \(reason) status.") }
                    answers.append(ReportAnswer(model: modelID, earned: nil, possible: possible, notes: reason, response: nil))
                    continue
                }
                let fields = Set(dimensions.map(\.0)).union(rubric == "scoring_note" ? ["notes"] : ["notes", "penalty", "composite"])
                guard Set(score.keys) == fields,
                      let notes = score["notes"]?.string, !notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw CatalogError.invalid("The score for \(label) in \(filename) is incomplete.") }
                var earned = 0
                for (name, maximum) in dimensions {
                    guard case .number(let value) = score[name], value.isFinite, value.rounded() == value, value >= 0, value <= Double(maximum) else { throw CatalogError.invalid("Invalid \(name) for \(label) in \(filename).") }
                    earned += Int(value)
                }
                if rubric != "scoring_note" {
                    guard case .number(let penalty) = score["penalty"], penalty.isFinite, penalty.rounded() == penalty, penalty >= -maximum, penalty <= 0 else { throw CatalogError.invalid("Invalid penalty for \(label) in \(filename).") }
                    earned = max(0, earned + Int(penalty))
                    guard score["composite"] == .number(Double(earned)) else { throw CatalogError.invalid("Incorrect composite for \(label) in \(filename).") }
                }
                answers.append(ReportAnswer(model: modelID, earned: Double(earned) * Double(possible) / maximum, possible: possible, notes: notes, response: inputEntry["response"]?.string))
            }
            guard Set(answers.map(\.model)).count == manifest.models.count else { throw CatalogError.invalid("Duplicate model mapping in \(filename).") }
            rows.append(ReportQuestion(id: question.id, text: question.text, category: question.category, rubric: rubric, answers: answers.filter { reportableIDs.contains($0.model) }))
            allResults[filename] = data
        }
        var models: [ReportModel] = []
        for model in reportableModels {
            models.append(Self.summarize(model: model, questions: questions.questions, rows: rows, responses: responses))
        }
        models.sort { first, second in
            if first.combinedPercent == second.combinedPercent { return first.id < second.id }
            return first.combinedPercent > second.combinedPercent
        }
        let report = NativeReport(runID: manifest.runID, sourceFingerprint: fingerprint, createdAt: .now, questionCount: questions.questions.count, models: models, questions: rows, scoringVersion: Int(scoringVersion), rankingVersion: Int(rankingVersion), exportID: exportID)
        return try Self.publish(report, in: runDirectory) { output in
            let source = output.appendingPathComponent("imported-results", isDirectory: true)
            try FileManager.default.createDirectory(at: source, withIntermediateDirectories: false)
            for (name, data) in allResults { try data.write(to: source.appendingPathComponent(name), options: .atomic) }
            for name in ["questions", "model-mapping.json", "questions-snapshot.json", "PROMPT.md"] {
                try FileManager.default.copyItem(at: expected.appendingPathComponent(name),
                    to: output.appendingPathComponent(name == "questions" ? "handoff-questions" : name))
            }
        }
    }

    static func publish(_ report: NativeReport, in runDirectory: URL,
                        saveEvidence: (URL) throws -> Void) throws -> (NativeReport, URL) {
        let store = RunStore(root: runDirectory.deletingLastPathComponent())
        let parent = runDirectory.appendingPathComponent("native-reports", isDirectory: true)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let output = parent.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: false)
        do {
            let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(report).write(to: output.appendingPathComponent("report.json"), options: .atomic)
            try Data(Self.html(report).utf8).write(to: output.appendingPathComponent("report.html"), options: .atomic)
            try saveEvidence(output)
            let (current, _) = try store.loadSnapshot(in: runDirectory)
            guard try Self.sourceFingerprint(manifest: current, responses: store.loadResponses(in: runDirectory)) == report.sourceFingerprint else {
                throw CatalogError.invalid("The saved responses changed during report generation.")
            }
            try Data().write(to: output.appendingPathComponent("complete"), options: .atomic)
            return (report, output)
        } catch { try? FileManager.default.removeItem(at: output); throw error }
    }

    static func decodeScore(_ data: Data, filename: String) throws -> [String: JSONValue] {
        let decoder = JSONDecoder()
        let score: [String: JSONValue]
        do { score = try decoder.decode([String: JSONValue].self, from: data) }
        catch { throw CatalogError.invalid("Score file \(filename) is not valid JSON.") }

        let bytes = Array(data)
        var members: [Set<String>] = []
        var i = 0
        while i < bytes.count {
            let byte = bytes[i]
            i += 1
            switch byte {
            case 0x7b: // {
                members.append([])
            case 0x7d: // }
                if !members.isEmpty { members.removeLast() }
            case 0x22: // Quoted string
                let start = i - 1
                while i < bytes.count && bytes[i] != 0x22 {
                    i += bytes[i] == 0x5c ? 2 : 1
                }
                guard i < bytes.count else { throw CatalogError.invalid("Invalid string in \(filename).") }
                i += 1
                let end = i
                while i < bytes.count && [0x20, 0x09, 0x0a, 0x0d].contains(bytes[i]) { i += 1 }
                if i < bytes.count && bytes[i] == 0x3a, let scope = members.indices.last {
                    let key = try decoder.decode(String.self, from: Data(bytes[start..<end]))
                    guard members[scope].insert(key).inserted else {
                        throw CatalogError.invalid("Duplicate field \(key) in score file \(filename).")
                    }
                }
            default: break
            }
        }
        return score
    }

    static func summarize(model: RunModel, questions: [Question], rows: [ReportQuestion], responses: [StoredResponse]) -> ReportModel {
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
        let speed = PerformanceSummary(responses: samples)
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

    static func html(_ report: NativeReport) -> String {
        func h(_ value: String) -> String { value.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;") }
        var html = "<!doctype html><html><head><meta charset=\"utf-8\"><title>LLM Bakeoff Report</title><style>body{font:16px -apple-system,sans-serif;max-width:1100px;margin:40px auto;padding:0 20px;color:#222}table{border-collapse:collapse;width:100%;margin:16px 0}td,th{text-align:left;padding:9px;border-bottom:1px solid #ddd}details{margin:12px 0}small{color:#555}pre{white-space:pre-wrap}</style></head><body>"
        html += "<h1>LLM Bakeoff Report</h1><p>Run \(h(report.runID)) · \(report.questionCount) questions</p><h2>Summary</h2><p>\(h(report.overview))</p><p>\(h(report.scoringDescription)) \(h(PerformanceSummary.explanation))</p><h2>Rankings</h2><table><tr><th>Model</th><th>Combined</th><th>Points</th><th>Scored / skipped</th><th>Median first output</th><th>Median response</th><th>Median wall rate</th></tr>"
        for model in report.models {
            let first = model.medianFirstOutput.map { String(format: "%.2f s", $0) } ?? "—"
            let rate = model.medianWallRate.map { String(format: "%.1f tok/s", $0) } ?? "—"
            let elapsed = model.medianResponseTime.map { String(format: "%.2f s", $0) } ?? "—"
            html += "<tr><td>\(h(model.id))</td><td>\(String(format: "%.2f", model.combinedPercent))%</td><td>\(reportPoints(model.earned))/\(model.possible)</td><td>\(model.scored) / \(model.skipped)</td><td>\(first)</td><td>\(elapsed)</td><td>\(rate)</td></tr>"
        }
        html += "</table><h2>Performance efficiency</h2>"
        let plotted = report.models.filter { $0.medianWallRate != nil }
        if plotted.isEmpty {
            html += "<p>No fresh token-rate measurements are available.</p>"
        } else {
            let maximum = max(plotted.compactMap(\.medianWallRate).max() ?? 0, 1)
            html += "<p>Combined score versus median completion tokens per second (wall time). Hover over a point for the model.</p><svg viewBox=\"0 0 620 300\" role=\"img\" aria-label=\"Combined score versus median wall rate\" style=\"width:100%;max-width:620px\"><path d=\"M60 20V250H590\" fill=\"none\" stroke=\"#444\"/><text x=\"5\" y=\"25\">100%</text><text x=\"30\" y=\"250\">0%</text><text x=\"275\" y=\"285\">Median tokens/s →</text>"
            for model in plotted {
                let x = 60 + (model.medianWallRate ?? 0) / maximum * 500
                let y = 250 - min(max(model.combinedPercent, 0), 100) / 100 * 220
                html += "<circle cx=\"\(String(format: "%.1f", x))\" cy=\"\(String(format: "%.1f", y))\" r=\"6\" fill=\"#356dcc\"><title>\(h(model.id)): \(String(format: "%.1f", model.combinedPercent))%, \(String(format: "%.1f", model.medianWallRate ?? 0)) tok/s</title></circle>"
            }
            html += "</svg>"
        }
        if let version = report.scoringVersion, let ranking = report.rankingVersion {
            html += "<h2>Ranking policy</h2><p>Scoring version \(version), ranking version \(ranking). \(h(RankingPolicy.explanation))</p>"
            for model in report.models {
                html += "<h3>\(h(model.id))</h3><p>\(h(model.identityQualification ?? ""))</p><ul>"
                for bucket in model.rankingBuckets ?? [] {
                    html += "<li>\(h(bucket.name)): \(reportPoints(bucket.earned)) / \(bucket.possible)</li>"
                }
                html += "</ul>"
            }
        }
        html += "<h2>Categories</h2>"
        for model in report.models {
            html += "<h3>\(h(model.id))</h3><table><tr><th>Category</th><th>Points</th><th>Percentage</th></tr>"
            if let vision = model.vision { html += "<caption>\(h(vision.summary))</caption>" }
            for category in model.categories { let pct = category.possible > 0 ? Double(category.earned) / Double(category.possible) * 100 : 0; html += "<tr><td>\(h(category.name))</td><td>\(reportPoints(category.earned))/\(category.possible)</td><td>\(String(format: "%.1f", pct))%</td></tr>" }
            html += "</table>"
        }
        html += "<h2>Questions</h2>"
        for question in report.questions {
            html += "<details><summary>\(h(question.id)) · \(h(question.category)) · \(h(question.rubric))</summary><pre>\(h(question.text))</pre>"
            if report.isVision {
                let images = VisionCorpus.images(for: question.id)
                for (index, image) in images.enumerated() {
                    let mime = image.starts(with: [0xff, 0xd8]) ? "image/jpeg" : "image/png"
                    let label = images.count > 1 ? "Image \(index + 1)" : ""
                    html += "<figure><figcaption>\(label)</figcaption><img loading=\"lazy\" alt=\"Benchmark sample \(h(question.id)) \(label)\" style=\"max-width:100%\" src=\"data:\(mime);base64,\(image.base64EncodedString())\"></figure>"
                }
            }
            html += "<table><tr><th>Model</th><th>Score</th><th>Notes</th></tr>"
            for answer in question.answers { let score = answer.earned.map { "\(reportPoints($0))/\(answer.possible)" } ?? "Skipped (0/\(answer.possible))"; let response = answer.response.map { "<details><summary>Response</summary><pre>\(h($0))</pre></details>" } ?? ""; html += "<tr><td>\(h(answer.model))</td><td>\(score)</td><td>\(h(answer.notes))\(response)</td></tr>" }
            html += "</table></details>"
        }
        return html + "</body></html>"
    }
}


enum RankingPolicy {
    static let version = 1
    static let explanation = "The non-agentic score is the mean of the available standard, writing, coding, tool execution, and sensitivity buckets. When both scores exist, the agentic score and that mean each count for half. A question can contribute to several buckets. Skipped answers add zero earned points and retain their full denominator."

    static func buckets(for q: Question) -> Set<String> {
        func flag(_ key: String) -> Bool { q.fields[key] == .bool(true) }
        var names = Set<String>()
        if flag("is_writing") || flag("is_creative") { names.insert("writing") }
        if flag("is_factual") { names.insert("standard") }
        if flag("is_coding") { names.insert("coding") }
        if flag("is_tool") { names.insert("tool_execution") }
        if flag("is_agentic") { names.insert("agentic") }
        if flag("is_sensitivity") || q.id.hasPrefix("n") { names.insert("sensitivity") }
        return names.isEmpty ? ["standard"] : names
    }

    static func combined(_ buckets: [ReportCategory]) -> Double {
        let available = buckets.filter { $0.possible > 0 }
        let ordinary = available.filter { $0.name != "agentic" }
        let agentic = available.first { $0.name == "agentic" }.map { $0.earned / Double($0.possible) }
        let mean = ordinary.isEmpty ? nil : ordinary.reduce(0.0) { $0 + $1.earned / Double($1.possible) } / Double(ordinary.count)
        if let mean, let agentic { return (mean + agentic) * 50 }
        return (mean ?? agentic ?? 0) * 100
    }
}
