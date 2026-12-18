internal import Foundation
internal import IBuddyCore
internal import IBuddyDesignSystem
internal import IBuddyPluginSDK

// MARK: - Committing what was heard

extension DictationModel {
    // MARK: Committing

    /// The one step every way of stopping runs: collect the last words, then write them into the draft.
    func commit(_ reason: Reason) async {
        if let commitTask {
            await commitTask.value
            return
        }
        guard phase == .listening else { return }
        // Nothing the recognizer sends from here on starts another commit, and the silence timer can't fire.
        phase = .finishing
        silenceTask?.cancel()
        silenceTask = nil
        let task = Task { await self.performCommit(reason) }
        commitTask = task
        await task.value
        commitTask = nil
    }

    func performCommit(_ reason: Reason) async {
        let events = eventsTask
        startTask?.cancel()
        if reason.needsFinish {
            await service.finish()
            // The recognizer gets one second to deliver its correction. After that the words stand as they are.
            if let events { await waitForEnd(of: events) }
        }
        // Anything the session still sends is too late and is ignored.
        sessionID += 1
        events?.cancel()
        if eventsRunning { await service.cancel() }
        eventsRunning = false
        write(reason)
    }

    func write(_ reason: Reason) {
        let locale = currentLanguage?.locale ?? .current
        let dictated = DictationInsertion.append(tail, to: committed, locale: locale).text
        committed = ""
        tail = ""
        level = 0
        let draft = chat.draft
        let range = indices(of: insertion, in: draft)
        if !dictated.isEmpty {
            let result = DictationInsertion.join(text: draft, range: range, insert: dictated, locale: locale)
            chat.draft = result.text
            let offset = result.text.distance(from: result.text.startIndex, to: result.cursor)
            selection = offset..<offset
            requestCursor(at: offset, focus: reason.focusesField)
        } else {
            requestCursor(at: insertion.lowerBound, focus: reason.focusesField)
        }
        phase = .idle
        notice = reason.notice
    }

    func requestCursor(at offset: Int, focus: Bool) {
        cursorToken += 1
        cursorRequest = CursorRequest(offset: offset, focus: focus, token: cursorToken)
    }

    func indices(of offsets: Range<Int>, in text: String) -> Range<String.Index> {
        let lower = text.index(text.startIndex, offsetBy: min(offsets.lowerBound, text.count))
        let upper = text.index(text.startIndex, offsetBy: min(offsets.upperBound, text.count))
        return lower..<upper
    }

    /// Waits until `task` is over or the wait for the last words runs out, whichever is first.
    func waitForEnd(of task: Task<Void, Never>) async {
        let gate = DictationGate()
        let waiter = Task {
            await task.value
            gate.open()
        }
        let timer = Task { [clock] in
            try? await clock.sleep(for: Self.finishWait)
            gate.open()
        }
        await gate.wait()
        waiter.cancel()
        timer.cancel()
    }
}
