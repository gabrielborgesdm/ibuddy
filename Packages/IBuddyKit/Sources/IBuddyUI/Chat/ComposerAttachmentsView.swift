internal import IBuddyCore
internal import IBuddyDesignSystem
internal import PhotosUI
internal import SwiftUI
internal import UniformTypeIdentifiers

#if os(iOS)
    internal import AVFoundation
    internal import UIKit
#endif

/// An image that was pasted from the clipboard.
struct PastedImageData: Transferable {
    let data: Data

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(importedContentType: .image) { Self(data: $0) }
    }
}

/// What presenting a picker needs to remember.
@Observable @MainActor
final class AttachmentPresentation {
    var showsPhotos = false
    var showsFiles = false
    var showsCamera = false
}

/// The rows of the **+** menu: Photos, Camera, Files and Paste Image.
struct AddMenuRows: View {
    let model: ComposerAttachmentsModel
    @Environment(AttachmentPresentation.self) private var presentation: AttachmentPresentation?

    var body: some View {
        Button {
            presentation?.showsPhotos = true
        } label: {
            Label(String(localized: "composer.add.photos", bundle: .module), systemImage: "photo.on.rectangle")
        }
        .accessibilityIdentifier("composer.add.photos")
        #if os(iOS)
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                Button {
                    switch AVCaptureDevice.authorizationStatus(for: .video) {
                    case .denied, .restricted: model.cameraAccessIsOff()
                    default: presentation?.showsCamera = true
                    }
                } label: {
                    Label(String(localized: "composer.add.camera", bundle: .module), systemImage: "camera")
                }
                .accessibilityIdentifier("composer.add.camera")
            }
        #endif
        Button {
            presentation?.showsFiles = true
        } label: {
            Label(String(localized: "composer.add.files", bundle: .module), systemImage: "folder")
        }
        .accessibilityIdentifier("composer.add.files")
        #if os(iOS)
            if UIPasteboard.general.hasImages {
                PasteButton(payloadType: PastedImageData.self) { images in model.addPasted(images.map(\.data)) }
                    .accessibilityIdentifier("composer.add.paste")
            }
        #endif
    }
}

/// Presents the photo library, the camera and Files for a draft's attachments, and the confirmation before an
/// on-device conversation moves to OpenAI.
struct AttachmentPickers: ViewModifier {
    let model: ComposerAttachmentsModel?
    @State private var presentation = AttachmentPresentation()
    @State private var photoItems: [PhotosPickerItem] = []

    func body(content: Content) -> some View {
        if let model {
            content
                .environment(presentation)
                .photosPicker(
                    isPresented: $presentation.showsPhotos, selection: $photoItems,
                    maxSelectionCount: max(model.remaining, 1), matching: .images
                )
                .onChange(of: photoItems) { _, items in load(items, into: model) }
                .fileImporter(
                    isPresented: $presentation.showsFiles, allowedContentTypes: AttachmentLimits.supportedTypes,
                    allowsMultipleSelection: true
                ) { result in model.addFromFiles(result) }
                #if os(iOS)
                    .fullScreenCover(isPresented: $presentation.showsCamera) {
                        CameraPicker { data in
                            model.add(imageData: data, from: .camera)
                        }
                        .ignoresSafeArea()
                    }
                #endif
                .confirmationDialog(
                    String(localized: "switch.confirm.title", bundle: .module),
                    isPresented: Binding(
                        get: { model.pendingSwitch != nil }, set: { if !$0 { model.pendingSwitch = nil } }),
                    titleVisibility: .visible, presenting: model.pendingSwitch
                ) { proposal in
                    Button(
                        String(
                            format: String(localized: "notice.switch", bundle: .module),
                            proposal.choice.displayName ?? "ChatGPT")
                    ) { model.confirmSwitch() }
                } message: { _ in
                    Text("switch.confirm.message", bundle: .module)
                }
        } else {
            content
        }
    }

    private func load(_ items: [PhotosPickerItem], into model: ComposerAttachmentsModel) {
        guard !items.isEmpty else { return }
        photoItems = []
        Task {
            for item in items {
                if let data = try? await item.loadTransferable(type: Data.self) {
                    model.add(imageData: data, from: .library)
                }
            }
        }
    }
}

#if os(iOS)
    /// The camera, as a full-screen picker that hands back one photo.
    struct CameraPicker: UIViewControllerRepresentable {
        let onPhoto: (Data) -> Void
        @Environment(\.dismiss) private var dismiss

        func makeUIViewController(context: Context) -> UIImagePickerController {
            let picker = UIImagePickerController()
            picker.sourceType = .camera
            picker.delegate = context.coordinator
            return picker
        }

        func updateUIViewController(_: UIImagePickerController, context _: Context) {}

        func makeCoordinator() -> Coordinator { Coordinator(self) }

        final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
            let parent: CameraPicker
            init(_ parent: CameraPicker) { self.parent = parent }

            func imagePickerController(
                _: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
            ) {
                if let image = info[.originalImage] as? UIImage, let data = image.jpegData(compressionQuality: 0.9) {
                    parent.onPhoto(data)
                }
                parent.dismiss()
            }

            func imagePickerControllerDidCancel(_: UIImagePickerController) { parent.dismiss() }
        }
    }
#endif
