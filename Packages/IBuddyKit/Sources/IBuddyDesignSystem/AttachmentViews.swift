public import SwiftUI

/// The size of an image attachment's thumbnail at the default text size.
private let thumbnailSide: CGFloat = 64

/// The largest a thumbnail grows with the text size.
///
/// A photo carries no text, so past this it would only take room: at the largest size on an iPhone it would be
/// about 140 points and push the composer's field under the keyboard.
private let thumbnailMaxSide: CGFloat = 80

/// The width of a file chip at accessibility sizes.
///
/// In the draft's tray, with the × on its corner, this leaves the state about 240 points, so "Couldn't be read" fits
/// on one line at the largest size, and on the narrowest iPhone the next attachment still peeks in to show that the
/// row scrolls. Above a sent message, a long name wraps inside it instead of running off in one line. A fixed width,
/// unlike one relative to the scroll view, is the same when the composer measures its height.
private let accessibilityChipWidth: CGFloat = 300

/// An image attachment as a thumbnail, with its progress or error drawn over it.
public struct AttachmentThumbnail: View {
    private let item: AttachmentItem
    private let onRemove: (() -> Void)?
    private let onOpen: (() -> Void)?
    @ScaledMetric(relativeTo: .body) private var scaledSide: CGFloat = thumbnailSide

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

    private var side: CGFloat { min(scaledSide, thumbnailMaxSide) }

