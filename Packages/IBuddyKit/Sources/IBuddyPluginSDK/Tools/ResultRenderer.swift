public import SwiftUI

/// Draws the cards for the attachments a plugin's tools return.
public protocol ResultRenderer: Sendable {
    /// The attachment kinds this renderer draws.
    var kinds: Set<String> { get }

    /// The card for `attachment`. Build it from the design system's components.
    @MainActor func card(for attachment: Attachment) -> AnyView
}
