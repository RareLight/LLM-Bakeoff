import Foundation

struct SamplingGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58476D1CE4E5B9
        value = (value ^ (value >> 27)) &* 0x94D049BB133111EB
        return value ^ (value >> 31)
    }
}

struct QuestionSampler {
    static func sample<R: RandomNumberGenerator>(from pool: QuestionSet, count: Int, using generator: inout R) throws -> QuestionSet {
        _ = try pool.validated()
        guard count > 0, count <= pool.questions.count else {
            throw CatalogError.invalid("Choose between 1 and \(pool.questions.count) questions.")
        }
        let result = pool.isVision
            ? try VisionCorpus.sample(from: pool, count: count, using: &generator)
            : balanced(pool.questions, count: count, using: &generator)
        let selectedCategories = Set(result.map(\.category))
        let visionName = result.first?.isPersonalPhoto == true ? "My Photos" : "Vision"
        return QuestionSet(name: pool.isVision ? visionName : "Sampled question set", categories: pool.categories.filter {
            guard let slug = $0["slug"]?.string else { return false }
            return selectedCategories.contains(slug)
        }, questions: result)
    }

    static func balanced<R: RandomNumberGenerator>(_ questions: [Question], count: Int,
                                                   using generator: inout R) -> [Question] {
        var groups = Dictionary(grouping: questions, by: \.category)
        var categories = groups.keys.sorted()
        categories.shuffle(using: &generator)
        for category in categories { groups[category]?.shuffle(using: &generator) }
        var result: [Question] = []
        while result.count < count {
            for category in categories where result.count < count {
                if let question = groups[category]?.popLast() { result.append(question) }
            }
        }
        return result
    }
}
