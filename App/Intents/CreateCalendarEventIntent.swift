import AppIntents
import Foundation
import IBuddyAgent
import IBuddyCore
import IBuddyPluginCalendar
import IBuddyPluginSDK
import UIKit

// "Create an event in IBuddy: dentist Friday at 3pm" in one sentence, through the iOS 27 calendar schema.
//
// The intent does no calendar work itself. It turns what Siri parsed into a prompt and runs the normal turn,
// limited to `add_event`, so the Calendar plugin's confirmation, checks, permission and history all apply. What
// Siri says comes from the event that was actually added, never from the model's words.
// See design decision 14 of the add-calendar-plugin change.

@AppEnum(schema: .calendar.eventStatus)
enum CalendarEventStatus: String, AppEnum {
    case confirmed, tentative, cancelled
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .confirmed: "Confirmed", .tentative: "Tentative", .cancelled: "Cancelled",
    ]
}

@AppEnum(schema: .calendar.attendeeType)
enum CalendarAttendeeKind: String, AppEnum {
    case person
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [.person: "Person"]
}

@AppEnum(schema: .calendar.attendeeStatus)
enum CalendarParticipantStatus: String, AppEnum {
    case pending, accepted, declined, tentative
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .pending: "Pending", .accepted: "Accepted", .declined: "Declined", .tentative: "Tentative",
    ]
}

@UnionValue
enum CalendarEventLocation {
    case text(String)
}

@UnionValue
enum CalendarEventAlarm {
    case before(Duration)
    case at(Date)
}

/// A calendar Siri can pick: the default calendar, or one of the user's real, writable calendars.
///
/// Siri sees names only after unlock, and only when Calendar access is already granted. The query resolves nothing
/// else, so a Shortcuts automation can't pass arbitrary text as a calendar.
@AppEntity(schema: .calendar.calendar)
struct CalendarEventCalendarEntity: AppEntity {
    struct CalendarQuery: EntityStringQuery, EnumerableEntityQuery {
        /// "Default calendar" always means the user's default calendar for new events.
        static let defaultID = "default"
        static let standard = CalendarEventCalendarEntity(id: defaultID, title: "Default calendar")

        @Dependency var environment: AppEnvironment

        /// The calendars Siri may see: none while the Calendar plugin is turned off, the phone is locked, or Calendar
        /// access isn't granted.
        static func visible(
            pluginEnabled: Bool, unlocked: Bool, permissions: any PermissionsBroker,
            store: any CalendarStore = EventKitCalendarStore()
        ) async -> [WritableCalendar] {
            guard pluginEnabled, unlocked else { return [] }
            return await CalendarPlugin.writableCalendars(permissions: permissions, store: store)
        }

        /// What Siri is offered: "Default calendar", then `known`.
        static func offered(_ known: [WritableCalendar]) -> [CalendarEventCalendarEntity] {
            [standard] + known.map { CalendarEventCalendarEntity(id: $0.id, title: $0.name) }
        }

        /// The calendars `identifiers` name, among `known`.
        ///
        /// An identifier that isn't one of them gives nothing.
        static func resolving(_ identifiers: [String], among known: [WritableCalendar]) -> [CalendarEventCalendarEntity]
        {
            identifiers.compactMap { id in
                if id == defaultID { return standard }
                return known.first { $0.id == id }.map { CalendarEventCalendarEntity(id: $0.id, title: $0.name) }
            }
        }

        /// The calendar `string` names, among `known`.
        ///
        /// Text that names no calendar gives nothing.
        static func matching(_ string: String, among known: [WritableCalendar]) -> [CalendarEventCalendarEntity] {
            let wanted = string.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if ["default", "default calendar", "the default calendar"].contains(wanted) { return [standard] }
            return known.filter { $0.name.lowercased() == wanted }
                .map { CalendarEventCalendarEntity(id: $0.id, title: $0.name) }
        }

        /// The user's writable calendars, as far as Siri may see them.
        ///
        /// The intent's authentication policy covers `perform`, not Siri filling a parameter, so this checks
        /// that protected data is available.
        private func writable() async -> [WritableCalendar] {
            await Self.visible(
                pluginEnabled: environment.preferences.isPluginEnabled(CalendarPlugin.manifest.id),
                unlocked: await MainActor.run(body: { UIApplication.shared.isProtectedDataAvailable }),
                permissions: environment.permissions)
        }

        func allEntities() async throws -> [CalendarEventCalendarEntity] { Self.offered(await writable()) }

        func entities(for identifiers: [String]) async throws -> [CalendarEventCalendarEntity] {
            Self.resolving(identifiers, among: await writable())
        }

        func entities(matching string: String) async throws -> [CalendarEventCalendarEntity] {
            Self.matching(string, among: await writable())
        }

        // Siri must fill the schema's non-optional `calendar` without asking, so it is offered a default.
        func suggestedEntities() async throws -> [CalendarEventCalendarEntity] { [Self.standard] }
        func defaultResult() async -> CalendarEventCalendarEntity? { Self.standard }
    }

    static let defaultQuery = CalendarQuery()
    var id: String
    var title: String

    init(id: String, title: String) {
        self.id = id
        self.title = title
    }

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)") }
}

