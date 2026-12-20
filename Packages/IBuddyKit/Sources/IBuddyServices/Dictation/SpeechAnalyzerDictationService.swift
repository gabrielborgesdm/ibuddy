internal import AVFAudio
public import Foundation
public import IBuddyCore
internal import Speech
internal import Synchronization
internal import os

/// Why dictation failed, for Console: an error's domain and code only, never what was heard.
private let log = Logger(subsystem: "dev.ibuddy", category: "dictation")

private func logFailure(_ what: StaticString, _ error: any Error) {
    let error = error as NSError
    log.error("\(what, privacy: .public) failed: \(error.domain, privacy: .public) \(error.code, privacy: .public)")
}

/// Dictation on the device, through `SpeechAnalyzer`.
///
/// It uses `SpeechTranscriber` and falls back to `DictationTranscriber` for a language the first one doesn't
/// handle. Audio is converted to the analyzer's format and handed over in memory. It is never written to disk
/// and never sent anywhere.
public final class SpeechAnalyzerDictationService: DictationService, Sendable {
    private let notifications: NotificationCenter
    private let session = Mutex<DictationSession?>(nil)

    /// Creates the service.
    ///
    /// - Parameter notifications: Where audio configuration changes and interruptions are posted.
    public init(notifications: NotificationCenter = .default) {
        self.notifications = notifications
    }

    public var isAvailable: Bool {
        get async {
            if SpeechTranscriber.isAvailable { return true }
            return !(await DictationTranscriber.supportedLocales).isEmpty
        }
    }

    public func supportedLanguages() async -> [DictationLanguage] {
        var locales = SpeechTranscriber.isAvailable ? await SpeechTranscriber.supportedLocales : []
        locales += await DictationTranscriber.supportedLocales
        var seen = Set<String>()
        return locales.map { DictationLanguage($0) }.filter { seen.insert($0.id).inserted }
    }

    public func installState(of language: DictationLanguage) async -> DictationInstallState {
        guard let transcriber = await Transcriber.resolve(language) else { return .unsupported }
        switch await AssetInventory.status(forModules: [transcriber.module]) {
        case .installed: return .installed
        case .supported, .downloading: return .notInstalled
        case .unsupported: return .unsupported
        @unknown default: return .unsupported
        }
    }

    public func prepare(_ language: DictationLanguage) -> AsyncThrowingStream<Double, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    guard let transcriber = await Transcriber.resolve(language) else {
                        throw DictationError.languageUnsupported
                    }
                    guard
                        let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber.module]
                        )
                    else {
                        continuation.finish()
                        return
                    }
                    let progress = request.progress
                    let watcher = Task {
                        while !Task.isCancelled {
                            continuation.yield(progress.fractionCompleted)
                            try? await Task.sleep(for: .milliseconds(150))
                        }
                    }
                    defer { watcher.cancel() }
                    try await request.downloadAndInstall()
                    continuation.yield(1)
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish(throwing: CancellationError())
                } catch let error as DictationError {
                    continuation.finish(throwing: error)
                } catch {
                    logFailure("Download", error)
                    continuation.finish(throwing: Self.downloadError(for: error))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public func start(language: DictationLanguage) -> AsyncThrowingStream<DictationEvent, any Error> {
        let (stream, events) = AsyncThrowingStream<DictationEvent, any Error>.makeStream()
        let new = DictationSession(language: language, events: events, notifications: notifications)
        let previous = session.withLock { current -> DictationSession? in
            defer { current = new }
            return current
        }
        let task = Task {
            // A session that was still running is over before the next one starts.
            await previous?.cancel()
            await new.run()
        }
        events.onTermination = { _ in
            task.cancel()
            Task { await new.cancel() }
        }
        return stream
    }

    public func finish() async {
        let current = session.withLock { $0 }
        await current?.finish()
    }

    public func cancel() async {
        let current = session.withLock { current -> DictationSession? in
            defer { current = nil }
            return current
        }
        await current?.cancel()
    }

    static func downloadError(for error: any Error) -> DictationError {
        let offline: Set<URLError.Code> = [.notConnectedToInternet, .dataNotAllowed, .networkConnectionLost]
        if let urlError = error as? URLError, offline.contains(urlError.code) { return .offline }
        return .assetDownloadFailed
    }
}

