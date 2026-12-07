import Foundation
import AppIntents
import DayNoteCore

/// Structured errors returned cleanly to Siri & Shortcuts (spec §17).
public enum DayNoteIntentError: Error, CustomLocalizedStringResourceConvertible {
    case emptyInput(String)
    case scopeDisabled(String)
    case storeUnavailable
    case notFound(String)

    public var localizedStringResource: LocalizedStringResource {
        switch self {
        case let .emptyInput(field): "Please provide a valid \(field)."
        case let .scopeDisabled(scope): "The '\(scope)' scope is currently disabled in DayNote Privacy & Autonomy settings."
        case .storeUnavailable: "DayNote local storage is temporarily unavailable."
        case let .notFound(item): "Could not find \(item) in DayNote."
        }
    }
}

@MainActor
private func openIntentStore() throws -> DayNoteStore {
    guard let container = try? DayNoteStore.makeSharedModelContainer() else {
        throw DayNoteIntentError.storeUnavailable
    }
    return DayNoteStore(modelContext: container.mainContext)
}

// MARK: - 1. Create Note in DayNote

public struct CreateNoteIntent: AppIntent {
    public static var title: LocalizedStringResource = "Create Note in DayNote"
    public static var description = IntentDescription("Creates a new Smart Note in DayNote AI and indexes it for local search.")
    public static var openAppWhenRun: Bool = false

    @Parameter(title: "Title") public var title: String
    @Parameter(title: "Content") public var content: String

    public init() {}
    public init(title: String, content: String) { self.title = title; self.content = content }

    @MainActor
    public func perform() async throws -> some IntentResult & ProvidesDialog {
        guard !title.trimmed.isEmpty || !content.trimmed.isEmpty else {
            throw DayNoteIntentError.emptyInput("note title or content")
        }
        let store = try openIntentStore()
        guard store.fetchAutonomyRule().configuration.allowedScopes.contains("notes") else {
            throw DayNoteIntentError.scopeDisabled("notes")
        }
        let note = store.createNote(title: title, body: content.trimmed.isEmpty ? title : content)
        store.recordActionLog(actionID: UUID(), tool: .createNote, risk: .low, status: .succeeded, parameters: ["title": note.title, "via": "siri"], resultSummary: "Created note via Siri/Shortcuts.")
        return .result(dialog: "Saved note \"\(note.title)\" in DayNote.")
    }
}

// MARK: - 2. Create Task in DayNote

public struct CreateTaskIntent: AppIntent {
    public static var title: LocalizedStringResource = "Create Task in DayNote"
    public static var description = IntentDescription("Creates a task in DayNote with priority and optional due date.")
    public static var openAppWhenRun: Bool = false

    @Parameter(title: "Task Title") public var taskTitle: String
    @Parameter(title: "Priority", default: .medium) public var priority: TaskPriorityAppEnum
    @Parameter(title: "Due Date") public var dueDate: Date?

    public init() {}
    public init(taskTitle: String, priority: TaskPriorityAppEnum = .medium, dueDate: Date? = nil) {
        self.taskTitle = taskTitle
        self.priority = priority
        self.dueDate = dueDate
    }

    @MainActor
    public func perform() async throws -> some IntentResult & ProvidesDialog {
        guard !taskTitle.trimmed.isEmpty else { throw DayNoteIntentError.emptyInput("task title") }
        let store = try openIntentStore()
        guard store.fetchAutonomyRule().configuration.allowedScopes.contains("tasks") else {
            throw DayNoteIntentError.scopeDisabled("tasks")
        }
        let task = store.createTask(title: taskTitle, priority: priority.domainPriority, dueDate: dueDate, hasDueTime: dueDate != nil)
        store.recordActionLog(actionID: UUID(), tool: .createTask, risk: .low, status: .succeeded, parameters: ["title": task.title, "via": "siri"], resultSummary: "Created task via Siri/Shortcuts.")
        return .result(dialog: "Added task \"\(task.title)\" to DayNote.")
    }
}

// MARK: - 3. Create Reminder in DayNote

public struct CreateReminderIntent: AppIntent {
    public static var title: LocalizedStringResource = "Create Reminder in DayNote"
    public static var description = IntentDescription("Creates a local reminder in DayNote AI.")
    public static var openAppWhenRun: Bool = false

    @Parameter(title: "Reminder") public var reminderTitle: String
    @Parameter(title: "When") public var fireDate: Date

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult & ProvidesDialog {
        guard !reminderTitle.trimmed.isEmpty else { throw DayNoteIntentError.emptyInput("reminder title") }
        let store = try openIntentStore()
        guard store.fetchAutonomyRule().configuration.allowedScopes.contains("reminders") else {
            throw DayNoteIntentError.scopeDisabled("reminders")
        }
        let reminder = store.createReminder(title: reminderTitle, fireDate: fireDate)
        let notif = NotificationService()
        _ = await notif.scheduleSingleReminder(reminder, language: store.fetchPreferences().defaultLanguage)
        store.recordActionLog(actionID: UUID(), tool: .createReminder, risk: .low, status: .succeeded, parameters: ["title": reminder.title, "via": "siri"], resultSummary: "Scheduled reminder via Siri.")
        return .result(dialog: "Reminder \"\(reminder.title)\" set for \(fireDate.formatted(date: .abbreviated, time: .shortened)).")
    }
}

