import Foundation

enum PersonalPhotos {
    static var folder: URL {
        #if DEBUG
        if let suite = ProcessInfo.processInfo.environment["BAKEOFF_UI_TEST_PREFERENCES"],
           let preferences = UserDefaults(suiteName: suite) {
            return AppDataFolder(preferences: preferences).photos
        }
        #endif
        return AppDataFolder().photos
    }

    static func prepare(at root: URL) throws {
        let manager = FileManager.default
        try manager.createDirectory(at: root.appending(path: "images"), withIntermediateDirectories: true)
        let templates = try VisionCorpus.resourceRoot().appending(path: "templates")
        for file in ["metadata.json", "README.md"] {
            let destination = root.appending(path: file)
            if !manager.fileExists(atPath: destination.path) {
                try manager.copyItem(at: templates.appending(path: file), to: destination)
            }
        }
    }

    private struct Metadata: Decodable {
        let format: String
        let items: [Question]
    }

    static func load(from root: URL) throws -> [String: Question] {
        let data = try Data(contentsOf: root.appending(path: "metadata.json"))
        guard let metadata = try? JSONDecoder().decode(Metadata.self, from: data),
              metadata.format == "bakeoff-my-photos-v1", !metadata.items.isEmpty else {
            throw CatalogError.invalid("Check metadata.json against the My Photos template. Include at least one item.")
        }
        let images = root.appending(path: "images")
        let directory = try images.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard directory.isDirectory == true, directory.isSymbolicLink != true else {
            throw CatalogError.invalid("Use a local images folder inside My Photos.")
        }
        let categories = Set(try VisionCorpus.catalog().sets.flatMap(\.questions).map(\.category))
        var questions: [String: Question] = [:]
        for (index, item) in metadata.items.enumerated() {
            guard item.id.wholeMatch(of: /photo-[a-z0-9_-]+/) != nil, questions[item.id] == nil else {
                throw CatalogError.invalid("Item \(index + 1) needs a unique ID such as photo-001.")
            }
            let fields = item.fields
            guard categories.contains(item.category), !item.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  let answer = fields["answer"]?.string, !VisionScoring.normalized(answer).isEmpty else {
                throw CatalogError.invalid("Check category_slug, text and the quoted answer for \(item.id).")
            }
            guard case .object(let evidence) = fields["evidence"], evidence["human_verified"] == .bool(true),
                  case .array(let facts) = evidence["facts"], !facts.isEmpty,
                  facts.allSatisfy({ !VisionScoring.normalized($0.string ?? "").isEmpty }) else {
                throw CatalogError.invalid("Review \(item.id), supply visible facts and set human_verified to true.")
            }
            let pair = fields["pair"]
            if item.category == "presence" {
                guard let name = pair?.string, !VisionScoring.normalized(name).isEmpty, ["yes", "no"].contains(answer) else {
                    throw CatalogError.invalid("Provide a pair ID and an answer of yes or no for \(item.id).")
                }
            } else if pair != nil {
                throw CatalogError.invalid("Remove pair from \(item.id). Only presence questions use it.")
            }
            let comparison = item.category == "comparison"
            guard (fields["second_image"] != nil) == comparison, (fields["second_sha256"] != nil) == comparison,
                  !comparison || fields["second_sha256"] != fields["sha256"] else {
                throw CatalogError.invalid("Only comparisons require two different images and hashes. Check \(item.id).")
            }
            questions[item.id] = try VisionCorpus.verifiedQuestion(item, root: images, answer: answer,
                                                                  pair: pair, personal: true)
        }
        try VisionCorpus.validatePairs(Array(questions.values))
        return questions
    }
}