// MARK: - One session

/// One run of the microphone and the analyzer.
private actor DictationSession {
    private let language: DictationLanguage
    private let events: AsyncThrowingStream<DictationEvent, any Error>.Continuation
    private let notifications: NotificationCenter
    private let engine = AVAudioEngine()

    private var analyzer: SpeechAnalyzer?
    private var analyzerFormat: AVAudioFormat?
    private var input: AsyncStream<AnalyzerInput>.Continuation?
    private var resultsTask: Task<Void, Never>?
    private var configurationTask: Task<Void, Never>?
    private var interruptionTask: Task<Void, Never>?
    private var closing = false
    private var isOver = false
    private var isAudioSessionActive = false

    init(
        language: DictationLanguage, events: AsyncThrowingStream<DictationEvent, any Error>.Continuation,
        notifications: NotificationCenter
    ) {
        self.language = language
        self.events = events
        self.notifications = notifications
    }

    /// Starts listening.
    ///
    /// Anything that goes wrong ends the stream with an error.
    func run() async {
        do {
            try await begin()
        } catch is CancellationError {
            await teardown(throwing: nil)
        } catch let error as DictationError {
            await teardown(throwing: error)
        } catch {
            logFailure("Start", error)
            await teardown(throwing: DictationError.failed)
        }
    }

    /// Throws if the session was stopped while it waited.
    ///
    /// Every wait in ``begin()`` is followed by this check, so the microphone and the audio session are never
    /// taken by a session that has already ended.
    private func ensureStillWanted() throws {
        if isOver || closing || Task.isCancelled { throw CancellationError() }
    }

    private func begin() async throws {
        #if os(iOS)
            guard AVAudioApplication.shared.recordPermission == .granted else { throw DictationError.permissionDenied }
        #endif
        guard let transcriber = await Transcriber.resolve(language) else { throw DictationError.languageUnsupported }
        try ensureStillWanted()
        guard await AssetInventory.status(forModules: [transcriber.module]) == .installed else {
            throw DictationError.languageUnsupported
        }
        try ensureStillWanted()
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber.module]) else {
            throw DictationError.languageUnsupported
        }
        try ensureStillWanted()
        try activateAudioSession()

        let analyzer = SpeechAnalyzer(modules: [transcriber.module])
        self.analyzer = analyzer
        try await analyzer.prepareToAnalyze(in: format)
        try ensureStillWanted()
        let (inputs, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        self.analyzerFormat = format
        self.input = continuation

        // Results are consumed before the analyzer starts so none are missed.
        let recognitions = transcriber.recognitions()
        resultsTask = Task { [weak self, events] in
            do {
                for try await recognition in recognitions where !recognition.text.isEmpty {
                    events.yield(recognition.isFinal ? .settled(recognition.text) : .provisional(recognition.text))
                }
                events.yield(.ended)
                await self?.teardown(throwing: nil)
            } catch is CancellationError {
                await self?.teardown(throwing: nil)
            } catch {
                logFailure("Recognition", error)
                await self?.teardown(throwing: DictationError.failed)
            }
        }
        try await analyzer.start(inputSequence: inputs)
        try ensureStillWanted()
        try startCapturing()
        observeAudioChanges()
    }

    // MARK: Microphone

    private func activateAudioSession() throws {
        #if os(iOS)
            let session = AVAudioSession.sharedInstance()
            do {
                try session.setCategory(.playAndRecord, mode: .default, options: [.duckOthers, .allowBluetoothHFP])
                try session.setAllowHapticsAndSystemSoundsDuringRecording(true)
                try session.setActive(true)
                isAudioSessionActive = true
            } catch {
                throw DictationError.failed
            }
        #endif
    }

    private func startCapturing() throws {
        guard let analyzerFormat, let input else { throw DictationError.failed }
        let node = engine.inputNode
        let inputFormat = node.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0,
            let tap = TapProcessor(from: inputFormat, to: analyzerFormat, input: input, events: events)
        else { throw DictationError.failed }
        node.removeTap(onBus: 0)
        // The throwing tap of iOS and macOS 27. The SDK has no Swift refinement for it yet, so it is imported under
        // its `__` name, with the error parameter replaced by `()`.
        do {
            try node.__installTap(onBus: 0, bufferSize: 4096, format: inputFormat, error: ()) { buffer, _ in
                tap.process(buffer)
            }
        } catch { throw DictationError.failed }
        engine.prepare()
        do { try engine.start() } catch { throw DictationError.failed }
    }

    /// Watches for calls and Siri taking the microphone, and for headphones coming and going.
    private func observeAudioChanges() {
        let engine = engine
        let configurations = notifications.notifications(named: .AVAudioEngineConfigurationChange, object: engine)
            .map { _ in () }
        configurationTask = Task { [weak self] in
            for await _ in configurations { await self?.restartCapture() }
        }
        #if os(iOS)
            // A call or Siri taking the microphone deactivates the session (iOS 27 replaces the interruption
            // notification's "began" with this one).
            let interruptions = notifications.notifications(
                named: AVAudioSession.didBecomeInactiveNotification, object: AVAudioSession.sharedInstance()
            ).map { _ in () }
            interruptionTask = Task { [weak self] in
                for await _ in interruptions { await self?.interrupt() }
            }
        #endif
    }

    /// A route change stops the engine.
    ///
    /// Starts it again once, without telling the person.
    private func restartCapture() {
        guard !closing, !isOver else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        do { try startCapturing() } catch { interrupt() }
    }

    private func interrupt() {
        guard !closing, !isOver else { return }
        events.yield(.interrupted)
        Task { await self.teardown(throwing: nil) }
    }

    // MARK: Ending

    /// Stops capturing and lets the recognizer deliver what it holds.
    func finish() async {
        guard !closing, !isOver else { return }
        closing = true
        stopCapturing()
        input?.finish()
        let analyzer = analyzer
        // The analyzer takes its time to finalize. The session ends when its results do.
        Task { try? await analyzer?.finalizeAndFinishThroughEndOfInput() }
    }

    /// Stops now.
    func cancel() async {
        guard !isOver else { return }
        closing = true
        await teardown(throwing: nil)
    }

    private func teardown(throwing error: DictationError?) async {
        guard !isOver else { return }
        isOver = true
        stopCapturing()
        input?.finish()
        configurationTask?.cancel()
        interruptionTask?.cancel()
        resultsTask?.cancel()
        await analyzer?.cancelAndFinishNow()
        deactivateAudioSession()
        if let error { events.finish(throwing: error) } else { events.finish() }
    }

    private func stopCapturing() {
        configurationTask?.cancel()
        interruptionTask?.cancel()
        engine.inputNode.removeTap(onBus: 0)
        if engine.isRunning { engine.stop() }
    }

    private func deactivateAudioSession() {
        guard isAudioSessionActive else { return }
        isAudioSessionActive = false
        #if os(iOS)
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }
}

