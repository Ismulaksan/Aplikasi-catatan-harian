import WidgetKit
import SwiftUI
import AppIntents
import DayNoteCore

// MARK: - Shared Widget Snapshot Provider

public struct DayNoteWidgetData: Sendable {
    public var todayTasks: [TaskSnapshot]
    public var upcomingEvents: [EventSnapshot]
    public var upcomingReminders: [(id: UUID, title: String, fireDate: Date)]
    public var completedToday: Int
    public var totalToday: Int
    public var overdueCount: Int

    public static let placeholder = DayNoteWidgetData(
        todayTasks: [],
        upcomingEvents: [],
        upcomingReminders: [],
        completedToday: 0,
        totalToday: 0,
        overdueCount: 0
    )

    @MainActor
    public static func loadLive() -> DayNoteWidgetData {
        guard let container = try? DayNoteStore.makeSharedModelContainer() else { return .placeholder }
        let store = DayNoteStore(modelContext: container.mainContext)
        let now = Date()
        let cal = Calendar.current
        let allTasks = store.fetchTasks().map(\.snapshot)
        let today = TaskPrioritizer().filter(allTasks, by: .today, now: now, calendar: cal)
        let completedToday = allTasks.filter { $0.completedAt.map { cal.isDate($0, inSameDayAs: now) } ?? false }.count
        let overdue = allTasks.filter { $0.effectiveStatus(now: now, calendar: cal) == .overdue }.count
        let events = store.fetchCalendarReferences().map(\.snapshot).filter { $0.end >= now }.sorted { $0.start < $1.start }
        let reminders = store.fetchReminders()
            .filter { !$0.isCompleted && $0.isEnabled && $0.fireDate >= now }
            .sorted { $0.fireDate < $1.fireDate }
            .map { ($0.id, $0.title, $0.fireDate) }
        return DayNoteWidgetData(
            todayTasks: today,
            upcomingEvents: events,
            upcomingReminders: reminders,
            completedToday: completedToday,
            totalToday: today.count + completedToday,
            overdueCount: overdue
        )
    }
}

public struct DayNoteWidgetEntry: TimelineEntry {
    public let date: Date
    public let data: DayNoteWidgetData
}

public struct DayNoteTimelineProvider: TimelineProvider {
    public init() {}
    public func placeholder(in context: Context) -> DayNoteWidgetEntry {
        DayNoteWidgetEntry(date: Date(), data: .placeholder)
    }
    public func getSnapshot(in context: Context, completion: @escaping (DayNoteWidgetEntry) -> Void) {
        Task { @MainActor in
            completion(DayNoteWidgetEntry(date: Date(), data: DayNoteWidgetData.loadLive()))
        }
    }
    public func getTimeline(in context: Context, completion: @escaping (Timeline<DayNoteWidgetEntry>) -> Void) {
        Task { @MainActor in
            let entry = DayNoteWidgetEntry(date: Date(), data: DayNoteWidgetData.loadLive())
            let nextRefresh = Calendar.current.date(byAdding: .minute, value: 30, to: Date()) ?? Date().addingTimeInterval(1800)
            completion(Timeline(entries: [entry], policy: .after(nextRefresh)))
        }
    }
}

// MARK: - 1. Today's Tasks Widget (Interactive via App Intents!)

public struct TodaysTasksWidget: Widget {
    public let kind = "TodaysTasksWidget"
    public init() {}

