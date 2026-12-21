public import Foundation
internal import IBuddyCore
public import IBuddyPluginSDK
internal import IBuddyServices
public import Observation

/// Settings › Sources: the connected sources and what the user can do with them.
///
/// It follows the status the engine publishes. It holds no source of its own.
@Observable @MainActor
public final class SourcesModel {
    /// A question the screen asks before it goes on.
    public enum Alert: Sendable, Hashable, Identifiable {
        case downloadModel(megabytes: Int)
        case useCellular(megabytes: Int)

        public var id: String {
            switch self {
            case .downloadModel: "download"
            case .useCellular: "cellular"
            }
        }
    }

    /// Something the user must confirm.
    public enum Confirmation: Sendable, Hashable, Identifiable {
        case reindex(sourceID: String)
        case disconnect(sourceID: String)

        public var id: String {
            switch self {
            case .reindex(let id): "reindex-\(id)"
            case .disconnect(let id): "disconnect-\(id)"
            }
        }

        /// The source the question is about.
        var sourceID: String {
            switch self {
            case .reindex(let id), .disconnect(let id): id
            }
        }
    }

    /// One plugin's place on the screen.
    public struct Group: Identifiable, Sendable {
        public var id: String { connector.pluginID }
        public let connector: any SourceConnector
        public let sources: [SourceStatus]
    }

    public private(set) var statuses: [SourceStatus]
    public private(set) var groups: [Group] = []
    public var alert: Alert?
    public var confirmation: Confirmation?
    /// The text of a connection that failed, such as "This folder isn't an Obsidian vault", or of a change that
    /// couldn't be made (the cloud switch, Disconnect).
    public var connectionError: String?
    /// The plugin whose section shows ``connectionError``.
    public internal(set) var errorPluginID: String?
    /// Whether a folder is being connected: the screen shows progress and doesn't offer Choose meanwhile.
    public private(set) var isConnecting = false
    /// The plugin a folder is being chosen for, with the source being chosen again, if any.
    ///
    /// It outlives the picker: SwiftUI closes the picker before it hands over the folder, so `connect(folder:)`
    /// still needs to know who asked.
    public private(set) var choosing: (pluginID: String, sourceID: String?)?
    /// The vaults to choose between when the folder holds several, shown as one button each.
    ///
    /// The folder is kept, with its access, so choosing doesn't open the picker again.
    public internal(set) var choices: [String] = []
    /// Who asked for the folder that failed, so a failed connection can offer to choose again.
    public private(set) var lastAttempt: (pluginID: String, sourceID: String?)?
    private var chosenFolder: URL?
    /// Whether the folder picker is open.
    public var isPickingFolder = false
    /// The source whose unreadable files are listed.
    public var showingUnreadable: SourceStatus?
    private(set) var modelMegabytes = 273

    private let controller: any SourcesControlling
    private let connectors: [any SourceConnector]

    public init(controller: any SourcesControlling, statuses: [SourceStatus] = []) {
        self.controller = controller
        self.connectors = controller.connectors()
        self.statuses = statuses
        regroup()
    }

    /// Follows the engine's status for as long as the task runs.
    public func observe() async {
        modelMegabytes = max(Int(await controller.modelDownloadSize() / 1_000_000), 1)
        for await update in controller.statusUpdates() {
            statuses = update
            regroup()
        }
    }

    private func regroup() {
        groups = connectors.map { connector in
            Group(connector: connector, sources: statuses.filter { $0.ownerPluginID == connector.pluginID })
        }
    }

    /// The model's state as the screen shows it: the first source's, since they share one model.
    var modelState: SearchModelState? { statuses.first?.model }

    /// Whether the search model is on its way: waiting for Wi-Fi, downloading or being prepared.
    var isDownloadingModel: Bool {
        switch modelState {
        case .waitingForWiFi?, .downloading?, .preparing?: true
        default: false
        }
    }

    /// The search model's row, if it has something to say.
    var modelRow: (content: SourceStatusContent, action: SourceRowAction?)? {
        modelState.flatMap { SourcesCopy.model($0, megabytes: modelMegabytes) }
    }

    // MARK: Connecting

    public func chooseFolder(for pluginID: String, replacing sourceID: String? = nil) {
        choosing = (pluginID, sourceID)
        isPickingFolder = true
    }

    /// The user picked `folder`.
    public func connect(folder: URL) async {
        guard let (pluginID, sourceID) = choosing, let connector = connectors.first(where: { $0.pluginID == pluginID })
        else { return }
        choosing = nil
        lastAttempt = (pluginID, sourceID)
        choices = []
        chosenFolder = folder
        connectionError = nil
        isConnecting = true
        defer { isConnecting = false }
        do {
            if let sourceID {
                try await connector.reconnect(sourceID: sourceID, folder: folder)
            } else {
                _ = try await connector.connect(folder: folder)
            }
            succeeded()
            await offerTheModelIfNeeded()
        } catch let error as SourceConnectionError {
            fail(error.message, plugin: pluginID)
            choices = error.choices
        } catch {
            fail(Self.message(for: error), plugin: pluginID)
        }
    }

