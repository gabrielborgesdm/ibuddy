internal import AuthenticationServices
internal import IBuddyDesignSystem
public import SwiftUI

/// The address no page ever opens.
///
/// The sheet only needs a scheme to wait for: the real redirect goes to the
/// app's own listener, and the model ends the sheet when it arrives.
private let signInScheme = "ibuddy-chatgpt-sign-in"

extension ChatGPTSettingsModel {
    /// Signs in, with `session` as the secure browser sheet.
    @MainActor
    func signIn(with session: WebAuthenticationSession) async {
        await signIn(using: Self.presenter(for: session))
    }

    /// A function that shows an address in the secure browser sheet and returns when the sheet is gone.
    @MainActor
    static func presenter(for session: WebAuthenticationSession) -> @MainActor @Sendable (URL) async -> Void {
        { url in
            // Closing the sheet throws. That is the user cancelling, not an error.
            _ = try? await session.authenticate(
                using: url, callback: .customScheme(signInScheme), additionalHeaderFields: [:])
        }
    }
}

/// The ChatGPT part of Settings → Providers: sign in, the model, and the plan's usage.
public struct ChatGPTSettingsSection: View {
    @Bindable private var model: ChatGPTSettingsModel
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession

    /// Creates the section.
    public init(model: ChatGPTSettingsModel) {
        self.model = model
    }

    public var body: some View {
        Section {
            if model.isSignedIn { signedIn } else { signedOut }
        } header: {
            Text("chatgpt.title", bundle: .module)
        } footer: {
            footer
        }
        .confirmationDialog(
            Text("chatgpt.signOut.confirm.title", bundle: .module), isPresented: $model.confirmsSignOut,
            titleVisibility: .visible
        ) {
            Button(role: .destructive) {
                Task { await model.signOut() }
            } label: {
                Text("chatgpt.signOut", bundle: .module)
            }
        } message: {
            Text("chatgpt.signOut.confirm.message", bundle: .module)
        }
    }

    // MARK: Signed out

    @ViewBuilder private var signedOut: some View {
        Button {
            Task { await model.signIn(with: webAuthenticationSession) }
        } label: {
            HStack {
                if model.isSigningIn { ProgressView() }
                Text(
                    model.isSigningIn
                        ? String(localized: "chatgpt.signingIn", bundle: .module)
                        : String(localized: "chatgpt.signIn", bundle: .module)
                )
                .frame(maxWidth: .infinity)
            }
        }
        .buttonStyle(.borderedProminent)
        .tint(IBColor.brandTint)
        .controlSize(.large)
        .disabled(model.isSigningIn)
        .accessibilityHint(Text("chatgpt.signIn.hint", bundle: .module))
        .accessibilityIdentifier("chatgpt.signIn")
        if let notice = model.notice {
            Label(Self.text(of: notice), systemImage: "exclamationmark.triangle")
                .font(.callout)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("chatgpt.notice")
        }
    }

    // MARK: Signed in