/// Invitees are never added, and can't be looked up.
@AppEntity(schema: .calendar.attendee)
struct CalendarEventAttendeeEntity: AppEntity {
    struct AttendeeQuery: EntityStringQuery {
        func entities(for _: [String]) async throws -> [CalendarEventAttendeeEntity] { [] }
        func entities(matching _: String) async throws -> [CalendarEventAttendeeEntity] { [] }
    }

    static let defaultQuery = AttendeeQuery()
    var id: String
    var person: IntentPerson
    var isAttendanceOptional: Bool
    var type: CalendarAttendeeKind?
    var status: CalendarParticipantStatus?
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "Attendee") }
}

/// An event IBuddy added.
///
/// Its queries return nothing for any id or string, and it is never donated, so Siri and
/// Shortcuts can't read events through IBuddy.
@AppEntity(schema: .calendar.event)
struct CalendarEventEntity: AppEntity {
    struct EventQuery: EntityStringQuery {
        func entities(for _: [String]) async throws -> [CalendarEventEntity] { [] }
        func entities(matching _: String) async throws -> [CalendarEventEntity] { [] }
    }

    static let defaultQuery = EventQuery()
    var id: String
    var title: String
    var startDate: Date
    var endDate: Date
    var isAllDay: Bool
    var calendar: CalendarEventCalendarEntity
    var location: CalendarEventLocation?
    var note: String?
    var recurrence: Calendar.RecurrenceRule?
    var attendees: [CalendarEventAttendeeEntity]
    var organizers: [IntentPerson]
    var alarms: [CalendarEventAlarm]
    var status: CalendarEventStatus?
    var travelTime: Measurement<UnitDuration>?
    var virtualLocation: URL?

    /// The entity for an event that was added: its id, title, times, calendar and alerts, and nothing else.
    init(_ event: AddedEvent) {
        id = event.id
        title = CalendarPlugin.sanitized(event.title, limit: CalendarPlugin.titleLimit)
        startDate = event.start
        endDate = event.end
        isAllDay = event.allDay
        // The identifier, so a Shortcut can pass the calendar back to "Create Event". The default calendar's
        // title is the generic one, because the name was never read here.
        let isDefault = event.calendarID == CalendarPlugin.defaultCalendarID
        calendar = CalendarEventCalendarEntity(
            id: event.calendarID,
            title: isDefault ? CalendarEventCalendarEntity.CalendarQuery.standard.title : event.calendar)
        location = nil
        note = nil
        recurrence = nil
        attendees = []
        organizers = []
        alarms = event.alertsMinutesBefore.map { .before(.seconds($0 * 60)) }
        status = .confirmed
        travelTime = nil
        virtualLocation = nil
    }

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)") }
}

@AppIntent(schema: .calendar.createEvent)
struct CreateCalendarEventIntent: AppIntent {
    /// A calendar write waits for the phone to be unlocked.
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
    /// Runs in the background, and can move to the foreground when a turn needs the app.
    static var supportedModes: IntentModes { [.background, .foreground(.dynamic)] }

    var title: String
    var startDate: Date
    var endDate: Date?
    var isAllDay: Bool
    var calendar: CalendarEventCalendarEntity
    var location: CalendarEventLocation?
    var note: String?
    var recurrence: Calendar.RecurrenceRule?
    var attendees: [CalendarEventAttendeeEntity]

    @Dependency var environment: AppEnvironment

    func perform() async throws -> some IntentResult & ReturnsValue<CalendarEventEntity?> & ProvidesDialog {
        // The calendar is looked up again by its identifier. The entity's own title is never used.
        var calendarName: String?
        if calendar.id != CalendarEventCalendarEntity.CalendarQuery.defaultID {
            let known = await CalendarPlugin.writableCalendars(permissions: environment.permissions)
            guard let match = known.first(where: { $0.id == calendar.id }) else {
                return .result(value: nil, dialog: IntentDialog(stringLiteral: nothingAdded))
            }
            calendarName = match.name
        }
        var place: String?
        if case .text(let text) = location { place = text }
        let fields = SiriEventFields(
            title: title, start: startDate, end: endDate, allDay: isAllDay, location: place, calendarName: calendarName,
            filledExtras: !(note ?? "").isEmpty || recurrence != nil || !attendees.isEmpty)

        let confirmations = IntentConfirmationPresenter { request in
            try await requestConfirmation(
                actionName: IntentSupport.action(for: request, otherwise: .add),
                dialog: IntentDialog(stringLiteral: request.spokenQuestion))
        }
        let result = await environment.quickAction.ask(
            CalendarEventSiri.prompt(fields), confirmations: confirmations,
            allowedTools: [CalendarEventSiri.addEvent])

        // What Siri says is built from what happened, also when the turn goes on in the app: an event that was
        // added before the time ran out is reported, and the model's answer is never read.
        let report = CalendarEventSiri.report(for: result, filledExtras: fields.filledExtras)
        await IntentSupport.continueInApp(result, environment: environment, spoken: report.line) { dialog in
            try await continueInForeground(dialog, alwaysConfirm: true)
        }
        return .result(
            value: report.event.map(CalendarEventEntity.init), dialog: IntentDialog(stringLiteral: report.line))
    }

    private var nothingAdded: String { String(localized: "siri.event.none") }
}