    public var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: DayNoteTimelineProvider()) { entry in
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label("Today's Tasks", systemImage: "checkmark.circle.fill")
                        .font(.caption.bold())
                        .foregroundStyle(Color.purple)
                    Spacer()
                    Text("\(entry.data.todayTasks.count)").font(.caption2).foregroundStyle(.secondary)
                }
                if entry.data.todayTasks.isEmpty {
                    Text("All clear for today.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(entry.data.todayTasks.prefix(4)) { task in
                        let entity = DayNoteTaskEntity(id: task.id, title: task.title, priorityLabel: task.priority.rawValue, dueSummary: "Today")
                        Button(intent: CompleteTaskIntent(task: entity)) {
                            HStack(spacing: 6) {
                                Image(systemName: "circle").font(.caption2).foregroundStyle(.purple)
                                Text(task.title).font(.caption).lineLimit(1)
                                Spacer()
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Today's Tasks")
        .description("View and complete today's priority tasks directly from your Home Screen.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

// MARK: - 2. Upcoming Schedule Widget

public struct UpcomingScheduleWidget: Widget {
    public let kind = "UpcomingScheduleWidget"
    public init() {}

    public var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: DayNoteTimelineProvider()) { entry in
            VStack(alignment: .leading, spacing: 6) {
                Label("Upcoming Schedule", systemImage: "calendar")
                    .font(.caption.bold())
                    .foregroundStyle(Color.blue)
                if entry.data.upcomingEvents.isEmpty {
                    Text("No upcoming events.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    ForEach(entry.data.upcomingEvents.prefix(3)) { ev in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(ev.title).font(.caption).bold().lineLimit(1)
                            Text(ev.start.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .widgetURL(URL(string: "daynote://calendar"))
            .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Upcoming Schedule")
        .description("See your upcoming meetings and DayNote events at a glance.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

// MARK: - 3. Quick Note & Voice Capture Widget

public struct QuickNoteWidget: Widget {
    public let kind = "QuickNoteWidget"
    public init() {}

    public var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: DayNoteTimelineProvider()) { _ in
            VStack(alignment: .leading, spacing: 10) {
                Label("DAYNOTE AI", systemImage: "sparkles")
                    .font(.caption.bold())
                    .foregroundStyle(Color.purple)
                HStack(spacing: 8) {
                    Link(destination: URL(string: "daynote://quick-note")!) {
                        Label("Quick Note", systemImage: "square.and.pencil")
                            .font(.caption.bold())
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(Color.purple.opacity(0.18), in: RoundedRectangle(cornerRadius: 10))
                    }
                    Link(destination: URL(string: "daynote://voice")!) {
                        Label("Ask AI", systemImage: "mic.fill")
                            .font(.caption.bold())
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(Color.blue.opacity(0.18), in: RoundedRectangle(cornerRadius: 10))
                    }
                }
            }
            .padding(12)
            .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Quick Note & AI Capture")
        .description("Instantly capture a smart note or launch DayNote Voice Assistant.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

// MARK: - 4. Productivity Progress Widget

public struct ProductivityWidget: Widget {
    public let kind = "ProductivityWidget"
    public init() {}

    public var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: DayNoteTimelineProvider()) { entry in
            let ratio = entry.data.totalToday == 0 ? 0.0 : Double(entry.data.completedToday) / Double(entry.data.totalToday)
            VStack(alignment: .leading, spacing: 8) {
                Label("Daily Progress", systemImage: "chart.line.uptrend.xyaxis")
                    .font(.caption.bold())
                    .foregroundStyle(Color.indigo)
                Text(entry.data.totalToday == 0 ? "No tasks yet" : "\(entry.data.completedToday)/\(entry.data.totalToday) Done")
                    .font(.headline)
                ProgressView(value: ratio).tint(.purple)
                if entry.data.overdueCount > 0 {
                    Text("\(entry.data.overdueCount) overdue")
                        .font(.caption2).foregroundStyle(.red)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .widgetURL(URL(string: "daynote://myday"))
            .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Productivity Progress")
        .description("Tracks your real completed tasks and overdue warnings.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

// MARK: - 5. Smart Reminder Widget

public struct SmartReminderWidget: Widget {
    public let kind = "SmartReminderWidget"
    public init() {}

    public var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: DayNoteTimelineProvider()) { entry in
            VStack(alignment: .leading, spacing: 6) {
                Label("Smart Reminders", systemImage: "bell.badge.fill")
                    .font(.caption.bold())
                    .foregroundStyle(Color.orange)
                if entry.data.upcomingReminders.isEmpty {
                    Text("No active reminders.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    ForEach(entry.data.upcomingReminders.prefix(3), id: \.id) { rem in
                        HStack {
                            Text(rem.title).font(.caption).lineLimit(1)
                            Spacer()
                            Text(rem.fireDate.formatted(date: .omitted, time: .shortened))
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .widgetURL(URL(string: "daynote://myday"))
            .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Smart Reminders")
        .description("Shows your next scheduled DayNote reminders.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

// MARK: - Widget Bundle Entrypoint

@main
public struct DayNoteWidgetsBundle: WidgetBundle {
    public init() {}
    public var body: some Widget {
        TodaysTasksWidget()
        UpcomingScheduleWidget()
        QuickNoteWidget()
        ProductivityWidget()
        SmartReminderWidget()
    }
}
