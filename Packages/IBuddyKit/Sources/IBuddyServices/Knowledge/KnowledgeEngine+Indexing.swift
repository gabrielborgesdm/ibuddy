internal import Foundation
internal import IBuddyPluginSDK

/// Indexing: reading what changed, chunking it, and adding vectors.
extension KnowledgeEngine {
    /// How many passages are embedded in one call to the model.
    static let embeddingBatch = 16

    /// Starts indexing a source in the background, unless it is already being indexed.
    public func scheduleIndex(sourceID: String, force: Bool = false) {
        guard running[sourceID] == nil, entries[sourceID] != nil else { return }
        running[sourceID] = Task { [weak self] in
            await self?.runIndex(sourceID: sourceID, force: force)
            await self?.finished(sourceID)
        }
    }

    private func finished(_ sourceID: String) { running[sourceID] = nil }

    /// Brings a source's index up to date and waits until it is.
    ///
    /// - Parameters:
    ///   - sourceID: The source to bring up to date.
    ///   - force: Read every file again, and embed again every passage.
    public func index(sourceID: String, force: Bool = false) async {
        if let task = running[sourceID] {
            if !force {
                await task.value
                return
            }
            task.cancel()
            await task.value
        }
        scheduleIndex(sourceID: sourceID, force: force)
        await running[sourceID]?.value
    }

    /// Brings every source up to date, for launch, the app becoming active, and the background task.
    public func catchUp() async {
        for sourceID in entries.keys.sorted() { await index(sourceID: sourceID) }
    }

    /// Waits for every index run in progress.
    ///
    /// For tests.
    public func waitForIdle() async {
        for task in running.values { await task.value }
    }

    /// Keeps statuses current with the search model, and adds vectors once the model is ready.
    ///
    /// Runs until cancelled.
    public func observeSearchModel() async {
        for await state in embedding.stateUpdates() {
            modelState = state
            publish()
            if state == .ready {
                for sourceID in entries.keys.sorted() { await index(sourceID: sourceID) }
            }
        }
    }

    /// Asks iCloud for the files of a source that aren't downloaded yet.
    public func downloadMissingFiles(sourceID: String) async {
        guard let entry = entries[sourceID] else { return }
        for id in runtimes[sourceID]?.inCloud ?? [] { await entry.source.requestDownload(id) }
    }

    // MARK: The run

    func runIndex(sourceID: String, force: Bool) async {
        guard let entry = entries[sourceID] else { return }
        do {
            let store = try store(for: entry.owner)
            update(sourceID) {
                $0.phase = .indexing
                $0.done = 0
                $0.total = 0
            }
            publish()
            try await readChanges(of: entry, sourceID: sourceID, store: store, force: force)
            try Task.checkCancellation()
            try await addMeaning(sourceID: sourceID, store: store)
            let finishedAt = now()
            try store.setIndexedAt(finishedAt, sourceID: sourceID)
            update(sourceID) {
                $0.phase = .idle
                $0.updatedAt = finishedAt
            }
        } catch is CancellationError {
            update(sourceID) { $0.phase = .paused }
        } catch KnowledgeError.sourceNeedsAccess {
            // The status already says the user has to choose the folder again; it isn't a pause.
            update(sourceID) { $0.phase = .needsAccess }
        } catch KnowledgeError.protectedDataUnavailable {
            update(sourceID) { $0.phase = .paused }
        } catch {
            logger.error("Indexing failed: \(error.localizedDescription, privacy: .private)")
            update(sourceID) { $0.phase = .failed }
        }
        // However the run ended, what it indexed is what the status counts.
        if let store = stores[entry.owner] { refreshCounts(sourceID: sourceID, in: store) }
        publish()
    }

    private func readChanges(of entry: Entry, sourceID: String, store: KnowledgeStore, force: Bool) async throws {
        let stamps: [DocumentStamp]
        do {
            stamps = try await entry.source.inventory()
        } catch let error as FileAccessError {
            logger.error("Source folder unavailable: \(String(describing: error), privacy: .private)")
            throw KnowledgeError.sourceNeedsAccess
        }
        let stored = try store.documents(sourceID: sourceID)
        let current = Set(stamps.map(\.id))
        for id in stored.keys where !current.contains(id) { try store.deleteDocument(sourceID: sourceID, id: id) }

        var inCloud: [String] = []
        var todo: [DocumentStamp] = []
        for stamp in stamps where force || Self.hasChanged(stamp, since: stored[stamp.id]) {
            if stamp.isInCloud {
                inCloud.append(stamp.id)
                await entry.source.requestDownload(stamp.id)
            } else {
                todo.append(stamp)
            }
        }
        update(sourceID) {
            $0.total = todo.count
            $0.inCloud = inCloud
        }
        publish()
        let run = IndexRun(entry: entry, sourceID: sourceID, store: store, force: force)
        try await load(todo, inCloud: inCloud, stored: stored, in: run)
    }

    /// Whether a file differs from what the index holds: new, another size, or modified.
    private static func hasChanged(_ stamp: DocumentStamp, since known: StoredDocument?) -> Bool {
        guard let known else { return true }
        return known.size != stamp.size || abs(known.modified.timeIntervalSince(stamp.modified)) > 0.5
    }

    /// One run over a source.
    private struct IndexRun {
        /// The source being indexed.
        let entry: Entry
        let sourceID: String
        /// The index.
        let store: KnowledgeStore
        /// Whether a file that has not changed is replaced anyway.
        let force: Bool
    }

