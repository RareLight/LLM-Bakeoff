import Foundation

enum ResponseDisposition: String, Sendable {
    case missing, timeout, providerError, empty, short, cutoff, incomplete, unverified, usable

    var skipReason: String? {
        switch self {
        case .usable: nil
        case .timeout: "TIMEOUT"
        case .cutoff: "CUTOFF"
        case .unverified: "UNVERIFIED"
        default: "ERROR"
        }
    }
}

enum ResponseEligibility {
    // Earlier builds sometimes saved "stop" at the exact visible answer limit.
    static func isVisibleCutoff(_ response: StoredResponse, maxTokens: Int) -> Bool {
        if response.finishReason == "length" { return true }
        guard response.finishReason == "stop", response.error == nil, response.outputTokenizer != nil,
              maxTokens > 0, let count = response.outputTokens else { return false }
        return count >= maxTokens
    }

    static func classify(_ response: StoredResponse?, validation: [String: JSONValue]?,
                         maxTokens: Int, requireCurrentProcessing: Bool = false) -> ResponseDisposition {
        guard let response else { return .missing }
        if response.finishReason == "timeout" { return .timeout }
        if response.finishReason == "length" { return .cutoff }
        if response.error != nil || response.finishReason == "error" { return .providerError }
        guard response.finishReason == "stop" else { return .incomplete }
        let text = response.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return .empty }
        if text.hasPrefix("ERROR:") { return .providerError }
        if requireCurrentProcessing, response.answerProcessingVersion != ThinkingFilter.version { return .unverified }

        func integer(_ key: String, fallback: Int) -> Int {
            guard case .number(let value) = validation?[key], value.isFinite, value.rounded() == value,
                  value >= 0, value <= Double(Int32.max) else { return fallback }
            return Int(value)
        }
        let minimum = integer("min_response_chars", fallback: 50)
        if text.unicodeScalars.count < minimum { return .short }
        if response.outputTokenizer != nil {
            return isVisibleCutoff(response, maxTokens: maxTokens) ? .cutoff : .usable
        }
        let buffer = integer("cutoff_token_buffer", fallback: 10)
        if maxTokens > 0, let output = response.outputTokens, output >= max(1, maxTokens - buffer) { return .cutoff }
        return .usable
    }

    static func skipReason(_ response: StoredResponse?, validation: [String: JSONValue]?, maxTokens: Int) -> String? {
        classify(response, validation: validation, maxTokens: maxTokens).skipReason
    }

    static func maxTokens(for model: RunModel, manifest: RunManifest) -> Int {
        if case .number(let value) = model.generationParameters?["max_tokens"],
           value.isFinite, value > 0, value <= Double(Int32.max) { return Int(value) }
        return manifest.generationMaxTokens
    }

    static func isUsable(_ response: StoredResponse?, model: RunModel, manifest: RunManifest) -> Bool {
        classify(response, validation: manifest.validation, maxTokens: maxTokens(for: model, manifest: manifest),
                 requireCurrentProcessing: model.provider != nil) == .usable
    }
}