    public var body: some View {
        picture
            .frame(width: side, height: side)
            .background(Color.secondary.opacity(0.15), in: RoundedRectangle(cornerRadius: Radius.chip))
            .clipShape(RoundedRectangle(cornerRadius: Radius.chip))
            .overlay { stateOverlay }
            .overlay(alignment: .topTrailing) { removeButton }
            .modifier(AttachmentAccessibility(item: item, onRemove: onRemove, onOpen: onOpen))
            .accessibilityShowsLargeContentViewer {
                Label(
                    item.stateText ?? item.name,
                    systemImage: item.state == .missing ? "photo.badge.exclamationmark" : item.symbol)
            }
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
                // The thumbnail stops growing at 80 points, so the label stops growing with it. A long press shows
                // it large, and VoiceOver reads it.
                Text(DSString.resolve("attachment.state.missing"))
                    .font(.caption2)
                    .dynamicTypeSize(...DynamicTypeSize.large)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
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
    private let isInTray: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// Creates a chip.
    ///
    /// - Parameters:
    ///   - item: The attachment.
    ///   - onRemove: Removes it, for an attachment still in the draft. `nil` for a sent one.
    ///   - onOpen: Opens a preview, for a sent attachment.
    public init(_ item: AttachmentItem, onRemove: (() -> Void)? = nil, onOpen: (() -> Void)? = nil) {
        self.init(item, onRemove: onRemove, onOpen: onOpen, isInTray: false)
    }

    /// Creates a chip for the draft's tray, which keeps it to one row at accessibility sizes.
    init(_ item: AttachmentItem, onRemove: (() -> Void)?, onOpen: (() -> Void)?, isInTray: Bool) {
        self.item = item
        self.onRemove = onRemove
        self.onOpen = onOpen
        self.isInTray = isInTray
    }

    /// The most lines the name takes: one at default sizes and in the tray; all of it, within the chip's width,
    /// elsewhere at accessibility sizes.
    ///
    /// In the tray, a longer name is shortened in the middle, and VoiceOver reads it whole. Two lines would make the
    /// row tall enough to push the field under the keyboard at the largest size.
    private var nameLines: Int? {
        dynamicTypeSize.isAccessibilitySize && !isInTray ? nil : 1
    }

    /// Whether this is the tray's chip at an accessibility size, which keeps to one row.
    private var isCompact: Bool { isInTray && dynamicTypeSize.isAccessibilitySize }

    /// The most lines the subtitle takes: a state gets two in the tray, so "Couldn't be read" is never cut off.
    private var subtitleLines: Int? {
        if isCompact { return item.stateText == nil ? 1 : 2 }
        return dynamicTypeSize.isAccessibilitySize ? nil : 1
    }

    /// A fixed width at accessibility sizes, or up to 240.
    @ViewBuilder
    private func sized(_ content: some View) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            content.frame(width: accessibilityChipWidth, alignment: .leading)
        } else {
            content.frame(maxWidth: 240, alignment: .leading)
        }
    }

    public var body: some View {
        sized(chip)
            .background(Color.secondary.opacity(0.15), in: RoundedRectangle(cornerRadius: Radius.chip))
            .overlay(alignment: .topTrailing) { cornerRemoveButton }
            .modifier(AttachmentAccessibility(item: item, onRemove: onRemove, onOpen: onOpen))
            // A name shortened in the tray shows whole with a long press.
            .accessibilityShowsLargeContentViewer { Label(item.name, systemImage: item.symbol) }
            .accessibilityIdentifier("attachment.chip")
    }

    private var chip: some View {
        HStack(spacing: Spacing.s) {
            icon
            VStack(alignment: .leading, spacing: 0) {
                Text(item.name)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(nameLines)
                    .truncationMode(.middle)
                    .fixedSize(horizontal: false, vertical: dynamicTypeSize.isAccessibilitySize && !isInTray)
                if let subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(item.state == .failed ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                        .lineLimit(subtitleLines)
                }
            }
            if onRemove != nil, !isCompact {
                Spacer(minLength: 0)
                if let onRemove { RemoveButton(name: item.name, action: onRemove) }
            }
        }
        .padding(.leading, Spacing.s)
        .padding(.trailing, onRemove == nil || isCompact ? Spacing.m : 0)
        .padding(.vertical, Spacing.xs)
    }

    /// In the tray at accessibility sizes the × sits on the chip's corner, as on a thumbnail, so the name and state
    /// get the row's width.
    @ViewBuilder
    private var cornerRemoveButton: some View {
        if isCompact, let onRemove { RemoveButton(name: item.name, action: onRemove).offset(x: 14, y: -14) }
    }

    /// The state, or else the type and size.
    ///
    /// In the tray at accessibility sizes, with no state, only the size shows: the icon already says what kind of file
    /// it is.
    private var subtitle: String? {
        if let state = item.stateText { return state }
        if isCompact, let size = item.sizeText { return size }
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
                // The × stays small enough not to cover a capped thumbnail. The target stays 44 points, and
                // VoiceOver uses the item's Remove action.
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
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
struct AttachmentAccessibility: ViewModifier {
    let item: AttachmentItem
    let onRemove: (() -> Void)?
    let onOpen: (() -> Void)?

    /// The names of the actions VoiceOver offers: Remove for an attachment in the draft, none for a sent one.
    var actionNames: [String] { onRemove == nil ? [] : [DSString.resolve("attachment.remove")] }

    @ViewBuilder
    func body(content: Content) -> some View {
        let opens = onOpen != nil && item.isOpenable
        let element =
            content
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(item.spokenDescription)
            .accessibilityAddTraits(opens ? .isButton : [])
            // A sent attachment can't be removed, so it gets no Remove action.
            .accessibilityActions {
                if let onRemove, let name = actionNames.first { Button(name, action: onRemove) }
            }
        // Only an attachment that opens takes taps, so one that doesn't never swallows a tap meant for its
        // neighbour's remove button.
        if opens {
            element.onTapGesture { onOpen?() }
        } else {
            element
        }
    }
}

/// The attachments of a draft, above the field, in one row that scrolls sideways.
public struct AttachmentTray: View {
    private let items: [AttachmentItem]
    private let destinationNote: String?
    private let onRemove: (UUID) -> Void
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
            // One row at every text size: thumbnails stop growing at 80 points and chips keep to two lines, so many
            // attachments at the largest size leave the field and Send above the keyboard. The spacing keeps each
            // remove button's target clear of the next item. A new attachment scrolls into view, and the indicator
            // flashes to show the row scrolls.
            ScrollView(.horizontal) {
                HStack(spacing: Spacing.l) { rows }
                    .padding(.top, Spacing.m)
                    .padding(.trailing, Spacing.m)
            }
            .defaultScrollAnchor(.trailing, for: .sizeChanges)
            .scrollIndicatorsFlash(trigger: items.count)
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
            case .document: FileChip(item, onRemove: { onRemove(item.id) }, onOpen: nil, isInTray: true)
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
