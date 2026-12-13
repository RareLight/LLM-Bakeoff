import Foundation
import Testing
import SwiftData
@testable import BenchmarkCore

@Test func balancedSamplingRedistributesSmallCategories() throws {
    let input = try makeSet(sizes: [1, 10, 10])
    var rng = SystemRandomNumberGenerator()
    let result = try QuestionSampler.sample(from: input, count: 15, using: &rng)
    let grouped = Dictionary(grouping: result.questions, by: \.category)
    #expect(result.questions.count == 15)
    #expect(Set(result.questions.map(\.id)).count == 15)
    #expect(grouped["c0"]?.count == 1)
    #expect(grouped["c1"]?.count == 7)
    #expect(grouped["c2"]?.count == 7)
}

@Test func fewerQuestionsThanCategoriesAndInvalidCounts() throws {
    let input = try makeSet(sizes: [2, 2, 2, 2])
    var rng = SystemRandomNumberGenerator()
    let result = try QuestionSampler.sample(from: input, count: 2, using: &rng)
    #expect(result.questions.count == 2)
    #expect(Set(result.questions.map(\.category)).count == 2)
    #expect(throws: CatalogError.self) { try QuestionSampler.sample(from: input, count: 9, using: &rng) }
}

@Test func samplingIsReproducibleWithSavedSeed() throws {
    let input = try makeSet(sizes: [10, 10, 10])
    var firstGenerator = SamplingGenerator(seed: 123)
    var secondGenerator = SamplingGenerator(seed: 123)
    let first = try QuestionSampler.sample(from: input, count: 20, using: &firstGenerator)
    let second = try QuestionSampler.sample(from: input, count: 20, using: &secondGenerator)
    #expect(first.questions == second.questions)
}

@Test func questionSetRoundTripRetainsGradingMetadataAndOrder() throws {
    let input = try makeSet(sizes: [2, 2])
    let result = try JSONDecoder().decode(QuestionSet.self, from: JSONEncoder().encode(input)).validated()
    #expect(result.questions == input.questions)
    #expect(result.questions.first?.fields["grading_note"] == .string("private scoring guidance"))
}

@Test func bundledCatalogIsValidAndHasMedicalQuestions() throws {
    let sets: [QuestionSet] = try decodeFixture("catalog")
    for set in sets { _ = try set.validated() }
    let catalog = QuestionCatalog(sets: sets)
    let pool = try catalog.pool(selected: Set(sets.compactMap(\.name)), includeToolQuestions: true)
    let runnable = try catalog.pool(selected: Set(sets.compactMap(\.name)))
    #expect(runnable.questions.count == 1102)
    #expect(try runnable.runnable().questions.count == 1102)
    #expect(Set(pool.questions.map(ScoringRubrics.rubric)) == ScoringRubrics.identifiers)
    for question in pool.questions {
        let contract = try ScoringRubrics.contract(for: question)
        #expect(contract.map(\.1).reduce(0, +) > 0)
        if ScoringRubrics.rubric(for: question) == "scoring_note" {
            #expect(contract.first?.1 == 3)
        }
    }
    #expect(throws: CatalogError.self) { try pool.runnable() }
    #expect(pool.questions.count == 1202)
    #expect(pool.questions.filter { $0.fields["is_medical"] == .bool(true) }.count == 12)
}

@Test func importedSetRetainsSourceMetadataAndNumericIDs() throws {
    let source = """
    {"version":1,"generated_from":["older.json"],"categories":[{"slug":"science"}],
     "questions":[{"id":12,"category_slug":"science","slug":"test","text":"Test"}]}
    """
    let imported = try JSONDecoder().decode(QuestionSet.self, from: Data(source.utf8)).validated()
    let saved = try JSONDecoder().decode(QuestionSet.self, from: JSONEncoder().encode(imported))
    #expect(saved.questions[0].id == "12")
    #expect(saved.questions[0].fields["id"] == .number(12))
    #expect(saved.metadata["generated_from"] == .array([.string("older.json")]))
}
