import Foundation
import CryptoKit
import ImageIO
import Synchronization

extension Question {
    var isPersonalPhoto: Bool { id.hasPrefix("photo-") && isVision }
    var isVision: Bool {
        fields["vision_data"] != nil || fields["image_sha256"] != nil || fields["vision_answer"] != nil
            || fields["second_vision_data"] != nil || fields["second_image_sha256"] != nil
    }
    var images: [Data] {
        ["vision_data", "second_vision_data"].compactMap { key in
            guard let encoded = fields[key]?.string else { return nil }
            return Data(base64Encoded: encoded)
        }
    }
    var visionPair: String? { fields["vision_pair"]?.string }
    var visionAnswer: String? { fields["vision_answer"]?.string }
}

extension QuestionSet {
    var isVision: Bool { version == 2 }

    // Validated snapshots have unique IDs. Question values share encoded image storage.
    var previewQuestions: [String: Question] {
        guard isVision else { return [:] }
        return Dictionary(uniqueKeysWithValues: questions.map { ($0.id, $0) })
    }
}

enum VisionCorpus {
    private struct Manifest: Decodable {
        let format: String
        let items: [Question]
    }

    private struct Reference: Decodable {
        let answer: String
        let evidence: [String: JSONValue]
    }

    static func resourceRoot() throws -> URL {
        #if SWIFT_PACKAGE
        return URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appending(path: "vision")
        #else
        guard let root = Bundle.main.url(forResource: "vision", withExtension: nil) else {
            throw CatalogError.invalid("The vision corpus is missing from the app.")
        }
        return root
        #endif
    }

    // Keep the pilot definitions intact for exact replay of earlier snapshots.
    private static let bundled = Result { () throws -> [String: Question] in
        let root = try resourceRoot()
        let pilot = try load(root, "pilot.json", key: "answer-key.json", format: "bakeoff-vision-pilot-v1")
        let expansion = try load(root, "expansion.json", key: "expansion-key.json", format: "bakeoff-vision-v1")
        return try (pilot + expansion).reduce(into: [:]) { index, question in
            guard index.updateValue(question, forKey: question.id) == nil else {
                throw CatalogError.invalid("Duplicate vision ID \(question.id).")
            }
        }
    }

    private static func load(_ root: URL, _ file: String, key: String, format: String) throws -> [Question] {
        let decoder = JSONDecoder()
        let manifest = try decoder.decode(Manifest.self, from: Data(contentsOf: root.appending(path: file)))
        let answers = try decoder.decode([String: Reference].self, from: Data(contentsOf: root.appending(path: key)))
        guard manifest.format == format, !manifest.items.isEmpty,
              answers.count == manifest.items.count, Set(manifest.items.map(\.id)) == Set(answers.keys) else {
            throw CatalogError.invalid("The vision manifest \(file) and its answer key do not match.")
        }
        return try manifest.items.map { item in
            guard let reference = answers[item.id], !reference.answer.isEmpty,
                  (reference.evidence["pair"]?.string != nil) == (item.category == "presence"),
                  (item.fields["second_image"] != nil) == (item.category == "comparison"),
                  (item.fields["second_sha256"] != nil) == (item.category == "comparison") else {
                throw CatalogError.invalid("Inconsistent image or reference for \(item.id).")
            }
            return try verifiedQuestion(item, root: root, answer: reference.answer, pair: reference.evidence["pair"])
        }
    }

