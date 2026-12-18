import CryptoKit
import Foundation

/// A compact projection of the issued inputs. The importer still uses the issued originals.
struct GradingPackage {
    private static let budget = 16_000
    private struct Item {
        let number: String
        let rubric: String
        let category: String
        let tokens: Int
    }
    private struct Batch: Encodable {
        let rubric: String
        var questions: [String]
        var tokens: Int
        let oversized: Bool
    }

    private let directory: URL
    private let referenceDirectory: URL?
    private let tokenizer: AnswerTokenizer
    private let encoder = JSONEncoder()
    private var bindings: [String: JSONValue] = [:]
    private var items: [Item] = []
    private var rubrics: [Data: String] = [:]
    private var costs: [String: Int] = [:]

    init(in root: URL, referenceDirectory: URL? = nil) throws {
        self.referenceDirectory = referenceDirectory
        directory = root.appendingPathComponent("grading", isDirectory: true)
        tokenizer = try AnswerTokenizer.shared.get()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    }

    private func write(_ data: Data, named name: String) throws -> Int {
        try data.write(to: directory.appendingPathComponent(name + ".json"), options: .atomic)
        return try tokenizer.boundaries(String(decoding: data, as: UTF8.self)).count
    }

    mutating func add(_ document: [String: JSONValue], number: String) throws {
        guard case .object(var question) = document["question"], case .array(let contestants) = document["contestants"]
        else { throw CatalogError.invalid("Invalid grading question \(number).") }
        let contract = try encoder.encode(document.filter {
            ["rubric", "rubric_instructions", "dimensions", "raw_maximum"].contains($0.key)
        })
        let rubric: String
        if let existing = rubrics[contract] {
            rubric = existing
        } else {
            rubric = String(format: "r%04d", rubrics.count + 1)
            rubrics[contract] = rubric
            costs[rubric] = try write(contract, named: rubric)
        }
        var answers: [String: JSONValue] = [:]
        var skipped: [String: JSONValue] = [:]
        for case .object(let entry) in contestants {
            if let label = entry["contestant"]?.string, case .string(let reason) = entry["skip_reason"] {
                skipped[label] = .string(reason)
            }
            if let label = entry["contestant"]?.string, case .string(let answer) = entry["response"] {
                answers[label] = .string(answer)
            }
        }
        let original = Question(fields: question)
        // Retain custom grader context, including fields from imported question sets.
        for key in ["start_line", "slug", "rubric", "rubric_maximum", "is_agentic", "is_reasoning", "is_medical",
                    "is_creative", "is_general", "is_coding", "is_tool", "is_factual", "is_STEM", "is_sensitivity", "is_writing"] {
            question.removeValue(forKey: key)
        }
        var view: [String: JSONValue] = ["number": .string(number), "question": .object(question), "answers": .object(answers)]
        if !answers.isEmpty {
            if let referenceDirectory, let ref = ScoringReference.cached(for: document, in: referenceDirectory) {
                view["prior_reference"] = .object(ref.fields)
            }
            if let links = MedicalSources.links(for: original) {
                view["suggested_sources"] = .array(links.map(JSONValue.string))
            }
        }
        let bytes = try encoder.encode(view)
        let tokens = try write(bytes, named: number)
        var hash = SHA256()
        hash.update(data: contract)
        hash.update(data: bytes)
        bindings[number] = .object([
            "input_sha256": .string(hash.finalize().map { String(format: "%02x", $0) }.joined()),
            "binding": .object(document.filter { ChatGPTHandoff.bindingKeys.contains($0.key) }),
            "eligible": .array(answers.keys.sorted().map(JSONValue.string)), "skipped": .object(skipped)
        ])
        items.append(Item(number: number, rubric: rubric, category: original.category, tokens: tokens))
    }

    func finish() throws {
        #if SWIFT_PACKAGE
        let bundle = Bundle.module
        #else
        let bundle = Bundle.main
        #endif
        guard let helper = bundle.url(forResource: "score.py", withExtension: "txt") else {
            throw CatalogError.invalid("The scoring helper is missing.")
        }
        try Data(contentsOf: helper).write(to: directory.deletingLastPathComponent().appendingPathComponent("score.py"))
        try encoder.encode(bindings).write(to: directory.appendingPathComponent("bindings.json"), options: .atomic)
        var batches: [Batch] = []
        for item in items.sorted(by: { ($0.rubric, $0.category, $0.number) < ($1.rubric, $1.category, $1.number) }) {
            if let last = batches.last, last.rubric == item.rubric, last.questions.count < 4,
               last.tokens + item.tokens <= Self.budget {
                batches[batches.count - 1].questions.append(item.number)
                batches[batches.count - 1].tokens += item.tokens
            } else {
                let tokens = costs[item.rubric, default: 0] + item.tokens
                batches.append(Batch(rubric: item.rubric, questions: [item.number], tokens: tokens, oversized: tokens > Self.budget))
            }
        }
        try encoder.encode(batches).write(to: directory.appendingPathComponent("index.json"), options: .atomic)
    }

    static func validate(in folder: URL, issued: URL) throws {
        let fm = FileManager.default
        for name in ["PROMPT.md", "score.py"] {
            let file = folder.appendingPathComponent(name)
            let attributes = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard attributes.isRegularFile == true, attributes.isSymbolicLink != true,
                  try Data(contentsOf: file) == Data(contentsOf: issued.appendingPathComponent(name)) else {
                throw CatalogError.invalid("Changed scoring file: \(name).")
            }
        }
        let original = issued.appendingPathComponent("grading")
        let returned = folder.appendingPathComponent("grading")
        let names = try fm.contentsOfDirectory(atPath: original.path)
        guard try returned.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true,
              Set(try fm.contentsOfDirectory(atPath: returned.path).filter { !$0.hasPrefix(".") }) == Set(names) else {
            throw CatalogError.invalid("The grading package has missing or unexpected files.")
        }
        for name in names {
            let url = returned.appendingPathComponent(name)
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            let expected = try Data(contentsOf: original.appendingPathComponent(name))
            guard values.isRegularFile == true, values.isSymbolicLink != true, values.fileSize == expected.count,
                  try Data(contentsOf: url) == expected else {
                throw CatalogError.invalid("Grading input \(name) differs from the issued copy.")
            }
        }
    }
}
