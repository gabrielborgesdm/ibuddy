import CoreGraphics
import Foundation
import IBuddyAgent
import IBuddyCore
import IBuddyServices
import IBuddyTestSupport
import ImageIO
import SwiftUI
import Synchronization
import Testing
import UniformTypeIdentifiers

@testable import IBuddyDesignSystem
@testable import IBuddyUI

/// Says what a conversation's routing is, and lets a test change it.
final class FakeRouting: ConversationRouting, Sendable {
    private let state: Mutex<RoutingSnapshot>
    private let store: ConversationStore?

    /// With a store, a model saved with the conversation replaces the snapshot's, as the real routing does.
    init(_ snapshot: RoutingSnapshot, store: ConversationStore? = nil) {
        state = Mutex(snapshot)
        self.store = store
    }

    func set(_ snapshot: RoutingSnapshot) { state.withLock { $0 = snapshot } }

    func snapshot(for id: UUID) async -> RoutingSnapshot {
        var result = state.withLock { $0 }
        if let saved = try? await store?.conversation(id)?.model {
            result.model = saved
            result.configuration.defaultProviderID = ProviderID(saved.providerID)
        }
        return result
    }
}

/// Prepares an attachment without reading it, or waits until the test lets it finish.
final class FakePreparer: AttachmentPreparing, Sendable {
    enum Behavior: Sendable { case succeeds, fails, waits }
    private let behavior: Mutex<Behavior>
    private let gate = Mutex<[CheckedContinuation<Void, Never>]>([])
    init(_ behavior: Behavior = .succeeds) { self.behavior = Mutex(behavior) }

    func release() {
        let waiting = gate.withLock { state -> [CheckedContinuation<Void, Never>] in
            defer { state = [] }
            return state
        }
        waiting.forEach { $0.resume() }
        behavior.withLock { $0 = .succeeds }
    }

    func prepare(
        _ data: Data, filename: String, type: UTType, progress: (@Sendable (Double) -> Void)?
    ) async throws -> PreparedAttachment {
        if behavior.withLock({ $0 }) == .waits {
            progress?(0.5)
            await withCheckedContinuation { continuation in gate.withLock { $0.append(continuation) } }
        }
        if behavior.withLock({ $0 }) == .fails { throw AttachmentPreparationError.unreadable }
        let isImage = AttachmentLimits.kind(of: type) == .image
        return PreparedAttachment(
            filename: filename, typeIdentifier: type.identifier, kind: isImage ? .image : .document, data: data,
            fileExtension: isImage ? "jpg" : (type.preferredFilenameExtension ?? "bin"),
            extractedText: isImage ? nil : "text", extraction: isImage ? nil : ExtractionSummary(characters: 4))
    }
}

func providerStatus(
    _ id: ProviderID, _ name: String, onDevice: Bool, vision: Bool = false, maxImages: Int? = nil,
    _ availability: ProviderAvailability = .available
) -> ProviderStatus {
    ProviderStatus(
        id: id, displayName: name, isOnDevice: onDevice, availability: availability, supportsVision: vision,
        maxImagesPerMessage: vision ? (maxImages ?? 100) : nil, contextWindow: 8_192)
}

func snapshot(
    model: ModelChoice, statuses: [ProviderStatus], mode: RoutingMode = .userDefault, staysOnDevice: Bool = false,
    settings: [ProviderID: ModelChoice] = [
        .chatGPT: ModelChoice(providerID: "openai.chatgpt", modelID: "gpt-5", displayName: "GPT-5")
    ]
) -> RoutingSnapshot {
    RoutingSnapshot(
        configuration: RoutingConfiguration(
            mode: mode, defaultProviderID: ProviderID(model.providerID), staysOnDevice: staysOnDevice),
        statuses: statuses, model: model, settingsModels: settings, cloudAllowed: !staysOnDevice)
}

/// Reports a document with no text.
struct EmptyDocumentPreparer: AttachmentPreparing {
    func prepare(
        _ data: Data, filename: String, type: UTType, progress _: (@Sendable (Double) -> Void)?
    ) async throws -> PreparedAttachment {
        PreparedAttachment(
            filename: filename, typeIdentifier: type.identifier, kind: .document, data: data, fileExtension: "pdf",
            extractedText: "", extraction: ExtractionSummary(characters: 0))
    }
}

/// Real images, for the thumbnails the composer decodes.
enum AttachmentImages {
    /// A 64 × 48 PNG.
    static let png: Data = {
        let width = 64
        let height = 48
        guard
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return Data() }
        context.setFillColor(red: 0.2, green: 0.5, blue: 0.6, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        guard let image = context.makeImage() else { return Data() }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { return Data() }
        CGImageDestinationAddImage(destination, image, nil)
        CGImageDestinationFinalize(destination)
        return data as Data
    }()
}
