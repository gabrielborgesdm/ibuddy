import Foundation
import IBuddyCore
import IBuddyTestSupport
import Network
import Testing

@testable import IBuddyServices

// The raw test connections to the listener never complete in the Simulator, so each test runs out of time. The
// receiver works on the iPhone (the M1 sign-in spike), and these tests run on the Mac.
@Suite(
    "Loopback callback receiver",
    .disabled(if: isSimulator, "The Simulator's loopback doesn't answer the test's connections"))
struct LoopbackCallbackReceiverTests {
    /// Sends one raw HTTP request to the receiver and returns the first line of its answer, or `nil` if
    /// the connection was refused.
    private func send(_ requestLine: String, toPort port: UInt16) async -> String? {
        guard let endpointPort = NWEndpoint.Port(rawValue: port) else { return nil }
        let connection = NWConnection(host: "127.0.0.1", port: endpointPort, using: .tcp)
        let queue = DispatchQueue(label: "test.client")
        return await withCheckedContinuation { continuation in
            let once = Once(continuation)
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    connection.send(
                        content: Data("\(requestLine)\r\nHost: 127.0.0.1\r\n\r\n".utf8),
                        completion: .contentProcessed { _ in })
                    connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { data, _, _, _ in
                        let head = data.map { (String(bytes: $0, encoding: .utf8) ?? "") }?.components(
                            separatedBy: "\r\n"
                        )
                        .first
                        connection.cancel()
                        once.resume(head)
                    }
                case .failed, .cancelled:
                    once.resume(nil)
                case .waiting:
                    connection.cancel()
                    once.resume(nil)
                default:
                    break
                }
            }
            connection.start(queue: queue)
        }
    }

    private func port(of url: URL) throws -> UInt16 {
        UInt16(try #require(url.port))
    }

    @Test(.spec("security/stray-request-doesn-t-end-the-sign-in"))
    func strayRequestDoesNotEndTheSignIn() async throws {
        let receiver = LoopbackCallbackReceiver()
        let redirect = try await receiver.start(state: "the-state")
        let port = try port(of: redirect)
        let waiting = Task { await receiver.waitForCallback() }

        let wrongPath = await send("GET /elsewhere?state=the-state HTTP/1.1", toPort: port)
        let wrongState = await send("GET /auth/callback?state=other&code=evil HTTP/1.1", toPort: port)
        let wrongMethod = await send("POST /auth/callback?state=the-state HTTP/1.1", toPort: port)
        let noState = await send("GET /auth/callback?code=evil HTTP/1.1", toPort: port)

        #expect(wrongPath?.contains("404") == true)
        #expect(wrongState?.contains("404") == true)
        #expect(wrongMethod?.contains("404") == true)
        #expect(noState?.contains("404") == true)

        let real = await send("GET /auth/callback?state=the-state&code=real&iss=x HTTP/1.1", toPort: port)
        let callback = await waiting.value

        #expect(real?.contains("200") == true, "The real callback gets the reply page")
        let components = try #require(callback.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) })
        #expect(components.path == "/auth/callback")
        #expect(
            components.queryItems?.first { $0.name == "code" }?.value == "real", "Only the real callback is passed on")
    }

    @Test("the receiver listens on the loopback address only, and nothing is accepted after the match")
    func stopsAfterTheMatch() async throws {
        let receiver = LoopbackCallbackReceiver()
        let redirect = try await receiver.start(state: "s")
        #expect(redirect.host == "127.0.0.1")
        let port = try port(of: redirect)
        _ = await send("GET /auth/callback?state=s&code=first HTTP/1.1", toPort: port)
        let first = await receiver.waitForCallback()
        #expect(first != nil)

        let second = await send("GET /auth/callback?state=s&code=second HTTP/1.1", toPort: port)

        #expect(second == nil || second?.contains("200") == false, "The listener is closed")
        #expect(await receiver.waitForCallback() == first, "The first callback is the only one")
    }

    /// Connects, sends nothing, and returns whether the receiver closed the connection within `seconds`.
    private func closesIdleConnection(onPort port: UInt16, within seconds: Double) async -> Bool {
        guard let endpointPort = NWEndpoint.Port(rawValue: port) else { return false }
        let connection = NWConnection(host: "127.0.0.1", port: endpointPort, using: .tcp)
        let queue = DispatchQueue(label: "test.idle")
        let closed = await withCheckedContinuation { continuation in
            let once = Once(continuation)
            connection.stateUpdateHandler = { state in
                if case .ready = state {
                    connection.receive(minimumIncompleteLength: 1, maximumLength: 16) { _, _, isComplete, error in
                        once.resume(isComplete || error != nil ? "closed" : "data")
                    }
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + seconds) { once.resume(nil) }
        }
        connection.cancel()
        return closed == "closed"
    }

    @Test("a connection that sends no request is closed after the read timeout")
    func idleConnectionIsClosed() async throws {
        let receiver = LoopbackCallbackReceiver(readTimeout: 0.2)
        let port = try port(of: try await receiver.start(state: "s"))

        #expect(await closesIdleConnection(onPort: port, within: 3), "The idle client loses its socket")
        await receiver.stop()
    }

    @Test("stopping and timing out end the wait with nothing")
    func stoppingAndTimeout() async throws {
        let stopped = LoopbackCallbackReceiver()
        _ = try await stopped.start(state: "s")
        let waiting = Task { await stopped.waitForCallback() }
        try await Task.sleep(for: .milliseconds(50))
        await stopped.stop()
        #expect(await waiting.value == nil)

        let timedOut = LoopbackCallbackReceiver(timeout: 0.1)
        _ = try await timedOut.start(state: "s")
        #expect(await timedOut.waitForCallback() == nil)
    }
}

private final class Once: @unchecked Sendable {
    // SAFETY: `lock` guards `continuation`.
    private let lock = NSLock()
    private var continuation: CheckedContinuation<String?, Never>?
    init(_ continuation: CheckedContinuation<String?, Never>) { self.continuation = continuation }
    func resume(_ value: String?) {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume(returning: value)
    }
}