// MARK: - 4. Show Today's Tasks

public struct ShowTodaysTasksIntent: AppIntent {
    public static var title: LocalizedStringResource = "Show Today's Tasks"
    public static var description = IntentDescription("Reads your DayNote tasks scheduled for today.")
    public static var openAppWhenRun: Bool = false

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult & ProvidesDialog {
        let store = try openIntentStore()
        let today = TaskPrioritizer().filter(store.fetchTasks().map(\.snapshot), by: .today, now: Date(), calendar: Calendar.current)
        if today.isEmpty {
            return .result(dialog: "You have no open tasks due today in DayNote.")
        }
        let summary = today.prefix(5).map(\.title).joined(separator: ", ")
        return .result(dialog: "You have \(today.count) task(s) today: \(summary).")
    }
}

// MARK: - 5. Show Upcoming Schedule

public struct ShowUpcomingScheduleIntent: AppIntent {
    public static var title: LocalizedStringResource = "Show Upcoming Schedule"
    public static var description = IntentDescription("Reads your upcoming DayNote agenda events.")
    public static var openAppWhenRun: Bool = false

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult & ProvidesDialog {
        let store = try openIntentStore()
        let now = Date()
        let upcoming = store.fetchCalendarReferences()
            .filter { $0.endDate >= now }
            .sorted { $0.startDate < $1.startDate }
        if upcoming.isEmpty {
            return .result(dialog: "No upcoming events found in your DayNote calendar.")
        }
        let list = upcoming.prefix(4).map { "\($0.title) at \($0.startDate.formatted(date: .abbreviated, time: .shortened))" }.joined(separator: "; ")
        return .result(dialog: "Upcoming schedule: \(list).")
    }
}

// MARK: - 6. Complete Task (used by Siri & Interactive Today's Tasks Widget!)

public struct CompleteTaskIntent: AppIntent {
    public static var title: LocalizedStringResource = "Complete Task"
    public static var description = IntentDescription("Marks a DayNote task as completed.")
    public static var openAppWhenRun: Bool = false

    @Parameter(title: "Task") public var task: DayNoteTaskEntity

    public init() {}
    public init(task: DayNoteTaskEntity) { self.task = task }

    @MainActor
    public func perform() async throws -> some IntentResult & ProvidesDialog {
        let store = try openIntentStore()
        guard let target = store.fetchTasks().first(where: { $0.id == task.id }) else {
            throw DayNoteIntentError.notFound(task.title)
        }
        if target.status != .completed { store.toggleTaskCompletion(target) }
        store.recordActionLog(actionID: UUID(), tool: .completeTask, risk: .low, status: .succeeded, parameters: ["task_id": target.id.uuidString, "via": "siri_or_widget"], resultSummary: "Completed task.")
        return .result(dialog: "Marked \"\(target.title)\" as completed.")
    }
}

// MARK: - 7. Create Daily Journal

public struct CreateDailyJournalIntent: AppIntent {
    public static var title: LocalizedStringResource = "Create Daily Journal"
    public static var description = IntentDescription("Appends a reflection or goal entry to today's DayNote Journal.")
    public static var openAppWhenRun: Bool = false

    @Parameter(title: "Journal Entry") public var entryText: String

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult & ProvidesDialog {
        guard !entryText.trimmed.isEmpty else { throw DayNoteIntentError.emptyInput("journal entry") }
        let store = try openIntentStore()
        let entry = store.journalForDay(Date())
        if Calendar.current.component(.hour, from: Date()) < 15 {
            entry.mainGoals = entry.mainGoals.isEmpty ? entryText : (entry.mainGoals + "\n" + entryText)
        } else {
            entry.completedActivities = entry.completedActivities.isEmpty ? entryText : (entry.completedActivities + "\n" + entryText)
        }
        store.saveJournal(entry)
        return .result(dialog: "Added your entry to today's DayNote journal.")
    }
}

// MARK: - 8. Open DayNote AI Assistant (also ideal for iPhone Action Button!)

public struct OpenDayNoteAssistantIntent: AppIntent {
    public static var title: LocalizedStringResource = "Open DayNote AI Assistant"
    public static var description = IntentDescription("Opens DayNote AI directly to the AI Assistant & Voice interface for complex conversations.")
    public static var openAppWhenRun: Bool = true

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult & ProvidesDialog {
        return .result(dialog: "Opening DayNote AI Assistant for full interactive conversation.")
    }
}

// MARK: - 9. Summarize My Day

public struct SummarizeMyDayIntent: AppIntent {
    public static var title: LocalizedStringResource = "Summarize My Day"
    public static var description = IntentDescription("Summarizes your actual DayNote tasks, deadlines, and agenda for today.")
    public static var openAppWhenRun: Bool = false

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult & ProvidesDialog {
        let store = try openIntentStore()
        let now = Date()
        let report = ProductivityReportEngine().dailyReport(
            for: now,
            tasks: store.fetchTasks().map(\.snapshot),
            events: store.fetchCalendarReferences().map(\.snapshot),
            now: now,
            language: store.fetchPreferences().defaultLanguage
        )
        let insight = report.insights.first ?? ""
        return .result(dialog: "Today: \(report.tasksCompleted) completed, \(report.overdueTasks) overdue, \(report.eventsAttended) event(s) attended. \(insight)")
    }
}
