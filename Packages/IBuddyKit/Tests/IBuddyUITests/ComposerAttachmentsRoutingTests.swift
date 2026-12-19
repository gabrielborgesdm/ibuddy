import CoreGraphics
import Foundation
import IBuddyAgent
import IBuddyCore
import IBuddyServices
import IBuddyTestSupport
import ImageIO
import SwiftUI
import Synchronization
import Testing
import UniformTypeIdentifiers

@testable import IBuddyDesignSystem
@testable import IBuddyUI

extension ComposerAttachmentsModelTests {
    // MARK: What the routing says

    @Test(.spec("chat-attachments/composer-warns-before-sending"))
    func composerWarnsBeforeSending() async throws {
        let rig = try await rig()
        defer { try? FileManager.default.removeItem(at: rig.directory) }

        rig.composer.add(imageData: Data([1]), from: .library)

        let notice = try #require(rig.composer.notice)
        #expect(notice.message == "Apple Intelligence can't see images.")
        #expect(notice.actionTitle == "Switch to GPT-5", "A switch to a model that can is offered")
        #expect(rig.composer.sendBlockedHint == nil, "Send stays enabled")
        #expect(rig.composer.sendHint == "Apple Intelligence can't see images. Sending will stop.")
    }

    /// What VoiceOver gets from the composer when the model can't take the images: one notice, its action and dismiss,
    /// and a send hint that says why.
    ///
    /// The notice is announced once per `id`, so the id has to stay put while nothing about the draft's images or the
    /// model changes. The UI test checks the controls can be reached and are 44 points.
    @Test(.spec("design-system/composer-notice-with-voiceover"))
    func composerNoticeWithVoiceOver() async throws {
        let offered = try await rig()
        defer { try? FileManager.default.removeItem(at: offered.directory) }
        offered.composer.add(imageData: Data([1]), from: .library)
        #expect(await settled(offered.composer))

        let content = shown(offered.composer)
        let notice = try #require(content.notice)
        #expect(notice.actionTitle == "Switch to GPT-5", "The notice has an action")
        #expect(
            Composer.sendHint(isStreaming: false, attachments: content)
                == "Apple Intelligence can't see images. Sending will stop.",
            "Send is enabled and its hint says sending will stop")

        await offered.picker.refresh()
        #expect(shown(offered.composer).notice?.id == notice.id, "Reading the model again doesn't announce it again")

        content.onNoticeDismiss()
        #expect(shown(offered.composer).notice == nil, "The dismiss control works")

