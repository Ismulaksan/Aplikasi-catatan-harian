import Foundation
import SwiftData
import DayNoteCore

// MARK: - 5. Notes

@Model
public final class NoteRecord {
    public var id: UUID = UUID()
    public var userID: UUID = UUID()
    public var title: String = ""
    public var bodyMarkdown: String = ""
    public var checklistJSON: String = "[]"
    public var categoryRaw: String = KnowledgeCategory.personal.rawValue
    public var folderName: String = "General"
    public var tagsCSV: String = ""
    public var isPinned: Bool = false
    public var aiSummary: String?
    public var historyJSON: String = "[]"
    public var projectID: UUID?
    public var createdAt: Date = Date()
    public var updatedAt: Date = Date()

    public init(
        userID: UUID,
        title: String,
        bodyMarkdown: String,
        category: KnowledgeCategory = .personal,
        folderName: String = "General",
        tags: [String] = [],
        isPinned: Bool = false,
        projectID: UUID? = nil
    ) {
        self.id = UUID()
        self.userID = userID
        self.title = title
        self.bodyMarkdown = bodyMarkdown
        self.categoryRaw = category.rawValue
        self.folderName = folderName
        self.tagsCSV = tags.joined(separator: ",")
        self.isPinned = isPinned
        self.projectID = projectID
        self.createdAt = Date()
        self.updatedAt = Date()
    }

    public var category: KnowledgeCategory {
        get { KnowledgeCategory(rawValue: categoryRaw) ?? .personal }
        set { categoryRaw = newValue.rawValue; updatedAt = Date() }
    }

    public var tags: [String] {
        get { tagsCSV.split(separator: ",").map { String($0).trimmed }.filter { !$0.isEmpty } }
        set { tagsCSV = newValue.joined(separator: ","); updatedAt = Date() }
    }
}

public struct NoteChecklistItem: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID = UUID()
    public var text: String
    public var isDone: Bool = false

    public init(id: UUID = UUID(), text: String, isDone: Bool = false) {
        self.id = id
        self.text = text
        self.isDone = isDone
    }
}

public struct NoteRevisionSnapshot: Codable, Identifiable, Sendable {
    public var id: UUID = UUID()
    public var savedAt: Date
    public var title: String
    public var bodyPreview: String
}

// MARK: - 6. JournalEntries

@Model
public final class JournalEntry {
    public var id: UUID = UUID()
    public var userID: UUID = UUID()
    public var date: Date = Date()
    // Morning planning template
    public var mainGoals: String = ""
    public var todayPriorities: String = ""
    public var importantActivities: String = ""
    public var expectedAchievements: String = ""
    // Evening reflection template
    public var completedActivities: String = ""
    public var unfinishedTasks: String = ""
    public var challenges: String = ""
    public var lessonsLearned: String = ""
    public var tomorrowPriorities: String = ""
    // Optional wellbeing trackers
    public var moodScore: Int? // 1...5
    public var gratitudeText: String = ""
    public var aiSummary: String?
    public var createdAt: Date = Date()
    public var updatedAt: Date = Date()

    public init(userID: UUID, date: Date = Date()) {
        self.id = UUID()
        self.userID = userID
        self.date = date
        self.createdAt = Date()
        self.updatedAt = Date()
    }

    public var snapshot: JournalSnapshot {
        JournalSnapshot(
            date: date,
            mood: moodScore,
            hasMorningPlan: !mainGoals.trimmed.isEmpty || !todayPriorities.trimmed.isEmpty,
            hasEveningReflection: !completedActivities.trimmed.isEmpty || !lessonsLearned.trimmed.isEmpty
        )
    }
}

// MARK: - 7. Tasks

