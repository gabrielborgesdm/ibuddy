internal import Foundation
internal import IBuddyPluginSDK

/// What the four tools share.
enum CalendarToolSupport {
    /// Runs `body`, and turns any error the store throws into a result the model can read.
    ///
    /// The result is untrusted and holds only a fixed sentence, never the error's own text, which could carry
    /// text from the calendar. This matters most for `add_event`, which is declared trusted: an error that is
    /// thrown, rather than returned, keeps the tool's declared trust.
    static func guarded(_ body: () async throws -> ToolOutput) async throws -> ToolOutput {
        do {
            return try await body()
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return failure(error)
        }
    }

    static func failure(_ error: any Error) -> ToolOutput {
        let message = (error as? CalendarStoreError)?.errorDescription ?? "Calendar couldn't do that."
        var output = ToolOutput.error(message)
        output.trust = .untrusted
        return output
    }

    /// An error that holds no stored text, as a result.
    static func refusal(_ message: String) -> ToolOutput {
        .error(message)
    }

    static func mismatch() -> ToolOutput {
        refusal(
            "That isn't the event the user confirmed. List the events again, and give the id, title, start, repeats "
                + "and calendar exactly as listed.")
    }

    static func notFound() -> ToolOutput {
        refusal("That event wasn't found. It may have been changed or deleted. List the events again.")
    }

    static func restricted(_ restriction: EventRestriction) -> ToolOutput {
        switch restriction {
        case .otherPeople, .none:
            refusal("Events with other people have to be changed in Calendar. Tell the user to change it there.")
        case .readOnlyCalendar:
            refusal("That calendar can't be changed. Tell the user it is read-only.")
        }
    }

    /// The stored event a change or deletion names, or the refusal to return.
    ///
    /// The event must have the id and start given, and then match the whole identity the user confirmed.
    static func find(
        _ identity: EventIdentity, in store: any CalendarStore, zone: TimeZone
    ) async throws -> Found {
        guard let start = identity.start else { return .refused(mismatch()) }
        let candidates = try await store.occurrences(id: identity.id, near: start.date)
        guard !candidates.isEmpty else { return .refused(notFound()) }
        guard let occurrence = candidates.first(where: { EventPlanning.startsAt(identity, $0, in: zone) }),
            EventPlanning.matches(identity, occurrence, in: zone)
        else { return .refused(mismatch()) }
        return .found(occurrence)
    }

    /// The outcome of looking for the event a call named.
    enum Found {
        case found(EventItem)
        case refused(ToolOutput)
    }

    static var identityProperties: [String: JSONSchema] {
        [
            "id": .string(description: "The event's id, copied from list_events."),
            "title": .string(description: "The event's title, copied from list_events."),
            "start": .string(description: "The event's start, copied from list_events."),
            "repeats": .boolean(description: "Whether the event repeats, copied from list_events."),
            "calendar": .string(description: "The event's calendar, copied from list_events."),
        ]
    }

    static let identityRequired = ["id", "title", "start", "repeats", "calendar"]
}
