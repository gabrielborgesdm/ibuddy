public import Foundation
internal import Synchronization

/// Fake networking: a `URLSession` whose requests are recorded and answered by a closure, never sent.
public enum StubNetwork {
    /// What answers a request.
    public typealias Handler = @Sendable (URLRequest) throws -> (HTTPURLResponse, Data)

    /// Keeps the requests a stub session received.
    public final class Recorder: Sendable {
        private let storage = Mutex<[URLRequest]>([])

        /// Creates an empty recorder.
        public init() {}

        /// Every request received, in order.
        public var requests: [URLRequest] { storage.withLock { $0 } }

        fileprivate func record(_ request: URLRequest) { storage.withLock { $0.append(request) } }
    }

    fileprivate struct Entry: Sendable {
        let recorder: Recorder
        let handler: Handler
    }

    private static let registry = Mutex<[String: Entry]>([:])
    fileprivate static let tokenHeader = "X-Stub-Network-Token"

    /// A session that answers every request with `handler` and records it in `recorder`.
    public static func session(
        recorder: Recorder = Recorder(),
        handler: @escaping Handler = { request in
            (
                HTTPURLResponse(
                    url: request.url ?? URL(fileURLWithPath: "/"), statusCode: 200, httpVersion: nil,
                    headerFields: nil) ?? HTTPURLResponse(),
                Data()
            )
        }
    ) -> URLSession {
        let token = UUID().uuidString
        registry.withLock { $0[token] = Entry(recorder: recorder, handler: handler) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        configuration.httpAdditionalHeaders = [tokenHeader: token]
        return URLSession(configuration: configuration)
    }

    fileprivate static func entry(for request: URLRequest) -> Entry? {
        guard let token = request.value(forHTTPHeaderField: tokenHeader) else { return nil }
        return registry.withLock { $0[token] }
    }
}

private final class StubURLProtocol: URLProtocol {
    override static func canInit(with _: URLRequest) -> Bool { true }

    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let entry = StubNetwork.entry(for: request) else {
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }
        var recorded = request
        recorded.setValue(nil, forHTTPHeaderField: StubNetwork.tokenHeader)
        entry.recorder.record(recorded)
        do {
            let (response, data) = try entry.handler(recorded)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}