@Model
public final class TaskItem {
    public var id: UUID = UUID()
    public var userID: UUID = UUID()
    public var title: String = ""
    public var details: String = ""
    public var category: String = "General"
    public var priorityRaw: String = TaskPriority.medium.rawValue
    public var statusRaw: String = TaskStatus.notStarted.rawValue
    public var startDate: Date?
    public var dueDate: Date?
    public var hasDueTime: Bool = false
    public var estimatedMinutes: Int?
    public var recurrenceRuleJSON: String?
    public var sortOrder: Int = 0
    public var projectID: UUID?
    public var parentTaskID: UUID?
    public var dependencyIDsCSV: String = ""
    public var sourceNoteID: UUID?
    public var notesText: String = ""
    public var completedAt: Date?
    public var createdAt: Date = Date()
    public var updatedAt: Date = Date()

    @Relationship(deleteRule: .cascade, inverse: \SubtaskItem.parentTask)
    public var subtasks: [SubtaskItem]? = []

    public init(
        userID: UUID,
        title: String,
        details: String = "",
        category: String = "General",
        priority: TaskPriority = .medium,
        status: TaskStatus = .notStarted,
        startDate: Date? = nil,
        dueDate: Date? = nil,
        hasDueTime: Bool = false,
        estimatedMinutes: Int? = nil,
        projectID: UUID? = nil,
        sourceNoteID: UUID? = nil
    ) {
        self.id = UUID()
        self.userID = userID
        self.title = title
        self.details = details
        self.category = category
        self.priorityRaw = priority.rawValue
        self.statusRaw = status.rawValue
        self.startDate = startDate
        self.dueDate = dueDate
        self.hasDueTime = hasDueTime
        self.estimatedMinutes = estimatedMinutes
        self.projectID = projectID
        self.sourceNoteID = sourceNoteID
        self.createdAt = Date()
        self.updatedAt = Date()
    }

    public var priority: TaskPriority {
        get { TaskPriority(rawValue: priorityRaw) ?? .medium }
        set { priorityRaw = newValue.rawValue; updatedAt = Date() }
    }

    public var status: TaskStatus {
        get { TaskStatus(rawValue: statusRaw) ?? .notStarted }
        set {
            statusRaw = newValue.rawValue
            completedAt = (newValue == .completed) ? (completedAt ?? Date()) : nil
            updatedAt = Date()
        }
    }

    public var dependencyIDs: [UUID] {
        get { dependencyIDsCSV.split(separator: ",").compactMap { UUID(uuidString: String($0).trimmed) } }
        set { dependencyIDsCSV = newValue.map(\.uuidString).joined(separator: ","); updatedAt = Date() }
    }

    public var recurrenceRule: RecurrenceRule? {
        get {
            guard let json = recurrenceRuleJSON, let data = json.data(using: .utf8) else { return nil }
            return try? JSONDecoder().decode(RecurrenceRule.self, from: data)
        }
        set {
            if let value = newValue, let data = try? JSONEncoder().encode(value) {
                recurrenceRuleJSON = String(data: data, encoding: .utf8)
            } else {
                recurrenceRuleJSON = nil
            }
            updatedAt = Date()
        }
    }

    public var snapshot: TaskSnapshot {
        TaskSnapshot(
            id: id,
            title: title,
            priority: priority,
            status: status,
            startDate: startDate,
            dueDate: dueDate,
            hasDueTime: hasDueTime,
            estimatedMinutes: estimatedMinutes,
            projectID: projectID,
            dependsOn: dependencyIDs,
            createdAt: createdAt,
            completedAt: completedAt,
            category: category
        )
    }
}

// MARK: - 8. Subtasks

@Model
public final class SubtaskItem {
    public var id: UUID = UUID()
    public var userID: UUID = UUID()
    public var title: String = ""
    public var isCompleted: Bool = false
    public var sortOrder: Int = 0
    public var createdAt: Date = Date()
    public var updatedAt: Date = Date()

    public var parentTask: TaskItem?

    public init(userID: UUID, title: String, sortOrder: Int = 0, parentTask: TaskItem? = nil) {
        self.id = UUID()
        self.userID = userID
        self.title = title
        self.sortOrder = sortOrder
        self.parentTask = parentTask
        self.createdAt = Date()
        self.updatedAt = Date()
    }
}

// MARK: - 9. Projects

