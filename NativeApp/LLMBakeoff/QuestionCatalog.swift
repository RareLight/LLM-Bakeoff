import Foundation

enum JSONValue: Codable, Equatable, Sendable {
    case string(String), number(Double), bool(Bool), object([String: JSONValue]), array([JSONValue]), null

    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if value.decodeNil() { self = .null }
        else if let result = try? value.decode(Bool.self) { self = .bool(result) }
        else if let result = try? value.decode(String.self) { self = .string(result) }
        else if let result = try? value.decode(Double.self) { self = .number(result) }
        else if let result = try? value.decode([String: JSONValue].self) { self = .object(result) }
        else { self = .array(try value.decode([JSONValue].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var value = encoder.singleValueContainer()
        switch self {
        case .string(let result): try value.encode(result)
        case .number(let result): try value.encode(result)
        case .bool(let result): try value.encode(result)
        case .object(let result): try value.encode(result)
        case .array(let result): try value.encode(result)
        case .null: try value.encodeNil()
        }
    }

    var string: String? {
        guard case .string(let result) = self else { return nil }
        return result
    }
}

struct Question: Codable, Equatable, Identifiable, Sendable {
    let fields: [String: JSONValue]
    var id: String {
        if let value = fields["id"]?.string { return value }
        if case .number(let value) = fields["id"], value.isFinite,
           value.rounded() == value, value >= 0, value <= Double(Int32.max) {
            return String(Int(value))
        }
        return ""
    }
    var text: String { fields["text"]?.string ?? "" }
    var category: String { fields["category_slug"]?.string ?? "" }
    var slug: String { fields["slug"]?.string ?? "" }

    init(fields: [String: JSONValue]) { self.fields = fields }
    init(from decoder: Decoder) throws { fields = try [String: JSONValue](from: decoder) }
    func encode(to encoder: Encoder) throws { try fields.encode(to: encoder) }

    var identityFields: [String: JSONValue] {
        fields.filter { $0.key != "start_line" && $0.key != "vision_data" && $0.key != "second_vision_data" }
    }
}

struct QuestionSet: Codable, Sendable {
    var version: Int = 1
    var name: String?
    var categories: [[String: JSONValue]]
    var questions: [Question]
    var metadata: [String: JSONValue] = [:]

    init(name: String?, categories: [[String: JSONValue]], questions: [Question]) {
        self.name = name
        self.categories = categories
        self.questions = questions
        if questions.first?.isVision == true { version = 2 }
    }

    init(from decoder: Decoder) throws {
        var values = try [String: JSONValue](from: decoder)
        if let rawVersion = values.removeValue(forKey: "version") {
            guard rawVersion == .number(1) || rawVersion == .number(2) else {
                throw CatalogError.invalid("Unsupported question-set version.")
            }
            version = rawVersion == .number(2) ? 2 : 1
        }
        name = values.removeValue(forKey: "name")?.string
        guard case .array(let rawCategories) = values.removeValue(forKey: "categories"),
              case .array(let rawQuestions) = values.removeValue(forKey: "questions") else {
            throw CatalogError.invalid("The question set needs categories and questions arrays.")
        }
        categories = try rawCategories.map {
            guard case .object(let object) = $0 else { throw CatalogError.invalid("Invalid category.") }
            return object
        }
        questions = try rawQuestions.map {
            guard case .object(let object) = $0 else { throw CatalogError.invalid("Invalid question.") }
            return Question(fields: object)
        }
        metadata = values
    }

    func encode(to encoder: Encoder) throws {
        var values = metadata
        values["version"] = .number(Double(version))
        if let name { values["name"] = .string(name) }
        values["categories"] = .array(categories.map { .object($0) })
        values["questions"] = .array(questions.map { .object($0.fields) })
        try values.encode(to: encoder)
    }

    func runnable() throws -> QuestionSet {
        let validated = try validated()
        let unsupported = validated.questions.filter(ScoringRubrics.requiresTools)
        guard unsupported.isEmpty else {
            let examples = unsupported.prefix(8).map(\.id).joined(separator: ", ")
            throw CatalogError.invalid("This set contains \(unsupported.count) questions that require tools (\(examples)). Select a set compatible with text-only inference.")
        }
        if !isVision {
            for question in validated.questions { _ = try ScoringRubrics.contract(for: question) }
        }
        return validated
    }

    func validated() throws -> QuestionSet {
        guard version == 1 || version == 2 else { throw CatalogError.invalid("Unsupported question-set version: \(version).") }
        guard !questions.isEmpty else { throw CatalogError.invalid("This question set is empty.") }
        let slugs = Set(categories.compactMap { $0["slug"]?.string })
        var ids = Set<String>()
        for question in questions {
            guard question.isVision == isVision else {
                throw CatalogError.invalid("Text and vision questions require separate runs.")
            }
            guard !question.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !question.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !question.slug.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !question.category.isEmpty, slugs.contains(question.category) else {
                throw CatalogError.invalid("Every question needs an ID, text, slug, and valid category.")
            }
            guard ids.insert(question.id).inserted else {
                throw CatalogError.invalid("Duplicate question ID: \(question.id).")
            }
        }
        if isVision { try VisionCorpus.validate(questions) }
        return self
    }
}

enum CatalogError: LocalizedError {
    case invalid(String)
    var errorDescription: String? {
        if case .invalid(let message) = self { return message }
        return nil
    }
}

struct QuestionCatalog: Sendable {
    let sets: [QuestionSet]

    static func load() throws -> QuestionCatalog {
        guard let url = Bundle.main.url(forResource: "catalog", withExtension: "json") else {
            throw CatalogError.invalid("The bundled question catalog is missing.")
        }
        let sets = try JSONDecoder().decode([QuestionSet].self, from: Data(contentsOf: url))
        for set in sets { _ = try set.validated() }
        return QuestionCatalog(sets: sets)
    }

    func pool(selected: Set<String>, includeToolQuestions: Bool = false) throws -> QuestionSet {
        var questions: [Question] = []
        var known: [String: Question] = [:]
        var categories: [[String: JSONValue]] = []
        var categoryIDs = Set<String>()
        for set in sets where selected.contains(set.name ?? "") {
            for category in set.categories {
                if let id = category["slug"]?.string, categoryIDs.insert(id).inserted {
                    categories.append(category)
                }
            }
            for question in set.questions where includeToolQuestions || !ScoringRubrics.requiresTools(question) {
                if let existing = known[question.id] {
                    guard existing.identityFields == question.identityFields else {
                        throw CatalogError.invalid("Question ID \(question.id) has conflicting definitions.")
                    }
                } else {
                    known[question.id] = question
                    questions.append(question)
                }
            }
        }
        let used = Set(questions.map(\.category))
        return QuestionSet(name: "Selected question sets", categories: categories.filter { used.contains($0["slug"]?.string ?? "") }, questions: questions)
    }
}