    @ViewBuilder private var signedIn: some View {
        if let email = model.email {
            LabeledContent(String(localized: "chatgpt.account", bundle: .module), value: email)
        }
        if model.models.isEmpty {
            Label(String(localized: "chatgpt.noModel", bundle: .module), systemImage: "exclamationmark.circle")
                .font(.callout)
                .foregroundStyle(.secondary)
        } else {
            Picker(
                String(localized: "chatgpt.model", bundle: .module),
                selection: Binding(
                    get: { model.chosenModelID ?? "" }, set: { id in Task { await model.chooseModel(id) } })
            ) {
                ForEach(model.models) { choice in Text(choice.name).tag(choice.id) }
            }
            .accessibilityIdentifier("chatgpt.model")
        }
        if let removed = model.removedModelName {
            Label(
                String(localized: "chatgpt.modelRemoved \(removed)", bundle: .module), systemImage: "info.circle"
            )
            .font(.callout)
            .foregroundStyle(.secondary)
        }
        Button {
            Task { await model.manageUsage() }
        } label: {
            Label(
                String(localized: "chatgpt.manageUsage", bundle: .module),
                systemImage: "gauge.with.dots.needle.50percent")
        }
        .accessibilityHint(Text("chatgpt.manageUsage.hint", bundle: .module))
        .accessibilityIdentifier("chatgpt.manageUsage")
        Button(role: .destructive) {
            model.confirmsSignOut = true
        } label: {
            Text("chatgpt.signOut", bundle: .module)
        }
        .accessibilityIdentifier("chatgpt.signOut")
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            ForEach(model.footerLines, id: \.self) { line in
                Text(line)
            }
        }
    }

    static func text(of notice: ChatGPTNotice) -> String {
        switch notice {
        case .declined: String(localized: "chatgpt.notice.declined", bundle: .module)
        case .offline: String(localized: "chatgpt.notice.offline", bundle: .module)
        case .planUsageNotGranted: String(localized: "chatgpt.notice.planUsageNotGranted", bundle: .module)
        case .notEligible: String(localized: "chatgpt.notice.notEligible", bundle: .module)
        case .signedOutAfterExpiry: String(localized: "chatgpt.notice.signedOutAfterExpiry", bundle: .module)
        case .failed: String(localized: "chatgpt.notice.failed", bundle: .module)
        }
    }
}

/// What the user is told, once, before IBuddy sends anything to OpenAI.
///
/// It is the disclosure Apple's App Review Guideline 5.1.2(i) asks for before personal data goes to a
/// third-party AI service, and Continue is the permission.
public struct ChatGPTWelcomeSheet: View {
    private let onContinue: () -> Void
    private let onManageUsage: () -> Void

    /// Creates the sheet.
    ///
    /// - Parameters:
    ///   - onManageUsage: Opens the page where the user controls IBuddy's share of the plan.
    ///   - onContinue: Called when the user taps Continue.
    public init(onManageUsage: @escaping () -> Void, onContinue: @escaping () -> Void) {
        self.onManageUsage = onManageUsage
        self.onContinue = onContinue
    }

    /// One point the sheet makes, with its symbol.
    struct Point {
        let text: String
        let systemImage: String
    }

    /// What the sheet says, in order: the plan, what is sent to OpenAI, web search, and Manage usage.
    static var points: [Point] {
        [
            Point(
                text: String(localized: "chatgpt.welcome.plan", bundle: .module),
                systemImage: "gauge.with.dots.needle.50percent"),
            Point(text: String(localized: "chatgpt.welcome.sent", bundle: .module), systemImage: "paperplane"),
            Point(text: String(localized: "chatgpt.webSearch", bundle: .module), systemImage: "globe"),
            Point(
                text: String(localized: "chatgpt.welcome.usage", bundle: .module), systemImage: "slider.horizontal.3"),
        ]
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.l) {
                    ForEach(Self.points, id: \.text) { point in
                        Label(point.text, systemImage: point.systemImage)
                    }
                    Button(action: onManageUsage) {
                        Text("chatgpt.manageUsage", bundle: .module)
                    }
                    .buttonStyle(.bordered)
                    .tint(.primary)
                    .accessibilityIdentifier("chatgpt.welcome.manageUsage")
                }
                .font(.body)
                .padding(Spacing.l)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .safeAreaInset(edge: .bottom) {
                Button(action: onContinue) {
                    Text("chatgpt.welcome.continue", bundle: .module).frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(IBColor.brandTint)
                .controlSize(.large)
                .padding(Spacing.l)
                .accessibilityIdentifier("chatgpt.welcome.continue")
            }
            .navigationTitle(Text("chatgpt.welcome.title", bundle: .module))
            .navigationBarTitleDisplayModeInline()
        }
        .presentationDetents([.large])
        .interactiveDismissDisabled(false)
    }
}

extension View {
    fileprivate func navigationBarTitleDisplayModeInline() -> some View {
        #if os(iOS)
            navigationBarTitleDisplayMode(.inline)
        #else
            self
        #endif
    }
}
