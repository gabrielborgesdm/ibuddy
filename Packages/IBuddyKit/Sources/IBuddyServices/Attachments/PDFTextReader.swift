internal import CoreGraphics
internal import Foundation
internal import IBuddyCore
internal import PDFKit
internal import Vision

/// Reads a PDF page by page: its text layer when it has one, text recognition when it doesn't.
struct PDFTextReader {
    /// Pages read at most.
    static let maxPages = 300
    /// Characters kept at most.
    static let maxCharacters = 2_000_000
    /// A page with fewer visible characters than this is read with text recognition.
    static let minimumTextLayer = 20
    /// How much a page is enlarged before recognition, for accuracy.
    static let recognitionScale: CGFloat = 2
    /// The longest side, in pixels, of a page drawn for recognition: about 67 MB of pixels at most.
    static let maxRenderedSide: CGFloat = 4_096

    func read(_ data: Data, progress: (@Sendable (Double) -> Void)?) async throws -> ExtractedDocument {
        guard let document = PDFDocument(data: data) else { throw DocumentExtractionError.unreadable }
        if document.isEncrypted && document.isLocked { throw DocumentExtractionError.encrypted }
        let pageCount = document.pageCount
        let pagesToRead = min(pageCount, Self.maxPages)
        var text = ""
        var characters = 0
        var usedOCR = false
        var stopped = pageCount > Self.maxPages

        for index in 0..<pagesToRead {
            try Task.checkCancellation()
            guard let page = document.page(at: index) else { continue }
            var pageText = (page.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if pageText.filter({ !$0.isWhitespace }).count < Self.minimumTextLayer {
                let recognized = try await recognizeText(on: page)
                if recognized.count > pageText.count {
                    pageText = recognized
                    usedOCR = true
                }
            }
            let room = Self.maxCharacters - characters
            if pageText.count > room {
                pageText = String(pageText.prefix(max(room, 0)))
                stopped = true
            }
            text += "--- Page \(index + 1) ---\n\(pageText)\n"
            characters += pageText.count
            progress?(Double(index + 1) / Double(pagesToRead))
            if characters >= Self.maxCharacters {
                stopped = stopped || index + 1 < pageCount
                break
            }
        }
        return ExtractedDocument(
            text: text,
            summary: ExtractionSummary(
                unitCount: pageCount, unit: .pages, characters: characters, usedOCR: usedOCR, stoppedAtLimit: stopped))
    }

    // MARK: Text recognition

    private func recognizeText(on page: PDFPage) async throws -> String {
        guard let image = render(page) else { return "" }
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        let observations = try await request.perform(on: image)
        return observations.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    /// The scale a page of `size` points is drawn at for text recognition: ``recognitionScale``, or less, so its
    /// longest side is at most ``maxRenderedSide`` pixels and a huge page can't take hundreds of megabytes.
    static func renderScale(for size: CGSize) -> CGFloat {
        let longest = max(size.width, size.height)
        guard longest > 0 else { return recognitionScale }
        return min(recognitionScale, maxRenderedSide / longest)
    }

    private func render(_ page: PDFPage) -> CGImage? {
        let bounds = page.bounds(for: .mediaBox)
        let scale = Self.renderScale(for: bounds.size)
        let width = Int((bounds.width * scale).rounded(.down))
        let height = Int((bounds.height * scale).rounded(.down))
        guard width > 0, height > 0,
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -bounds.minX, y: -bounds.minY)
        page.draw(with: .mediaBox, to: context)
        return context.makeImage()
    }
}
