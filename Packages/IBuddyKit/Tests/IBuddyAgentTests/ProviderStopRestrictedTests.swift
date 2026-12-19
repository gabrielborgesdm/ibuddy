import Foundation
import IBuddyCore
import IBuddyPluginSDK
import IBuddyProviders
import IBuddyServices
import IBuddyTestSupport
import Synchronization
import Testing

@testable import IBuddyAgent

extension ProviderStopTests {
    // MARK: Restricted data

    @Test("resuming a cloud provider over restricted content is refused")
    func resumingACloudProviderOverRestrictedContentIsRefused() async throws {
        let rig = try await rig(
            tools: [restrictedTool()], cloud: [.toolCall(name: "secret", arguments: .object([:])), .text("never")],
            local: [.text("never")])

        _ = try await rig.send("read the secret")
        let cloudRequests = rig.cloud.requests.count
        let refused = try await rig.resume(with: "cloud")

        #expect(refused.outcome?.stop?.reason == .dataMustStayOnDevice)
        #expect(rig.cloud.requests.count == cloudRequests, "Nothing more went to the cloud")
        let leaked = rig.cloud.requests.flatMap(\.messages).contains { $0.content.contains(secret) }
        #expect(!leaked)
    }

    @Test(.spec("model-routing/later-turns-stay-on-device-after-the-user-chooses-it"))
    func laterTurnsStayOnDevice() async throws {
        let rig = try await rig(
            tools: [restrictedTool()], cloud: [.toolCall(name: "secret", arguments: .object([:])), .text("never")],
            local: [.text("Here it is."), .text("Anything else?")])

        _ = try await rig.send("read the secret")
        _ = try await rig.resume(with: "local")
        let conversation = try await rig.store.conversation(rig.conversationID)
        #expect(conversation?.staysOnDevice == true, "Answering restricted data on-device marks the conversation")

        let cloudRequests = rig.cloud.requests.count
        let next = try await rig.send("thanks")

        #expect(next.text == "Anything else?")
        #expect(next.outcome?.stop == nil, "No warning again")
        #expect(rig.cloud.requests.count == cloudRequests, "Nothing is sent to the cloud")
        #expect(next.providerChanges == ["local"])
    }

    @Test(.spec("model-routing/a-new-conversation-uses-the-default-provider-again"))
    func aNewConversationUsesTheDefaultProviderAgain() async throws {
        let rig = try await rig(
            tools: [restrictedTool()],
            cloud: [.toolCall(name: "secret", arguments: .object([:])), .text("From the cloud.")],
            local: [.text("Here it is.")])
        _ = try await rig.send("read the secret")
        _ = try await rig.resume(with: "local")

        let fresh = try await rig.store.createConversation()
        let events = try await rig.send("hello", in: fresh.id)

        #expect(events.text == "From the cloud.", "Messages in the new conversation go to the default provider")
        #expect(try await rig.store.conversation(fresh.id)?.staysOnDevice == false)
    }

    @Test(.spec("model-routing/sending-without-choosing-asks-again"))
    func sendingWithoutChoosingAsksAgain() async throws {
        let rig = try await rig(
            tools: [restrictedTool()], cloud: [.toolCall(name: "secret", arguments: .object([:])), .text("never")],
            local: [.text("never")])
        _ = try await rig.send("read the secret")
        let cloudRequests = rig.cloud.requests.count

        let again = try await rig.send("hello?")

        #expect(again.outcome?.stop?.reason == .dataMustStayOnDevice, "The same warning, offering the device")
        #expect(again.outcome?.stop?.offer?.id == "local")
        #expect(rig.cloud.requests.count == cloudRequests, "Nothing is sent to OpenAI")
        #expect(
            try await rig.store.conversation(rig.conversationID)?.staysOnDevice == false, "Not choosing doesn't mark it"
        )
    }

    @Test(.spec("model-routing/restricted-tool-result-in-the-switching-mode"))
    func switchingModeKeepsLaterTurnsOnDevice() async throws {
        let rig = try await rig(
            tools: [restrictedTool()], cloud: [.toolCall(name: "secret", arguments: .object([:])), .text("never")],
            local: [.text("Answer from the device."), .text("Still on the device.")], mode: .fallbackChain)

        let first = try await rig.send("read the secret")
        #expect(first.text == "Answer from the device.")
        #expect(first.providerChanges == ["cloud", "local"])
        #expect(try await rig.store.conversation(rig.conversationID)?.staysOnDevice == true, "The move marks it")

        let cloudRequests = rig.cloud.requests.count
        let later = try await rig.send("thanks")

        #expect(later.text == "Still on the device.")
        #expect(rig.cloud.requests.count == cloudRequests, "Later turns never reach the cloud")
    }
}
