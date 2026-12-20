internal import Foundation
public import IBuddyPluginSDK

/// Changes one event, after the user confirms.
struct UpdateEventTool: AssistantTool {
    let name = "update_event"
    let description =
        "Changes one event in the user's calendar. First call list_events, then copy the event's id, title, start, "
        + "repeats and calendar exactly as listed. Give the new values in the new_* fields; leave out what stays. "
        + "Only one occurrence of a repeating event changes. Don't call this for an event with changeable: false: "
        + "tell the user to change it in Calendar."
    var parameters: JSONSchema {
        var properties = CalendarToolSupport.identityProperties
        properties["new_title"] = .string(description: "The new title.")
        properties["new_start"] = .string(
            description: "The new start. A date alone makes the event all day; a time makes it timed.")
        properties["new_end"] = .string(description: "The new end.")
        properties["new_length_minutes"] = .integer(description: "The new length, when no new end is given.")
        properties["new_location"] = .string(description: "The new location. An empty string removes it.")
        properties["new_alerts_minutes_before"] = .array(
            items: .integer(),
            description: "Up to three alerts, in minutes before the start. They replace the old ones. [] removes them.")
        return .object(properties: properties, required: CalendarToolSupport.identityRequired)
    }
    let effect = ToolEffect.write
    // Its result names a stored event, and "only the user is on it" doesn't mean the user wrote its title.
    let trust = OutputTrust.untrusted
    var progressTitle: String? { String(localized: "calendar.progress.update", bundle: .module) }

    let store: any CalendarStore
    let permissions: any PermissionsBroker

    func confirmationSummary(for arguments: JSONValue, context: ToolContext) -> String? {
        let zone = context.timeZone
        let identity = EventIdentity(lenient: arguments, in: zone)
        return EventText.change(
            identity: identity, changes: EventChanges(arguments, in: zone), locale: context.locale, zone: zone)
    }

    func run(_ arguments: JSONValue, _ context: ToolContext) async throws -> ToolOutput {
        if let denied = await permissions.requireAccess(to: .calendar) { return denied }
        let zone = context.timeZone
        guard let identity = EventIdentity(arguments, in: zone) else { return CalendarToolSupport.mismatch() }
        let changes = EventChanges(arguments, in: zone)
        return try await CalendarToolSupport.guarded {
            let item: EventItem
            switch try await CalendarToolSupport.find(identity, in: store, zone: zone) {
            case .refused(let output): return output
            case .found(let found): item = found
            }
            guard item.changeable else { return CalendarToolSupport.restricted(item.restriction) }
            let plan: PlannedEvent
            do {
                plan = try EventPlanning.planChange(changes, to: item, in: zone)
            } catch let error as PlanError {
                return .error(error.message)
            }
            let updated = try await store.update(id: item.id, start: item.start, to: plan)
            var output = ToolOutput(
                forModel: .object([
                    "changed": .bool(true), "event": EventOutput.json(updated, in: zone, withAlerts: true),
                ]),
                attachments: [
                    EventOutput.card(
                        kind: "changed", heading: String(localized: "calendar.card.changed", bundle: .module),
                        events: [updated], now: context.date, in: zone)
                ])
            output.trust = .untrusted
            return output
        }
    }
}
