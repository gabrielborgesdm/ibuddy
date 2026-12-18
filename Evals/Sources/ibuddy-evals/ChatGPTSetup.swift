import AppKit
import Foundation
import IBuddyCore
import IBuddyProviders
import IBuddyServices

/// Signs in to ChatGPT in the default browser, and returns a provider that uses the user's plan.
///
/// The session lives in the login Keychain under `dev.ibuddy.evals`, so the next run signs in again only when
/// it has ended. Running an eval sends the scenarios' prompts to OpenAI, which is the point of the run, so
/// it counts as accepting what the app's welcome sheet says.
func makeChatGPTProvider(model requested: String?) async -> any LLMProvider {
    let (account, preferences) = makeEvalsChatGPTAccount()

    if await !account.currentState().isSignedIn {
        do {
            let attempt = try await account.beginSignIn()
            print("Opening your browser to sign in with ChatGPT…")
            NSWorkspace.shared.open(attempt.authorizeURL)
            guard let callback = await attempt.waitForCallback() else { fail("The sign-in didn't finish.", code: 2) }
            try await account.completeSignIn(callback: callback)
        } catch {
            fail("Signing in to ChatGPT failed: \(error)", code: 2)
        }
    }
    await account.acceptWelcome()
    await account.refreshModels(rejecting: nil)
    if let requested { await account.chooseModel(requested) }
    guard let slug = await account.chosenModelID() else { fail("ChatGPT offered no model.", code: 2) }
    print("Using ChatGPT's \(slug) through your plan. The scenarios' prompts are sent to OpenAI.")

    var http: any HTTPClient = URLSessionHTTPClient(
        session: URLSession(configuration: .ephemeral), logSink: DiscardingLogSink())
    if let path = ProcessInfo.processInfo.environment["IBUDDY_EVALS_TRACE"] {
        http = TracingHTTPClient(base: http, path: path)
    }
    let window = preferences.chatGPTContextWindow
    return ChatGPTProvider(
        http: http, tokens: account, model: { slug }, contextWindow: { window },
        modelRejected: { rejected in await account.refreshModels(rejecting: rejected) })
}

/// The evals' own ChatGPT account.
///
/// A Mac command-line tool can't use the data-protection Keychain without an app's entitlements, so the session
/// lives in the login Keychain under `dev.ibuddy.evals`, apart from the app's items. `--sign-out` ends it.
private func makeEvalsChatGPTAccount() -> (ChatGPTAccount, UserPreferences) {
    guard let defaults = UserDefaults(suiteName: "dev.ibuddy.evals") else {
        fail("Could not open the evals' preferences.", code: 2)
    }
    let preferences = UserPreferences(defaults: defaults)
    let account = ChatGPTAccount(
        http: URLSessionHTTPClient(session: URLSession(configuration: .ephemeral), logSink: DiscardingLogSink()),
        secrets: KeychainSecretStore(
            keychain: SystemKeychain(usesDataProtection: false), namespace: "openai.chatgpt",
            servicePrefix: "dev.ibuddy.evals"),
        preferences: preferences, makeReceiver: { LoopbackCallbackReceiver() })
    return (account, preferences)
}

/// Signs the evals out of ChatGPT: revokes the session with OpenAI and deletes it from the login Keychain.
func signOutOfChatGPT() async {
    let (account, _) = makeEvalsChatGPTAccount()
    await account.signOut()
    print("Signed out of ChatGPT. The evals' session is deleted.")
}

/// Writes each request's body and each streamed line of the answer to a file, never the headers (they hold the
/// token).
///
/// For finding out why a model did what it did: set `IBUDDY_EVALS_TRACE=<file>`.
private struct TracingHTTPClient: HTTPClient {
    let base: any HTTPClient
    let path: String

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try await base.send(request)
    }

    func lines(for request: URLRequest) async throws -> (HTTPURLResponse, AsyncThrowingStream<String, any Error>) {
        write(
            "REQUEST \(request.url?.path ?? "")\n\((String(bytes: request.httpBody ?? Data(), encoding: .utf8) ?? ""))\n"
        )
        let (response, stream) = try await base.lines(for: request)
        let path = path
        return (
            response,
            AsyncThrowingStream { continuation in
                let task = Task {
                    do {
                        for try await line in stream {
                            Self.append(line + "\n", to: path)
                            continuation.yield(line)
                        }
                        continuation.finish()
                    } catch { continuation.finish(throwing: error) }
                }
                continuation.onTermination = { _ in task.cancel() }
            }
        )
    }

    private func write(_ text: String) { Self.append(text, to: path) }

    /// Appends to the trace.
    ///
    /// A new trace is readable only by its owner: it holds whole prompts and tool results.
    private static func append(_ text: String, to path: String) {
        guard
            let handle = FileHandle(forWritingAtPath: path)
                ?? {
                    FileManager.default.createFile(atPath: path, contents: nil, attributes: [.posixPermissions: 0o600])
                    return FileHandle(forWritingAtPath: path)
                }()
        else { return }
        handle.seekToEndOfFile()
        handle.write(Data(text.utf8))
        try? handle.close()
    }
}
