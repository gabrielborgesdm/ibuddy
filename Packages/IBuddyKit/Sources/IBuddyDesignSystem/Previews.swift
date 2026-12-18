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
