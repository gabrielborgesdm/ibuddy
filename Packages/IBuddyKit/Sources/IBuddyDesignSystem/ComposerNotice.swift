public import SwiftUI

/// A short message above the field: what went wrong with dictation, and what to do about it.
public struct ComposerNotice: View {
    private let notice: ComposerDictation.Notice
    private let onAction: () -> Void
    private let onDismiss: () -> Void

    /// Creates the notice.
    public init(
        _ notice: ComposerDictation.Notice, onAction: @escaping () -> Void, onDismiss: @escaping () -> Void
    ) {
        self.notice = notice
        self.onAction = onAction
        self.onDismiss = onDismiss
    }

    private var message: String {
        switch notice {
        case .microphoneDenied: DSString.resolve("composer.notice.microphone")
        case .speechDenied: DSString.resolve("composer.notice.speech")
        case .offline: DSString.resolve("composer.notice.offline")
        case .downloadFailed: DSString.resolve("composer.notice.download-failed")
        case .stopped: DSString.resolve("composer.notice.stopped")
        case .failed: DSString.resolve("composer.notice.failed")
        }
    }

    private var actionTitle: String? {
        switch notice {
        case .microphoneDenied, .speechDenied: DSString.resolve("composer.notice.open-settings")
        case .downloadFailed: DSString.resolve("composer.notice.try-again")
        case .offline, .stopped, .failed: nil
        }
    }

    private var symbol: String {
        switch notice {
        case .microphoneDenied, .speechDenied: "mic.slash"
        case .offline: "wifi.slash"
        case .downloadFailed, .failed: "exclamationmark.triangle"
        case .stopped: "mic"
        }
    }

    public var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
            Image(systemName: symbol).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(message).font(.footnote)
                if let actionTitle {
                    Button(actionTitle, action: onAction)
                        .font(.footnote.weight(.semibold))
                        .accessibilityIdentifier("composer.notice.action")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: onDismiss) {
                Image(systemName: "xmark").font(.footnote)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .accessibilityLabel(DSString.resolve("composer.notice.dismiss"))
            .accessibilityIdentifier("composer.notice.dismiss")
        }
        .padding(.top, Spacing.s)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("composer.notice")
        .onAppear { AccessibilityNotification.Announcement(message).post() }
    }
}
