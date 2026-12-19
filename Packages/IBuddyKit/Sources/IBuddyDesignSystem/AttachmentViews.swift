public import SwiftUI

/// The size of an image attachment's thumbnail.
private let thumbnailSide: CGFloat = 64

/// An image attachment as a thumbnail, with its progress or error drawn over it.
public struct AttachmentThumbnail: View {
    private let item: AttachmentItem
    private let onRemove: (() -> Void)?
    private let onOpen: (() -> Void)?
    @ScaledMetric(relativeTo: .body) private var side: CGFloat = thumbnailSide

    /// Creates a thumbnail.
    ///
    /// - Parameters:
    ///   - item: The attachment.
    ///   - onRemove: Removes it, for an attachment still in the draft. `nil` for a sent one.
    ///   - onOpen: Opens a preview, for a sent attachment.
    public init(_ item: AttachmentItem, onRemove: (() -> Void)? = nil, onOpen: (() -> Void)? = nil) {
        self.item = item
        self.onRemove = onRemove
        self.onOpen = onOpen
    }

    public var body: some View {
        picture
            .frame(width: side, height: side)
            .background(Color.secondary.opacity(0.15), in: RoundedRectangle(cornerRadius: Radius.chip))
            .clipShape(RoundedRectangle(cornerRadius: Radius.chip))
            .overlay { stateOverlay }
            .overlay(alignment: .topTrailing) { removeButton }
            .modifier(AttachmentAccessibility(item: item, onRemove: onRemove, onOpen: onOpen))
            .accessibilityIdentifier("attachment.thumbnail")
    }

    @ViewBuilder
    private var picture: some View {
        if let image = item.thumbnail, item.state != .missing {
            image.resizable().scaledToFill()
        } else {
            Image(systemName: item.state == .missing ? "photo.badge.exclamationmark" : item.symbol)
                .font(.title3)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var stateOverlay: some View {
        switch item.state {
        case .preparing(let progress):
            ZStack {
                Color.black.opacity(0.35)
                if let progress { ProgressView(value: progress).progressViewStyle(.circular) } else { ProgressView() }
            }
            .clipShape(RoundedRectangle(cornerRadius: Radius.chip))
        case .failed:
            ZStack {
                Color.black.opacity(0.45)
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.white)
            }
            .clipShape(RoundedRectangle(cornerRadius: Radius.chip))
        case .missing:
            VStack {
                Spacer()
                Text(DSString.resolve("attachment.state.missing"))
                    .font(.caption2)
                    .multilineTextAlignment(.center)
                    .padding(Spacing.xs)
                    .frame(maxWidth: .infinity)
                    .background(.ultraThinMaterial)
            }
            .clipShape(RoundedRectangle(cornerRadius: Radius.chip))
        case .ready, .noText:
            EmptyView()
        }
    }

    @ViewBuilder
    private var removeButton: some View {
        if let onRemove { RemoveButton(name: item.name, action: onRemove).offset(x: 14, y: -14) }
    }
}

/// A file attachment as a chip: an icon, the name, and the size or how it is doing.
public struct FileChip: View {
    private let item: AttachmentItem
    private let onRemove: (() -> Void)?
    private let onOpen: (() -> Void)?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// Creates a chip.
    ///
    /// - Parameters:
    ///   - item: The attachment.
    ///   - onRemove: Removes it, for an attachment still in the draft. `nil` for a sent one.
    ///   - onOpen: Opens a preview, for a sent attachment.
    public init(_ item: AttachmentItem, onRemove: (() -> Void)? = nil, onOpen: (() -> Void)? = nil) {
        self.item = item
        self.onRemove = onRemove
        self.onOpen = onOpen
    }

    public var body: some View {
        HStack(spacing: Spacing.s) {
            icon
            VStack(alignment: .leading, spacing: 0) {
                Text(item.name)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                    .truncationMode(.middle)
                    .fixedSize(horizontal: false, vertical: dynamicTypeSize.isAccessibilitySize)
                if let subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(item.state == .failed ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                }
            }
            if onRemove != nil { Spacer(minLength: 0) }
            if let onRemove { RemoveButton(name: item.name, action: onRemove) }
        }
        .padding(.leading, Spacing.s)
        .padding(.trailing, onRemove == nil ? Spacing.m : 0)
        .padding(.vertical, Spacing.xs)
        .frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? .infinity : 240, alignment: .leading)
        .background(Color.secondary.opacity(0.15), in: RoundedRectangle(cornerRadius: Radius.chip))
        .modifier(AttachmentAccessibility(item: item, onRemove: onRemove, onOpen: onOpen))
        .accessibilityIdentifier("attachment.chip")
    }

