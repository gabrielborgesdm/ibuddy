public import Foundation
public import IBuddyCore

extension ChatGPTAccount {
    /// The model a turn may use.
    ///
    /// It is `nil` until the user has accepted the welcome sheet, so nothing is sent to OpenAI before then.
    public nonisolated var modelForTurns: String? {
        preferences.chatGPTWelcomeShown ? preferences.chatGPTModel : nil
    }

    /// The context window of the model `slug`, when the last model list reported one.
    ///
    /// It is `nil` until the list has been read, and for a model the list doesn't hold.
    public nonisolated func contextWindow(for slug: String) -> Int? {
        listing.withLock { $0.windows[slug] }
    }

    /// Whether the last model list holds `slug`.
    ///
    /// It is `true` while no list has been read, so the first turn after launch is left to OpenAI to judge.
    public nonisolated func isOffered(_ slug: String) -> Bool {
        listing.withLock { !$0.rejected.contains(slug) && ($0.ids.isEmpty || $0.ids.contains(slug)) }
    }

    /// Whether the provider may offer web search with the model `slug`.
    ///
    /// It is `true` until OpenAI refuses search for that model on this account.
    public nonisolated func allowsWebSearch(_ slug: String) -> Bool {
        listing.withLock { !$0.searchRefused.contains(slug) }
    }

    /// Records that OpenAI refused web search for the model `slug`, so later requests don't offer it.
    public nonisolated func webSearchRefused(_ slug: String) {
        _ = listing.withLock { $0.searchRefused.insert(slug) }
        logSink.log(.info, "ChatGPT: OpenAI refused web search for this account, so answers go without it")
    }

    /// The launch work: the launch check, then a fresh model list for a signed-in account.
    public func prepareForLaunch() async {
        await prepare()
        if await state.isSignedIn { await refreshModels(rejecting: nil) }
    }

    /// The models the account offered the last time the list was read.
    public func availableModels() -> [RemoteModel] { models }

    /// The model the user chose, if any.
    public func chosenModelID() -> String? { preferences.chatGPTModel }

    /// The name of a chosen model that is gone from the list, until the user acknowledges it by choosing again.
    public func removedModelName() -> String? { removedModel }

    /// Chooses a model for the next turns.
    public func chooseModel(_ id: String) {
        preferences.chatGPTModel = id
        removedModel = nil
    }

    /// Whether the user has tapped Continue on the welcome sheet.
    public func welcomeAccepted() -> Bool { preferences.chatGPTWelcomeShown }

    /// Records that the user tapped Continue on the welcome sheet.
    public func acceptWelcome() { preferences.chatGPTWelcomeShown = true }

    /// The page where the user controls how much of their plan IBuddy may use.
    public func usageSettingsURL() -> URL? { configuration.usageSettings }

    /// Reads the model list and keeps the chosen model valid.
    ///
    /// If the chosen model is missing from the list, or `rejected` names it, the default is selected and the
    /// old name is kept for Settings to mention. A list that can't be read changes nothing.
    public func refreshModels(rejecting rejected: String? = nil) async {
        await prepare()
        if let rejected { listing.withLock { _ = $0.rejected.insert(rejected) } }
        guard await storedSession() != nil, let list = try? await modelList(), !list.isEmpty else { return }
        models = list
        listing.withLock {
            $0.ids = Set(list.map(\.id))
            $0.windows = Dictionary(
                list.compactMap { model in model.contextWindow.map { (model.id, $0) } },
                uniquingKeysWith: { first, _ in first })
        }
        let chosen = preferences.chatGPTModel
        let stillValid = chosen.map { id in id != rejected && list.contains { $0.id == id } } ?? false
        guard !stillValid else { return }
        if let chosen {
            removedModel = list.first { $0.id == chosen }?.displayName ?? chosen
        }
        let candidates = list.filter { $0.id != rejected }
        preferences.chatGPTModel = Self.defaultModel(in: candidates.isEmpty ? list : candidates).id
    }

    /// The newest `gpt-` model in the list, or the first one when none is named that way.
    static func defaultModel(in list: [RemoteModel]) -> RemoteModel {
        func version(_ id: String) -> Double? {
            guard id.hasPrefix("gpt-") else { return nil }
            let digits = id.dropFirst(4).prefix { $0.isNumber || $0 == "." }
            return Double(digits)
        }
        let newest = list.compactMap { model in version(model.id).map { (model, $0) } }
            .reduce(nil as (RemoteModel, Double)?) { best, next in
                guard let best else { return next }
                return next.1 > best.1 ? next : best
            }
        return newest?.0 ?? list[0]
    }

    /// Reads `GET /models`, renewing the session once if OpenAI rejects the token.
    private func modelList() async throws -> [RemoteModel] {
        var token = try await accessToken()
        var renewed = false
        while true {
            guard let base = configuration.apiBase else { throw ProviderError.unknown }
            var request = URLRequest(url: base.appending(path: "models"))
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            let (data, response): (Data, HTTPURLResponse)
            do {
                (data, response) = try await http.send(request)
            } catch {
                throw Self.providerError(for: error)
            }
            switch response.statusCode {
            case 200:
                return Self.parseModels(data)
            case 401 where !renewed:
                renewed = true
                token = try await renewAfterRejection(of: token)
            case 401:
                await endSession(.signedOut)
                throw ProviderError.unavailable(.signedOut)
            case 500..<600:
                throw ProviderError.unavailable(.serviceUnavailable)
            default:
                if Self.errorCode(in: data) == "subscription_sharing_user_not_eligible" {
                    await endSession(.planNotEligible)
                    throw ProviderError.unavailable(.planNotEligible)
                }
                throw ProviderError.unknown
            }
        }
    }

    static func parseModels(_ data: Data) -> [RemoteModel] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let entries = (object["models"] ?? object["data"]) as? [[String: Any]]
        else { return [] }
        return entries.compactMap { entry in
            guard entry["visibility"] as? String == "list",
                let id = (entry["slug"] ?? entry["id"]) as? String
            else { return nil }
            let window = (entry["context_window"] as? Int) ?? (entry["context_window"] as? Double).map(Int.init)
            return RemoteModel(
                id: id, displayName: (entry["display_name"] as? String) ?? id, contextWindow: window)
        }
    }
}
