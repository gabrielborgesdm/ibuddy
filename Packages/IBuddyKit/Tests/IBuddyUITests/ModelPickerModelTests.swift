import Foundation
import IBuddyAgent
import IBuddyCore
import IBuddyServices
import IBuddyTestSupport
import Testing

@testable import IBuddyUI

@Suite("ModelPickerModel")
@MainActor
struct ModelPickerModelTests {
    static let device = ModelChoice(providerID: ProviderID.appleOnDevice.rawValue)
    static let gpt5 = ModelChoice(providerID: ProviderID.chatGPT.rawValue, modelID: "gpt-5", displayName: "GPT-5")

    private func picker(
        model: ModelChoice, statuses: [ProviderStatus], models: [RemoteModel] = PreviewChatGPTAccount.defaultModels,
        staysOnDevice: Bool = false, signedIn: Bool = true
    ) async throws -> PickerFixture {
        let stack = try PersistenceStack(storeURL: nil)
        let conversation = try await stack.conversations.createConversation()
        let routing = FakeRouting(
            snapshot(model: model, statuses: statuses, staysOnDevice: staysOnDevice), store: stack.conversations)
        let account = PreviewChatGPTAccount(
            state: signedIn ? .signedIn(email: "a@b.c") : .signedOut(endedBecause: nil), models: models)
        let picker = ModelPickerModel(
            conversationID: conversation.id, routing: routing, store: stack.conversations, account: account)
        await picker.refresh()
        return PickerFixture(picker: picker, stack: stack, conversationID: conversation.id, account: account)
    }

    private struct PickerFixture {
        let picker: ModelPickerModel
        let stack: PersistenceStack
        let conversationID: UUID
        let account: PreviewChatGPTAccount
    }

    private let both = [
        providerStatus(.appleOnDevice, "Apple Intelligence", onDevice: true),
        providerStatus(.chatGPT, "ChatGPT", onDevice: false, vision: true),
    ]

    private func rows(_ picker: ModelPickerModel) -> [ModelPickerModel.Row] {
        let menu = picker.menu
        return [menu.onDevice].compactMap { $0 } + menu.chatGPT + menu.more
    }

    @Test(.spec("chat/the-title-names-the-on-device-model"))
    func titleNamesTheOnDeviceModel() async throws {
        let result = try await picker(model: Self.device, statuses: both)
        #expect(result.picker.title == "Apple Intelligence")
        #expect(result.picker.subtitle == "On this iPhone")
    }

    @Test("a ChatGPT model is named by its display name, with where it runs")
    func titleNamesTheChatGPTModel() async throws {
        let model = ModelChoice(providerID: ProviderID.chatGPT.rawValue, modelID: "gpt-6-luna")
        let result = try await picker(model: model, statuses: both)
        #expect(result.picker.title == "GPT-6 Luna")
        #expect(result.picker.subtitle == "ChatGPT · OpenAI")
    }