@Model
public final class ProjectRecord {
    public var id: UUID = UUID()
    public var userID: UUID = UUID()
    public var name: String = ""
    public var objective: String = ""
    public var details: String = ""
    public var decisionsLog: String = ""
    public var followUpsLog: String = ""
    public var statusRaw: String = "active"
    public var deadline: Date?
    public var colorHex: String = "#7C5CFF"
    public var createdAt: Date = Date()
    public var updatedAt: Date = Date()

    public init(userID: UUID, name: String, objective: String = "", details: String = "", deadline: Date? = nil) {
        self.id = UUID()
        self.userID = userID
        self.name = name
        self.objective = objective
        self.details = details
        self.deadline = deadline
        self.createdAt = Date()
        self.updatedAt = Date()
    }
}

// MARK: - 10. Reminders

@Model
public final class ReminderRecord {
    public var id: UUID = UUID()
    public var userID: UUID = UUID()
    public var title: String = ""
    public var body: String = ""
    public var fireDate: Date = Date()
    public var offsetMinutes: Int = 0
    public var isCompleted: Bool = false
    public var isEnabled: Bool = true
    public var recurrenceRuleJSON: String?
    public var linkedTaskID: UUID?
    public var linkedNoteID: UUID?
    public var linkedEventID: String?
    public var notificationIdentifier: String = ""
    public var createdAt: Date = Date()
    public var updatedAt: Date = Date()

    public init(
        userID: UUID,
        title: String,
        body: String = "",
        fireDate: Date,
        offsetMinutes: Int = 0,
        linkedTaskID: UUID? = nil,
        linkedNoteID: UUID? = nil,
        linkedEventID: String? = nil
    ) {
        let newID = UUID()
        self.id = newID
        self.userID = userID
        self.title = title
        self.body = body
        self.fireDate = fireDate
        self.offsetMinutes = offsetMinutes
        self.linkedTaskID = linkedTaskID
        self.linkedNoteID = linkedNoteID
        self.linkedEventID = linkedEventID
        self.notificationIdentifier = "daynote.reminder.\(newID.uuidString)"
        self.createdAt = Date()
        self.updatedAt = Date()
    }
}

// MARK: - 11. CalendarReferences

@Model
public final class CalendarReference {
    public var id: UUID = UUID()
    public var userID: UUID = UUID()
    public var externalEventIdentifier: String?
    public var sourceRaw: String = EventSnapshot.Source.internalAgenda.rawValue
    public var title: String = ""
    public var notes: String = ""
    public var location: String?
    public var startDate: Date = Date()
    public var endDate: Date = Date().addingTimeInterval(3600)
    public var isAllDay: Bool = false
    public var isMeeting: Bool = false
    public var recurrenceRuleJSON: String?
    public var linkedProjectID: UUID?
    public var linkedNoteID: UUID?
    public var createdAt: Date = Date()
    public var updatedAt: Date = Date()

    public init(
        userID: UUID,
        title: String,
        startDate: Date,
        endDate: Date,
        isAllDay: Bool = false,
        isMeeting: Bool = false,
        location: String? = nil,
        notes: String = "",
        source: EventSnapshot.Source = .internalAgenda,
        externalEventIdentifier: String? = nil,
        linkedProjectID: UUID? = nil
    ) {
        self.id = UUID()
        self.userID = userID
        self.title = title
        self.startDate = startDate
        self.endDate = max(endDate, startDate)
        self.isAllDay = isAllDay
        self.isMeeting = isMeeting
        self.location = location
        self.notes = notes
        self.sourceRaw = source.rawValue
        self.externalEventIdentifier = externalEventIdentifier
        self.linkedProjectID = linkedProjectID
        self.createdAt = Date()
        self.updatedAt = Date()
    }

    public var source: EventSnapshot.Source {
        EventSnapshot.Source(rawValue: sourceRaw) ?? .internalAgenda
    }

    public var snapshot: EventSnapshot {
        EventSnapshot(
            id: externalEventIdentifier ?? id.uuidString,
            title: title,
            start: startDate,
            end: endDate,
            isAllDay: isAllDay,
            location: location,
            source: source,
            isMeeting: isMeeting
        )
    }
}
