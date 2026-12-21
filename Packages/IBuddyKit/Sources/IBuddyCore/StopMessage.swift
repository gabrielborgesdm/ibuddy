internal import Foundation

/// What the chat and quick actions say when a provider can't serve a turn, apart from the reasons a provider
/// reports for itself (see ``UnavailableReason``).
public enum StopMessage {
    /// `provider` couldn't be reached.
    public static func network(_ provider: String) -> String { localized("stop.network \(provider)") }

    /// `provider` is limiting requests.
    public static func rateLimited(_ provider: String) -> String { localized("stop.rateLimited \(provider)") }

    /// The on-device model's safety filter declined the turn.
    ///
    /// With images in the turn, it says a new chat starts without them: they are sent again with every message.
    public static func declined(withImages: Bool) -> String {
        localized(withImages ? "stop.declined.images" : "stop.declined")
    }

    /// `provider` doesn't offer the model the user chose.
    public static func modelNotOffered(_ provider: String) -> String { localized("stop.modelNotOffered \(provider)") }

    /// The turn has data that can't leave the device.
    public static var dataMustStayOnDevice: String { localized("stop.dataMustStayOnDevice") }

    /// `provider` can't read images, and the turn has some.
    public static func cannotReadImages(_ provider: String) -> String { localized("stop.cannotReadImages \(provider)") }

    /// No available model can read the turn's images.
    public static var noModelCanReadImages: String { localized("stop.noModelCanReadImages") }

    /// `provider` can take only `limit` images in one message.
    public static func tooManyImages(_ provider: String, limit: Int) -> String {
        localized("stop.tooManyImages \(provider) \(limit)")
    }
}

/// The titles of conversations that start with attachments and no text.
public enum AttachmentTitle {
    /// "lease.pdf", or "lease.pdf and 2 more" when `others` more files came with it.
    public static func document(_ name: String, others: Int) -> String {
        others > 0 ? localized("title.documentAndMore \(name) \(others)") : name
    }

    /// "Photo" for one image, "3 photos" for several.
    public static func photos(_ count: Int) -> String {
        count == 1 ? localized("title.photo") : localized("title.photos \(count)")
    }
}

/// What the chat says while a tool runs.
public enum ToolStatusText {
    /// "Using Reminders…", for a tool that gives no text of its own.
    public static func using(_ plugin: String) -> String { localized("tool.progress.using \(plugin)") }
    /// "Searching the web…", while the model searches the web inside its response.
    public static var searchingWeb: String { localized("tool.progress.searchingWeb") }
}
