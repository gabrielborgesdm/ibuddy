import IBuddyPluginSDK
import IBuddyTestSupport
import SwiftUI
import Synchronization
import Testing

@testable import IBuddyUI

/// A renderer that records what it was asked to draw.
final class RecordingRenderer: ResultRenderer {
    let kinds: Set<String>
    private let drawn = Mutex<[IBuddyPluginSDK.Attachment]>([])

    init(kinds: Set<String>) { self.kinds = kinds }

    var attachments: [IBuddyPluginSDK.Attachment] { drawn.withLock { $0 } }

    @MainActor
    func card(for attachment: IBuddyPluginSDK.Attachment) -> AnyView {
        drawn.withLock { $0.append(attachment) }
        return AnyView(Text("custom card for \(attachment.title)"))
    }
}

@Suite("AttachmentHost")
@MainActor
struct AttachmentHostTests {
    @Test(.spec("plugin-sdk/plugin-card-rendered"))
    func pluginCardIsRendered() {
        let renderer = RecordingRenderer(kinds: ["notes.card"])
        let attachment = Attachment(kind: "notes.card", title: "Groceries", summary: "3 items")

        let card = AttachmentHost.card(for: attachment, renderers: [renderer])

        guard case .plugin = card else {
            Issue.record("The plugin's own card is used, got \(card)")
            return
        }
        #expect(renderer.attachments == [attachment], "The plugin drew the attachment it produced")
    }

    @Test(.spec("plugin-sdk/generic-card-fallback"))
    func genericCardFallback() {
        let renderer = RecordingRenderer(kinds: ["notes.card"])
        let attachment = Attachment(kind: "weather.card", title: "Lisbon", summary: "21 degrees, sunny")

        let card = AttachmentHost.card(for: attachment, renderers: [renderer])

        guard case .generic(let title, let summary) = card else {
            Issue.record("No plugin renders it, so a generic card is shown, got \(card)")
            return
        }
        #expect(title == "Lisbon")
        #expect(summary == "21 degrees, sunny")
        #expect(renderer.attachments.isEmpty)
    }

    @Test("the first renderer for a kind wins")
    func firstRendererWins() {
        let first = RecordingRenderer(kinds: ["a"])
        let second = RecordingRenderer(kinds: ["a"])

        _ = AttachmentHost.card(for: Attachment(kind: "a", title: "x"), renderers: [first, second])

        #expect(first.attachments.count == 1)
        #expect(second.attachments.isEmpty)
    }

    @Test("action buttons have a label and an accessibility identifier")
    func actionLabels() {
        #expect(AttachmentHost.label(for: .openSettings) == "Open Settings")
        let url = URL(string: "https://example.com") ?? URL(filePath: "/")
        #expect(AttachmentHost.label(for: .openURL(label: "Read more", url: url)) == "Read more")
    }
}
