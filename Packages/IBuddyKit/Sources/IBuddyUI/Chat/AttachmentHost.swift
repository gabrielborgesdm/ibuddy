internal import IBuddyDesignSystem
public import IBuddyPluginSDK
public import SwiftUI

/// Shows what a tool produced: each plugin's own cards, a generic card for anything no plugin draws, and the
/// buttons that go with them.
public struct AttachmentHost: View {
    /// The card chosen for one attachment.
    public enum Card {
        /// The plugin that produced the attachment draws it.
        case plugin(AnyView)
        /// No plugin draws it, so it shows its title and summary.
        case generic(title: String, summary: String?)
    }

    private let attachments: [Attachment]
    private let pluginID: String?
    private let actions: [ToolAction]
    private let renderers: [any ResultRenderer]
    private let onAction: (ToolAction) -> Void

    /// Creates the view.
    ///
    /// - Parameters:
    ///   - attachments: The cards to show.
    ///   - actions: Buttons that go with them.
    ///   - pluginID: The plugin that produced the attachments, when it is known. Only its renderers draw them.
    ///   - renderers: What plugins draw. The first one that handles an attachment's kind draws it.
    ///   - onAction: Called when the user taps a button.
    public init(
        attachments: [Attachment], actions: [ToolAction], pluginID: String? = nil, renderers: [any ResultRenderer],
        onAction: @escaping (ToolAction) -> Void
    ) {
        self.attachments = attachments
        self.pluginID = pluginID
        self.actions = actions
        self.renderers = renderers
        self.onAction = onAction
    }

    /// The card for `attachment`: the plugin's, or a generic one.
    ///
    /// With a `pluginID`, a renderer that belongs to another plugin never draws it, whatever kind it handles.
    @MainActor
    public static func card(
        for attachment: Attachment, pluginID: String? = nil, renderers: [any ResultRenderer]
    ) -> Card {
        let own = renderers.filter { renderer in
            guard let pluginID, let owned = renderer as? PluginRenderer else { return true }
            return owned.pluginID == pluginID
        }
        guard let renderer = own.first(where: { $0.kinds.contains(attachment.kind) }) else {
            return .generic(title: attachment.title, summary: attachment.summary)
        }
        return .plugin(renderer.card(for: attachment))
    }

    /// The text of the button for `action`.
    public static func label(for action: ToolAction) -> String {
        switch action {
        case .openSettings: String(localized: "action.openSettings", bundle: .module)
        case .openURL(let label, _): label
        case .openSources: String(localized: "action.openSources", bundle: .module)
        }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            ForEach(attachments) { attachment in
                switch Self.card(for: attachment, pluginID: pluginID, renderers: renderers) {
                case .plugin(let view): view
                case .generic(let title, let summary):
                    IBCard(title: title) {
                        if let summary { Text(summary).font(.body).foregroundStyle(.secondary) }
                    }
                }
            }
            ForEach(Array(actions.enumerated()), id: \.offset) { _, action in
                Button(Self.label(for: action)) { onAction(action) }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("action.\(Self.label(for: action))")
            }
        }
    }
}

/// A plugin's renderer that remembers whose it is, so a card is drawn only by the plugin that produced it.
public struct PluginRenderer: ResultRenderer {
    /// The id of the plugin that owns the renderer.
    public let pluginID: String
    private let renderer: any ResultRenderer

    /// Creates the renderer.
    public init(pluginID: String, renderer: any ResultRenderer) {
        self.pluginID = pluginID
        self.renderer = renderer
    }

    /// Every renderer of `plugins`, each tagged with the id of its plugin.
    public static func all(from plugins: [(pluginID: String, renderers: [any ResultRenderer])]) -> [any ResultRenderer]
    {
        plugins.flatMap { plugin in plugin.renderers.map { Self(pluginID: plugin.pluginID, renderer: $0) } }
    }

    public var kinds: Set<String> { renderer.kinds }

    @MainActor public func card(for attachment: Attachment) -> AnyView { renderer.card(for: attachment) }
}
