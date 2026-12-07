import AppIntents

/// Exposes DayNote shortcuts to Siri, Shortcuts, Spotlight, Widgets, and iPhone Action Button (spec §17 & §21).
public struct DayNoteShortcutsProvider: AppShortcutsProvider {
    public static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: CreateNoteIntent(),
            phrases: [
                "Create a note in \(.applicationName)",
                "Quick note in \(.applicationName)",
            ],
            shortTitle: "Create Note",
            systemImageName: "note.text.badge.plus"
        )
        AppShortcut(
            intent: CreateTaskIntent(),
            phrases: [
                "Create a task in \(.applicationName)",
                "Add a task in \(.applicationName)",
            ],
            shortTitle: "Create Task",
            systemImageName: "checkmark.circle.badge.plus"
        )
        AppShortcut(
            intent: CreateReminderIntent(),
            phrases: [
                "Create a reminder in \(.applicationName)",
                "Remind me in \(.applicationName)",
            ],
            shortTitle: "Create Reminder",
            systemImageName: "bell.badge.fill"
        )
        AppShortcut(
            intent: ShowTodaysTasksIntent(),
            phrases: [
                "Show today's tasks in \(.applicationName)",
                "What are my tasks in \(.applicationName)",
            ],
            shortTitle: "Today's Tasks",
            systemImageName: "checklist"
        )
        AppShortcut(
            intent: ShowUpcomingScheduleIntent(),
            phrases: [
                "Show my upcoming schedule in \(.applicationName)",
                "Check my agenda in \(.applicationName)",
            ],
            shortTitle: "Upcoming Schedule",
            systemImageName: "calendar"
        )
        AppShortcut(
            intent: CompleteTaskIntent(),
            phrases: [
                "Complete a task in \(.applicationName)",
            ],
            shortTitle: "Complete Task",
            systemImageName: "checkmark.seal.fill"
        )
        AppShortcut(
            intent: CreateDailyJournalIntent(),
            phrases: [
                "Create daily journal in \(.applicationName)",
                "Log reflection in \(.applicationName)",
            ],
            shortTitle: "Daily Journal",
            systemImageName: "book.pages"
        )
        AppShortcut(
            intent: OpenDayNoteAssistantIntent(),
            phrases: [
                "Open \(.applicationName) AI Assistant",
                "Ask \(.applicationName)",
            ],
            shortTitle: "Open AI Assistant",
            systemImageName: "sparkles"
        )
        AppShortcut(
            intent: SummarizeMyDayIntent(),
            phrases: [
                "Summarize my day in \(.applicationName)",
                "My day briefing in \(.applicationName)",
            ],
            shortTitle: "Summarize My Day",
            systemImageName: "sun.max.fill"
        )
    }
}
