import Foundation
import IBuddyTestSupport
import Network
import SwiftUI
import Synchronization
import Testing

@testable import IBuddyDesignSystem

/// A server on this machine that counts the connections made to it.
///
/// Any way of loading an image, whatever session it uses, ends up here when the image's address points at it.
final class ConnectionCounter: Sendable {
    private let connections = Mutex(0)
    private let listener: NWListener
    private let boundPort = Mutex<UInt16>(0)

    var connectionCount: Int { connections.withLock { $0 } }
    var port: UInt16 { boundPort.withLock { $0 } }

    private init() throws {
        listener = try NWListener(using: .tcp, on: .any)
    }

    static func start() async throws -> ConnectionCounter {
        let server = try ConnectionCounter()
        server.listener.newConnectionHandler = { [server] connection in
            server.connections.withLock { $0 += 1 }
            connection.cancel()
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            let finished = Mutex(false)
            server.listener.stateUpdateHandler = { [server] state in
                switch state {
                case .ready:
                    server.boundPort.withLock { $0 = server.listener.port?.rawValue ?? 0 }
                    if !finished.withLock({
                        let was = $0
                        $0 = true
                        return was
                    }) {
                        continuation.resume()
                    }
                case .failed(let error):
                    if !finished.withLock({
                        let was = $0
                        $0 = true
                        return was
                    }) {
                        continuation.resume(throwing: error)
                    }
                default: break
                }
            }
            server.listener.start(queue: .global())
        }
        return server
    }

    func stop() { listener.cancel() }

    func url(_ path: String) -> String { "http://127.0.0.1:\(port)/\(path)" }
}

@Suite("Remote content", .serialized)
@MainActor
struct RemoteImageTests {
    @Test(.spec("security/remote-image-in-an-answer-is-not-loaded"))
    func remoteImageIsNotLoaded() async throws {
        let server = try await ConnectionCounter.start()
        defer { server.stop() }
        let answer = """
            Here is a fox: ![a red fox](\(server.url("fox.png?q=secret")))

            ![](\(server.url("block.png")))

            And [a link](\(server.url("page"))).
            """

        let rendered = RenderedView(MarkdownText(answer))
        try await Task.sleep(for: .seconds(1))

        #expect(server.connectionCount == 0, "The server was contacted \(server.connectionCount) time(s)")
        #expect(MarkdownPreparation.prepare(answer, isStreaming: false).contains("a red fox"), "The alt text is shown")
        withExtendedLifetime(rendered) {}
    }

    @Test("the counting server notices a request")
    func theServerWorks() async throws {
        let server = try await ConnectionCounter.start()
        defer { server.stop() }
        let url = try #require(URL(string: server.url("x.png")))

        _ = try? await URLSession(configuration: .ephemeral).data(from: url)

        #expect(server.connectionCount >= 1)
    }
}
