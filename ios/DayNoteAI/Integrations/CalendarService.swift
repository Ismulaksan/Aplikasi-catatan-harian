import Foundation
import EventKit
import DayNoteCore

/// Native Apple Calendar & Reminders integration using EventKit (spec §11 & §20).
/// External calendar mutations ALWAYS require explicit authorization and user confirmation.
@MainActor
public final class CalendarService: ObservableObject {
    @Published public private(set) var calendarAuthorization: EKAuthorizationStatus = EKEventStore.authorizationStatus(for: .event)
    @Published public private(set) var remindersAuthorization: EKAuthorizationStatus = EKEventStore.authorizationStatus(for: .reminder)
    @Published public private(set) var externalEvents: [EventSnapshot] = []
    @Published public private(set) var lastError: String?

    private let eventStore = EKEventStore()

    public init() {}

    public var isCalendarAuthorized: Bool {
        calendarAuthorization == .fullAccess || calendarAuthorization == .writeOnly
    }

    public var isRemindersAuthorized: Bool {
        remindersAuthorization == .fullAccess
    }

    public func requestCalendarAccess() async -> Bool {
        do {
            let granted = try await eventStore.requestFullAccessToEvents()
            calendarAuthorization = EKEventStore.authorizationStatus(for: .event)
            if granted { await fetchExternalEvents(around: Date()) }
            return granted
        } catch {
            lastError = error.localizedDescription
            calendarAuthorization = EKEventStore.authorizationStatus(for: .event)
            return false
        }
    }

    public func requestRemindersAccess() async -> Bool {
        do {
            let granted = try await eventStore.requestFullAccessToReminders()
            remindersAuthorization = EKEventStore.authorizationStatus(for: .reminder)
            return granted
        } catch {
            lastError = error.localizedDescription
            remindersAuthorization = EKEventStore.authorizationStatus(for: .reminder)
            return false
        }
    }

    public func fetchExternalEvents(around anchor: Date, spanDays: Int = 35) async {
        calendarAuthorization = EKEventStore.authorizationStatus(for: .event)
        guard isCalendarAuthorized else {
            externalEvents = []
            return
        }
        let cal = Calendar.current
        let start = cal.date(byAdding: .day, value: -7, to: cal.startOfDay(for: anchor)) ?? anchor
        let end = cal.date(byAdding: .day, value: spanDays, to: start) ?? anchor
        let predicate = eventStore.predicateForEvents(withStart: start, end: end, calendars: nil)
        let found = eventStore.events(matching: predicate)
        externalEvents = found.map { ev in
            EventSnapshot(
                id: ev.eventIdentifier ?? UUID().uuidString,
                title: ev.title ?? "Untitled Event",
                start: ev.startDate,
                end: ev.endDate,
                isAllDay: ev.isAllDay,
                location: ev.location,
                source: .appleCalendar,
                isMeeting: (ev.attendees?.isEmpty == false) || (ev.title?.lowercased().contains("rapat") == true) || (ev.title?.lowercased().contains("meeting") == true)
            )
        }
    }

    /// Writes an event to Apple Calendar ONLY when explicitly requested & confirmed by the user.
    public func createExternalAppleCalendarEvent(
        title: String,
        start: Date,
        end: Date,
        isAllDay: Bool = false,
        location: String? = nil,
        notes: String? = nil
    ) throws -> String {
        guard isCalendarAuthorized else {
            throw NSError(domain: "DayNote.Calendar", code: 403, userInfo: [NSLocalizedDescriptionKey: "Apple Calendar permission is not granted."])
        }
        let event = EKEvent(eventStore: eventStore)
        event.calendar = eventStore.defaultCalendarForNewEvents
        event.title = title
        event.startDate = start
        event.endDate = max(end, start.addingTimeInterval(900))
        event.isAllDay = isAllDay
        event.location = location
        event.notes = notes
        try eventStore.save(event, span: .thisEvent)
        return event.eventIdentifier ?? UUID().uuidString
    }
}