    // Only these fields go into a run. Author notes and verification details stay in the source.
    static func verifiedQuestion(_ item: Question, root: URL, answer: String, pair: JSONValue?,
                                 personal: Bool = false) throws -> Question {
        var fields: [String: JSONValue] = [
            "id": .string(item.id), "slug": .string(item.id), "text": .string(item.text),
            "category_slug": .string(item.category), "vision_answer": .string(answer)
        ]
        for prefix in item.category == "comparison" ? ["", "second_"] : [""] {
            guard let path = item.fields[prefix + "image"]?.string,
                  let hash = item.fields[prefix + "sha256"]?.string else {
                throw CatalogError.invalid("Missing image or hash for \(item.id).")
            }
            let url = root.appending(path: path)
            if personal {
                guard path == url.lastPathComponent, !path.contains("/"),
                      ["jpg", "jpeg", "png"].contains(url.pathExtension.lowercased()) else {
                    throw CatalogError.invalid("\(item.id) needs a JPEG or PNG filename in the images folder.")
                }
                let file = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                guard file.isRegularFile == true, file.isSymbolicLink != true else {
                    throw CatalogError.invalid("Use an image file without symbolic links for \(item.id).")
                }
            }
            let data = try Data(contentsOf: url)
            let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            guard digest == hash, data.starts(with: [0xff, 0xd8, 0xff]) || data.starts(with: [137, 80, 78, 71]) else {
                throw CatalogError.invalid("Check the image format and \(prefix)sha256 for \(item.id) (\(path)).")
            }
            if personal {
                guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                      CGImageSourceGetCount(source) == 1,
                      CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) != nil,
                      CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else {
                    throw CatalogError.invalid("Cannot decode \(path) as a single image for \(item.id).")
                }
            }
            fields[prefix + "image_sha256"] = .string(hash)
            fields[prefix + "vision_data"] = .string(data.base64EncodedString())
        }
        fields["vision_pair"] = pair
        return Question(fields: fields)
    }

    // Only cache successful reads. Authors can correct a draft and try again.
    // Keep accepted images stable for every run and report until relaunch.
    private static let personalPhotos = Mutex<(folder: URL, photos: [String: Question])?>(nil)

    private static func index(personal: Bool) throws -> [String: Question] {
        guard personal else { return try bundled.get() }
        return try personalPhotos.withLock { cached in
            let folder = PersonalPhotos.folder
            if let cached, cached.folder == folder { return cached.photos }
            let photos = try PersonalPhotos.load(from: folder)
            cached = (folder, photos)
            return photos
        }
    }

    static func catalog(personal: Bool = false) throws -> QuestionCatalog {
        let items = try index(personal: personal).values.sorted { $0.id < $1.id }
        let groups = Dictionary(grouping: items, by: \.category)
        let sets = groups.keys.sorted().map { category in
            QuestionSet(name: category == "ocr" ? "OCR" : category.capitalized,
                        categories: [["slug": .string(category)]], questions: groups[category] ?? [])
        }
        return QuestionCatalog(sets: sets)
    }

    static func validate(_ questions: [Question]) throws {
        let known = try index(personal: questions.first?.isPersonalPhoto == true)
        for question in questions {
            guard known[question.id] == question else {
                throw CatalogError.invalid("The images, prompt or reference for \(question.id) differ from the verified vision corpus.")
            }
        }
        try validatePairs(questions)
    }

    static func validatePairs(_ questions: [Question]) throws {
        let pairs = Dictionary(grouping: questions.filter { $0.visionPair != nil }, by: \.visionPair)
        for (key, pair) in pairs {
            guard pair.count == 2, Set(pair.compactMap(\.visionAnswer)) == ["yes", "no"],
                  pair[0].text == pair[1].text, pair[0].fields["image_sha256"] != pair[1].fields["image_sha256"] else {
                throw CatalogError.invalid("Presence pair \(key ?? "") needs two different images, the same prompt and one yes and one no.")
            }
        }
    }

    // Keep each pair intact. Choose the feasible even allocation nearest the equal category share.
    static func sample<R: RandomNumberGenerator>(from pool: QuestionSet, count: Int,
                                                  using generator: inout R) throws -> [Question] {
        let pairs = Dictionary(grouping: pool.questions.filter { $0.visionPair != nil }, by: { $0.visionPair ?? "" })
        let singles = pool.questions.filter { $0.visionPair == nil }
        let target = Double(count) / Double(Set(pool.questions.map(\.category)).count)
        let feasible = (0...pairs.count).filter { (0...singles.count).contains(count - 2 * $0) }
        guard let pairCount = feasible.min(by: { abs(Double(2 * $0) - target) < abs(Double(2 * $1) - target) }) else {
            throw CatalogError.invalid("Choose an even number when testing presence pairs alone.")
        }
        var result = pairs.keys.sorted().shuffled(using: &generator).prefix(pairCount).flatMap { pairs[$0] ?? [] }
        if result.count < count {
            result += QuestionSampler.balanced(singles, count: count - result.count, using: &generator)
        }
        return result.shuffled(using: &generator)
    }
}
