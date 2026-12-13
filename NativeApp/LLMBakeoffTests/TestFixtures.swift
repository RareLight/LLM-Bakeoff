import Foundation
import Testing
import SwiftData
@testable import BenchmarkCore

func question(_ id: String, _ category: String) throws -> Question {
    let data = try JSONSerialization.data(withJSONObject: [
        "id": id, "category_slug": category, "slug": id, "text": "Prompt \(id)",
        "grading_note": "private scoring guidance", "is_medical": true
    ])
    return try JSONDecoder().decode(Question.self, from: data)
}

func makeSet(sizes: [Int]) throws -> QuestionSet {
    var questions: [Question] = []
    var categories: [[String: JSONValue]] = []
    for (index, size) in sizes.enumerated() {
        let category = "c\(index)"
        categories.append(["slug": .string(category)])
        for number in 0..<size { questions.append(try question("\(category)-\(number)", category)) }
    }
    return QuestionSet(name: "Fixture", categories: categories, questions: questions)
}

func decodeFixture<T: Decodable>(_ name: String) throws -> T {
    #if SWIFT_PACKAGE
    let url = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Resources")
        .appendingPathComponent(name + ".json")
    #else
    // Hosted tests use exactly the resources that shipped in the app.
    let url = try #require(Bundle.main.url(forResource: name, withExtension: "json"))
    #endif
    return try JSONDecoder().decode(T.self, from: Data(contentsOf: url))
}