    @Test(.spec("chat/menu-says-what-moving-to-the-cloud-sends"))
    func menuSaysWhatMovingToTheCloudSends() async throws {
        let onDevice = try await picker(model: Self.device, statuses: both)
        #expect(
            onDevice.picker.menu.chatGPTFooter
                == "Earlier messages and attachments in this conversation will be sent to OpenAI.")
        let onCloud = try await picker(model: Self.gpt5, statuses: both)
        #expect(onCloud.picker.menu.chatGPTFooter == nil)
    }

    @Test(.spec("chat/switch-this-conversation-to-chatgpt"))
    func switchThisConversationToChatGPT() async throws {
        let result = try await picker(model: Self.device, statuses: both)
        let luna = try #require(rows(result.picker).first { $0.id == "gpt-6-luna" })
        #expect(result.picker.movesToCloud(luna.choice))

        await result.picker.select(luna.choice)

        #expect(result.picker.title == "GPT-6 Luna")
        #expect(
            try await result.stack.conversations.conversation(result.conversationID)?.model?.modelID == "gpt-6-luna")
        let selected = rows(result.picker).filter(\.isSelected)
        #expect(selected.map(\.id) == ["gpt-6-luna"], "One row has the checkmark")
    }

    @Test(.spec("chat/unavailable-models-are-explained"))
    func unavailableModelsAreExplained() async throws {
        let signedOut = [
            providerStatus(.appleOnDevice, "Apple Intelligence", onDevice: true),
            providerStatus(.chatGPT, "ChatGPT", onDevice: false, vision: true, .unavailable(.signedOut)),
        ]
        let result = try await picker(model: Self.device, statuses: signedOut, signedIn: false)

        for row in result.picker.menu.chatGPT {
            #expect(row.markText == "Signed out" && !row.isEnabled, "\(row.title) is listed and disabled")
        }
        #expect(result.picker.menu.onDevice?.isEnabled == true)
    }

    @Test(.spec("chat/the-title-shows-a-problem-before-sending"))
    func subtitleShowsAProblem() async throws {
        let signedOut = [
            providerStatus(.appleOnDevice, "Apple Intelligence", onDevice: true),
            providerStatus(.chatGPT, "ChatGPT", onDevice: false, vision: true, .unavailable(.signedOut)),
        ]
        let result = try await picker(model: Self.gpt5, statuses: signedOut, signedIn: false)
        #expect(result.picker.subtitle == "Signed out")

        let limited = [
            providerStatus(.appleOnDevice, "Apple Intelligence", onDevice: true),
            providerStatus(.chatGPT, "ChatGPT", onDevice: false, vision: true, .unavailable(.usageLimitReached)),
        ]
        #expect(try await picker(model: Self.gpt5, statuses: limited).picker.subtitle == "Plan limit reached")
    }

    @Test(.spec("chat/a-row-shows-its-most-important-mark"))
    func aRowShowsItsMostImportantMark() async throws {
        let signedOut = [
            providerStatus(.appleOnDevice, "Apple Intelligence", onDevice: true),
            providerStatus(.chatGPT, "ChatGPT", onDevice: false, vision: true, .unavailable(.signedOut)),
        ]
        let result = try await picker(model: Self.device, statuses: signedOut, signedIn: false)
        result.picker.draftImageCount = 3

        for row in result.picker.menu.chatGPT { #expect(row.mark == .unavailable("Signed out")) }
        let device = try #require(result.picker.menu.onDevice)
        #expect(device.mark == .cannotSeeImages && device.isEnabled, "Available but blind: marked, and still chosen")
    }

    @Test(.spec("chat/models-that-can-t-see-the-attached-images-are-marked"))
    func modelsThatCannotSeeAreMarked() async throws {
        let result = try await picker(model: Self.device, statuses: both)
        result.picker.draftImageCount = 1
        #expect(result.picker.menu.onDevice?.markText == "Can't see images")
        #expect(result.picker.menu.chatGPT.allSatisfy { $0.mark == nil })
    }

    @Test(.spec("chat/models-that-can-t-take-that-many-images-are-marked"))
    func modelsThatCannotTakeThatManyAreMarked() async throws {
        let seeing = [
            providerStatus(.appleOnDevice, "Apple Intelligence", onDevice: true, vision: true, maxImages: 3),
            providerStatus(.chatGPT, "ChatGPT", onDevice: false, vision: true),
        ]
        let result = try await picker(model: Self.device, statuses: seeing)
        result.picker.draftImageCount = 5
        #expect(result.picker.menu.onDevice?.markText == "Up to 3 images")
        #expect(result.picker.menu.onDevice?.isEnabled == true)

        let noRoom = [
            providerStatus(.appleOnDevice, "Apple Intelligence", onDevice: true, vision: true, maxImages: 0),
            providerStatus(.chatGPT, "ChatGPT", onDevice: false, vision: true),
        ]
        let none = try await picker(model: Self.device, statuses: noRoom)
        none.picker.draftImageCount = 1
        #expect(none.picker.menu.onDevice?.markText == "No room for images")
    }

    @Test(.spec("chat/picker-in-a-conversation-that-stays-on-device"))
    func pickerInAConversationThatStaysOnDevice() async throws {
        let result = try await picker(model: Self.device, statuses: both, staysOnDevice: true)

        for row in result.picker.menu.chatGPT {
            #expect(row.markText == "Stays on this iPhone" && !row.isEnabled)
        }
        #expect(result.picker.menu.chatGPTFooter == nil, "Nothing is said about sending to OpenAI")
        #expect(result.picker.menu.onDevice?.isSelected == true)
    }

    @Test(.spec("chat/chosen-model-no-longer-offered"))
    func chosenModelNoLongerOffered() async throws {
        let gone = ModelChoice(
            providerID: ProviderID.chatGPT.rawValue, modelID: "gpt-retired", displayName: "GPT Retired")
        let result = try await picker(model: gone, statuses: both)

        #expect(result.picker.title == "GPT Retired", "The title keeps the model's name")
        #expect(result.picker.subtitle == "No longer offered")
        let first = try #require(result.picker.menu.chatGPT.first)
        #expect(first.title == "GPT Retired" && first.isSelected && !first.isEnabled)
        #expect(first.markText == "No longer offered", "It keeps its checkmark, above the account's models")
        #expect(result.picker.menu.chatGPT.dropFirst().allSatisfy { $0.isEnabled })
    }

    @Test(.spec("chatgpt-sign-in/a-conversation-keeps-a-model-openai-rejects"))
    func titleShowsAModelOpenAIRejects() async throws {
        let luna = ModelChoice(
            providerID: ProviderID.chatGPT.rawValue, modelID: "gpt-6-luna", displayName: "GPT-6 Luna")
        let result = try await picker(model: luna, statuses: both)
        #expect(result.picker.subtitle != "No longer offered")

        // A turn with it stops: OpenAI rejects the model, which is still in the cached list.
        await result.account.refreshModels(rejecting: "gpt-6-luna")
        await result.picker.refresh()

        #expect(result.picker.current.modelID == "gpt-6-luna", "The conversation's model is not changed")
        #expect(result.picker.title == "GPT-6 Luna")
        #expect(result.picker.subtitle == "No longer offered", "Its title says it is no longer offered")
        let stop = ProviderStop(providerID: .chatGPT, providerName: "ChatGPT", reason: .modelNotOffered)
        #expect(stop.message.contains("at the top of this conversation"), "The warning points to the title menu")
        #expect(!stop.message.contains("Settings"))
    }

    @Test(.spec("chat/a-new-conversation-keeps-the-default-it-started-with"))
    func aNewConversationKeepsItsDefault() async throws {
        let result = try await picker(model: Self.device, statuses: both)
        #expect(try await result.stack.conversations.conversation(result.conversationID)?.model == nil)
        #expect(result.picker.title == "Apple Intelligence", "It shows the current default until the first send")
        // The first message saves the default it started with.
        _ = try await result.stack.conversations.saveModelIfMissing(Self.device, for: result.conversationID)

        // The default in Settings becomes ChatGPT.
        let routing = FakeRouting(snapshot(model: Self.gpt5, statuses: both), store: result.stack.conversations)
        let reopened = ModelPickerModel(
            conversationID: result.conversationID, routing: routing, store: result.stack.conversations)
        await reopened.refresh()
        #expect(reopened.title == "Apple Intelligence", "The conversation keeps the on-device model")

        let later = try await result.stack.conversations.createConversation()
        let fresh = ModelPickerModel(conversationID: later.id, routing: routing, store: result.stack.conversations)
        await fresh.refresh()
        #expect(fresh.title == "GPT-5", "A conversation started afterwards uses ChatGPT")
    }

    /// The bug the person found on the iPhone: signing in from Settings while a conversation was open left its menu
    /// saying "Signed out" until a new conversation was started.
    @Test("a sign-in made while the conversation is open shows in its menu without reopening it")
    func menuFollowsASignIn() async throws {
        let signedOut = [
            providerStatus(.appleOnDevice, "Apple Intelligence", onDevice: true),
            providerStatus(.chatGPT, "ChatGPT", onDevice: false, vision: true, .unavailable(.signedOut)),
        ]
        let stack = try PersistenceStack(storeURL: nil)
        let conversation = try await stack.conversations.createConversation()
        let routing = FakeRouting(snapshot(model: Self.device, statuses: signedOut), store: stack.conversations)
        let account = PreviewChatGPTAccount(state: .signedOut(endedBecause: nil), models: [])
        let picker = ModelPickerModel(
            conversationID: conversation.id, routing: routing, store: stack.conversations, account: account)
        let following = Task { await picker.follow() }
        defer { following.cancel() }
        #expect(await eventually { picker.menu.chatGPT.first?.mark == .unavailable("Signed out") })

        // Settings signs in: the account reads its models, then says it is signed in.
        routing.set(snapshot(model: Self.device, statuses: both))
        await account.set(models: PreviewChatGPTAccount.defaultModels)
        await account.set(state: .signedIn(email: "a@b.c"))

        #expect(await eventually { picker.menu.chatGPT.map(\.id) == ["gpt-6-luna", "gpt-5.6-luna"] })
        #expect(picker.menu.chatGPT.allSatisfy { $0.isEnabled }, "Each ChatGPT model can be chosen")
    }

    @Test("beyond five ChatGPT models, the rest go in a submenu")
    func moreModelsGoInASubmenu() async throws {
        let many = (1...7).map { RemoteModel(id: "gpt-\($0)", displayName: "GPT \($0)") }
        let result = try await picker(model: Self.device, statuses: both, models: many)
        #expect(result.picker.menu.chatGPT.count == 5 && result.picker.menu.more.count == 2)
    }

    @Test("the unavailable reason wins over everything else")
    func unavailableWinsOverImages() async throws {
        let limited = [
            providerStatus(.appleOnDevice, "Apple Intelligence", onDevice: true),
            providerStatus(.chatGPT, "ChatGPT", onDevice: false, vision: false, .unavailable(.usageLimitReached)),
        ]
        let result = try await picker(model: Self.gpt5, statuses: limited)
        result.picker.draftImageCount = 4
        let row = try #require(result.picker.menu.chatGPT.first)
        #expect(row.mark == .unavailable("Plan limit reached"))
    }
}
