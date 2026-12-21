internal import CoreGraphics
public import Foundation
internal import ImageIO
internal import Vision

/// The one text recognizer of the app, used for chat attachments and for the search index.
///
/// It detects the language from the image itself and never uses a language IBuddy chose, so a Portuguese
/// page keeps its accents on a phone set to English (ADR 0018).
public struct SharedOCR: Sendable {
    /// Creates a recognizer.
    public init() {}

    /// The request every recognition runs, so tests can check its settings.
    static func makeRequest() -> RecognizeTextRequest {
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.automaticallyDetectsLanguage = true
        request.usesLanguageCorrection = true
        return request
    }

    /// The text in `image`, one line per recognized line.
    func recognize(_ image: CGImage) async throws -> String {
        let observations = try await Self.makeRequest().perform(on: image)
        return observations.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    /// The text in an encoded image (PNG, JPEG, HEIC, GIF, WebP).
    ///
    /// Empty when the data isn't an image.
    public func recognize(imageData: Data) async throws -> String {
        guard let source = CGImageSourceCreateWithData(imageData as CFData, nil),
            let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { return "" }
        return try await recognize(image)
    }
}
