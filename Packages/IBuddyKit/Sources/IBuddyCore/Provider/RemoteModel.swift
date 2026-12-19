/// A model a provider's account offers, as its service lists it.
public struct RemoteModel: Sendable, Hashable, Codable, Identifiable {
    /// The identifier the service expects in a request.
    public let id: String
    /// The name shown to the user.
    public let displayName: String
    /// The context window in tokens, when the service reports it.
    public let contextWindow: Int?

    /// Creates a model description.
    public init(id: String, displayName: String, contextWindow: Int? = nil) {
        self.id = id
        self.displayName = displayName
        self.contextWindow = contextWindow
    }
}
