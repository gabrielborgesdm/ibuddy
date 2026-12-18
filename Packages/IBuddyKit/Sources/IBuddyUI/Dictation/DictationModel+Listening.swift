internal import Foundation
internal import IBuddyCore
internal import IBuddyDesignSystem
internal import IBuddyPluginSDK

// MARK: - Starting, and what the recognizer sends

extension DictationModel {
    // MARK: Starting

    func begin(language requested: DictationLanguage?, afterCommit: Bool = false, generation: Int? = nil) async {
        let generation = generation ?? self.generation
        guard phase == .idle, !isRequesting, generation == self.generation else { return }
        isRequesting = true
        defer { isRequesting = false }
        // Each answer can arrive after the chat was left. Then nothing starts.
        var stopped: Bool { generation != self.generation }
        if !afterCommit {
            let access = await askForAccess()
            guard !stopped else { return }
            if case .denied(let notice) = access {
                self.notice = notice
                return
            }
        }
        if supportedLanguages.isEmpty { await loadSupportedLanguages() }
        guard !stopped, let language = languageToUse(requested) else { return }
        let state = await service.installState(of: language)
        guard !stopped else { return }
        switch state {
        case .installed: startListening(in: language)
        case .notInstalled: download(language)
        case .unsupported: await replace(language, unless: { stopped })
        }
    }

    /// The language that was asked for, or the current one, or `nil` with a notice if there is none.
    func languageToUse(_ requested: DictationLanguage?) -> DictationLanguage? {
        resolveCurrentLanguage()
        guard let language = requested ?? currentLanguage else {
            notice = .failed
            return nil
        }
        return language
    }

    /// Listens in another language, because `language` is gone.
    ///
    /// The next recent language that is still supported is used, or else the default one.
    func replace(_ language: DictationLanguage, unless stopped: () -> Bool) async {
        memory.forgetDictationLocale(language.id)
        await loadSupportedLanguages()
        resolveCurrentLanguage()
        guard let fallback = currentLanguage, fallback != language,
            await service.installState(of: fallback) == .installed
        else {
            notice = .failed
            return
        }
        guard !stopped() else { return }
        startListening(in: fallback)
    }

    enum Access {
        case granted
        case denied(Notice)
    }

    func askForAccess() async -> Access {
        switch await permissions.request(.microphone) {
        case .granted: break
        case .denied: return .denied(.microphoneDenied)
        case .needsForeground: return .denied(.failed)
        }
        switch await permissions.request(.speech) {
        case .granted: return .granted
        case .denied: return .denied(.speechDenied)
        case .needsForeground: return .denied(.failed)
        }
    }

    func download(_ language: DictationLanguage) {
        phase = .preparing
        downloadProgress = nil
        currentLanguage = language
        let stream = service.prepare(language)
        downloadTask = Task { [weak self] in
            do {
                for try await progress in stream {
                    guard let self, self.phase == .preparing else { return }
                    self.downloadProgress = progress
                }
                guard let self, self.phase == .preparing, !Task.isCancelled else { return }
                self.notInstalled.remove(language.id)
                self.phase = .idle
                self.downloadProgress = nil
                self.startListening(in: language)
            } catch is CancellationError {
                return
            } catch {
                guard let self, self.phase == .preparing else { return }
                self.phase = .idle
                self.downloadProgress = nil
                self.failedDownload = language
                self.notice = (error as? DictationError) == .offline ? .offline : .downloadFailed
            }
        }
    }

    func startListening(in language: DictationLanguage) {
        sessionID += 1
        let id = sessionID
        currentLanguage = language
        memory.useDictationLocale(language.id)
        recentLanguages = memory.recentDictationLocales.compactMap { identifier in
            supportedLanguages.first { $0.id == identifier }
        }
        committed = ""
        tail = ""
        level = 0
        insertion = selectionForInsert()
        phase = .listening
        restartSilenceTimer(for: id)
        startTask = Task { [weak self] in
            guard let self else { return }
            // VoiceOver must finish speaking first, or the microphone transcribes it.
            if self.announcer.isVoiceOverRunning {
                await self.announcer.announce(String(localized: "dictation.listening.announcement", bundle: .module))
            }
            guard self.sessionID == id, self.phase == .listening else { return }
            self.consume(self.service.start(language: language), session: id)
        }
    }

    /// Where the words go: over the selection, or at the cursor, or at the end if the field never had focus.
    func selectionForInsert() -> Range<Int> {
        let count = chat.draft.count
        guard let selection else { return count..<count }
        let lower = min(selection.lowerBound, count)
        return lower..<min(selection.upperBound, count)
    }

    func consume(_ stream: AsyncThrowingStream<DictationEvent, any Error>, session id: Int) {
        eventsRunning = true
        eventsTask = Task { [weak self] in await self?.runEvents(stream, session: id) }
    }

    func runEvents(_ stream: AsyncThrowingStream<DictationEvent, any Error>, session id: Int) async {
        defer { if sessionID == id { eventsRunning = false } }
        do {
            for try await event in stream {
                guard sessionID == id else { return }
                await handle(event)
            }
            guard sessionID == id, phase == .listening else { return }
            await commit(.ended)
        } catch {
            guard sessionID == id, phase == .listening else { return }
            await commit(.failed((error as? DictationError) ?? .failed))
        }
    }

    func handle(_ event: DictationEvent) async {
        guard phase == .listening || phase == .finishing else { return }
        switch event {
        case .provisional(let text):
            tail = text
            restartSilenceTimer(for: sessionID)
        case .settled(let text):
            // What settled is final. The words that were provisional are replaced, never added twice.
            let locale = currentLanguage?.locale ?? .current
            committed = DictationInsertion.append(text, to: committed, locale: locale).text
            tail = ""
            restartSilenceTimer(for: sessionID)
        case .level(let value): level = value
        case .interrupted: if phase == .listening { await commit(.interrupted) }
        case .ended: if phase == .listening { await commit(.ended) }
        }
    }

    // MARK: Silence

    func restartSilenceTimer(for id: Int) {
        silenceTask?.cancel()
        silenceTask = Task { [weak self, clock] in
            do { try await clock.sleep(for: Self.silenceTimeout) } catch { return }
            guard let self, self.sessionID == id, self.phase == .listening else { return }
            await self.commit(.silence)
        }
    }
}
