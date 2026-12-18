public import Foundation

/// A language the person can dictate in.
///
/// It wraps a `Locale`, so a region variant such as Portuguese (Brazil) is its own language.
public struct DictationLanguage: Sendable, Hashable, Identifiable {
    /// The locale that is recognized.
    public let locale: Locale

    /// Creates a language from a locale.
    public init(_ locale: Locale) {
        // One spelling per language, so `pt_BR` and `pt-BR` are the same language.
        self.locale = Locale(identifier: locale.identifier(.bcp47))
    }

    /// Creates a language from a BCP-47 identifier such as `pt-BR`.
    public init(identifier: String) { self.init(Locale(identifier: identifier)) }

    /// The BCP-47 identifier, for example `pt-BR`.
    ///
    /// It is the stable id the language is remembered by.
    public var id: String { locale.identifier(.bcp47) }

    /// The name in the app's language, with its region, for example "Portuguese (Brazil)".
    public var displayName: String {
        Locale.current.localizedString(forIdentifier: locale.identifier) ?? id
    }

    /// The name in the language itself, for example "português (Brasil)".
    public var nativeName: String {
        locale.localizedString(forIdentifier: locale.identifier) ?? id
    }

    /// A short code for tight spaces, for example `PT`.
    public var shortCode: String {
        (locale.language.languageCode?.identifier ?? id).uppercased()
    }

    /// Whether the native name differs from ``displayName``, so it is worth showing as a second line.
    public var showsNativeName: Bool {
        nativeName.compare(displayName, options: [.caseInsensitive, .diacriticInsensitive]) != .orderedSame
    }

    /// Whether `query` matches either name or the code, ignoring case and accents.
    public func matches(_ query: String) -> Bool {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return true }
        return [displayName, nativeName, id].contains {
            $0.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
    }
}

/// Whether the speech data for a language is on the device.
public enum DictationInstallState: Sendable, Hashable {
    /// Ready to use.
    case installed
    /// Supported, but needs a one-time download.
    case notInstalled
    /// The device can't transcribe it.
    case unsupported
}

/// Why dictation couldn't start or had to stop.
public enum DictationError: Error, Sendable, Hashable {
    /// Microphone or speech recognition access was refused.
    case permissionDenied
    /// The language can't be transcribed on this device.
    case languageUnsupported
    /// The one-time download of the language failed.
    case assetDownloadFailed
    /// The language needs a download and the device is offline.
    case offline
    /// Recognition failed while listening.
    case failed
}

/// What a dictation session reports while it listens.
public enum DictationEvent: Sendable, Hashable {
    /// The text heard since the last settled text. It replaces the previous provisional text.
    case provisional(String)
    /// A span of text that will no longer change.
    case settled(String)
    /// The loudness of the microphone, from 0 to 1.
    case level(Float)
    /// Something else took the microphone, such as a call. The session is over.
    case interrupted
    /// The session finished and delivered everything.
    case ended
}

/// Turns speech into text on the device.
///
/// A service runs one session at a time. Audio never leaves the device and is never saved. The dictation
/// model in the UI layer owns what to do with the text, so a service only reports what it hears.
public protocol DictationService: Sendable {
    /// Whether this device can transcribe on-device at all.
    var isAvailable: Bool { get async }

    /// Every language the device supports, installed or not.
    func supportedLanguages() async -> [DictationLanguage]

    /// Whether the speech data for `language` is on the device.
    func installState(of language: DictationLanguage) async -> DictationInstallState

    /// Downloads the speech data for `language`.
    ///
    /// The stream reports progress from 0 to 1 and finishes when the data is ready. It throws
    /// ``DictationError/offline`` or ``DictationError/assetDownloadFailed``. Cancelling the consumer cancels the download.
    func prepare(_ language: DictationLanguage) -> AsyncThrowingStream<Double, any Error>

    /// Starts listening in `language`.
    ///
    /// The stream ends after ``DictationEvent/ended`` or ``DictationEvent/interrupted``, or throws a
    /// ``DictationError``.
    func start(language: DictationLanguage) -> AsyncThrowingStream<DictationEvent, any Error>

    /// Stops capturing and lets the recognizer deliver the text it still holds, then ends the session.
    func finish() async

    /// Stops now, dropping what the recognizer still holds.
    func cancel() async
}

/// Remembers the languages the person dictated in.
///
/// The first entry is the current language, so there is no separate "current language" that could disagree.
public protocol DictationLanguageMemory: Sendable {
    /// BCP-47 identifiers, most recent first, at most ``DictationLanguageMemoryLimit/count``.
    var recentDictationLocales: [String] { get }

    /// Moves `identifier` to the front, adding it if it is new and dropping the oldest beyond the limit.
    func useDictationLocale(_ identifier: String)

    /// Forgets `identifier`, for a language the device no longer supports.
    func forgetDictationLocale(_ identifier: String)
}

/// How many recent dictation languages are remembered.
public enum DictationLanguageMemoryLimit {
    /// The last four.
    public static let count = 4
}
