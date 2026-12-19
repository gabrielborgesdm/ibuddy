#if DEBUG
    import Foundation
    import IBuddyCore
    import IBuddyServices
    import UIKit

    /// Saved conversations for the UI tests: a long one, one with a code block, one with a wide table, one with a
    /// photo and a PDF, one with ten photos, and one whose answer cites three web pages.
    ///
    /// Debug builds only, with `--seed-chat` and an in-memory store.
    enum ChatSeed {
        static let longTitle = "Long conversation"
        static let codeTitle = "Code sample"
        static let leaseTitle = "Lease"
        static let tableTitle = "Week plan"
        static let tenPhotosTitle = "Ten photos"
        static let sourcesTitle = "iOS 27.3"

        static func seed(_ stack: PersistenceStack) async throws {
            let store = stack.conversations
            try await seedLong(store)
            try await seedCode(store)
            try await seedTable(store)
            try await seedSources(store)
            if let files = stack.attachments {
                try await seedLease(store, files: files)
                try await seedTenPhotos(store, files: files)
            }
        }

        private static func seedLong(_ store: ConversationStore) async throws {
            let long = try await store.createConversation(title: longTitle)
            for number in 1...12 {
                _ = try await store.append(NewMessage(role: .user, content: "Question \(number)"), to: long.id)
                let paragraphs = (1...3).map {
                    "Paragraph \($0) of answer \(number). " + String(repeating: "More words here. ", count: 12)
                }
                _ = try await store.append(
                    NewMessage(
                        role: .assistant, content: paragraphs.joined(separator: "\n\n"),
                        providerID: ProviderID.appleOnDevice.rawValue),
                    to: long.id)
            }
            _ = try await store.append(NewMessage(role: .user, content: "Last question"), to: long.id)
            _ = try await store.append(
                NewMessage(
                    role: .assistant, content: "This is the latest answer.",
                    providerID: ProviderID.appleOnDevice.rawValue), to: long.id)
        }

        private static func seedCode(_ store: ConversationStore) async throws {
            let code = try await store.createConversation(title: codeTitle)
            _ = try await store.append(NewMessage(role: .user, content: "Show me a greeting in Swift"), to: code.id)
            let answer = try await store.append(
                NewMessage(
                    // swiftlint:disable:next no_print
                    role: .assistant, content: "Here you go:\n\n```swift\nfunc greet() {\n    print(\"hi\")\n}\n```",
                    providerID: ProviderID.chatGPT.rawValue),
                to: code.id)
            try await store.update(
                answer.id, with: MessageUpdate(modelID: "gpt-6-luna", modelDisplayName: "GPT-6 Luna"))
        }

        private static func seedTable(_ store: ConversationStore) async throws {
            let table = try await store.createConversation(title: tableTitle)
            _ = try await store.append(NewMessage(role: .user, content: "Plan my week"), to: table.id)
            _ = try await store.append(
                NewMessage(
                    role: .assistant,
                    content: """
                        | Day | Mon | Tue | Wed | Thu | Fri | Sat | Sun |
                        |-----|-----|-----|-----|-----|-----|-----|-----|
                        | Run | 5 km | — | 8 km | — | 5 km | 12 km | Rest |
                        """,
                    providerID: ProviderID.appleOnDevice.rawValue),
                to: table.id)
        }

        private static func seedLease(_ store: ConversationStore, files: any AttachmentStore) async throws {
            let lease = try await store.createConversation(title: leaseTitle)
            let photo = try await files.save(
                PreparedAttachment(
                    filename: "Photo 1", typeIdentifier: "public.png", kind: .image, data: png(), fileExtension: "png"),
                in: lease.id)
            let pdf = try await files.save(
                PreparedAttachment(
                    filename: "lease.pdf", typeIdentifier: "com.adobe.pdf", kind: .document,
                    data: Data("%PDF-1.4".utf8),
                    fileExtension: "pdf", extractedText: "Rent is due on the first.",
                    extraction: ExtractionSummary(characters: 25)),
                in: lease.id)
            _ = try await store.append(
                NewMessage(role: .user, content: "What does the lease say?", inputAttachments: [photo, pdf]),
                to: lease.id)
            _ = try await store.append(
                NewMessage(
                    role: .assistant, content: "Rent is due on the first of each month.",
                    providerID: ProviderID.appleOnDevice.rawValue),
                to: lease.id)
        }

        private static func seedTenPhotos(_ store: ConversationStore, files: any AttachmentStore) async throws {
            let conversation = try await store.createConversation(title: tenPhotosTitle)
            var photos: [InputAttachment] = []
            for number in 1...10 {
                photos.append(
                    try await files.save(
                        PreparedAttachment(
                            filename: "Photo \(number)", typeIdentifier: "public.png", kind: .image, data: png(),
                            fileExtension: "png"),
                        in: conversation.id))
            }
            _ = try await store.append(
                NewMessage(role: .user, content: "Which of these is sharpest?", inputAttachments: photos),
                to: conversation.id)
            _ = try await store.append(
                NewMessage(
                    role: .assistant, content: "Photo 4 is the sharpest.", providerID: ProviderID.chatGPT.rawValue),
                to: conversation.id)
        }

        /// A ChatGPT answer that searched the web and cites three pages, with a chip after each cited sentence.
        private static func seedSources(_ store: ConversationStore) async throws {
            let sources = [
                citation(
                    "https://www.apple.com/newsroom/2026/12/ios-27-3/",
                    "Apple expands Siri AI to be even more helpful with 27.3 software updates"),
                citation("https://support.apple.com/en-us/122868", "About iOS 27 Updates"),
                citation("https://www.macrumors.com/guide/ios-27-3/", "iOS 27.3: Everything We Know"),
            ]
            let first = "The latest version is **iOS 27.3**. ([apple.com](\(sources[0].url.absoluteString)))"
            let second =
                "It adds new Siri features and fixes for Mail. ([support.apple.com](\(sources[1].url.absoluteString)))"
                + " ([macrumors.com](\(sources[2].url.absoluteString)))"
            let conversation = try await store.createConversation(title: sourcesTitle)
            _ = try await store.append(
                NewMessage(role: .user, content: "What's new in the latest iOS?"), to: conversation.id)
            let answer = try await store.append(
                NewMessage(
                    role: .assistant, content: first + "\n\n" + second, providerID: ProviderID.chatGPT.rawValue),
                to: conversation.id)
            try await store.update(
                answer.id,
                with: MessageUpdate(
                    containsUntrusted: true, modelID: "gpt-6-luna", modelDisplayName: "GPT-6 Luna", sources: sources))
        }

        private static func citation(_ address: String, _ title: String) -> WebCitation {
            guard let url = URL(string: address), let citation = WebCitation(url: url, title: title) else {
                preconditionFailure("A seeded citation is a valid web address")
            }
            return citation
        }

        private static func png() -> Data {
            UIGraphicsImageRenderer(size: CGSize(width: 80, height: 60)).pngData { context in
                UIColor.systemTeal.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 80, height: 60))
            }
        }
    }
#endif
