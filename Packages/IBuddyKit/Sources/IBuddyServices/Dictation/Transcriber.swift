internal import IBuddyCore
internal import Speech

// MARK: - The transcriber in use

/// What the recognizer hears: text, and whether it is settled.
struct Recognition: Sendable {
    let text: String
    let isFinal: Bool
}

/// `SpeechTranscriber`, or `DictationTranscriber` for a language it doesn't handle.
enum Transcriber: Sendable {
    case speech(SpeechTranscriber)
    case dictation(DictationTranscriber)

    static func resolve(_ language: DictationLanguage) async -> Self? {
        if SpeechTranscriber.isAvailable,
            let locale = await SpeechTranscriber.supportedLocale(equivalentTo: language.locale)
        {
            // Fast results show words soon after they are spoken instead of waiting for more audio first.
            return .speech(
                SpeechTranscriber(
                    locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults],
                    attributeOptions: []))
        }
        if let locale = await DictationTranscriber.supportedLocale(equivalentTo: language.locale) {
            return .dictation(DictationTranscriber(locale: locale, preset: .progressiveLongDictation))
        }
        return nil
    }

    var module: any SpeechModule {
        switch self {
        case .speech(let transcriber): transcriber
        case .dictation(let transcriber): transcriber
        }
    }

    /// What the recognizer produces, as plain text.
    func recognitions() -> AsyncThrowingStream<Recognition, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    switch self {
                    case .speech(let transcriber):
                        for try await result in transcriber.results {
                            continuation.yield(
                                Recognition(text: String(result.text.characters), isFinal: result.isFinal))
                        }
                    case .dictation(let transcriber):
                        for try await result in transcriber.results {
                            continuation.yield(
                                Recognition(text: String(result.text.characters), isFinal: result.isFinal))
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
