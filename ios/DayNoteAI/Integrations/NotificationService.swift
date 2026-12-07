import Foundation
import UserNotifications
import DayNoteCore

/// Smart Reminder & Proactive Notification Manager (spec §12 & §19).
/// Respects iOS's 64-pending-local-notification budget, user opt-in toggles, and permission state
/// without relying on continuous background execution.
@MainActor
public final class NotificationService: ObservableObject {
    public static let maxScheduledBudget = 56 // leaves headroom below iOS 64 limit

    @Published public private(set) var authorizationStatus: UNAuthorizationStatus = .notDetermined
    @Published public private(set) var scheduledCount: Int = 0
    @Published public private(set) var lastError: String?

    private let center = UNUserNotificationCenter.current()

    public init() {}

    public func refreshStatus() async {
        let settings = await center.notificationSettings()
        authorizationStatus = settings.authorizationStatus
        let pending = await center.pendingNotificationRequests()
        scheduledCount = pending.count
    }

    @discardableResult
    public func requestAuthorization() async -> Bool {
        do {
            let granted = try await center.requestAuthorization(options: [.alert, .sound, .badge])
            await refreshStatus()
            return granted
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    /// Reconciles local notifications against active reminders, upcoming deadlines, and user preferences
    /// while staying strictly within iOS's notification budget.
    public func reconcileNotifications(
        reminders: [ReminderRecord],
        tasks: [TaskItem],
        preferences: NotificationPreference,
        language: AppLanguage
    ) async {
        await refreshStatus()
        guard authorizationStatus == .authorized || authorizationStatus == .provisional else { return }

        center.removeAllPendingNotificationRequests()
        var queued = 0
        let now = Date()
        let id = language == .indonesian

        // 1. Morning Briefing
        if preferences.morningBriefingEnabled, queued < Self.maxScheduledBudget {
            var dc = DateComponents()
            dc.hour = preferences.morningBriefingHour
            dc.minute = preferences.morningBriefingMinute
            let content = UNMutableNotificationContent()
            content.title = id ? "DayNote Morning Briefing" : "DayNote Morning Briefing"
            content.body = id ? "Tinjau prioritas utama dan jadwal Anda hari ini." : "Review today's top priorities and schedule."
            content.sound = .default
            let trigger = UNCalendarNotificationTrigger(dateMatching: dc, repeats: true)
            let req = UNNotificationRequest(identifier: "daynote.morning.briefing", content: content, trigger: trigger)
            try? await center.add(req)
            queued += 1
        }

        // 2. Evening Review
        if preferences.eveningReviewEnabled, queued < Self.maxScheduledBudget {
            var dc = DateComponents()
            dc.hour = preferences.eveningReviewHour
            dc.minute = preferences.eveningReviewMinute
            let content = UNMutableNotificationContent()
            content.title = id ? "Refleksi Malam DayNote" : "DayNote Evening Review"
            content.body = id ? "Catat pencapaian hari ini dan siapkan prioritas besok." : "Capture today's wins and prepare tomorrow's priorities."
            content.sound = .default
            let trigger = UNCalendarNotificationTrigger(dateMatching: dc, repeats: true)
            let req = UNNotificationRequest(identifier: "daynote.evening.review", content: content, trigger: trigger)
            try? await center.add(req)
            queued += 1
        }

        // 3. Weekly Summary (Sunday 19:00)
        if preferences.weeklySummaryEnabled, queued < Self.maxScheduledBudget {
            var dc = DateComponents()
            dc.weekday = 1
            dc.hour = 19
            dc.minute = 0
            let content = UNMutableNotificationContent()
            content.title = id ? "Ringkasan Mingguan DayNote" : "DayNote Weekly Summary"
            content.body = id ? "Lihat progres tugas, proyek, dan rencana pekan depan." : "Review weekly task progress, projects, and next week's plan."
            content.sound = .default
            let trigger = UNCalendarNotificationTrigger(dateMatching: dc, repeats: true)
            let req = UNNotificationRequest(identifier: "daynote.weekly.summary", content: content, trigger: trigger)
            try? await center.add(req)
            queued += 1
        }

        // 4. Explicit User Reminders (earliest upcoming first)
        if preferences.taskRemindersEnabled {
            let upcoming = reminders
                .filter { $0.isEnabled && !$0.isCompleted && $0.fireDate > now }
                .sorted { $0.fireDate < $1.fireDate }
            for rem in upcoming {
                guard queued < Self.maxScheduledBudget else { break }
                let content = UNMutableNotificationContent()
                content.title = rem.title
                content.body = rem.body.isEmpty ? (id ? "Pengingat dari DayNote AI" : "Reminder from DayNote AI") : rem.body
                content.sound = .default
                let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: rem.fireDate)
                let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
                let req = UNNotificationRequest(identifier: rem.notificationIdentifier, content: content, trigger: trigger)
                try? await center.add(req)
                queued += 1
            }
        }

        // 5. Approaching Deadlines (next 48 hours)
        if preferences.deadlineAlertsEnabled {
            let soonDeadlines = tasks
                .filter { t in
                    guard t.status.isOpen, let due = t.dueDate else { return false }
                    let alertTime = due.addingTimeInterval(-3600)
                    return alertTime > now && due.timeIntervalSince(now) <= 72 * 3600
                }
                .sorted { ($0.dueDate ?? .distantFuture) < ($1.dueDate ?? .distantFuture) }

            for task in soonDeadlines {
                guard queued < Self.maxScheduledBudget, let due = task.dueDate else { break }
                let alertDate = due.addingTimeInterval(-3600)
                let content = UNMutableNotificationContent()
                content.title = id ? "Tenggat Mendekat: \(task.title)" : "Upcoming Deadline: \(task.title)"
                content.body = id ? "Jatuh tempo dalam 1 jam." : "Due in 1 hour."
                content.sound = .default
                let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: alertDate)
                let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
                let req = UNNotificationRequest(identifier: "daynote.deadline.\(task.id.uuidString)", content: content, trigger: trigger)
                try? await center.add(req)
                queued += 1
            }
        }

        scheduledCount = queued
    }

    public func scheduleSingleReminder(_ reminder: ReminderRecord, language: AppLanguage) async -> Bool {
        await refreshStatus()
        guard authorizationStatus == .authorized || authorizationStatus == .provisional else { return false }
        guard reminder.fireDate > Date() else { return false }
        let content = UNMutableNotificationContent()
        content.title = reminder.title
        content.body = reminder.body.isEmpty ? (language == .indonesian ? "Pengingat DayNote AI" : "DayNote AI Reminder") : reminder.body
        content.sound = .default
        let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: reminder.fireDate)
        let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
        let req = UNNotificationRequest(identifier: reminder.notificationIdentifier, content: content, trigger: trigger)
        do {
            try await center.add(req)
            await refreshStatus()
            return true
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }
}