    private var subtitle: String? {
        if let state = item.stateText { return state }
        let parts = [item.typeLabel, item.sizeText].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var icon: some View {
        Group {
            switch item.state {
            case .preparing: ProgressView()
            case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
            case .missing: Image(systemName: "doc.badge.ellipsis").foregroundStyle(.secondary)
            case .ready, .noText: Image(systemName: item.symbol).foregroundStyle(IBColor.brandTint)
            }
        }
        .font(.title3)
        .frame(width: 32, height: 32)
    }
}

/// The remove control: a small ×, with a 44-point touch target.
struct RemoveButton: View {
    let name: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark.circle.fill")
                .font(.title3)
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, Color.black.opacity(0.6))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHidden(true)  // The item's own "Remove" action stands for it.
        .accessibilityIdentifier("attachment.remove")
    }
}

/// Makes an attachment one accessibility element with a named Remove action, and a button when it opens.
private struct AttachmentAccessibility: ViewModifier {
    let item: AttachmentItem
    let onRemove: (() -> Void)?
    let onOpen: (() -> Void)?

    func body(content: Content) -> some View {
        let opens = onOpen != nil && item.isOpenable
        content
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(item.spokenDescription)
            .accessibilityAddTraits(opens ? .isButton : [])
            // A sent attachment can't be removed, so it gets no Remove action.
            .accessibilityActions {
                if let onRemove { Button(DSString.resolve("attachment.remove"), action: onRemove) }
            }
            .onTapGesture { if opens { onOpen?() } }
    }
}

/// The attachments of a draft, above the field: a scrolling row, or a short list at accessibility sizes.
public struct AttachmentTray: View {
    private let items: [AttachmentItem]
    private let destinationNote: String?
    private let onRemove: (UUID) -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// About three rows, so the field and Send stay on screen at accessibility sizes with many attachments.
    private static let cappedRows: CGFloat = 3

    /// Creates the tray.
    ///
    /// - Parameters:
    ///   - items: The attachments, in the order they were added.
    ///   - destinationNote: Where they will be sent, such as "Sent to ChatGPT (OpenAI)", or `nil` for nowhere.
    ///   - onRemove: Removes an attachment.
    public init(items: [AttachmentItem], destinationNote: String? = nil, onRemove: @escaping (UUID) -> Void) {
        self.items = items
        self.destinationNote = destinationNote
        self.onRemove = onRemove
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            if dynamicTypeSize.isAccessibilitySize {
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: Spacing.s) { rows }
                        .padding(.vertical, Spacing.s)
                }
                .frame(maxHeight: 64 * Self.cappedRows)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Spacing.s) { rows }
                        .padding(.top, Spacing.m)
                        .padding(.trailing, Spacing.m)
                }
            }
            if let destinationNote {
                Text(destinationNote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("attachment.destination")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("attachment.tray")
    }

    @ViewBuilder
    private var rows: some View {
        ForEach(items) { item in
            switch item.kind {
            case .image: AttachmentThumbnail(item, onRemove: { onRemove(item.id) })
            case .document: FileChip(item, onRemove: { onRemove(item.id) })
            }
        }
    }
}

/// The attachments of a sent message, above its bubble and aligned with it.
public struct SentAttachments: View {
    private let items: [AttachmentItem]
    private let onOpen: (UUID) -> Void

    /// Creates the strip.
    ///
    /// - Parameters:
    ///   - items: The attachments, in the order they were attached.
    ///   - onOpen: Opens a preview of one.
    public init(items: [AttachmentItem], onOpen: @escaping (UUID) -> Void) {
        self.items = items
        self.onOpen = onOpen
    }

    private var strip: some View {
        HStack(spacing: Spacing.s) {
            ForEach(items) { item in
                switch item.kind {
                case .image: AttachmentThumbnail(item, onOpen: { onOpen(item.id) })
                case .document: FileChip(item, onOpen: { onOpen(item.id) })
                }
            }
        }
    }

    public var body: some View {
        // A few attachments sit against the trailing edge, like the bubble. Many scroll sideways.
        ViewThatFits(in: .horizontal) {
            strip.frame(maxWidth: .infinity, alignment: .trailing)
            ScrollView(.horizontal, showsIndicators: false) { strip }
                .defaultScrollAnchor(.trailing)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("message.attachments")
    }
}