    /// Shows `message` in the section of `plugin`.
    private func fail(_ message: String, plugin: String) {
        connectionError = message
        errorPluginID = plugin
    }

    /// The words for an error: its own message, or the String Catalog's for its key, or the generic one.
    static func message(for error: any Error) -> String {
        if let error = error as? SourceConnectionError, !error.message.isEmpty { return error.message }
        if let keyed = error as? any UserFacingError {
            return String(localized: String.LocalizationValue(keyed.userMessageKey), bundle: .module)
        }
        return String(localized: "sources.connect.failed", bundle: .module)
    }

    /// The user tapped one of the vaults of the folder they picked.
    public func choose(_ choice: String) async {
        guard let (pluginID, sourceID) = lastAttempt, let folder = chosenFolder,
            let connector = connectors.first(where: { $0.pluginID == pluginID })
        else { return }
        connectionError = nil
        isConnecting = true
        defer { isConnecting = false }
        do {
            _ = try await connector.choose(choice, in: folder, replacing: sourceID)
            succeeded()
            await offerTheModelIfNeeded()
        } catch {
            fail(Self.message(for: error), plugin: pluginID)
            choices = []
        }
    }

    /// Opens the picker again after a connection failed.
    public func chooseAgain() {
        guard let (pluginID, sourceID) = lastAttempt else { return }
        connectionError = nil
        errorPluginID = nil
        choices = []
        chosenFolder = nil
        chooseFolder(for: pluginID, replacing: sourceID)
    }

    private func succeeded() {
        connectionError = nil
        errorPluginID = nil
        choices = []
        chosenFolder = nil
        lastAttempt = nil
    }

    /// After a source is connected, asks whether to download the search model, when it isn't on the device.
    ///
    /// It asks the model itself: the sources' status may not have arrived yet, and a build that bundles the model
    /// never asks.
    private func offerTheModelIfNeeded() async {
        if await controller.modelState() == .notDownloaded { alert = .downloadModel(megabytes: modelMegabytes) }
    }

    // MARK: Actions

    public func perform(_ action: SourceRowAction, on status: SourceStatus) {
        switch action {
        case .chooseAgain: chooseFolder(for: status.ownerPluginID, replacing: status.id)
        case .tryAgain, .reindex: Task { await controller.reindex(sourceID: status.id) }
        case .downloadFiles: Task { await controller.downloadMissingFiles(sourceID: status.id) }
        case .showUnreadable: showingUnreadable = status
        case .downloadModel: alert = .downloadModel(megabytes: modelMegabytes)
        case .cancel: Task { await controller.cancelModelDownload() }
        }
    }

    /// The search model's own button.
    public func performOnModel(_ action: SourceRowAction) {
        switch action {
        case .tryAgain: startDownload(allowCellular: false)
        case .cancel: Task { await controller.cancelModelDownload() }
        case .downloadModel: alert = .downloadModel(megabytes: modelMegabytes)
        default: break
        }
    }

    public func answer(_ alert: Alert, accepting: Bool) {
        self.alert = nil
        switch alert {
        case .downloadModel: if accepting { startDownload(allowCellular: false) }
        case .useCellular(let megabytes):
            _ = megabytes
            if accepting { startDownload(allowCellular: true) } else { Task { await controller.waitForWiFi() } }
        }
    }

    private func startDownload(allowCellular: Bool) {
        Task {
            switch await controller.startModelDownload(allowCellular: allowCellular) {
            case .needsCellularConsent: alert = .useCellular(megabytes: modelMegabytes)
            case .started, .noStorage, .alreadyAvailable: break
            }
        }
    }

    public func setCloudAllowed(_ allowed: Bool, for status: SourceStatus) {
        Task {
            do {
                try await controller.setCloudAllowed(allowed, sourceID: status.id)
            } catch {
                fail(Self.message(for: error), plugin: status.ownerPluginID)
            }
        }
    }

    /// The name of a connected source, for the questions that name it.
    func name(ofSource sourceID: String) -> String {
        statuses.first(where: { $0.id == sourceID })?.name ?? ""
    }

    /// The user chose Cancel (or dismissed the question): nothing is done.
    public func cancelConfirmation() {
        confirmation = nil
    }

    public func confirm(_ confirmation: Confirmation) {
        self.confirmation = nil
        switch confirmation {
        case .reindex(let id): Task { await controller.reindex(sourceID: id) }
        case .disconnect(let id):
            guard let status = statuses.first(where: { $0.id == id }),
                let connector = connectors.first(where: { $0.pluginID == status.ownerPluginID })
            else { return }
            Task {
                do {
                    try await connector.disconnect(sourceID: id)
                } catch {
                    fail(Self.message(for: error), plugin: status.ownerPluginID)
                }
            }
        }
    }
}
