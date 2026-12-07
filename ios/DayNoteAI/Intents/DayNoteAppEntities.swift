import Foundation
import AppIntents
import DayNoteCore

/// AppEnum for Siri & Shortcuts task priority selection (spec §17).
public enum TaskPriorityAppEnum: String, AppEnum {
    case urgent, high, medium, low

    public static var typeDisplayRepresentation: TypeDisplayRepresentation { "Task Priority" }

    public static var caseDisplayRepresentations: [TaskPriorityAppEnum: DisplayRepresentation] {
        [
            .urgent: "Urgent",
            .high: "High",
            .medium: "Medium",
            .low: "Low",
        ]
    }

    public var domainPriority: TaskPriority {
        switch self {
        case .urgent: .urgent
        case .high: .high
        case .medium: .medium
        case .low: .low
        }
    }
}

/// AppEntity representing a DayNote task in Siri, Shortcuts, Spotlight, and interactive Widgets.
public struct DayNoteTaskEntity: AppEntity {
    public static var typeDisplayRepresentation: TypeDisplayRepresentation { "DayNote Task" }
    public static var defaultQuery = DayNoteTaskEntityQuery()

    public var id: UUID
    public var title: String
    public var priorityLabel: String
    public var dueSummary: String

    public var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)", subtitle: "\(priorityLabel) • \(dueSummary)")
    }

    public init(id: UUID, title: String, priorityLabel: String, dueSummary: String) {
        self.id = id
        self.title = title
        self.priorityLabel = priorityLabel
        self.dueSummary = dueSummary
    }
}

public struct DayNoteTaskEntityQuery: EntityQuery {
    public init() {}

    @MainActor
    public func entities(for identifiers: [UUID]) async throws -> [DayNoteTaskEntity] {
        guard let container = try? DayNoteStore.makeSharedModelContainer() else { return [] }
        let store = DayNoteStore(modelContext: container.mainContext)
        return store.fetchTasks()
            .filter { identifiers.contains($0.id) }
            .map(Self.toEntity)
    }

    @MainActor
    public func suggestedEntities() async throws -> [DayNoteTaskEntity] {
        guard let container = try? DayNoteStore.makeSharedModelContainer() else { return [] }
        let store = DayNoteStore(modelContext: container.mainContext)
        return store.fetchTasks()
            .filter { $0.status.isOpen }
            .prefix(10)
            .map(Self.toEntity)
    }

    private static func toEntity(_ task: TaskItem) -> DayNoteTaskEntity {
        let due = task.dueDate?.formatted(date: .abbreviated, time: task.hasDueTime ? .shortened : .omitted) ?? "No due date"
        return DayNoteTaskEntity(id: task.id, title: task.title, priorityLabel: task.priority.rawValue.capitalized, dueSummary: due)
    }
}
