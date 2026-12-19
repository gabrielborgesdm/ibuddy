import Foundation
import IBuddyTestSupport
import Testing

@testable import IBuddyServices

@Suite("Streaming HTTP client")
struct StreamingHTTPTests {
    private func request(_ url: String, token: String? = nil) throws -> URLRequest {
        var request = URLRequest(url: try #require(URL(string: url)))
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        return request
    }

    private func response(
        _ request: URLRequest, status: Int = 200, headers: [String: String] = [:]
    )
        -> HTTPURLResponse
    {
        HTTPURLResponse(
            url: request.url ?? URL(fileURLWithPath: "/"), statusCode: status, httpVersion: nil, headerFields: headers)
            ?? HTTPURLResponse()
    }

    @Test(.spec("security/redirect-doesn-t-carry-the-token"))
    func redirectToAnotherHostDoesNotCarryTheToken() async throws {
        let recorder = StubNetwork.Recorder()
        let session = StubNetwork.session(recorder: recorder) { request in
            (
                HTTPURLResponse(
                    url: try #require(request.url), statusCode: 302, httpVersion: nil,
                    headerFields: ["Location": "https://elsewhere.example.net/steal"]) ?? HTTPURLResponse(), Data()
            )
        }
        let client = URLSessionHTTPClient(session: session)

        let (response, _) = try await client.lines(
            for: try request("https://api.example.com/v1/responses", token: "secret"))
        let (_, sent) = try await client.send(try request("https://api.example.com/v1/models", token: "secret"))

        #expect(response.statusCode == 302, "The redirect is the result, not followed")
        #expect(sent.statusCode == 302)
        #expect(recorder.requests.allSatisfy { $0.url?.host == "api.example.com" }, "No request reached the other host")
    }

    @Test("a form post that is redirected to another host is not sent again")
    func redirectedFormBodyIsNotResent() async throws {
        let recorder = StubNetwork.Recorder()
        let session = StubNetwork.session(recorder: recorder) { request in
            let status = request.url?.host == "auth.example.com" ? 307 : 200
            return (
                HTTPURLResponse(
                    url: try #require(request.url), statusCode: status, httpVersion: nil,
                    headerFields: ["Location": "https://elsewhere.example.net/token"]) ?? HTTPURLResponse(), Data()
            )
        }
        let client = URLSessionHTTPClient(session: session)
        var post = try request("https://auth.example.com/oauth/token")
        post.httpMethod = "POST"
        post.httpBody = Data("grant_type=refresh_token&refresh_token=refresh-secret".utf8)

        let (_, response) = try await client.send(post)

        #expect(response.statusCode == 307, "The redirect is the result, not followed")
        #expect(
            recorder.requests.allSatisfy { $0.url?.host == "auth.example.com" }, "Nothing reached the other host")
    }

    @Test("a redirect on the same host keeps working, and one without credentials may go anywhere")
    func harmlessRedirectsAreFollowed() async throws {
        let recorder = StubNetwork.Recorder()
        let session = StubNetwork.session(recorder: recorder) { request in
            if request.url?.path == "/start" {
                return (
                    HTTPURLResponse(
                        url: try #require(request.url), statusCode: 302, httpVersion: nil,
                        headerFields: ["Location": "https://other.example.net/end"]) ?? HTTPURLResponse(), Data()
                )
            }
            return (
                HTTPURLResponse(url: try #require(request.url), statusCode: 200, httpVersion: nil, headerFields: nil)
                    ?? HTTPURLResponse(), Data("done".utf8)
            )
        }
        let client = URLSessionHTTPClient(session: session)

        let (data, response) = try await client.send(try request("https://api.example.com/start"))

        #expect(response.statusCode == 200)
        #expect((String(bytes: data, encoding: .utf8) ?? "") == "done")
        #expect(recorder.requests.map { $0.url?.host } == ["api.example.com", "other.example.net"])
    }

    @Test("lines arrive whole even when the body is split anywhere, and blank lines are kept")
    func chunkedLines() async throws {
        let client = URLSessionHTTPClient(
            session: StubNetwork.session(chunked: { request in
                let head =
                    HTTPURLResponse(
                        url: try #require(request.url), statusCode: 200, httpVersion: nil, headerFields: nil)
                    ?? HTTPURLResponse()
                return (
                    head,
                    [Data("event: a\r\nda".utf8), Data("ta: {\"x\":1}\r\n".utf8), Data("\r\n".utf8), Data("last".utf8)]
                )
            }))

        let (response, stream) = try await client.lines(for: try request("https://api.example.com/v1/responses"))
        var lines: [String] = []
        for try await line in stream { lines.append(line) }

        #expect(response.statusCode == 200)
        #expect(lines == ["event: a", "data: {\"x\":1}", "", "last"])
    }

    @Test("an error body is kept up to 64 KB")
    func errorBodyIsCapped() async throws {
        let big = String(repeating: "x", count: 200_000) + "\n"
        let client = URLSessionHTTPClient(
            session: StubNetwork.session(chunked: { request in
                let head =
                    HTTPURLResponse(
                        url: try #require(request.url), statusCode: 500, httpVersion: nil, headerFields: nil)
                    ?? HTTPURLResponse()
                return (head, [Data("{\"error\":1}\n".utf8), Data(big.utf8)])
            }))

        let (response, stream) = try await client.lines(for: try request("https://api.example.com/v1/responses"))
        var total = 0
        var first: String?
        for try await line in stream {
            first = first ?? line
            total += line.utf8.count
        }

        #expect(response.statusCode == 500)
        #expect(first == "{\"error\":1}")
        #expect(total <= StubLimits.errorBody)
    }

    @Test("cancelling the consumer cancels the request")
    func cancellationCancelsTheRequest() async throws {
        let recorder = StubNetwork.Recorder()
        let chunks = (0..<2_000).map { Data("line \($0)\n".utf8) }
        let client = URLSessionHTTPClient(
            session: StubNetwork.session(
                recorder: recorder,
                chunked: { request in
                    let head =
                        HTTPURLResponse(
                            url: try #require(request.url), statusCode: 200, httpVersion: nil, headerFields: nil)
                        ?? HTTPURLResponse()
                    return (head, chunks)
                }))

        let (_, stream) = try await client.lines(for: try request("https://api.example.com/v1/responses"))
        let consumer = Task {
            for try await _ in stream {}
        }
        try await Task.sleep(for: .milliseconds(50))
        consumer.cancel()
        _ = try? await consumer.value

        for _ in 0..<200 where recorder.cancelledCount == 0 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(recorder.cancelledCount == 1)
    }
}

private enum StubLimits {
    static let errorBody = 64 * 1024
}