    /// Reads the changed files and replaces what the index holds of them.
    ///
    /// - Parameters:
    ///   - todo: The files to read.
    ///   - known: The files known to be in iCloud, which this adds to.
    ///   - stored: What the index held before this run.
    ///   - run: The run these files belong to.
    /// - Throws: ``CancellationError`` when the run is cancelled, or the error of the index.
    private func load(
        _ todo: [DocumentStamp], inCloud known: [String], stored: [String: StoredDocument], in run: IndexRun
    ) async throws {
        let (entry, sourceID, store, force) = (run.entry, run.sourceID, run.store, run.force)
        var inCloud = known
        var unreadable: [UnreadableFile] = []
        for (position, stamp) in todo.enumerated() {
            try Task.checkCancellation()
            do {
                let document = try await entry.source.load(stamp.id).normalized()
                if !force, stored[stamp.id]?.contentHash == document.contentHash {
                    try store.touchDocument(
                        sourceID: sourceID, id: stamp.id, size: stamp.size, modified: stamp.modified)
                } else {
                    try store.replaceDocument(
                        sourceID: sourceID, document: document, size: stamp.size, chunks: Chunker.chunks(for: document))
                }
            } catch SourceReadError.inCloud {
                inCloud.append(stamp.id)
                await entry.source.requestDownload(stamp.id)
            } catch SourceReadError.missing {
                try store.deleteDocument(sourceID: sourceID, id: stamp.id)
            } catch SourceReadError.unreadable(let reason) {
                unreadable.append(UnreadableFile(documentID: stamp.id, reason: reason))
            } catch let error as FileAccessError {
                if case .inCloud = error { inCloud.append(stamp.id) }
                unreadable.append(UnreadableFile(documentID: stamp.id, reason: Self.reason(for: error)))
            }
            update(sourceID) {
                $0.done = position + 1
                $0.inCloud = inCloud
            }
            if position % 10 == 9 { publish() }
        }
        try store.setUnreadable(sourceID: sourceID, files: unreadable)
        update(sourceID) {
            $0.unreadable = unreadable
            $0.inCloud = inCloud
        }
    }

    private static func reason(for error: FileAccessError) -> String {
        switch error {
        case .missing: "The file is gone"
        case .inCloud: "The file is still in iCloud"
        case .accessLost, .notGranted: "IBuddy can't open the folder"
        case .outsideFolder: "The file is outside the folder"
        case .exists: "A file is already there"
        case .hidden: "The file is in a hidden folder"
        }
    }

    // MARK: One document

    /// Reads one document of a source again, after its plugin changed it, so the next search sees the change.
    ///
    /// A document that is gone is removed. The passages of a new or changed one get their vectors now when the
    /// search model is loaded, and on the next index run when it isn't.
    func reindexDocument(sourceID: String, id: String) async throws {
        guard let entry = entries[sourceID] else { throw KnowledgeError.unknownSource(sourceID) }
        let store = try store(for: entry.owner)
        guard let stamp = try await entry.source.stamp(of: id) else {
            try store.deleteDocument(sourceID: sourceID, id: id)
            return
        }
        do {
            let document = try await entry.source.load(id).normalized()
            try store.replaceDocument(
                sourceID: sourceID, document: document, size: stamp.size, chunks: Chunker.chunks(for: document))
        } catch SourceReadError.missing {
            try store.deleteDocument(sourceID: sourceID, id: id)
            return
        }
        try await embedPending(sourceID: sourceID, store: store)
        refreshCounts(sourceID: sourceID, in: store)
        publish()
    }

    /// Adds vectors to the passages that lack them, when the model is already loaded, without showing progress.
    private func embedPending(sourceID: String, store: KnowledgeStore) async throws {
        guard let embedder = await embedding.embedder(within: .zero) else { return }
        while true {
            let batch = try store.pending(sourceID: sourceID, embedder: embedder.identifier, limit: Self.embeddingBatch)
            if batch.isEmpty { return }
            let vectors = try await embedder.embed(documents: batch.map { ($0.title, $0.textToEmbed) })
            guard vectors.count == batch.count else { return }
            try store.setVectors(zip(batch, vectors).map { (id: $0.id, vector: $1) }, embedder: embedder.identifier)
        }
    }

    // MARK: Meaning

    /// Adds vectors to every passage that lacks one from the current embedder, when there is one.
    private func addMeaning(sourceID: String, store: KnowledgeStore) async throws {
        guard let embedder = await embedding.embedder(within: nil) else { return }
        let total = try store.pendingCount(sourceID: sourceID, embedder: embedder.identifier)
        guard total > 0 else { return }
        let documents = max(try store.documents(sourceID: sourceID).count, 1)
        let chunks = max(try store.chunkCount(sourceID: sourceID), 1)
        update(sourceID) {
            $0.phase = .addingMeaning
            $0.total = documents
            $0.done = 0
        }
        publish()
        var remaining = total
        while true {
            try Task.checkCancellation()
            let batch = try store.pending(sourceID: sourceID, embedder: embedder.identifier, limit: Self.embeddingBatch)
            if batch.isEmpty { break }
            let vectors = try await embedder.embed(documents: batch.map { ($0.title, $0.textToEmbed) })
            guard vectors.count == batch.count else { break }
            try store.setVectors(
                zip(batch, vectors).map { (id: $0.id, vector: $1) }, embedder: embedder.identifier)
            remaining = max(remaining - batch.count, 0)
            let done = Int(Double(documents) * Double(chunks - min(remaining, chunks)) / Double(chunks))
            update(sourceID) { $0.done = done }
            publish()
        }
    }
}
