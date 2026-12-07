import SwiftUI
import DayNoteCore

/// TAB 4 – CALENDAR (spec §4, §11)
/// Daily / Weekly / Monthly Calendar views, Meeting & Personal Events, Project Deadlines,
/// Conflict Detection, Smart Rescheduling Suggestions, and native Apple Calendar (EventKit) Integration.
public struct CalendarScreenView: View {
    @EnvironmentObject private var app: AppContainer
    @EnvironmentObject private var store: DayNoteStore
    @Environment(\.colorScheme) private var scheme

    @State private var viewMode: CalendarDisplayMode = .daily
    @State private var selectedDate: Date = Date()
    @State private var showAddEventSheet = false
    @State private var reschedulingEvent: EventSnapshot? = nil

    enum CalendarDisplayMode: String, CaseIterable { case daily = "Daily", weekly = "Weekly", monthly = "Monthly" }

    private let conflictDetector = ScheduleConflictDetector()

    public init() {}

    public var body: some View {
        let lang = store.fetchPreferences().defaultLanguage
        let id = lang == .indonesian
        let cal = Calendar.current

        let internalRefs = store.fetchCalendarReferences()
        let allEvents = (internalRefs.map(\.snapshot) + app.calendarService.externalEvents).sorted { $0.start < $1.start }
        let span = activeInterval(for: selectedDate, mode: viewMode, calendar: cal)
        let visibleEvents = allEvents.filter { $0.start < span.end && $0.end > span.start }
        let conflicts = conflictDetector.detectConflicts(in: visibleEvents)
        let projectDeadlines = store.fetchProjects().filter { p in
            guard let d = p.deadline else { return false }
            return span.contains(d)
        }

        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    Picker("View", selection: $viewMode) {
                        ForEach(CalendarDisplayMode.allCases, id: \.self) { m in Text(m.rawValue).tag(m) }
                    }
                    .pickerStyle(.segmented)

                    DatePicker("Date", selection: $selectedDate, displayedComponents: [.date])
                        .datePickerStyle(.graphical)
                        .padding(8)
                        .background(DayNoteTheme.surface(scheme), in: RoundedRectangle(cornerRadius: 18, style: .continuous))

                    // Apple Calendar Authorization Banner
                    if !app.calendarService.isCalendarAuthorized {
                        DayNoteCard(padding: 14) {
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Apple Calendar").font(DayNoteTypography.cardTitle)
                                    Text(id ? "Izinkan akses EventKit untuk melihat agenda Apple Calendar." : "Grant EventKit access to view Apple Calendar events.")
                                        .font(DayNoteTypography.caption)
                                        .foregroundStyle(DayNoteTheme.secondaryText(scheme))
                                }
                                Spacer()
                                Button(id ? "Hubungkan" : "Connect") {
                                    Task {
                                        await app.integrationManager.connect(provider: .appleCalendar, store: store, calendarService: app.calendarService)
                                    }
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(DayNoteTheme.primary(scheme))
                            }
                        }
                    }

                    // Conflict Detection Alert + Smart Reschedule Action
                    if !conflicts.isEmpty {
                        DayNoteCard(padding: 14) {
                            VStack(alignment: .leading, spacing: 8) {
                                Label(id ? "\(conflicts.count) Benturan Jadwal Terdeteksi" : "\(conflicts.count) Schedule Conflict(s) Detected", systemImage: "exclamationmark.triangle.fill")
                                    .font(DayNoteTypography.cardTitle)
                                    .foregroundStyle(DayNoteTheme.urgentColor)
                                ForEach(conflicts) { conflict in
                                    HStack {
                                        Text("\(conflict.first.title) ↔ \(conflict.second.title)")
                                            .font(DayNoteTypography.caption)
                                        Spacer()
                                        Button(id ? "Cari Slot" : "Reschedule") {
                                            reschedulingEvent = conflict.second
                                        }
                                        .font(DayNoteTypography.caption)
                                        .buttonStyle(.bordered)
                                    }
                                }
                            }
                        }
                    }

