import CoreGraphics
import Foundation
import IBuddyCore
import IBuddyPluginSDK
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import IBuddyAgent

/// One token per character, so the arithmetic is easy to follow.
private struct CharacterEstimator: TokenEstimator {
    func estimateTokens(in text: String) -> Int { text.count }
}

func photoWithLocation(width: Int = 64, height: Int = 48) throws -> Data {
    let context = try #require(
        CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    context.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.9, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let image = try #require(context.makeImage())
    let output = NSMutableData()
    let destination = try #require(CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil))
    let properties: [CFString: Any] = [
        kCGImagePropertyGPSDictionary: [
            kCGImagePropertyGPSLatitude: 59.33, kCGImagePropertyGPSLatitudeRef: "N",
            kCGImagePropertyGPSLongitude: 18.06, kCGImagePropertyGPSLongitudeRef: "E",
        ]
    ]
    CGImageDestinationAddImage(destination, image, properties as CFDictionary)
    #expect(CGImageDestinationFinalize(destination))
    return output as Data
}

private func toolMessage(images: [ToolResultImage], content: String = "{\"title\":\"Visa\"}") -> ChatMessage {
    .tool(ToolResultPayload(callID: "c1", name: "read_note", content: content, images: images))
}

private func image(_ name: String, text: String? = nil) -> ToolResultImage {
    ToolResultImage(
        image: ImageInput(filename: name, mediaType: "image/jpeg", data: Data([1, 2, 3])), context: "Visa checklist",
        text: text)
}

@Suite("Tool result images")
struct ToolImageTests {
    @Test("an image a tool returns is prepared without its location")
    func locationIsRemoved() async throws {
        let output = ToolImage(data: try photoWithLocation(), name: "scan.heic", context: "Visa")

        let prepared = try #require(await Orchestrator.prepared([output]).first)

        let source = try #require(CGImageSourceCreateWithData(prepared.image.data as CFData, nil))
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any])
        #expect(properties["{GPS}"] == nil)
        #expect(prepared.image.filename == "scan.jpg", "The name follows the new format")
        #expect(prepared.image.mediaType == "image/jpeg")
        #expect(prepared.context == "Visa")
    }

    @Test("an image the system can't read is left out")
    func unreadableIsLeftOut() async {
        #expect(await Orchestrator.prepared([ToolImage(data: Data([0, 1, 2]), name: "broken.png")]).isEmpty)
    }

    @Test("images that fit are kept and counted")
    func imagesFit() throws {
        let budget = ContextBudget(estimator: CharacterEstimator(), tokensPerImage: 600, readsImages: true)
        let messages: [ChatMessage] = [
            .user("what does it say?"), toolMessage(images: [image("a.jpg"), image("b.jpg")]),
        ]

        let fitted = try budget.fit(system: "", messages: messages, tools: [], window: 10_000, margin: 0.1)

        #expect(fitted.messages.last?.toolResult?.images.count == 2)
        #expect(budget.tokens(of: messages) >= 1_200, "Each image costs what the model charges for it")
    }

    @Test("images that don't fit become their name and text")
    func imagesThatDontFit() throws {
        let budget = ContextBudget(estimator: CharacterEstimator(), tokensPerImage: 600, readsImages: true)
        let messages: [ChatMessage] = [
            .user("what does it say?"), toolMessage(images: [image("a.jpg", text: "Passport photo needed")]),
        ]

        let fitted = try budget.fit(system: "", messages: messages, tools: [], window: 500, margin: 0.1)

        let tool = try #require(fitted.messages.last)
        #expect(tool.toolResult?.images.isEmpty == true)
        #expect(tool.content.contains("a.jpg") && tool.content.contains("Visa checklist"))
        #expect(tool.content.contains("Passport photo needed"))
        #expect(tool.toolResult?.content == tool.content, "The message and its result say the same")
    }

    @Test("a model that can't read images gets the notes only", .spec("providers/model-without-vision"))
    func noVision() throws {
        let budget = ContextBudget(estimator: CharacterEstimator(), tokensPerImage: 600, readsImages: false)
        let messages: [ChatMessage] = [.user("hi"), toolMessage(images: [image("a.jpg", text: "Hello")])]

        let fitted = try budget.fit(system: "", messages: messages, tools: [], window: 10_000, margin: 0.1)

        #expect(fitted.messages.last?.toolResult?.images.isEmpty == true)
        let told = try #require(fitted.messages.last?.content)
        #expect(told.contains("a.jpg") && told.contains("Visa checklist") && told.contains("Hello"))
    }

    @Test(
        "eight images that don't fit in the window become their names, notes and text",
        .spec("context-budget/too-many-images-from-a-note"))
    func eightImagesDontFit() throws {
        let budget = ContextBudget(estimator: CharacterEstimator(), tokensPerImage: 600, readsImages: true)
        let images = (1...8).map { image("page\($0).jpg", text: "text of page \($0)") }
        let messages: [ChatMessage] = [.user("what do they say?"), toolMessage(images: images)]

        let fitted = try budget.fit(system: "", messages: messages, tools: [], window: 2_000, margin: 0.1)

        let tool = try #require(fitted.messages.last)
        #expect(tool.toolResult?.images.isEmpty == true, "Eight at 600 tokens can't fit in 2,000")
        for number in 1...8 {
            #expect(tool.content.contains("page\(number).jpg") && tool.content.contains("text of page \(number)"))
        }
        #expect(tool.content.contains("Visa checklist"), "And the note that shows them")
    }

    @Test("images are not saved with the conversation")
    func imagesAreNotEncoded() throws {
        let payload = ToolResultPayload(callID: "c", name: "n", content: "x", images: [image("a.jpg")])

        let decoded = try JSONDecoder().decode(ToolResultPayload.self, from: JSONEncoder().encode(payload))

        #expect(decoded.images.isEmpty)
        #expect(decoded.content == "x")
    }
}
