#if DEBUG && !SWIFT_PACKAGE
import Foundation
import os

final class UITestRuntime: URLProtocol, @unchecked Sendable {
    private static let host = "bakeoff-ui.invalid"
    private static let queue = DispatchQueue(label: "local.llmbakeoff.ui-runtime")

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == host }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    private let stopped = OSAllocatedUnfairLock(initialState: false)

    override func stopLoading() { stopped.withLock { $0 = true } }

    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [UITestRuntime.self]
        return URLSession(configuration: configuration)
    }

    override func startLoading() {
        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        if url.path.hasSuffix("/api/v1/models") {
            send(url: url, body: #"{"models":[{"key":"fixture-model","loaded_instances":[]}]}"#)
            return
        }
        if url.path == "/load/api/v1/models/load" {
            let body = request.httpBody ?? Self.readBody(request.httpBodyStream)
            let fields = try? JSONSerialization.jsonObject(with: body) as? [String: Any]
            if fields?["context_length"] as? Int == 8_192 {
                send(url: url, body: #"{"status":"loaded","instance_id":"fixture-model","load_config":{"context_length":8192}}"#)
            } else {
                send(url: url, status: 400, body: #"{"error":{"message":"Insufficient memory"}}"#)
            }
            return
        }
        if url.path.hasSuffix("/api/v1/models/unload") {
            send(url: url, body: #"{"instance_id":"fixture-model"}"#)
            return
        }
        if url.path.hasSuffix("/api/v1/models/load") {
            let context = url.path.hasPrefix("/tiny/") ? 256 : 16384
            send(url: url, body: #"{"status":"loaded","instance_id":"fixture-model","load_config":{"context_length":\#(context)}}"#)
            return
        }
        if request.httpMethod == "GET" {
            send(url: url, body: #"{"data":[{"id":"fixture-model","type":"vlm"},{"id":"text-fixture","type":"llm"}]}"#)
            return
        }
        // Warmup is a one-token request. It should not advance the fixture.
        let body = request.httpBody ?? Self.readBody(request.httpBodyStream)
        if body.range(of: Data("image_url".utf8)) != nil {
            send(url: url, type: "text/event-stream", body: """
            data: {"model":"fixture-model","choices":[{"delta":{"content":"yes"},"finish_reason":"stop"}]}

            data: {"choices":[],"usage":{"prompt_tokens":40,"completion_tokens":1}}

            data: [DONE]


            """)
            return
        }
        let warmup = String(decoding: body, as: UTF8.self).contains("Reply with OK.")
        let state = ProcessInfo.processInfo.environment["BAKEOFF_UI_TEST_RUNS"]
        Self.queue.async {
            let requestIndex = warmup ? 0 : Self.nextIndex(in: state)
            // The test stops this request while it's still in flight.
            guard requestIndex != 2 else { return }
            let delay: TimeInterval = requestIndex == 0 ? 0 : 0.18
            Self.queue.asyncAfter(deadline: .now() + delay) {
                if requestIndex == 4 {
                    self.send(url: url, status: 500, body: #"{"error":{"message":"Temporary fixture failure"}}"#)
                    return
                }
                self.send(url: url, type: "text/event-stream", body: """
                data: {"model":"fixture-model","choices":[{"delta":{"content":"Fixture answer with enough visible content for the scoring rules."},"finish_reason":"stop"}]}

                data: {"choices":[],"usage":{"prompt_tokens":20,"completion_tokens":14}}

                data: [DONE]


                """)
            }
        }
    }

    private static func readBody(_ stream: InputStream?) -> Data {
        guard let stream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4_096)
        while true {
            let count = stream.read(&buffer, maxLength: buffer.count)
            guard count > 0 else { return data }
            data.append(contentsOf: buffer.prefix(count))
        }
    }

    private static func nextIndex(in state: String?) -> Int {
        guard let state else { return 0 }
        let root = URL(filePath: state).deletingLastPathComponent()
        let file = root.appendingPathComponent(".fixture-requests")
        let old = (try? String(contentsOf: file, encoding: .utf8)).flatMap(Int.init) ?? 0
        let index = old + 1
        try? String(index).write(to: file, atomically: true, encoding: .utf8)
        return index
    }

    private func send(url: URL, status: Int = 200, type: String = "application/json", body: String) {
        guard !stopped.withLock({ $0 }) else { return }
        guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1",
                                             headerFields: ["Content-Type": type]) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}
#endif
