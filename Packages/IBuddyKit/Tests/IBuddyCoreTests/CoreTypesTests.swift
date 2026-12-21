import Foundation
import Testing

@testable import IBuddyCore

@Suite("ToolID")
struct ToolIDTests {
    @Test("joins the plugin id and tool name, and parses them back")
    func roundTrip() throws {
        let id = ToolID(pluginID: "com.example.reminders", toolName: "add_reminder")
        #expect(id.rawValue == "com.example.reminders.add_reminder")
        #expect(ToolID(rawValue: id.rawValue) == id)
        #expect(id.description == id.rawValue)
    }

    @Test("rejects text that isn't <plugin>.<tool>")
    func rejectsMalformed() {
        #expect(ToolID(rawValue: "nodot") == nil)
        #expect(ToolID(rawValue: ".tool") == nil)
        #expect(ToolID(rawValue: "plugin.") == nil)
    }

    @Test("encodes as a plain string and decodes it back")
    func codable() throws {
        let id = ToolID(pluginID: "reminders", toolName: "add")
        let data = try JSONEncoder().encode([id])
        #expect(try #require(String(bytes: data, encoding: .utf8)) == #"["reminders.add"]"#)
        #expect(try JSONDecoder().decode([ToolID].self, from: data) == [id])
        #expect(throws: DecodingError.self) { try JSONDecoder().decode([ToolID].self, from: Data(#"["bad"]"#.utf8)) }
    }

    @Test("sorts by its text")
    func sorts() {
        let first = ToolID(pluginID: "a", toolName: "x")
        let second = ToolID(pluginID: "b", toolName: "x")
        #expect(first < second)
    }
}

@Suite("Provider types")
struct ProviderTypesTests {
    @Test("every provider error has a localized message, not its key")
    func errorsHaveMessages() {
        let errors: [ProviderError] = [
            .unavailable(.turnedOffByUser), .rateLimited, .contextTooLong, .cancelled, .network, .declined, .unknown,
        ]
        for error in errors {
            #expect(error.userMessage != error.userMessageKey)
            #expect(!error.userMessage.isEmpty)
        }
    }

    @Test("every unavailability reason has a localized explanation")
    func reasonsHaveMessages() {
        let reasons: [UnavailableReason] = [
            .deviceNotEligible, .turnedOffByUser, .modelNotReady, .missingConfiguration,
        ]
        #expect(Set(reasons.map(\.userMessage)).count == reasons.count)
        for reason in reasons { #expect(reason.userMessage != reason.userMessageKey) }
    }

    @Test("availability knows whether it can serve")
    func availability() {
        #expect(ProviderAvailability.available.isAvailable)
        #expect(!ProviderAvailability.unavailable(.modelNotReady).isAvailable)
    }

    @Test("the conservative estimator rounds up one token per three bytes")
    func estimator() {
        let estimator = ConservativeTokenEstimator()
        #expect(estimator.estimateTokens(in: "") == 0)
        #expect(estimator.estimateTokens(in: "a") == 1)
        #expect(estimator.estimateTokens(in: "abc") == 1)
        #expect(estimator.estimateTokens(in: "abcd") == 2)
        #expect(estimator.estimateTokens(in: "é") == 1)
    }

    @Test("provider ids compare by text and print as it")
    func providerID() {
        let id: ProviderID = "apple.foundation-model"
        #expect(id == ProviderID("apple.foundation-model"))
        #expect(id.description == "apple.foundation-model")
    }
}

@Suite("Chat types")
struct ChatTypesTests {
    @Test("message factories set role, content and payloads")
    func factories() {
        let call = ToolCall(id: "1", name: "add", arguments: .object([:]))
        let result = ToolResultPayload(callID: "1", name: "add", content: "done")
        #expect(ChatMessage.system("s").role == .system)
        #expect(ChatMessage.user("u").content == "u")
        #expect(ChatMessage.assistant("", toolCalls: [call]).toolCalls == [call])
        #expect(ChatMessage.tool(result).toolResult == result)
        #expect(ChatMessage.tool(result).content == "done")
        #expect(!result.isError)
    }

    @Test("messages survive a Codable round trip")
    func messageCodable() throws {
        let message = ChatMessage.assistant("hi", toolCalls: [ToolCall(id: "1", name: "t", arguments: .null)])
        let data = try JSONEncoder().encode(message)
        #expect(try JSONDecoder().decode(ChatMessage.self, from: data) == message)
    }

    @Test("encoding a message with an image part writes no image data")
    func partsAreNeverEncoded() throws {
        let marker = Data("SECRET-PIXELS".utf8)
        var message = ChatMessage.user("look")
        message.parts = [.text("look"), .image(ImageInput(filename: "a.jpg", mediaType: "image/jpeg", data: marker))]
        let data = try JSONEncoder().encode(message)
        let text = try #require(String(bytes: data, encoding: .utf8))
        #expect(!text.contains("parts") && !text.contains(marker.base64EncodedString()) && !text.contains("SECRET"))
        #expect(try JSONDecoder().decode(ChatMessage.self, from: data).parts.isEmpty)
    }

    @Test("requests carry the turn id, history and tools")
    func request() {
        let turn = UUID()
        let tool = ToolDefinition(name: "t", description: "d", parameters: .object(properties: [:]))
        let request = ChatRequest(turnID: turn, messages: [.user("hi")], tools: [tool])
        #expect(request.turnID == turn)
        #expect(request.tools == [tool])
        #expect(Usage(inputTokens: 1, outputTokens: 2).outputTokens == 2)
    }

    @Test("attachments and capabilities keep what they're given")
    func attachmentAndCapabilities() {
        let attachment = InputAttachment(
            filename: "a.png", typeIdentifier: "public.png", kind: .image, storagePath: "c/a.png", byteCount: 3)
        #expect(attachment.storagePath == "c/a.png" && attachment.kind == .image)
        let capabilities = ProviderCapabilities(isOnDevice: true, contextWindowTokens: 4_096, maxTools: 6)
        #expect(capabilities.supportsStreaming && capabilities.supportsToolCalling && !capabilities.supportsVision)
    }
}

@Suite("Confirmation port")
struct ConfirmationPortTests {
    @Test("a request keeps the tool, summary and always-allow flag")
    func request() {
        let id = ToolID(pluginID: "p", toolName: "t")
        let request = ConfirmationRequest(toolID: id, summary: "Add 'Buy milk'", allowsAlwaysAllow: true)
        #expect(request.toolID == id && request.summary == "Add 'Buy milk'" && request.allowsAlwaysAllow)
        #expect(ConfirmationAnswer.approve(alwaysAllow: true) != .approve(alwaysAllow: false))
    }
}
