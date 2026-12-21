internal import IBuddyAgent
internal import IBuddyCore
internal import IBuddyDesignSystem
internal import IBuddyPluginSDK
public import SwiftUI

/// The footnote under an answer that searched by words only.
///
/// What it says follows the search model: asking to download it in place, that it is downloading, or that the
/// download failed with Try Again. When the model is ready it has no button.
struct WordsOnlyFootnote: View {
    let reason: WordsOnlyReason
    let sources: SourcesModel?
    let onAction: (ToolAction) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            switch sources?.modelState {
            case .waitingForWiFi?, .downloading?, .preparing?:
                Text("chat.wordsOnly.downloading", bundle: .module)
                    .font(.caption).foregroundStyle(.secondary)
                    .accessibilityIdentifier("chat.wordsOnly.downloading")
            case .downloadFailed?, .noStorage?:
                Text("chat.wordsOnly.failed", bundle: .module)
                    .font(.caption).foregroundStyle(.secondary)
                    .accessibilityIdentifier("chat.wordsOnly.failed")
                Button {
                    sources?.performOnModel(.tryAgain)
                } label: {
                    // The tap target is the button's own label, so the 44 points are tappable, not just space around.
                    Text(SourcesCopy.title(of: .tryAgain))
                        .frame(minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .font(.caption)
                .accessibilityIdentifier("chat.wordsOnly.tryAgain")
            case .ready?, .loading?, .cannotRun?:
                reasonLine(reason)
            case .notDownloaded?, nil:
                reasonLine(reason)
                if reason == .modelNotDownloaded {
                    Button {
                        if let sources { sources.performOnModel(.downloadModel) } else { onAction(.openSources) }
                    } label: {
                        Text("chat.wordsOnly.download", bundle: .module)
                            .frame(minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .font(.caption)
                    .accessibilityIdentifier("chat.wordsOnly.download")
                }
            }
        }
    }

    private func reasonLine(_ reason: WordsOnlyReason) -> some View {
        Text(String(format: String(localized: "chat.wordsOnly %@", bundle: .module), reason.message))
            .font(.caption).foregroundStyle(.secondary)
            .accessibilityIdentifier("chat.wordsOnly")
    }
}
