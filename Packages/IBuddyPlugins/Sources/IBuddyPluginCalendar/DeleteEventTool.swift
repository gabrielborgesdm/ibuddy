internal import Foundation
public import IBuddyPluginSDK

/// Deletes one event, after the user confirms.
struct DeleteEventTool: AssistantTool {
    let name = "delete_event"
    let description =
        "Deletes one event from the user's calendar. First call list_events, then copy the event's id, title, start, "
        + "repeats and calendar exactly as listed. Only one occurrence of a repeating event is deleted. "
        + "Don't call this for an event with changeable: false: tell the user to change it in Calendar."
    var parameters: JSONSchema {
        .object(properties: CalendarToolSupport.identityProperties, required: CalendarToolSupport.identityRequired)
    }
    let effect = ToolEffect.destructive
    let trust = OutputTrust.untrusted
    var progressTitle: String? { String(localized: "calendar.progress.delete", bundle: .module) }

    let store: any CalendarStore
    let permissions: any PermissionsBroker

    func confirmationSummary(for arguments: JSONValue, context: ToolContext) -> String? {
        let zone = context.timeZone
        let identity = EventIdentity(lenient: arguments, in: zone)
        return EventText.delete(identity: identity, locale: context.locale, zone: zone)
    }

    func run(_ arguments: JSONValue, _ context: ToolContext) async throws -> ToolOutput {
        if let denied = await permissions.requireAccess(to: .calendar) { return denied }
        let zone = context.timeZone
        guard let identity = EventIdentity(arguments, in: zone) else { return CalendarToolSupport.mismatch() }
        return try await CalendarToolSupport.guarded {
            let item: EventItem
            switch try await CalendarToolSupport.find(identity, in: store, zone: zone) {
            case .refused(let output): return output
            case .found(let found): item = found
            }
            guard item.changeable else { return CalendarToolSupport.restricted(item.restriction) }
            try await store.delete(id: item.id, start: item.start)
            var output = ToolOutput(
                forModel: .object(["deleted": .bool(true), "event": EventOutput.json(item, in: zone)]))
            output.trust = .untrusted
            return output
        }
    }
}
