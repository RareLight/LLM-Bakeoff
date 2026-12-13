import Foundation

struct ThinkingFilter {
    static let version = 2

    struct Stream {
        private static let tags = ["thinking", "think", "thought", "reasoning", "reason", "scratchpad"]
        private static let channelStarts = ["<|channel>thought", "<|channel>think", "<|channel|>thought", "<|channel|>think"]
        private static let markers = try! NSRegularExpression(
            pattern: #"<(thinking|think|thought|reasoning|reason|scratchpad)(?:\s[^<>]{0,256})?>|</(?:thinking|think|thought|reasoning|reason|scratchpad)>|<\|channel\|?>(?:thought|think)|<channel\|>|<\|channel\|>|<\|think\|>|</\|think\|>|<\|end\|>"#,
            options: .caseInsensitive
        )
        private static let prefixes = tags.flatMap { ["<" + $0 + ">", "</" + $0 + ">"] } +
            channelStarts + ["<channel|>", "<|channel|>", "<|think|>", "</|think|>", "<|end|>"]

        private var closing: [[String]] = []
        private var pending = ""
        private(set) var emittedFromPending = false
        var hasPending: Bool { !pending.isEmpty }

        mutating func append(_ chunk: String) -> String {
            let prior = pending
            let input = prior + chunk
            pending = ""
            emittedFromPending = false
            let fullRange = NSRange(input.startIndex..., in: input)
            var cursor = input.startIndex
            var output = ""
            for match in Self.markers.matches(in: input, range: fullRange) {
                guard let range = Range(match.range, in: input) else { continue }
                if closing.isEmpty { output += input[cursor..<range.lowerBound] }
                let marker = input[range].lowercased()
                if closing.last?.contains(marker) == true {
                    closing.removeLast()
                } else if let tagRange = Range(match.range(at: 1), in: input) {
                    closing.append(["</" + input[tagRange].lowercased() + ">"])
                } else if marker == "<|think|>" {
                    closing.append(["</|think|>", "<|end|>"])
                } else if Self.channelStarts.contains(marker) {
                    closing.append(["<channel|>", "<|channel|>"])
                } else if closing.isEmpty {
                    // Some providers emit a closing tag without the opening tag.
                    output += input[range]
                }
                cursor = range.upperBound
            }
            let suffix = input[cursor...]
            if let open = suffix.lastIndex(of: "<") {
                let candidate = suffix[open...].lowercased()
                let possible = Self.prefixes.contains { $0.hasPrefix(candidate) } ||
                    (candidate.count <= 266 && !candidate.contains(">") &&
                     Self.tags.contains { candidate.hasPrefix("<" + $0 + " ") })
                if possible {
                    pending = String(suffix[open...])
                    if closing.isEmpty { output += suffix[..<open] }
                } else if closing.isEmpty { output += suffix }
            } else if closing.isEmpty { output += suffix }
            emittedFromPending = !prior.isEmpty && output.hasPrefix(prior)
            return output
        }

        mutating func finish() -> String {
            // A partial reasoning delimiter at end of stream cannot be confirmed visible.
            pending = ""
            return ""
        }
    }

    static func strip(_ text: String) -> String {
        var stream = Stream()
        let output = stream.append(text) + stream.finish()
        let clean = stripLegacy(output)
        return clean == text ? clean : clean.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func stripLegacy(_ text: String) -> String {
        if let close = text.range(of: #"(?s)^.*?</(?:think|thinking|thought|reasoning|reason|scratchpad)>\s*"#,
                                  options: [.regularExpression, .caseInsensitive]) {
            return String(text[close.upperBound...])
        }
        if let opening = text.range(of: #"^\s*(?:Thinking Process:|Here's a thinking process\b)"#,
                                    options: [.regularExpression, .caseInsensitive]) {
            let rest = text[opening.upperBound...]
            guard let answer = rest.range(of: #"(?im)^\s*(?:#{1,3}\s*)?(?:Final(?: Answer)?|Answer|Solution|Result)\s*[:\n]"#,
                                             options: .regularExpression) else { return "" }
            return String(rest[answer.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return text
    }
}
