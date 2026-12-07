import Foundation

/// Plain value snapshots used by the core engines. The app maps SwiftData models
/// to these so planning/reporting/prioritisation logic is persistence-agnostic and testable.

public struct TaskSnapshot: Sendable, Hashable, Identifiable, Codable {
    public var id: UUID
    public var title: String
    public var priority: TaskPriority
    public var status: TaskStatus
    public var startDate: Date?
    public var dueDate: Date?
    public var hasDueTime: Bool
    public var estimatedMinutes: Int?
    public var projectID: UUID?
    public var dependsOn: [UUID]
    public var createdAt: Date
    public var completedAt: Date?
    public var category: String?

    public init(
        id: UUID = UUID(), title: String, priority: TaskPriority = .medium, status: TaskStatus = .notStarted,
        startDate: Date? = nil, dueDate: Date? = nil, hasDueTime: Bool = false, estimatedMinutes: Int? = nil,
        projectID: UUID? = nil, dependsOn: [UUID] = [], createdAt: Date = Date(), completedAt: Date? = nil,
        category: String? = nil
    ) {
        self.id = id
        self.title = title
        self.priority = priority
        self.status = status
        self.startDate = startDate
        self.dueDate = dueDate
        self.hasDueTime = hasDueTime
        self.estimatedMinutes = estimatedMinutes
        self.projectID = projectID
        self.dependsOn = dependsOn
        self.createdAt = createdAt
        self.completedAt = completedAt
        self.category = category
    }

    public var isOpen: Bool { status.isOpen }

    /// Effective status taking the clock into account (open + past due => overdue).
    public func effectiveStatus(now: Date, calendar: Calendar) -> TaskStatus {
        guard status.isOpen, let due = dueDate else { return status }
        let deadline = hasDueTime ? due : calendar.endOfDay(for: due)
        return deadline < now ? .overdue : status
    }
}

public struct EventSnapshot: Sendable, Hashable, Identifiable, Codable {
    public var id: String
    public var title: String
    public var start: Date
    public var end: Date
    public var isAllDay: Bool
    public var location: String?
    public var source: Source
    public var isMeeting: Bool

    public enum Source: String, Sendable, Codable, Hashable {
        case internalAgenda, appleCalendar, googleCalendar
    }

    public init(
        id: String, title: String, start: Date, end: Date, isAllDay: Bool = false, location: String? = nil,
        source: Source = .internalAgenda, isMeeting: Bool = false
    ) {
        self.id = id
        self.title = title
        self.start = start
        self.end = max(end, start)
        self.isAllDay = isAllDay
        self.location = location
        self.source = source
        self.isMeeting = isMeeting
    }

    public var interval: DateInterval { DateInterval(start: start, end: end) }
}

public struct JournalSnapshot: Sendable, Hashable, Codable {
    public var date: Date
    public var mood: Int?
    public var hasMorningPlan: Bool
    public var hasEveningReflection: Bool

    public init(date: Date, mood: Int? = nil, hasMorningPlan: Bool = false, hasEveningReflection: Bool = false) {
        self.date = date
        self.mood = mood
        self.hasMorningPlan = hasMorningPlan
        self.hasEveningReflection = hasEveningReflection
    }
}

public struct ProjectSnapshot: Sendable, Hashable, Identifiable, Codable {
    public var id: UUID
    public var name: String
    public var deadline: Date?
    public var totalTasks: Int
    public var completedTasks: Int

    public init(id: UUID = UUID(), name: String, deadline: Date? = nil, totalTasks: Int, completedTasks: Int) {
        self.id = id
        self.name = name
        self.deadline = deadline
        self.totalTasks = totalTasks
        self.completedTasks = completedTasks
    }

    /// nil when the project has no tasks yet (progress is unknown, not 0%).
    public var progress: Double? {
        totalTasks == 0 ? nil : Double(completedTasks) / Double(totalTasks)
    }
}

// MARK: - Calendar helpers

public extension Calendar {
    func endOfDay(for date: Date) -> Date {
        let start = startOfDay(for: date)
        return self.date(byAdding: DateComponents(day: 1, second: -1), to: start) ?? date
    }

    func dayInterval(for date: Date) -> DateInterval {
        let start = startOfDay(for: date)
        let end = self.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
        return DateInterval(start: start, end: end)
    }

    /// Week interval honouring `firstWeekday` (Indonesia uses Monday).
    func weekInterval(for date: Date) -> DateInterval {
        dateInterval(of: .weekOfYear, for: date) ?? dayInterval(for: date)
    }

    func monthInterval(for date: Date) -> DateInterval {
        dateInterval(of: .month, for: date) ?? dayInterval(for: date)
    }
}
