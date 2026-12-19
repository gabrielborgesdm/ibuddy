public import SwiftUI

/// What the interface needs to draw one attachment, as plain values.
///
/// The design system knows nothing of files or photo libraries: the screen that owns the attachment turns it
/// into this.
public struct AttachmentItem: Identifiable {
    /// What kind of thing it is.
    public enum Kind: Sendable, Hashable {
        case image, document
    }

    /// Where it stands.
    public enum State: Equatable, Sendable {
        /// Ready to send, or sent.
        case ready
        /// Being prepared. `progress` runs from 0 to 1, or is `nil` when it isn't known.
        case preparing(progress: Double?)
        /// Couldn't be read.
        case failed
        /// A document with no text in it.
        case noText
        /// A sent attachment whose stored copy is gone.
        case missing
    }

    public let id: UUID
    /// The name shown, such as "Photo 1" or "lease.pdf".
    public var name: String
    /// Image or document.
    public var kind: Kind
    /// A short name for the type, such as "PDF", for a document.
    public var typeLabel: String?
    /// The size, already formatted, such as "2.3 MB".
    public var sizeText: String?
    /// The picture, for an image that is ready.
    public var thumbnail: Image?
    /// Where it stands.
    public var state: State

    /// Creates an item.
    public init(
        id: UUID = UUID(), name: String, kind: Kind, typeLabel: String? = nil, sizeText: String? = nil,
        thumbnail: Image? = nil, state: State = .ready
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.typeLabel = typeLabel
        self.sizeText = sizeText
        self.thumbnail = thumbnail
        self.state = state
    }

    /// The text of the state, when it isn't ready.
    var stateText: String? {
        switch state {
        case .ready: nil
        case .preparing: DSString.resolve("attachment.state.preparing")
        case .failed: DSString.resolve("attachment.state.failed")
        case .noText: DSString.resolve("attachment.state.no-text")
        case .missing: DSString.resolve("attachment.state.missing")
        }
    }

    /// What VoiceOver reads: the kind, the name, the size and how it is doing.
    var spokenDescription: String {
        if state == .missing { return String(format: DSString.resolve("attachment.spoken.missing"), name) }
        var parts: [String] = []
        switch kind {
        case .image: parts.append(DSString.resolve("attachment.kind.image"))
        case .document: parts.append(typeLabel ?? DSString.resolve("attachment.kind.document"))
        }
        parts.append(name)
        if let sizeText { parts.append(sizeText) }
        if let stateText { parts.append(stateText) }
        return parts.joined(separator: ", ")
    }

    var symbol: String {
        switch kind {
        case .image: "photo"
        case .document: "doc.text"
        }
    }

    var isOpenable: Bool { state == .ready || state == .noText }
}
