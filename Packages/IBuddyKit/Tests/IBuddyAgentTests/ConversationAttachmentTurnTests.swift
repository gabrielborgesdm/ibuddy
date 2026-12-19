import Foundation
import IBuddyCore
import IBuddyPluginSDK
import IBuddyProviders
import IBuddyServices
import IBuddyTestSupport
import Synchronization
import Testing

@testable import IBuddyAgent

// MARK: Attachments saved with the turn

extension ConversationModelTests {

    @Test("a turn with an image and a PDF round-trips through the store, and both reach the model")
    func attachmentsRoundTrip() async throws {
        let rig = try await rig(
            cloud: [.text("It is a cat.")], defaultChoice: ModelChoice(providerID: "cloud", modelID: "gpt-a"))
        let photo = rig.files.addImage("Photo 1")
        let pdf = rig.files.addDocument("lease.pdf", text: "Rent is due.")

        let events = try await rig.send("look", attachments: [photo, pdf])

        #expect(events.text == "It is a cat.")
        let saved = try await rig.store.messages(in: rig.conversationID)
        let user = try #require(saved.first { $0.role == .user })
        #expect(user.inputAttachments == [photo, pdf])
        #expect(user.containsUntrusted, "A message with attachments counts as untrusted")
        let sent = try #require(rig.cloud.requests.first?.messages.last { $0.role == .user })
        #expect(sent.partsImages.count == 1 && sent.partsText.contains("Rent is due."))
    }

    @Test("Retry and a stop's offer both send the attachments again")
    func retryAndOfferResendAttachments() async throws {
        let rig = try await rig(
            cloud: [.failure(.network), .text("It is a cat."), .text("It is a dog.")], local: [.text("never")],
            defaultChoice: ModelChoice(providerID: "cloud", modelID: "gpt-a"))
        let photo = rig.files.addImage("Photo 1")

        let stopped = try await rig.send("what is this?", attachments: [photo])
        let retried = try await rig.resume(with: try #require(stopped.outcome?.stop?.providerID))

        #expect(retried.text == "It is a cat.")
        #expect(
            rig.cloud.requests.last?.messages.last { $0.role == .user }?.partsImages.count == 1, "Retry sends the image"
        )

        // The conversation moves to the on-device model, which can't see images, and a new photo stops with an offer.
        try await rig.store.setModel(ModelChoice(providerID: "local"), for: rig.conversationID)
        let again = try await rig.send("and this?", attachments: [rig.files.addImage("Photo 2")])
        let offer = try #require(again.outcome?.stop?.offer, "The stop offers the cloud model")
        let answered = try await rig.resume(with: offer.id)

        #expect(answered.text == "It is a dog.")
        let sentAgain = try #require(rig.cloud.requests.last?.messages.last { $0.role == .user })
        #expect(sentAgain.partsImages.count == 1 && sentAgain.partsText.contains("and this?"), "The offer sends it")
        #expect(rig.local.requests.isEmpty, "Nothing was sent to the model that can't see images")
        let history = try await rig.store.messages(in: rig.conversationID).filter { $0.role == .user }
        #expect(history.map(\.inputAttachments.count) == [1, 1])
    }

    @Test("an answer's model survives reloading")
    func answerModelSurvivesReload() async throws {
        let rig = try await rig(
            cloud: [.text("Hi.")],
            defaultChoice: ModelChoice(providerID: "cloud", modelID: "gpt-a", displayName: "GPT A"))

        _ = try await rig.send("hello")

        let answer = try #require(try await rig.store.messages(in: rig.conversationID).last { $0.role == .assistant })
        #expect(answer.modelID == "gpt-a" && answer.modelDisplayName == "GPT A")
    }

    @Test("a message with only attachments titles its conversation after them")
    func attachmentOnlyTitle() async throws {
        let rig = try await rig(cloud: [.text("Ok.")], defaultChoice: ModelChoice(providerID: "cloud"))
        let pdf = rig.files.addDocument("lease.pdf", text: "Rent.")
        let other = rig.files.addDocument("notes.txt", text: "Notes.")
        let third = rig.files.addDocument("more.txt", text: "More.")

        _ = try await rig.send("", attachments: [pdf, other, third])

        #expect(try await rig.store.conversation(rig.conversationID)?.title == "lease.pdf and 2 more")
    }

    @Test(.spec("chat/title-from-an-attachment-only-message"))
    func titleFromAnAttachmentOnlyMessage() async throws {
        let rig = try await rig(cloud: [.text("Ok.")], defaultChoice: ModelChoice(providerID: "cloud"))

        _ = try await rig.send("", attachments: [rig.files.addDocument("lease.pdf", text: "Rent.")])

        #expect(try await rig.store.conversation(rig.conversationID)?.title == "lease.pdf")
    }

    @Test(.spec("chat/title-from-photos-only"))
    func photosOnlyTitle() async throws {
        let rig = try await rig(cloud: [.text("Ok."), .text("Ok.")], defaultChoice: ModelChoice(providerID: "cloud"))
        _ = try await rig.send("", attachments: [rig.files.addImage("Photo 1"), rig.files.addImage("Photo 2")])
        #expect(try await rig.store.conversation(rig.conversationID)?.title == "2 photos")

        let one = try await rig.store.createConversation()
        _ = try await rig.runner.run(
            TurnInput(conversationID: one.id, text: "", attachments: [rig.files.addImage("Photo 1")])
        ).collectAll()
        #expect(try await rig.store.conversation(one.id)?.title == "Photo")
    }

    @Test("a message with text is titled by its text, whatever it carries")
    func textTitleWins() async throws {
        let rig = try await rig(cloud: [.text("Ok.")], defaultChoice: ModelChoice(providerID: "cloud"))
        _ = try await rig.send("Summarize this", attachments: [rig.files.addDocument("lease.pdf", text: "x")])
        #expect(try await rig.store.conversation(rig.conversationID)?.title == "Summarize this")
    }
}
