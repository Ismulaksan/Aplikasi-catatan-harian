import Foundation

/// Strictly data-grounded reports (spec §18: "jangan menyimpulkan produktivitas berdasarkan data yang tidak tersedia").
public struct DailyProductivityReport: Sendable, Equatable, Codable {
    public var date: Date
    public var tasksCreated: Int
    public var tasksCompleted: Int
    public var overdueTasks: Int
    public var eventsAttended: Int
    public var hasSufficientData: Bool
    public var insights: [String]
}

public struct WeeklyProductivityReport: Sendable, Equatable, Codable {
    public var interval: DateInterval
    public var tasksCreated: Int
    public var tasksCompleted: Int
    /// nil when no tasks existed in the period (never reports fake 0% or 100%).
    public var completionRate: Double?
    public var dailyCompletedCounts: [Int] // 7 elements aligned with week days
    public var projectProgress: [ProjectSnapshot]
    public var outstandingTasks: [TaskSnapshot]
    public var hasSufficientData: Bool
    public var recommendedActions: [String]
}

public struct MonthlyProductivityReport: Sendable, Equatable, Codable {
    public var interval: DateInterval
    public var totalTasksCreated: Int
    public var totalTasksCompleted: Int
    public var completionRate: Double?
    public var weeklyCompletedCounts: [Int]
    public var journalDaysLogged: Int
    public var averageMood: Double?
    public var projectPerformance: [ProjectSnapshot]
    public var hasSufficientData: Bool
    public var improvementSuggestions: [String]
}

public struct ProductivityReportEngine: Sendable {
    public init() {}

    public func dailyReport(
        for day: Date,
        tasks: [TaskSnapshot],
        events: [EventSnapshot],
        calendar: Calendar = .current,
        now: Date = Date(),
        language: AppLanguage = .indonesian
    ) -> DailyProductivityReport {
        let dayInterval = calendar.dayInterval(for: day)
        let created = tasks.filter { dayInterval.contains($0.createdAt) }.count
        let completed = tasks.filter { $0.completedAt.map(dayInterval.contains) ?? false }.count
        let overdue = tasks.filter { $0.effectiveStatus(now: now, calendar: calendar) == .overdue }.count
        let attended = events.filter { $0.start < dayInterval.end && $0.end > dayInterval.start && $0.end <= now }.count

        let hasData = (created + completed + overdue + attended) > 0
        var insights: [String] = []
        let id = language == .indonesian

        if !hasData {
            insights.append(id
                ? "Belum ada data tugas atau agenda yang tercatat untuk hari ini sehingga analisis produktivitas belum dapat disimpulkan."
                : "No tasks or events recorded for today yet, so productivity conclusions cannot be drawn.")
        } else {
            if completed > 0 {
                insights.append(id ? "Anda menyelesaikan \(completed) tugas hari ini." : "You completed \(completed) task(s) today.")
            }
            if overdue > 0 {
                insights.append(id ? "Masih terdapat \(overdue) tugas terlambat yang perlu ditinjau." : "There are \(overdue) overdue task(s) needing attention.")
            }
            if attended > 0 {
                insights.append(id ? "\(attended) agenda terjadwal telah berlangsung hari ini." : "\(attended) scheduled event(s) occurred today.")
            }
        }

        return DailyProductivityReport(
            date: dayInterval.start,
            tasksCreated: created,
            tasksCompleted: completed,
            overdueTasks: overdue,
            eventsAttended: attended,
            hasSufficientData: hasData,
            insights: insights
        )
    }