                    // Project Deadlines inside active span
                    if !projectDeadlines.isEmpty {
                        DayNoteCard {
                            VStack(alignment: .leading, spacing: 8) {
                                Label(id ? "Tenggat Proyek" : "Project Deadlines", systemImage: "flag.checkered")
                                    .font(DayNoteTypography.cardTitle)
                                ForEach(projectDeadlines, id: \.id) { proj in
                                    HStack {
                                        Text(proj.name).font(DayNoteTypography.subheadline)
                                        Spacer()
                                        if let dl = proj.deadline {
                                            Text(dl.formatted(date: .abbreviated, time: .omitted))
                                                .font(DayNoteTypography.caption)
                                                .foregroundStyle(DayNoteTheme.warningColor)
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // Scheduled Events List
                    DayNoteCard {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(id ? "Agenda (\(visibleEvents.count))" : "Events (\(visibleEvents.count))")
                                .font(DayNoteTypography.cardTitle)

                            if visibleEvents.isEmpty {
                                Text(id ? "Tidak ada agenda pada periode ini." : "No events in this period.")
                                    .font(DayNoteTypography.subheadline)
                                    .foregroundStyle(DayNoteTheme.secondaryText(scheme))
                            } else {
                                ForEach(visibleEvents) { ev in
                                    HStack(alignment: .top, spacing: 12) {
                                        RoundedRectangle(cornerRadius: 2)
                                            .fill(ev.source == .appleCalendar ? DayNoteTheme.secondary(scheme) : DayNoteTheme.primary(scheme))
                                            .frame(width: 4, height: 42)
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(ev.title).font(DayNoteTypography.cardTitle)
                                            Text(ev.isAllDay ? "All Day" : "\(ev.start.formatted(date: .abbreviated, time: .shortened)) – \(ev.end.formatted(date: .omitted, time: .shortened))")
                                                .font(DayNoteTypography.caption)
                                                .foregroundStyle(DayNoteTheme.secondaryText(scheme))
                                            if let loc = ev.location, !loc.isEmpty {
                                                Label(loc, systemImage: "mappin.and.ellipse").font(.caption2).foregroundStyle(.secondary)
                                            }
                                        }
                                        Spacer()
                                        Text(ev.source == .appleCalendar ? "Apple" : "DayNote")
                                            .font(.caption2)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(DayNoteTheme.elevatedSurface(scheme), in: Capsule())
                                    }
                                    .padding(.vertical, 4)
                                }
                            }
                        }
                    }
                }
                .padding()
            }
            .background(DayNoteTheme.background(scheme).ignoresSafeArea())
            .navigationTitle(id ? "Calendar" : "Calendar")
            .toolbar {
                ToolbarItemGroup(placement: .automatic) {
                    Button {
                        Task { await app.calendarService.fetchExternalEvents(around: selectedDate) }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    Button { showAddEventSheet = true } label: { Image(systemName: "plus") }
                }
            }
            .sheet(isPresented: $showAddEventSheet) { AddCalendarEventSheet(defaultDate: selectedDate) }
            .sheet(item: $reschedulingEvent) { ev in SmartRescheduleSheet(event: ev, allEvents: allEvents) }
        }
    }

    private func activeInterval(for date: Date, mode: CalendarDisplayMode, calendar: Calendar) -> DateInterval {
        switch mode {
        case .daily: calendar.dayInterval(for: date)
        case .weekly: calendar.weekInterval(for: date)
        case .monthly: calendar.monthInterval(for: date)
        }
    }
}

public struct AddCalendarEventSheet: View {
    @EnvironmentObject private var app: AppContainer
    @EnvironmentObject private var store: DayNoteStore
    @Environment(\.dismiss) private var dismiss

    @State private var title = ""
    @State private var location = ""
    @State private var notes = ""
    @State private var startDate: Date
    @State private var endDate: Date
    @State private var isAllDay = false
    @State private var isMeeting = true
    @State private var alsoWriteToAppleCalendar = false

    public init(defaultDate: Date) {
        _startDate = State(initialValue: defaultDate)
        _endDate = State(initialValue: defaultDate.addingTimeInterval(3600))
    }

    public var body: some View {
        NavigationStack {
            Form {
                TextField("Event Title", text: $title)
                TextField("Location", text: $location)
                Toggle("All Day", isOn: $isAllDay)
                Toggle("Meeting", isOn: $isMeeting)
                DatePicker("Start", selection: $startDate)
                DatePicker("End", selection: $endDate)
                TextField("Agenda Notes", text: $notes, axis: .vertical)
                if app.calendarService.isCalendarAuthorized {
                    Toggle("Also add to Apple Calendar (requires explicit opt-in)", isOn: $alsoWriteToAppleCalendar)
                }
            }
            .navigationTitle("New Event")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        _ = store.createInternalEvent(title: title, start: startDate, end: endDate, isAllDay: isAllDay, isMeeting: isMeeting, location: location.trimmed.isEmpty ? nil : location, notes: notes)
                        if alsoWriteToAppleCalendar {
                            _ = try? app.calendarService.createExternalAppleCalendarEvent(title: title, start: startDate, end: endDate, isAllDay: isAllDay, location: location.trimmed.isEmpty ? nil : location, notes: notes)
                            Task { await app.calendarService.fetchExternalEvents(around: startDate) }
                        }
                        dismiss()
                    }
                    .disabled(title.trimmed.isEmpty)
                }
            }
        }
    }
}

public struct SmartRescheduleSheet: View {
    @EnvironmentObject private var store: DayNoteStore
    @Environment(\.dismiss) private var dismiss

    public let event: EventSnapshot
    public let allEvents: [EventSnapshot]

    public var body: some View {
        let profile = store.fetchProfile()
        let slots = ScheduleConflictDetector().suggestRescheduleSlots(
            for: event,
            existingEvents: allEvents,
            preferences: profile.workPreferences
        )

        NavigationStack {
            List {
                Section("Conflicting Event") {
                    Text(event.title).font(DayNoteTypography.cardTitle)
                    Text("\(event.start.formatted(date: .abbreviated, time: .shortened)) – \(event.end.formatted(date: .omitted, time: .shortened))")
                        .font(DayNoteTypography.caption).foregroundStyle(.secondary)
                    if event.source == .appleCalendar {
                        Text("Note: External Apple Calendar events are never moved automatically without your manual action.")
                            .font(.caption2).foregroundStyle(DayNoteTheme.warningColor)
                    }
                }
                Section("Conflict-Free Suggested Slots") {
                    if slots.isEmpty {
                        Text("No open slots found in the next 5 days within work hours.").foregroundStyle(.secondary)
                    } else {
                        ForEach(slots) { slot in
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(slot.interval.start.formatted(date: .abbreviated, time: .shortened))
                                        .font(DayNoteTypography.cardTitle)
                                    Text("until \(slot.interval.end.formatted(date: .omitted, time: .shortened))")
                                        .font(DayNoteTypography.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if event.source == .internalAgenda {
                                    Button("Apply") {
                                        if let ref = store.fetchCalendarReferences().first(where: { $0.id.uuidString == event.id }) {
                                            ref.startDate = slot.interval.start
                                            ref.endDate = slot.interval.end
                                            ref.updatedAt = Date()
                                            store.save()
                                        }
                                        dismiss()
                                    }
                                    .buttonStyle(.borderedProminent)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Smart Rescheduling")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
    }
}
