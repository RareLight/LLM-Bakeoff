import CryptoKit
import Foundation

private func digest(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

struct MedicalSources: Decodable {
    private struct Entry: Decodable {
        let digest: String
        let links: [Int]
    }
    private let sources: [String]
    private let cases: [String: Entry]

    private static let index: Self? = {
        #if SWIFT_PACKAGE
        let bundle = Bundle.module
        #else
        let bundle = Bundle.main
        #endif
        guard let url = bundle.url(forResource: "medical-sources", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }()

    static func links(for question: Question) -> [String]? {
        guard ScoringRubrics.rubric(for: question) == "medical", let index,
              let entry = index.cases[question.id], digest(Data(question.text.utf8)) == entry.digest,
              entry.links.allSatisfy(index.sources.indices.contains) else { return nil }
        return entry.links.map { index.sources[$0] }
    }
}

/// External research remains untrusted. Only reusable criteria and provenance cross runs.
struct ScoringReference {
    let fields: [String: JSONValue]
    let date: Date
    let key: String

    static func key(for input: [String: JSONValue]) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let content = input.filter { ["question", "rubric", "dimensions", "raw_maximum", "rubric_instructions"].contains($0.key) }
        return "v1-s\(ScoringRubrics.version)-" + digest(try encoder.encode(content))
    }

    init(_ value: JSONValue, input: [String: JSONValue]) throws {
        guard case .object(var fields) = value, fields.count == 4,
              let criteria = fields["criteria"]?.string, criteria.utf8.count <= 4096,
              !criteria.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let freshness = fields["freshness"]?.string, ["stable", "recheck"].contains(freshness),
              let verified = fields["verified"]?.string, verified.utf8.count == 10,
              let date = ISO8601DateFormatter().date(from: verified + "T00:00:00Z"),
              String(date.ISO8601Format().prefix(10)) == verified, date <= Date.now,
              case .array(let sources) = fields["sources"], sources.count <= 8,
              sources.allSatisfy({ item in
                  guard let link = item.string, link.utf8.count <= 1024,
                        let url = URL(string: link, encodingInvalidCharacters: false),
                        url.scheme == "https", let host = url.host(), !host.isEmpty,
                        url.user == nil, url.password == nil else { return false }
                  return true
              }) else {
            throw CatalogError.invalid("Invalid scoring reference. Check criteria, sources, verification date and freshness.")
        }
        if input["rubric"] == .string("medical") || input["rubric"] == .string("factual") {
            fields["freshness"] = .string("recheck")
        }
        self.fields = fields
        self.date = date
        key = try Self.key(for: input)
    }

    static func cached(for input: [String: JSONValue], in directory: URL) -> Self? {
        guard let key = try? key(for: input),
              let values = try? directory.resourceValues(forKeys: [.isSymbolicLinkKey]), values.isSymbolicLink != true else { return nil }
        let file = directory.appendingPathComponent(key + ".json")
        guard let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              info.isRegularFile == true, info.isSymbolicLink != true, let size = info.fileSize, size <= 100_000,
              let data = try? Data(contentsOf: file),
              let record = try? WorkReportImporter.decodeScore(data, filename: file.lastPathComponent),
              record["key"] == .string(key), let value = record["reference"],
              let ref = try? Self(value, input: input),
              ref.fields["freshness"] == .string("stable") || Date.now.timeIntervalSince(ref.date) < 30 * 86400 else { return nil }
        return ref
    }

    func save(in directory: URL, input: [String: JSONValue]) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard try directory.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else { return }
        if let existing = Self.cached(for: input, in: directory), existing.date > date { return }
        let record: [String: JSONValue] = ["key": .string(key), "reference": .object(fields)]
        try JSONEncoder().encode(record).write(to: directory.appendingPathComponent(key + ".json"), options: .atomic)
    }
}