    public func weeklyReport(
        containing referenceDate: Date,
        tasks: [TaskSnapshot],
        projects: [ProjectSnapshot],
        calendar: Calendar = .current,
        now: Date = Date(),
        language: AppLanguage = .indonesian
    ) -> WeeklyProductivityReport {
        let week = calendar.weekInterval(for: referenceDate)
        let created = tasks.filter { week.contains($0.createdAt) }
        let completed = tasks.filter { $0.completedAt.map(week.contains) ?? false }
        let outstanding = tasks.filter { $0.isOpen && ($0.dueDate.map { $0 <= week.end } ?? true) }
        let relevantTotal = Set(created.map(\.id)).union(completed.map(\.id)).union(outstanding.map(\.id)).count
        let rate: Double? = relevantTotal == 0 ? nil : Double(completed.count) / Double(relevantTotal)

        var dailyCounts = Array(repeating: 0, count: 7)
        for dayOffset in 0 ..< 7 {
            if let d = calendar.date(byAdding: .day, value: dayOffset, to: week.start) {
                let di = calendar.dayInterval(for: d)
                dailyCounts[dayOffset] = completed.filter { $0.completedAt.map(di.contains) ?? false }.count
            }
        }

        let hasData = relevantTotal > 0 || !projects.isEmpty
        var recs: [String] = []
        let id = language == .indonesian
        if !hasData {
            recs.append(id
                ? "Data aktivitas minggu ini belum tersedia. Mulai catat tugas atau proyek untuk melihat tren mingguan."
                : "No activity data recorded this week yet. Add tasks or projects to see weekly trends.")
        } else {
            let overdueCount = outstanding.filter { $0.effectiveStatus(now: now, calendar: calendar) == .overdue }.count
            if overdueCount > 0 {
                recs.append(id
                    ? "Prioritaskan atau jadwalkan ulang \(overdueCount) tugas yang melewati tenggat."
                    : "Prioritize or reschedule \(overdueCount) overdue task(s).")
            }
            if let r = rate, r >= 0.8 {
                recs.append(id
                    ? "Tingkat penyelesaian minggu ini tinggi (\(Int(r * 100))%). Pertahankan ritme kerja."
                    : "Strong completion rate this week (\(Int(r * 100))%). Keep your current pace.")
            } else if let r = rate, r < 0.5, relevantTotal >= 3 {
                recs.append(id
                    ? "Tingkat penyelesaian \(Int(r * 100))%. Pertimbangkan memecah tugas besar menjadi subtugas lebih kecil."
                    : "Completion rate is \(Int(r * 100))%. Consider breaking larger tasks into smaller subtasks.")
            }
        }

        return WeeklyProductivityReport(
            interval: week,
            tasksCreated: created.count,
            tasksCompleted: completed.count,
            completionRate: rate,
            dailyCompletedCounts: dailyCounts,
            projectProgress: projects,
            outstandingTasks: outstanding,
            hasSufficientData: hasData,
            recommendedActions: recs
        )
    }

    public func monthlyReport(
        containing referenceDate: Date,
        tasks: [TaskSnapshot],
        projects: [ProjectSnapshot],
        journals: [JournalSnapshot],
        calendar: Calendar = .current,
        language: AppLanguage = .indonesian
    ) -> MonthlyProductivityReport {
        let month = calendar.monthInterval(for: referenceDate)
        let created = tasks.filter { month.contains($0.createdAt) }
        let completed = tasks.filter { $0.completedAt.map(month.contains) ?? false }
        let monthJournals = journals.filter { month.contains($0.date) }
        let moods = monthJournals.compactMap(\.mood)
        let avgMood: Double? = moods.isEmpty ? nil : Double(moods.reduce(0, +)) / Double(moods.count)

        let totalTracked = Set(created.map(\.id)).union(completed.map(\.id)).count
        let rate: Double? = totalTracked == 0 ? nil : Double(completed.count) / Double(totalTracked)

        // Bucket completions into up to 5 weeks within the month
        var weeklyCounts: [Int] = []
        var cursor = month.start
        while cursor < month.end {
            let next = min(month.end, calendar.date(byAdding: .day, value: 7, to: cursor) ?? month.end)
            let span = DateInterval(start: cursor, end: next)
            weeklyCounts.append(completed.filter { $0.completedAt.map(span.contains) ?? false }.count)
            cursor = next
        }

        let hasData = totalTracked > 0 || !monthJournals.isEmpty || !projects.isEmpty
        var suggestions: [String] = []
        let id = language == .indonesian
        if !hasData {
            suggestions.append(id
                ? "Belum ada data bulanan yang cukup untuk menyimpulkan tren produktivitas."
                : "Insufficient monthly data to summarize productivity trends yet.")
        } else {
            if monthJournals.isEmpty {
                suggestions.append(id
                    ? "Tambahkan refleksi jurnal singkat di malam hari untuk memantau tren energi dan fokus."
                    : "Log brief evening reflections to track energy and focus trends.")
            }
            if let r = rate {
                suggestions.append(id
                    ? "Total \(completed.count) dari \(totalTracked) tugas terselesaikan bulan ini (\(Int(r * 100))%)."
                    : "Completed \(completed.count) of \(totalTracked) tracked tasks this month (\(Int(r * 100))%).")
            }
        }

        return MonthlyProductivityReport(
            interval: month,
            totalTasksCreated: created.count,
            totalTasksCompleted: completed.count,
            completionRate: rate,
            weeklyCompletedCounts: weeklyCounts,
            journalDaysLogged: monthJournals.count,
            averageMood: avgMood,
            projectPerformance: projects,
            hasSufficientData: hasData,
            improvementSuggestions: suggestions
        )
    }
}
