import AVFAudio
import Foundation
import IBuddyCore
import Speech
import Testing

@testable import IBuddyServices

/// Whether this machine can transcribe English (United States) on the device right now, with its speech data installed.
///
/// The system's own dictation data counts: the analyzer uses it even when `AssetInventory` reports the module as only
/// supported.
private func canTranscribeEnglish() async -> Bool {
    guard let transcriber = await Transcriber.resolve(DictationLanguage(identifier: "en-US")) else { return false }
    if await AssetInventory.status(forModules: [transcriber.module]) == .installed { return true }
    return await SpeechTranscriber.installedLocales.contains { $0.identifier(.bcp47) == "en-US" }
}

/// The real recognizer, with the transcriber the service picks, over a recorded clip instead of the microphone.
@Suite("On-device transcription")
struct SpeechTranscriptionTests {
    @Test(
        "a recorded clip comes out as settled text",
        .enabled("needs English (United States) speech data on this machine") { await canTranscribeEnglish() },
        .timeLimit(.minutes(1)))
    func recordedClipBecomesSettledText() async throws {
        let url = try #require(Bundle.module.url(forResource: "call-ana", withExtension: "wav"))
        let transcriber = try #require(await Transcriber.resolve(DictationLanguage(identifier: "en-US")))
        let analyzer = SpeechAnalyzer(modules: [transcriber.module])
        let recognitions = transcriber.recognitions()

        let file = try AVAudioFile(forReading: url)
        try await analyzer.start(inputAudioFile: file, finishAfterFile: true)

        var settled: [String] = []
        for try await recognition in recognitions where recognition.isFinal {
            settled.append(recognition.text)
        }
        let text = settled.joined(separator: " ").lowercased()
        #expect(text.contains("call an"), "Heard: \(text)")  // "Ana" or "Anna": both are right for a name heard
        #expect(text.contains("late"), "Heard: \(text)")
    }
}

@Suite("Microphone level")
struct AudioLevelTests {
    /// A mono buffer of `count` samples, all `value`.
    private static func buffer(_ value: Float, count: AVAudioFrameCount = 256) throws -> AVAudioPCMBuffer {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count))
        buffer.frameLength = count
        let samples = try #require(buffer.floatChannelData?[0])
        for index in 0..<Int(count) { samples[index] = value }
        return buffer
    }

    @Test("silence is 0, speech sits in the upper half, and anything loud enough is 1")
    func scale() throws {
        #expect(AudioLevel.of(try Self.buffer(0)) == 0)
        #expect(AudioLevel.of(try Self.buffer(0.0001)) == 0, "-80 dB is below the floor")
        #expect(abs(AudioLevel.of(try Self.buffer(0.01)) - 0.25) < 0.001, "-40 dB")
        #expect(abs(AudioLevel.of(try Self.buffer(0.1)) - 0.75) < 0.001, "-20 dB, like speech")
        #expect(AudioLevel.of(try Self.buffer(1)) == 1, "0 dB is capped at 1")
    }

    @Test("an empty buffer is silence")
    func emptyBuffer() throws {
        let buffer = try Self.buffer(0.5)
        buffer.frameLength = 0
        #expect(AudioLevel.of(buffer) == 0)
    }
}

@Suite("Download errors")
struct DownloadErrorTests {
    @Test("no connection is reported as offline, and anything else as a failed download")
    func mapping() {
        for code in [URLError.Code.notConnectedToInternet, .dataNotAllowed, .networkConnectionLost] {
            #expect(SpeechAnalyzerDictationService.downloadError(for: URLError(code)) == .offline, "\(code)")
        }
        #expect(SpeechAnalyzerDictationService.downloadError(for: URLError(.timedOut)) == .assetDownloadFailed)
        #expect(SpeechAnalyzerDictationService.downloadError(for: CocoaError(.fileNoSuchFile)) == .assetDownloadFailed)
    }
}
