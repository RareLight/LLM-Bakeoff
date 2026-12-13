import Foundation

enum ScoringRubrics {
    static let version = 2
    static let reportingMaximum = 30
    static let identifiers: Set<String> = ["standard", "medical", "creative", "factual", "coding", "agentic_general", "tool_execution", "scoring_note"]

    static func requiresTools(_ q: Question) -> Bool {
        q.fields["is_tool"] == .bool(true) || q.fields["rubric"] == .string("tool_execution")
    }

    static func rubric(for q: Question) -> String {
        q.fields["rubric"]?.string ?? inferredRubric(for: q)
    }

    private static func inferredRubric(for q: Question) -> String {
        func flag(_ key: String) -> Bool { q.fields[key] == .bool(true) }
        if requiresTools(q) { return "tool_execution" }
        if flag("is_coding") { return "coding" }
        if flag("is_medical") { return "medical" }
        if flag("is_creative") { return "creative" }
        if flag("is_factual") { return "factual" }
        if flag("is_agentic") { return "agentic_general" }
        if let note = q.fields["scoring_note"]?.string, note.range(of: #"^\s*0\s*="#, options: .regularExpression) != nil {
            return "scoring_note"
        }
        return "standard"
    }

    static func contract(for q: Question) throws -> [(String, Int)] {
        let id = rubric(for: q)
        guard q.fields["rubric"].map({ $0.string != nil }) ?? true, identifiers.contains(id) else {
            throw CatalogError.invalid("Question \(q.id) has an unknown scoring rubric.")
        }
        guard id == "scoring_note" else { return dimensions(for: id) }
        if let count = q.fields["question_count"], count != .null && count != .number(1) {
            throw CatalogError.invalid("Question \(q.id) requires multiple categorical scores. Use one question per score.")
        }
        guard let note = q.fields["scoring_note"]?.string else {
            throw CatalogError.invalid("Question \(q.id) needs categorical grading guidance.")
        }
        let pattern = #"(?:^|[,;\n])\s*([0-9]+)\s*="#
        let labels = try NSRegularExpression(pattern: pattern).matches(in: note, range: NSRange(note.startIndex..., in: note))
            .compactMap { Range($0.range(at: 1), in: note).flatMap { Int(note[$0]) } }
        guard let maximum = labels.max(), (1...30).contains(maximum),
              labels == Array(0...maximum),
              q.fields["rubric_maximum"].map({ $0 == .number(Double(maximum)) }) ?? true else {
            throw CatalogError.invalid("Question \(q.id) needs an unambiguous categorical scale such as 0 = …, 1 = …, 2 = …, 3 = ….")
        }
        return [("category_score", maximum)]
    }

    static func graderFields(for question: Question) -> [String: JSONValue] {
        var fields = question.fields
        if let note = fields.removeValue(forKey: "scoring_note")?.string,
           note.range(of: #"^\s*0\s*="#, options: .regularExpression) == nil,
           rubric(for: question) != "scoring_note", fields["grading_note"]?.string == nil {
            fields["grading_note"] = .string(note)
        }
        return fields
    }

    static func dimensions(for rubric: String) -> [(String, Int)] {
        switch rubric {
        case "coding": [("correctness", 10), ("task_precision", 8), ("code_quality", 6), ("output_clarity", 6)]
        case "agentic_general": [("planning_quality", 15), ("tool_method_selection", 12), ("execution_precision", 10), ("output_clarity", 8)]
        case "tool_execution": [("tool_selection", 10), ("parameter_accuracy", 10), ("output_interpretation", 10), ("error_recovery", 10), ("chain_efficiency", 5)]
        case "scoring_note": []
        case "creative": [("creativity", 10), ("style", 10), ("execution", 10)]
        default: [("completeness", 10), ("accuracy", 10), ("clarity", 10)]
        }
    }

}
