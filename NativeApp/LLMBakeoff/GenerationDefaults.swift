import Foundation

struct GenerationDefaults: Decodable, Sendable {
    static let defaultResponseLimit = 8_192
    static let contextSizes = [1_024, 2_048, 4_096, 8_192, 16_384, 32_768, 65_536, 131_072, 262_144]
    static let responseLimits = [512, 1_024, 2_048, 4_096, defaultResponseLimit, 16_384, 32_768, 65_536, 131_072]

    static func responseLimitLabel(_ limit: Int) -> String {
        limit == 0 ? "Runtime default" : "\(limit.formatted()) tokens"
    }

    struct Override: Decodable, Sendable {
        let pattern: String
        let values: [String: JSONValue]
    }

    let systemPrompts: [String: String]
    let generation: [String: JSONValue]
    let modelOverrides: [Override]
    var validation: [String: JSONValue]? = nil

    enum CodingKeys: String, CodingKey {
        case generation, validation
        case systemPrompts = "system_prompts"
        case modelOverrides = "model_overrides"
    }

    static func load() throws -> GenerationDefaults {
        guard let url = Bundle.main.url(forResource: "generation-defaults", withExtension: "json") else {
            throw CatalogError.invalid("The benchmark generation defaults are missing.")
        }
        return try JSONDecoder().decode(GenerationDefaults.self, from: Data(contentsOf: url))
    }

    func parameters(for modelID: String, responseLimit: Int? = nil) -> [String: JSONValue] {
        var result: [String: JSONValue] = [:]
        for item in modelOverrides where modelID.localizedCaseInsensitiveContains(item.pattern) {
            result.merge(item.values) { _, newer in newer }
        }
        for key in ["repetition_penalty", "repetition_context_size", "presence_penalty",
                    "presence_context_size", "frequency_penalty", "frequency_context_size"] {
            if result[key] == nil { result[key] = generation[key] }
        }
        if result["thinking"] == nil { result["thinking"] = .bool(false) }
        if let responseLimit {
            result["max_tokens"] = responseLimit > 0 ? .number(Double(responseLimit)) : nil
        } else {
            result["max_tokens"] = generation["max_tokens"]
        }
        return result
    }

    func systemPrompt(for question: Question) -> String {
        if question.isVision {
            let key = question.category == "comparison" ? "vision_comparison_prompt" : "vision_prompt"
            return systemPrompts[key] ?? systemPrompts["vision_prompt"] ?? ""
        }
        let coding = question.fields["is_coding"] == .bool(true)
        let key = coding ? "agentic_coding_prompt" : "general_system_prompt"
        return systemPrompts[key] ?? systemPrompts["agentic_coding_prompt"] ?? ""
    }
}