        let blocked = try await rig(statuses: [
            providerStatus(.appleOnDevice, "Apple Intelligence", onDevice: true),
            providerStatus(.chatGPT, "ChatGPT", onDevice: false, vision: true, .unavailable(.signedOut)),
        ])
        defer { try? FileManager.default.removeItem(at: blocked.directory) }
        blocked.composer.add(imageData: Data([1]), from: .library)
        #expect(await settled(blocked.composer))
        #expect(
            Composer.sendHint(isStreaming: false, attachments: shown(blocked.composer)) == "Remove the images to send",
            "With no model that can, the hint says why Send is unavailable")
    }

    @Test(.spec("chat-attachments/a-dismissed-notice-stays-dismissed-until-the-draft-changes"))
    func dismissedNoticeStaysDismissed() async throws {
        let rig = try await rig()
        defer { try? FileManager.default.removeItem(at: rig.directory) }
        rig.composer.add(imageData: Data([1]), from: .library)
        #expect(rig.composer.notice != nil)

        rig.composer.dismissNotice()
        #expect(rig.composer.notice == nil)

        rig.composer.add(imageData: Data([2]), from: .library)
        #expect(rig.composer.notice != nil, "Adding an image brings it back")
        rig.composer.dismissNotice()
        #expect(rig.composer.notice == nil)

        rig.composer.remove(try #require(rig.composer.drafts.last?.id))
        #expect(rig.composer.notice != nil, "Removing one does too")
        rig.composer.dismissNotice()

        try await rig.stack.conversations.setModel(
            ModelChoice(providerID: ProviderID.chatGPT.rawValue, modelID: "gpt-5"), for: rig.conversationID)
        rig.routing.set(
            snapshot(
                model: ModelChoice(providerID: ProviderID.chatGPT.rawValue, modelID: "gpt-5"),
                statuses: [
                    providerStatus(.appleOnDevice, "Apple Intelligence", onDevice: true),
                    providerStatus(.chatGPT, "ChatGPT", onDevice: false, vision: true, maxImages: 0),
                ]))
        await rig.picker.refresh()
        #expect(rig.composer.notice != nil, "A change of the conversation's model brings it back")
    }

    @Test(.spec("chat-attachments/no-model-can-read-images"))
    func noModelCanReadImages() async throws {
        let rig = try await rig(statuses: [
            providerStatus(.appleOnDevice, "Apple Intelligence", onDevice: true),
            providerStatus(.chatGPT, "ChatGPT", onDevice: false, vision: true, .unavailable(.signedOut)),
        ])
        defer { try? FileManager.default.removeItem(at: rig.directory) }

        rig.composer.add(imageData: Data([1]), from: .library)

        #expect(rig.composer.notice?.message == "No model can see images right now. Remove the images to send.")
        #expect(rig.composer.sendBlockedHint == "Remove the images to send")
    }

    @Test(.spec("chat-attachments/too-many-images-for-the-on-device-model"))
    func tooManyImagesForTheOnDeviceModel() async throws {
        let rig = try await rig(statuses: [
            providerStatus(.appleOnDevice, "Apple Intelligence", onDevice: true, vision: true, maxImages: 2),
            providerStatus(.chatGPT, "ChatGPT", onDevice: false, vision: true),
        ])
        defer { try? FileManager.default.removeItem(at: rig.directory) }
        for number in 0..<5 { rig.composer.add(imageData: Data([UInt8(number)]), from: .library) }

        let notice = try #require(rig.composer.notice)
        #expect(notice.message == "Apple Intelligence takes up to 2 images. Remove 3, or switch to GPT-5.")
        #expect(notice.actionTitle == "Switch to GPT-5")
    }

    @Test(.spec("chat-attachments/no-model-can-take-that-many-images"))
    func noModelCanTakeThatManyImages() async throws {
        let rig = try await rig(statuses: [
            providerStatus(.appleOnDevice, "Apple Intelligence", onDevice: true, vision: true, maxImages: 2),
            providerStatus(.chatGPT, "ChatGPT", onDevice: false, vision: true, maxImages: 2),
        ])
        defer { try? FileManager.default.removeItem(at: rig.directory) }
        for number in 0..<5 { rig.composer.add(imageData: Data([UInt8(number)]), from: .library) }

        #expect(rig.composer.notice?.message == "Apple Intelligence takes up to 2 images. Remove 3 to send.")
        #expect(rig.composer.sendBlockedHint == "Remove 3 images to send")
    }

    @Test("the composer's image notice doesn't read the typed text")
    func limitDoesNotChangeWhileTyping() async throws {
        let rig = try await rig(statuses: [
            providerStatus(.appleOnDevice, "Apple Intelligence", onDevice: true, vision: true, maxImages: 2),
            providerStatus(.chatGPT, "ChatGPT", onDevice: false, vision: true),
        ])
        defer { try? FileManager.default.removeItem(at: rig.directory) }
        for number in 0..<3 { rig.composer.add(imageData: Data([UInt8(number)]), from: .library) }
        let before = rig.composer.notice?.message

        // The composer's model takes no text at all: nothing typed can change what it says.
        let chat = ChatModel(conversationID: rig.conversationID, runner: PreviewTurnRunner(), attachments: rig.composer)
        for text in ["h", "he", "hel", String(repeating: "long ", count: 200)] { chat.draft = text }

        #expect(rig.composer.notice?.message == before)
        #expect(before?.contains("takes up to 2 images") == true)
    }

    @Test(.spec("chat-attachments/notice-in-a-conversation-that-stays-on-device"))
    func noticeInAConversationThatStaysOnDevice() async throws {
        let rig = try await rig(staysOnDevice: true)
        defer { try? FileManager.default.removeItem(at: rig.directory) }

        rig.composer.add(imageData: Data([1]), from: .library)

        let notice = try #require(rig.composer.notice)
        #expect(notice.message == "Apple Intelligence can't see images.")
        #expect(notice.actionTitle == nil, "No cloud model is offered")
        #expect(rig.composer.sendBlockedHint == "Remove the images to send")
    }

    @Test(.spec("chat-attachments/attachments-for-chatgpt"))
    func attachmentsForChatGPT() async throws {
        let rig = try await rig(model: ModelChoice(providerID: ProviderID.chatGPT.rawValue, modelID: "gpt-5"))
        defer { try? FileManager.default.removeItem(at: rig.directory) }
        let pdf = try file("lease.pdf", in: rig.directory.appending(path: "in"))
        rig.composer.add(files: [pdf])
        #expect(rig.composer.destinationNote == "Sent to ChatGPT (OpenAI)")
    }

    @Test(.spec("chat-attachments/attachments-on-device"))
    func attachmentsOnDevice() async throws {
        let rig = try await rig()
        defer { try? FileManager.default.removeItem(at: rig.directory) }
        let pdf = try file("lease.pdf", in: rig.directory.appending(path: "in"))
        rig.composer.add(files: [pdf])
        #expect(rig.composer.destinationNote == nil)
    }

    @Test(.spec("chat-attachments/images-that-routing-will-move-to-chatgpt"))
    func imagesThatRoutingWillMove() async throws {
        let rig = try await rig(mode: .fallbackChain)
        defer { try? FileManager.default.removeItem(at: rig.directory) }

        rig.composer.add(imageData: Data([1]), from: .library)

        #expect(rig.composer.destinationNote == "Sent to ChatGPT (OpenAI)")
        #expect(rig.composer.notice?.message == "GPT-5 will answer this message.")
        #expect(rig.composer.sendBlockedHint == nil && rig.composer.sendHint == nil)
    }

    @Test(.spec("chat-attachments/switching-from-the-notice-says-what-moves-to-openai"))
    func switchingFromTheNoticeAsksFirst() async throws {
        let rig = try await rig()
        defer { try? FileManager.default.removeItem(at: rig.directory) }
        rig.composer.add(imageData: Data([1]), from: .library)

        rig.composer.performNoticeAction()

        let proposal = try #require(rig.composer.pendingSwitch)
        #expect(proposal.needsConfirmation, "An on-device conversation moving to OpenAI asks first")
        #expect(proposal.choice.modelID == "gpt-5")
        #expect(try await rig.stack.conversations.conversation(rig.conversationID)?.model == nil, "Nothing moved yet")

        rig.composer.confirmSwitch()
        #expect(await eventually { rig.picker.current.modelID == "gpt-5" })
        #expect(try await rig.stack.conversations.conversation(rig.conversationID)?.model?.modelID == "gpt-5")
    }

    @Test("switching between cloud models, or to on-device, needs no confirmation")
    func noConfirmationBetweenCloudModels() async throws {
        let cloud = ModelChoice(providerID: ProviderID.chatGPT.rawValue, modelID: "gpt-5")
        let rig = try await rig(model: cloud)
        defer { try? FileManager.default.removeItem(at: rig.directory) }

        rig.composer.proposeSwitch(to: ModelChoice(providerID: ProviderID.chatGPT.rawValue, modelID: "gpt-6"))
        rig.composer.proposeSwitch(to: Self.device)

        #expect(rig.composer.pendingSwitch == nil)
    }

    @Test("a draft with an attachment still being prepared is not sent")
    func unfinishedDraftIsNotSent() async throws {
        let rig = try await rig(preparer: FakePreparer(.waits))
        defer { try? FileManager.default.removeItem(at: rig.directory) }
        let runner = PreviewTurnRunner()
        let chat = ChatModel(conversationID: rig.conversationID, runner: runner, attachments: rig.composer)
        let pdf = try file("lease.pdf", in: rig.directory.appending(path: "in"))
        rig.composer.add(files: [pdf])

        chat.send()
        #expect(runner.inputs.isEmpty && chat.items.isEmpty)

        rig.preparer.release()
        #expect(await settled(rig.composer))
        chat.send()
        #expect(runner.inputs.count == 1, "An attachment alone is a message")
        #expect(runner.inputs.first?.attachments.first?.filename == "lease.pdf")
        #expect(rig.composer.drafts.isEmpty, "The draft is empty afterwards")
    }
}
