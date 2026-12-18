import Foundation
import IBuddyCore
import IBuddyPluginSDK
import IBuddyTestSupport
import Testing

@testable import IBuddyServices

@Suite("Secrets, storage and HTTP")
struct SecretsAndStorageTests {
    @Test(.spec("security/secret-never-logged"))
    func secretNeverLogged() async throws {
        let keychain = InMemoryKeychain()
        let log = CapturingLogSink()
        let store = KeychainSecretStore(keychain: keychain, namespace: "ibuddy.openai", logSink: log)

        try await store.setSecret("sk-live-0123456789", forKey: "apiKey")
        let read = try await store.secret(forKey: "apiKey")

        #expect(read == "sk-live-0123456789")
        #expect(!log.messages.isEmpty, "Logging is on, so the check below means something")
        #expect(!log.contains("sk-live-0123456789"))
    }

    @Test(.spec("security/plugins-can-t-read-each-other-s-secrets"))
    func pluginsCannotReadEachOthersSecrets() async throws {
        let keychain = InMemoryKeychain()
        let notes = KeychainSecretStore(keychain: keychain, namespace: "ibuddy.notes")
        let mail = KeychainSecretStore(keychain: keychain, namespace: "ibuddy.mail")

        try await notes.setSecret("notes-token", forKey: "token")

        #expect(try await mail.secret(forKey: "token") == nil)
        #expect(try await notes.secret(forKey: "token") == "notes-token")
    }

    @Test("removing a secret deletes it")
    func removingASecret() async throws {
        let keychain = InMemoryKeychain()
        let store = KeychainSecretStore(keychain: keychain, namespace: "p")
        try await store.setSecret("v", forKey: "k")
        try await store.setSecret(nil, forKey: "k")
        #expect(try await store.secret(forKey: "k") == nil)
        #expect(keychain.storedStrings.isEmpty)
    }

    @Test(.spec("security/auth-headers-are-redacted-in-logs"))
    func authHeadersAreRedactedInLogs() async throws {
        let log = CapturingLogSink()
        let recorder = StubNetwork.Recorder()
        let client = URLSessionHTTPClient(session: StubNetwork.session(recorder: recorder), logSink: log)
        var request = URLRequest(url: try #require(URL(string: "https://api.example.com/v1/chat?key=query-secret")))
        request.setValue("Bearer sk-secret-token", forHTTPHeaderField: "Authorization")
        request.setValue("api-key-value", forHTTPHeaderField: "x-api-key")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (_, response) = try await client.send(request)

        #expect(response.statusCode == 200)
        #expect(recorder.requests.first?.value(forHTTPHeaderField: "Authorization") == "Bearer sk-secret-token")
        #expect(log.contains("Authorization"))
        #expect(log.contains("<redacted>"))
        for secret in ["sk-secret-token", "api-key-value", "query-secret"] {
            #expect(!log.contains(secret), "\(secret) must not be logged")
        }
        #expect(log.contains("application/json"), "Harmless headers are still logged")
    }

    @Test(.spec("plugin-sdk/storage-isolation"))
    func storageIsolation() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "storage-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = AppGroupPluginStorage(directory: directory, pluginID: "ibuddy.first")
        let second = AppGroupPluginStorage(directory: directory, pluginID: "ibuddy.second")

        try await first.set(Data("one".utf8), forKey: "setting")
        try await second.set(Data("two".utf8), forKey: "setting")

        #expect(try await first.data(forKey: "setting") == Data("one".utf8))
        #expect(try await second.data(forKey: "setting") == Data("two".utf8))
    }

    @Test("storage survives being recreated, and a value can be removed")
    func storagePersistsAndRemoves() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "storage-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        try await AppGroupPluginStorage(directory: directory, pluginID: "p").set(Data("v".utf8), forKey: "a/b c")
        let reopened = AppGroupPluginStorage(directory: directory, pluginID: "p")
        #expect(try await reopened.data(forKey: "a/b c") == Data("v".utf8))
        try await reopened.set(nil, forKey: "a/b c")
        #expect(try await reopened.data(forKey: "a/b c") == nil)
        try await reopened.set(nil, forKey: "never-stored")
    }
}