// MARK: - Audio

/// Converts what the microphone delivers into what the analyzer wants, and measures its level.
private final class TapProcessor: @unchecked Sendable {
    // SAFETY: AVAudioEngine calls the tap block one buffer at a time, and nothing else touches the converter.
    private let converter: AVAudioConverter
    private let outputFormat: AVAudioFormat
    private let input: AsyncStream<AnalyzerInput>.Continuation
    private let events: AsyncThrowingStream<DictationEvent, any Error>.Continuation

    init?(
        from inputFormat: AVAudioFormat, to outputFormat: AVAudioFormat, input: AsyncStream<AnalyzerInput>.Continuation,
        events: AsyncThrowingStream<DictationEvent, any Error>.Continuation
    ) {
        guard let converter = AVAudioConverter(from: inputFormat, to: outputFormat) else { return nil }
        self.converter = converter
        self.outputFormat = outputFormat
        self.input = input
        self.events = events
    }

    func process(_ buffer: AVAudioPCMBuffer) {
        events.yield(.level(AudioLevel.of(buffer)))
        let ratio = outputFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 64
        guard let converted = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: capacity) else { return }
        var supplied = false
        var error: NSError?
        let status = converter.convert(to: converted, error: &error) { _, inputStatus in
            if supplied {
                inputStatus.pointee = .noDataNow
                return nil
            }
            supplied = true
            inputStatus.pointee = .haveData
            return buffer
        }
        guard status != .error, error == nil, converted.frameLength > 0 else { return }
        input.yield(AnalyzerInput(buffer: converted))
    }
}
