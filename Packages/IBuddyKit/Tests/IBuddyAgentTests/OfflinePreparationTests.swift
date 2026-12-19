import CoreGraphics
import CoreText
import Foundation
import IBuddyCore
import IBuddyProviders
import IBuddyServices
import IBuddyTestSupport
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import IBuddyAgent

/// Preparing attachments and answering on the device, with every request the process makes recorded.
@Suite("Attachments stay offline")
struct OfflinePreparationTests {
    @Test(.spec("security/preparing-an-attachment-stays-offline"))
    func preparingAnAttachmentStaysOffline() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "offline-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let files = FileAttachmentStore(directory: directory)
        let conversationID = UUID()
        let local = MockProvider(
            id: "local", displayName: "Local",
            capabilities: .mock(isOnDevice: true, contextWindowTokens: 100_000, supportsVision: true),
            responses: [.text("Rent is due on the first.")])
        let cloud = MockProvider(
            id: "cloud", displayName: "Cloud",
            capabilities: .mock(isOnDevice: false, contextWindowTokens: 100_000, supportsVision: true))
        let orchestrator = Orchestrator(
            catalog: makeCatalog([]), providers: [local, cloud], confirmations: RecordingConfirmationPresenter(),
            routing: { RoutingConfiguration(mode: .userDefault, defaultProviderID: "local") },
            router: OfferEverythingRouter(), attachments: files)

        let (events, requests) = try await StubNetwork.recordingSharedRequests {
            // The real preparer: the photo is re-encoded and the PDF's text read, on the device.
            let preparer = AttachmentPreparer()
            let pdf = try await files.save(
                try await preparer.prepare(
                    Self.textPDF("Rent is due on the first."), filename: "lease.pdf", type: .pdf, progress: nil),
                in: conversationID)
            let photo = try await files.save(
                try await preparer.prepare(Self.png(), filename: "Photo 1", type: .png, progress: nil),
                in: conversationID)
            return try await orchestrator.run(
                TurnRequest(messages: [.user("what does it say?", with: [pdf, photo])])
            ).collectAll()
        }

        #expect(requests.isEmpty, "Preparing and answering made no network request: \(requests.compactMap(\.url))")
        #expect(events.text == "Rent is due on the first.")
        #expect(cloud.requests.isEmpty)
        let sent = try #require(local.requests.first?.messages.last { $0.role == .user })
        #expect(sent.partsText.contains("Rent is due on the first."), "The PDF's text was read on the device")
    }

    /// A one-page PDF with `text` as its text layer.
    static func textPDF(_ text: String) -> Data {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let consumer = CGDataConsumer(data: data),
            let context = CGContext(consumer: consumer, mediaBox: &box, nil)
        else { return Data() }
        context.beginPDFPage(nil)
        let font = CTFontCreateWithName("Helvetica" as CFString, 24, nil)
        if let line = CFAttributedStringCreate(nil, text as CFString, [kCTFontAttributeName: font] as CFDictionary) {
            context.textPosition = CGPoint(x: 72, y: 700)
            CTLineDraw(CTLineCreateWithAttributedString(line), context)
        }
        context.endPDFPage()
        context.closePDF()
        return data as Data
    }

    /// A small PNG.
    static func png() -> Data {
        guard
            let context = CGContext(
                data: nil, width: 40, height: 30, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return Data() }
        context.setFillColor(red: 0.9, green: 0.4, blue: 0.1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 40, height: 30))
        let data = NSMutableData()
        guard let image = context.makeImage(),
            let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { return Data() }
        CGImageDestinationAddImage(destination, image, nil)
        CGImageDestinationFinalize(destination)
        return data as Data
    }
}
