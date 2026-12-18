import Foundation
import zlib

/// A shared, offline unit for benchmarking. SSE events may contain any number of
/// tokens and neither provider guarantees live, answer-only usage counters.
struct AnswerTokenizer: Sendable {
    static let name = "cl100k_base"
    static let shared = Result { try AnswerTokenizer() }

    // Ordinary text only. Model output must never be interpreted as control tokens.
    private static let pieces = try! NSRegularExpression(
        pattern: #"'(?i:[sdmt]|ll|ve|re)|[^\r\n\p{L}\p{N}]?+\p{L}++|\p{N}{1,3}+| ?[^\s\p{L}\p{N}]++[\r\n]*+|\s++\z|\s*[\r\n]|\s+(?!\S)|\s"#
    )
    private let ranks: [Data: Int]

    private init() throws {
        #if SWIFT_PACKAGE
        let bundle = Bundle.module
        #else
        let bundle = Bundle.main
        #endif
        let error = CatalogError.invalid("The bundled answer tokenizer is missing or damaged.")
        guard let url = bundle.url(forResource: Self.name, withExtension: "tiktoken.gz"),
              let file = gzopen(url.path, "rb") else { throw error }
        defer { gzclose(file) }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 65536)
        while true {
            let n = gzread(file, &buffer, 65536)
            guard n >= 0 else { throw error }
            if n == 0 { break }
            data.append(contentsOf: buffer.prefix(Int(n)))
        }
        var ranks = [Data: Int](minimumCapacity: 100256)
        for line in data.split(separator: 10) {
            guard let space = line.firstIndex(of: 32),
                  let token = Data(base64Encoded: line[..<space]),
                  let rank = Int(String(decoding: line[(space+1)...], as: UTF8.self)),
                  rank == ranks.count else { throw error }
            ranks[token] = rank
        }
        guard ranks.count == 100256 else { throw error }
        self.ranks = ranks
    }

    static func prefix(_ text: String, byteCount: Int) -> String {
        var prefix = text.utf8.prefix(byteCount)
        while let next = text.utf8[prefix.endIndex...].first, next & 0xC0 == 0x80 {
            prefix = prefix.dropLast()
        }
        return String(decoding: prefix, as: UTF8.self)
    }

    /// Byte offsets after each token. A token boundary may split a UTF-8 scalar.
    func boundaries(_ text: String, through limit: Int = 0) throws -> [Int] {
        let input = text as NSString
        var ends = [Int]()
        var offset = 0
        for match in Self.pieces.matches(in: text, range: NSRange(location: 0, length: input.length)) {
            try Task.checkCancellation()
            let bytes = Data(input.substring(with: match.range).utf8)
            if ranks[bytes] != nil {
                ends.append(offset + bytes.count)
            } else {
                let merged = try merge(bytes)
                ends.append(contentsOf: merged.map { offset + $0 })
            }
            offset += bytes.count
            if limit > 0 && ends.count > limit { break }
        }
        return ends
    }

    // Merge the cheapest adjacent byte pairs, leftmost first. A heap and
    // neighbor links keep long unbroken text (e.g. code) out of quadratic scans.
    private func merge(_ bytes: Data) throws -> [Int] {
        typealias Pair = (rank: Int, start: Int, middle: Int, end: Int)
        var heap: [Pair] = []
        var next = Array(1...bytes.count)
        var previous = Array(-1..<bytes.count)
        func enqueue(_ start: Int) {
            guard start >= 0, next[start] < bytes.count else { return }
            let middle = next[start], end = next[middle]
            guard end - start <= 128, let rank = ranks[bytes[start..<end]] else { return }
            var index = heap.count
            heap.append((rank, start, middle, end))
            while index > 0 {
                let parent = (index - 1) / 2
                if heap[parent] <= heap[index] { break }
                heap.swapAt(parent, index)
                index = parent
            }
        }
        for index in bytes.indices { enqueue(index) }
        while let pair = heap.first {
            try Task.checkCancellation()
            heap.swapAt(0, heap.count - 1)
            heap.removeLast()
            var index = 0
            while 2 * index + 1 < heap.count {
                var child = 2 * index + 1
                if child + 1 < heap.count && heap[child+1] < heap[child] { child += 1 }
                if heap[index] <= heap[child] { break }
                heap.swapAt(index, child)
                index = child
            }
            // A neighboring merge can invalidate a queued pair.
            guard next[pair.start] == pair.middle, next[pair.middle] == pair.end else { continue }
            next[pair.start] = pair.end
            next[pair.middle] = -1
            previous[pair.end] = pair.start
            enqueue(previous[pair.start])
            enqueue(pair.start)
        }
        var ends = [Int]()
        var start = 0
        while start < bytes.count {
            start = next[start]
            ends.append(start)
        }
        return ends
    }
}
