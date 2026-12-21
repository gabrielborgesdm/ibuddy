import IBuddyTestSupport
import Testing

@testable import IBuddyCore

@Suite("Core localization")
struct LocalizationTests {
    @Test("a Core catalog string resolves instead of returning its key")
    func catalogStringResolves() {
        let text = localized("provider.error.cancelled")
        #expect(text == "Stopped.")
    }
}

@Suite("Unavailable reasons")
struct UnavailableReasonMessageTests {
    @Test(.spec("providers/every-unavailable-reason-has-a-message"))
    func everyReasonHasAMessage() {
        for reason in UnavailableReason.allCases {
            #expect(
                reason.userMessage.isEmpty == false && reason.userMessage != reason.userMessageKey,
                "\(reason) resolves to a localized message")
        }
        #expect(UnavailableReason.allCases.count >= 8)
    }
}

@Suite("Image stop messages")
struct ImageStopMessageTests {
    @Test("the image stop texts resolve, with plural forms for the limit")
    func texts() {
        #expect(StopMessage.cannotReadImages("Apple Intelligence") == "Apple Intelligence can't see images.")
        #expect(StopMessage.noModelCanReadImages == "No model can see images right now.")
        #expect(
            StopMessage.declined(withImages: false)
                == "The on-device model declined this. Apple's safety filter blocks some requests.")
        #expect(
            StopMessage.declined(withImages: true).hasSuffix("A new chat starts without the photo.")
                && StopMessage.declined(withImages: true).hasPrefix(StopMessage.declined(withImages: false).dropLast()))
        #expect(StopMessage.tooManyImages("GPT-5", limit: 1) == "GPT-5 can take up to 1 image in one message.")
        #expect(StopMessage.tooManyImages("GPT-5", limit: 3) == "GPT-5 can take up to 3 images in one message.")
        #expect(StopMessage.modelNotOffered("ChatGPT").contains("top of this conversation"))
        #expect(UnavailableReason.modelNotOffered.userMessage == "No longer offered")
    }
}

@Suite("Attachment titles")
struct AttachmentTitleTests {
    @Test("a title names the first file and counts the rest, and photos are pluralised")
    func titles() {
        #expect(AttachmentTitle.document("lease.pdf", others: 0) == "lease.pdf")
        #expect(AttachmentTitle.document("lease.pdf", others: 2) == "lease.pdf and 2 more")
        #expect(AttachmentTitle.photos(1) == "Photo")
        #expect(AttachmentTitle.photos(3) == "3 photos")
    }
}

@Suite("Short unavailable reasons")
struct ShortReasonTests {
    @Test("every reason has a few words for a menu row, and they are the ones the spec uses")
    func shortMessages() {
        for reason in UnavailableReason.allCases {
            #expect(!reason.shortMessage.hasPrefix("provider.unavailable.short."), "\(reason) resolves")
        }
        #expect(UnavailableReason.signedOut.shortMessage == "Signed out")
        #expect(UnavailableReason.usageLimitReached.shortMessage == "Plan limit reached")
        #expect(UnavailableReason.turnedOffByUser.shortMessage == "Turned off")
        #expect(UnavailableReason.modelNotOffered.shortMessage == "No longer offered")
    }
}
