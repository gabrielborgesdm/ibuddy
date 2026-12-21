internal import ImageIO
public import SwiftUI

/// The pictures of a note in a card: thumbnails, at most six, then "Show all".
///
/// Each opens full screen with Share. VoiceOver reads a picture as its file name and the note it is in, never
/// the text in it, and the strip says where the pictures went when a cloud model got them.
public struct VaultImageStrip: View {
    static let limit = 6

    let images: [VaultImage]
    let sentTo: String?
    let loader: IBImageLoader
    @State private var showsAll = false
    @State private var opened: VaultImage?

    /// Creates the strip.
    ///
    /// - Parameters:
    ///   - images: The pictures, in the order the note shows them.
    ///   - sentTo: The cloud model the pictures went to, when one got them, so the strip says so.
    ///   - loader: Loads a picture's bytes by the id of its ``VaultImage``.
    public init(images: [VaultImage], sentTo: String? = nil, loader: IBImageLoader) {
        self.images = images
        self.sentTo = sentTo
        self.loader = loader
    }

    private var shown: [VaultImage] { showsAll ? images : Array(images.prefix(Self.limit)) }

    public var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: Spacing.s)], spacing: Spacing.s) {
                ForEach(shown) { image in
                    Button {
                        opened = image
                    } label: {
                        VaultThumbnail(image: image, loader: loader)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(
                        Text(String(format: DSString.resolve("vaultimage.label %@ %@"), image.name, image.noteTitle))
                    )
                    .accessibilityHint(Text(DSString.resolve("vaultimage.hint")))
                }
            }
            if images.count > Self.limit && !showsAll {
                Button(String(format: DSString.resolve("vaultimage.showAll %lld"), images.count)) { showsAll = true }
                    .font(.subheadline)
                    .frame(minHeight: 44, alignment: .leading)
                    .accessibilityIdentifier("note.images.showAll")
            }
            if let sentTo {
                Text(String(format: DSString.resolve("vaultimage.sentTo %@"), sentTo))
                    .font(.caption).foregroundStyle(.secondary)
                    .accessibilityIdentifier("note.images.sentTo")
            }
        }
        #if os(iOS)
            .fullScreenCover(item: $opened) { image in
                VaultImageViewer(image: image, loader: loader) { opened = nil }
            }
        #else
            .sheet(item: $opened) { image in
                VaultImageViewer(image: image, loader: loader) { opened = nil }
            }
        #endif
    }
}

/// One picture, as a square thumbnail.
///
/// It shows a symbol until its bytes arrive, or when they never do.
struct VaultThumbnail: View {
    let image: VaultImage
    let loader: IBImageLoader
    @State private var loaded: Image?

    var body: some View {
        ZStack {
            Color.secondary.opacity(0.12)
            if let loaded {
                loaded.resizable().scaledToFill()
            } else {
                Image(systemName: "photo").foregroundStyle(.secondary).accessibilityHidden(true)
            }
        }
        .frame(minWidth: 88, minHeight: 88)
        .aspectRatio(1, contentMode: .fill)
        .clipShape(RoundedRectangle(cornerRadius: Radius.chip))
        .contentShape(RoundedRectangle(cornerRadius: Radius.chip))
        .task(id: image.id) { loaded = await VaultImageData.image(image.id, loader: loader) }
    }
}

/// A picture full screen, with Share and Done.
struct VaultImageViewer: View {
    let image: VaultImage
    let loader: IBImageLoader
    let onClose: () -> Void
    @State private var loaded: Image?

    var body: some View {
        NavigationStack {
            Group {
                if let loaded {
                    loaded.resizable().scaledToFit()
                        .accessibilityLabel(
                            Text(
                                String(format: DSString.resolve("vaultimage.label %@ %@"), image.name, image.noteTitle))
                        )
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.black.opacity(0.9))
            .navigationTitle(image.name)
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(role: .close, action: onClose) }
                if let loaded {
                    ToolbarItem(placement: .primaryAction) {
                        ShareLink(item: loaded, preview: SharePreview(image.name, image: loaded))
                    }
                }
            }
        }
        .task(id: image.id) { loaded = await VaultImageData.image(image.id, loader: loader) }
    }
}

enum VaultImageData {
    /// The largest side of a decoded picture, in pixels.
    static let maxPixels = 4096

    /// The picture, decoded off the main actor.
    @MainActor
    static func image(_ id: String, loader: IBImageLoader) async -> Image? {
        guard let data = await loader(id), let decoded = await decode(data) else { return nil }
        return Image(decorative: decoded, scale: 1)
    }

    /// Decodes and, when it is large, shrinks the picture, turned the way it was taken.
    @concurrent
    static func decode(_ data: Data) async -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
