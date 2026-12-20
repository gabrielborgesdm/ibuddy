import SwiftUI

#Preview("Conversation") {
    VStack(spacing: Spacing.m) {
        MessageBubble(author: .user, text: "What's on my reminders for tomorrow?")
        MessageBubble(author: .assistant) {
            StreamingText("You have **two** reminders:\n\n- Buy milk\n- Call the bank", isStreaming: false)
        }
        MessageBubble(author: .assistant) { StreamingText("", isStreaming: true) }
        Composer(text: .constant("Remind me to…"), isStreaming: false, onSend: {}, onStop: {})
    }
    .padding(Spacing.l)
}

#Preview("Cards") {
    VStack(spacing: Spacing.m) {
        IBCard(title: "Reminders", systemImage: "checklist") {
            IBListRow(title: "Buy milk", subtitle: "Groceries", trailing: "Tomorrow, 9:00", systemImage: "circle")
            IBListRow(title: "Call the bank", subtitle: "Reminders", trailing: "Friday")
        }
        ConfirmationCard(
            summary: "Add the reminder \u{201C}Buy milk\u{201D} to Reminders?", allowsAlwaysAllow: true,
            onApprove: { _ in }, onDeny: {})
        EmptyState(title: "No conversations yet", message: "Ask IBuddy anything.", systemImage: "clock")
    }
    .padding(Spacing.l)
}

#Preview("Confirmation: delete") {
    ConfirmationCard(
        summary: "Delete \u{201C}Dentist\u{201D} on Friday, December 25, 2026 at 3:00 PM from the Home calendar?",
        asksBecauseOfUntrustedContent: true, allowsAlwaysAllow: false, isDestructive: true,
        onApprove: { _ in }, onDeny: {}
    )
    .padding(Spacing.l)
}

#Preview("Confirmation: delete, largest text") {
    ScrollView {
        ConfirmationCard(
            summary: "Delete \u{201C}Dentist\u{201D} on Friday, December 25, 2026 at 3:00 PM from the Home calendar? "
                + "Only this one of a repeating event is deleted.",
            asksBecauseOfUntrustedContent: true, allowsAlwaysAllow: false, isDestructive: true,
            onApprove: { _ in }, onDeny: {}
        )
        .padding(Spacing.l)
    }
    .dynamicTypeSize(.accessibility3)
    .preferredColorScheme(.dark)
}

#Preview("Section header") {
    IBCard(title: "Next week", systemImage: "calendar") {
        IBCardSectionHeader("Mon, Dec 22")
        IBListRow(title: "Dentist", subtitle: "Home", trailing: "3:00 – 4:00 PM")
        IBCardSectionHeader("Wed, Dec 24")
        IBListRow(title: "Offsite", subtitle: "Work", trailing: "All day")
    }
    .padding(Spacing.l)
}

#Preview("Section header: largest text, dark") {
    IBCard(title: "Next week", systemImage: "calendar") {
        IBCardSectionHeader("Mon, Dec 22")
        IBListRow(title: "Dentist", subtitle: "Home", trailing: "3:00 – 4:00 PM")
    }
    .padding(Spacing.l)
    .dynamicTypeSize(.accessibility3)
    .preferredColorScheme(.dark)
}

#Preview("Markdown") {
    MarkdownText("## Title\n\n- one\n- two\n\n```swift\nlet x = 1\n```\n\n![a fox](https://example.com/fox.png)")
        .padding(Spacing.l)
}

#Preview("Composer: dictation") {
    VStack(spacing: Spacing.m) {
        Composer(
            text: .constant(""), isStreaming: false,
            dictation: ComposerDictation(state: .idle, languageName: "English (United States)", languageCode: "EN"),
            onSend: {}, onStop: {})
        Composer(
            text: .constant(""), isStreaming: false,
            dictation: ComposerDictation(
                state: .listening(.init(leading: "Call Ana", provisional: " and tell her"), level: 0.6),
                languageName: "English (United States)", languageCode: "EN"),
            onSend: {}, onStop: {})
        Composer(
            text: .constant(""), isStreaming: false,
            dictation: ComposerDictation(
                state: .listening(.init(), level: 0), languageName: "Portuguese (Brazil)", languageCode: "PT"),
            onSend: {}, onStop: {})
        Composer(
            text: .constant(""), isStreaming: false,
            dictation: ComposerDictation(
                state: .preparing(progress: 0.4), languageName: "Arabic (Saudi Arabia)", languageCode: "AR"),
            onSend: {}, onStop: {})
    }
    .padding(Spacing.l)
}

#Preview("Composer: notices") {
    VStack(spacing: Spacing.m) {
        ForEach(
            [
                ComposerDictation.Notice.microphoneDenied, .speechDenied, .offline, .downloadFailed, .stopped, .failed,
            ], id: \.self
        ) { notice in
            Composer(
                text: .constant("Remind me to"), isStreaming: false,
                dictation: ComposerDictation(
                    state: .idle, notice: notice, languageName: "English (United States)", languageCode: "EN"),
                onSend: {}, onStop: {})
        }
    }
    .padding(Spacing.l)
}

private let previewMarkdown = """
    ## Plan

    Here is **bold**, `inline code`, a [link](https://example.com) and a list:

    1. First
    2. Second
       - nested

    > A block quote.

    ```swift
    func greet(name: String) -> String {
        return "Hello, \\(name)! This line is long enough that it scrolls sideways instead of wrapping."
    }
    ```

    | Name | Q1 | Q2 | Q3 | Q4 | Q5 | Q6 | Q7 |
    |---|---|---|---|---|---|---|---|
    | Rent | 1200 | 1200 | 1200 | 1200 | 1300 | 1300 | 1300 |
    """

