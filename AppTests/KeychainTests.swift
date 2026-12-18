import Foundation
import IBuddyServices
import Testing

/// Runs against the real Keychain, in the Simulator or on a device.
///
/// The package tests use `InMemoryKeychain`.
@Suite("SystemKeychain")
struct KeychainTests {
    @Test("stores, replaces and removes a secret")
    func roundTrip() throws {
        let keychain = SystemKeychain()
        let service = "dev.ibuddy.tests.\(UUID().uuidString)"
        defer { try? keychain.write(nil, service: service, account: "key") }

        #expect(try keychain.read(service: service, account: "key") == nil)
        try keychain.write(Data("first".utf8), service: service, account: "key")
        #expect(try keychain.read(service: service, account: "key") == Data("first".utf8))
        try keychain.write(Data("second".utf8), service: service, account: "key")
        #expect(try keychain.read(service: service, account: "key") == Data("second".utf8))
        try keychain.write(nil, service: service, account: "key")
        #expect(try keychain.read(service: service, account: "key") == nil)
    }
}
