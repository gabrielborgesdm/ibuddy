import Foundation
import IBuddyTestSupport
import Testing

@testable import IBuddyServices

@Suite("Shared text recognition")
struct SharedOCRTests {
    @Test("the recognizer detects the language itself")
    func detectsLanguage() {
        let request = SharedOCR.makeRequest()
        #expect(request.automaticallyDetectsLanguage)
        #expect(request.usesLanguageCorrection)
    }

    @Test(
        "a scanned Portuguese page keeps its accents", .spec("chat-attachments/scanned-page-in-another-language"),
        .disabled(if: isCI, "The CI virtual machine can't compile the text-recognition model; this runs on a real Mac"))
    func portugueseKeepsAccents() async throws {
        let sentence = "Atenção: o voo de volta é às 14h"
        let pdf = Fixtures.scannedPDF(text: sentence)
        let result = try await DocumentTextExtractor().extract(pdf, type: .pdf)
        #expect(result.text.contains(sentence), "Recognized: \(result.text)")
    }
}