#Preview("Answer: finished, light") {
    ScrollView {
        AnswerLayout(
            isStreaming: false,
            actions: AnswerActionsContent(modelLabel: "On this iPhone", shareText: "Plan", onCopy: {}),
            showsActionRow: true
        ) { MarkdownText(previewMarkdown) }
        .padding(Spacing.l)
    }
}

#Preview("Answer: finished, dark, largest text") {
    ScrollView {
        AnswerLayout(
            isStreaming: false,
            actions: AnswerActionsContent(modelLabel: "GPT-5.6 Luna", shareText: "Plan", onCopy: {}),
            showsActionRow: true
        ) { MarkdownText(previewMarkdown) }
        .padding(Spacing.l)
    }
    .preferredColorScheme(.dark)
    .dynamicTypeSize(.accessibility3)
}

#Preview("Answer: streaming, stopped, thinking, tool status") {
    VStack(alignment: .leading, spacing: Spacing.l) {
        ThinkingIndicator()
        ToolStatusLine("Checking Reminders…")
        ToolStatusLine("Waiting for your confirmation")
        AnswerLayout(isStreaming: true) { MarkdownText("Let me check\n\n```swift\nlet x = 1", isStreaming: true) }
        AnswerLayout(
            isStreaming: false,
            actions: AnswerActionsContent(modelLabel: "On this iPhone", shareText: "Part", onCopy: {}),
            showsActionRow: true
        ) { MarkdownText("Partial answer that was stopped.") }
    }
    .padding(Spacing.l)
}

#Preview("Jump to latest") {
    VStack(spacing: Spacing.l) {
        JumpToLatestButton {}
        JumpToLatestButton {}.environment(\.ibForceOpaqueSurfaces, true)
    }
    .padding(Spacing.xl)
}

private var previewItems: [AttachmentItem] {
    [
        AttachmentItem(name: "Photo 1", kind: .image),
        AttachmentItem(
            name: "lease-agreement-final-version-2.pdf", kind: .document, typeLabel: "PDF", sizeText: "2.3 MB"),
        AttachmentItem(name: "scan.pdf", kind: .document, typeLabel: "PDF", state: .preparing(progress: 0.4)),
        AttachmentItem(name: "broken.pdf", kind: .document, typeLabel: "PDF", state: .failed),
        AttachmentItem(name: "blank.pdf", kind: .document, typeLabel: "PDF", state: .noText),
        AttachmentItem(name: "Photo 2", kind: .image, state: .preparing(progress: nil)),
        AttachmentItem(name: "Photo 3", kind: .image, state: .failed),
        AttachmentItem(name: "Photo 4", kind: .image, state: .missing),
    ]
}

#Preview("Attachment tray") {
    VStack(alignment: .leading, spacing: Spacing.l) {
        AttachmentTray(items: previewItems, destinationNote: "Sent to ChatGPT (OpenAI)", onRemove: { _ in })
        AttachmentTray(items: [], onRemove: { _ in })
    }
    .padding(Spacing.l)
}

#Preview("Attachment tray, largest text") {
    AttachmentTray(items: previewItems, destinationNote: "Sent to ChatGPT (OpenAI)", onRemove: { _ in })
        .padding(Spacing.l)
        .dynamicTypeSize(.accessibility3)
}

#Preview("Sent message with attachments") {
    VStack(spacing: Spacing.l) {
        UserMessage(text: "What's in this screenshot?", attachments: Array(previewItems.prefix(2)), onCopy: {})
        UserMessage(text: "", attachments: [previewItems[0], previewItems[7]])
        UserMessage(text: "Just text")
    }
    .padding(Spacing.l)
}

#Preview("Composer: attachments and notices") {
    VStack(spacing: Spacing.l) {
        Composer(
            text: .constant("What is this?"), isStreaming: false,
            attachments: ComposerAttachments(
                items: [AttachmentItem(name: "Photo 1", kind: .image)], destinationNote: "Sent to ChatGPT (OpenAI)",
                notice: ComposerNoticeContent(
                    message: "Apple Intelligence can't see images.", symbol: "photo", actionTitle: "Switch to GPT-5",
                    priority: .state),
                sendHint: "Apple Intelligence can't see images. Sending will stop."),
            onSend: {}, onStop: {})
        Composer(
            text: .constant(""), isStreaming: false,
            attachments: ComposerAttachments(
                items: Array(previewItems.prefix(3)),
                notice: ComposerNoticeContent(
                    message: "No model can see images right now. Remove the images to send.", symbol: "photo",
                    priority: .state),
                sendBlockedHint: "Remove the images to send"),
            onSend: {}, onStop: {})
        Composer(text: .constant(""), isStreaming: false, attachments: ComposerAttachments(), onSend: {}, onStop: {})
    }
    .padding(Spacing.l)
}

#Preview("Composer: attachments, dictation, largest text") {
    Composer(
        text: .constant(""), isStreaming: false,
        dictation: ComposerDictation(state: .idle, languageName: "English (United States)", languageCode: "EN"),
        attachments: ComposerAttachments(items: previewItems, destinationNote: "Sent to ChatGPT (OpenAI)"),
        onSend: {}, onStop: {}
    )
    .padding(Spacing.l)
    .dynamicTypeSize(.accessibility3)
}
