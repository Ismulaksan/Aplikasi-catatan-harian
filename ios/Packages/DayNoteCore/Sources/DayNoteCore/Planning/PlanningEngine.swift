import Foundation

// MARK: - Working Hours & Rest Preferences

public struct WorkSchedulePreferences: Codable, Sendable, Equatable {
    public var workStartHour: Int
    public var workEndHour: Int
    public var breakStartHour: Int
    public var breakDurationMinutes: Int
    public var defaultTaskBlockMinutes: Int
    public var bufferBetweenBlocksMinutes: Int

    public init(
        workStartHour: Int = 9,
        workEndHour: Int = 17,
        breakStartHour: Int = 12,
        breakDurationMinutes: Int = 60,
        defaultTaskBlockMinutes: Int = 45,
        bufferBetweenBlocksMinutes: Int = 15
    ) {
        self.workStartHour = min(max(workStartHour, 0), 22)
        self.workEndHour = min(max(workEndHour, self.workStartHour + 1), 24)
        self.breakStartHour = breakStartHour
        self.breakDurationMinutes = max(0, breakDurationMinutes)
        self.defaultTaskBlockMinutes = max(15, defaultTaskBlockMinutes)
        self.bufferBetweenBlocksMinutes = max(0, bufferBetweenBlocksMinutes)
    }
}

// MARK: - Task Prioritization (spec §10)

public struct PrioritizedTask: Sendable, Identifiable, Equatable {
    public var id: UUID { task.id }
    public var task: TaskSnapshot
    public var score: Double
    public var isBlockedByDependency: Bool
    public var uncompletedDependencyIDs: [UUID]
    public var rationale: String
}

public struct TaskPrioritizer: Sendable {
    public init() {}

    /// Filters tasks for the 7 Tasks tab views.
    public func filter(_ tasks: [TaskSnapshot], by filter: TaskListFilter, now: Date, calendar: Calendar) -> [TaskSnapshot] {
        let todayStart = calendar.startOfDay(for: now)
        let tomorrowStart = calendar.date(byAdding: .day, value: 1, to: todayStart) ?? todayStart
        let dayAfterTomorrow = calendar.date(byAdding: .day, value: 2, to: todayStart) ?? tomorrowStart
        let week = calendar.weekInterval(for: now)

        return tasks.filter { task in
            let eff = task.effectiveStatus(now: now, calendar: calendar)
            switch filter {
            case .completed:
                return task.status == .completed
            case .overdue:
                return eff == .overdue
            case .all:
                return task.status != .cancelled
            case .today:
                guard task.isOpen else { return false }
                if let due = task.dueDate {
                    return calendar.isDate(due, inSameDayAs: now) || eff == .overdue
                }
                if let start = task.startDate {
                    return calendar.isDate(start, inSameDayAs: now)
                }
                return false
            case .tomorrow:
                guard task.isOpen, let due = task.dueDate else { return false }
                return due >= tomorrowStart && due < dayAfterTomorrow
            case .thisWeek:
                guard task.isOpen, let due = task.dueDate else { return false }
                return week.contains(due)
            case .upcoming:
                guard task.isOpen, let due = task.dueDate else { return false }
                return due >= tomorrowStart
            }
        }
    }

    /// Computes a transparent, explainable priority ranking without silently mutating task priorities.
    public func prioritize(
        _ tasks: [TaskSnapshot],
        now: Date,
        calendar: Calendar,
        availableMinutes: Int? = nil,
        language: AppLanguage = .indonesian
    ) -> [PrioritizedTask] {
        let openTasks = tasks.filter(\.isOpen)
        let statusByID = Dictionary(uniqueKeysWithValues: tasks.map { ($0.id, $0.status) })
        // Count how many other open tasks depend on each task (downstream impact).
        var dependentsCount: [UUID: Int] = [:]
        for t in openTasks {
            for dep in t.dependsOn { dependentsCount[dep, default: 0] += 1 }
        }

        return openTasks.map { task in
            let uncompletedDeps = task.dependsOn.filter { statusByID[$0] != .completed }
            let blocked = !uncompletedDeps.isEmpty

            var score = Double(task.priority.rank) * 25.0
            var reasons: [String] = []
            let id = language == .indonesian

            if let due = task.dueDate {
                let hours = due.timeIntervalSince(now) / 3600.0
                if hours < 0 {
                    score += 60
                    reasons.append(id ? "sudah melewati tenggat" : "past due")
                } else if hours <= 24 {
                    score += 45
                    reasons.append(id ? "tenggat dalam 24 jam" : "due within 24 hours")
                } else if hours <= 72 {
                    score += 28
                    reasons.append(id ? "tenggat 3 hari ke depan" : "due within 3 days")
                } else if hours <= 168 {
                    score += 14
                    reasons.append(id ? "tenggat minggu ini" : "due this week")
                }
            }

            let downstream = dependentsCount[task.id] ?? 0
            if downstream > 0 {
                score += Double(downstream) * 18.0
                reasons.append(id ? "menjadi prasyarat \(downstream) tugas lain" : "unblocks \(downstream) downstream task(s)")
            }

            if task.status == .inProgress {
                score += 10
                reasons.append(id ? "sedang dikerjakan" : "already in progress")
            }

            if let avail = availableMinutes, let est = task.estimatedMinutes, est <= avail {
                score += 8
                reasons.append(id ? "sesuai slot waktu tersedia (\(est) menit)" : "fits available window (\(est)m)")
            }

            if blocked {
                score -= 40
                reasons.append(id ? "menunggu \(uncompletedDeps.count) tugas prasyarat selesai" : "blocked by \(uncompletedDeps.count) prerequisite(s)")
            }

            if reasons.isEmpty {
                reasons.append(id ? "prioritas \(task.priority.title(.indonesian).lowercased())" : "\(task.priority.title(.english).lowercased()) priority")
            }

            return PrioritizedTask(
                task: task,
                score: score,
                isBlockedByDependency: blocked,
                uncompletedDependencyIDs: uncompletedDeps,
                rationale: reasons.joined(separator: "; ")
            )
        }.sorted { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return (lhs.task.dueDate ?? .distantFuture) < (rhs.task.dueDate ?? .distantFuture)
        }
    }
}

// MARK: - Schedule Conflict Detection & Smart Rescheduling (spec §11)

public struct ScheduleConflict: Sendable, Identifiable, Equatable {
    public var id: String { "\(first.id)::\(second.id)" }
    public var first: EventSnapshot
    public var second: EventSnapshot
    public var overlap: DateInterval
}

public struct TimeSlotSuggestion: Sendable, Identifiable, Equatable {
    public var id: String { "\(interval.start.timeIntervalSince1970)-\(interval.end.timeIntervalSince1970)" }
    public var interval: DateInterval
    public var note: String
}

public struct ScheduleConflictDetector: Sendable {
    public init() {}

    /// Detects all overlapping non-all-day events.
    public func detectConflicts(in events: [EventSnapshot]) -> [ScheduleConflict] {
        let timed = events.filter { !$0.isAllDay && $0.end > $0.start }.sorted { $0.start < $1.start }
        var conflicts: [ScheduleConflict] = []
        for i in 0 ..< timed.count {
            for j in (i + 1) ..< timed.count {
                let a = timed[i], b = timed[j]
                if b.start >= a.end { break }
                if let overlap = a.interval.intersection(with: b.interval), overlap.duration > 0 {
                    conflicts.append(ScheduleConflict(first: a, second: b, overlap: overlap))
                }
            }
        }
        return conflicts
    }

    /// Finds free slots on a given day respecting existing events, work hours, and lunch/rest break.
    public func freeSlots(
        on day: Date,
        events: [EventSnapshot],
        durationMinutes: Int,
        preferences: WorkSchedulePreferences = WorkSchedulePreferences(),
        calendar: Calendar = .current,
        notBefore: Date? = nil
    ) -> [TimeSlotSuggestion] {
        let dayStart = calendar.startOfDay(for: day)
        guard let workStart = calendar.date(bySettingHour: preferences.workStartHour, minute: 0, second: 0, of: dayStart),
              let workEnd = calendar.date(bySettingHour: preferences.workEndHour, minute: 0, second: 0, of: dayStart)
        else { return [] }

        let effectiveStart = max(workStart, notBefore ?? workStart)
        guard effectiveStart < workEnd else { return [] }

        var busy: [DateInterval] = events
            .filter { !$0.isAllDay && $0.end > effectiveStart && $0.start < workEnd }
            .map { DateInterval(start: max($0.start, effectiveStart), end: min($0.end, workEnd)) }

        if preferences.breakDurationMinutes > 0,
           let breakStart = calendar.date(bySettingHour: preferences.breakStartHour, minute: 0, second: 0, of: dayStart) {
            let breakEnd = breakStart.addingTimeInterval(TimeInterval(preferences.breakDurationMinutes * 60))
            if breakEnd > effectiveStart && breakStart < workEnd {
                busy.append(DateInterval(start: max(breakStart, effectiveStart), end: min(breakEnd, workEnd)))
            }
        }

        let merged = mergeIntervals(busy)
        let requiredSeconds = TimeInterval(max(15, durationMinutes) * 60)
        var cursor = effectiveStart
        var slots: [TimeSlotSuggestion] = []

        for block in merged {
            if block.start.timeIntervalSince(cursor) >= requiredSeconds {
                slots.append(TimeSlotSuggestion(
                    interval: DateInterval(start: cursor, end: block.start),
                    note: "Free window before scheduled block"
                ))
            }
            cursor = max(cursor, block.end)
        }
        if workEnd.timeIntervalSince(cursor) >= requiredSeconds {
            slots.append(TimeSlotSuggestion(
                interval: DateInterval(start: cursor, end: workEnd),
                note: "Open work window"
            ))
        }
        return slots
    }

    /// Suggests conflict-free alternative slots for an event over the next `searchDays`.
    public func suggestRescheduleSlots(
        for event: EventSnapshot,
        existingEvents: [EventSnapshot],
        preferences: WorkSchedulePreferences = WorkSchedulePreferences(),
        calendar: Calendar = .current,
        now: Date = Date(),
        searchDays: Int = 5,
        limit: Int = 4
    ) -> [TimeSlotSuggestion] {
        let durationMinutes = max(15, Int(ceil(event.interval.duration / 60.0)))
        let others = existingEvents.filter { $0.id != event.id }
        var results: [TimeSlotSuggestion] = []

        for dayOffset in 0 ..< searchDays {
            guard let targetDay = calendar.date(byAdding: .day, value: dayOffset, to: max(now, event.start)) else { continue }
            let notBefore = dayOffset == 0 ? now : nil
            let free = freeSlots(
                on: targetDay,
                events: others,
                durationMinutes: durationMinutes,
                preferences: preferences,
                calendar: calendar,
                notBefore: notBefore
            )
            for window in free {
                let end = window.interval.start.addingTimeInterval(TimeInterval(durationMinutes * 60))
                if end <= window.interval.end {
                    results.append(TimeSlotSuggestion(
                        interval: DateInterval(start: window.interval.start, end: end),
                        note: "Conflict-free slot"
                    ))
                    if results.count >= limit { return results }
                }
            }
        }
        return results
    }

    private func mergeIntervals(_ intervals: [DateInterval]) -> [DateInterval] {
        let sorted = intervals.sorted { $0.start < $1.start }
        var merged: [DateInterval] = []
        for interval in sorted {
            if let last = merged.last, interval.start <= last.end {
                merged[merged.count - 1] = DateInterval(start: last.start, end: max(last.end, interval.end))
            } else {
                merged.append(interval)
            }
        }
        return merged
    }
}

// MARK: - Personal AI Planner (Daily / Weekly / Monthly — spec §13)

public struct PlannedTimeBlock: Sendable, Identifiable, Equatable {
    public var id: UUID = UUID()
    public var taskID: UUID?
    public var title: String
    public var interval: DateInterval
    public var priority: TaskPriority?
    public var isExistingEvent: Bool
}

public struct DailyPlan: Sendable, Equatable {
    public var date: Date
    public var topPriorities: [PrioritizedTask]
    public var scheduledBlocks: [PlannedTimeBlock]
    public var unscheduledTasks: [TaskSnapshot]
    public var conflicts: [ScheduleConflict]
    public var warnings: [String]
}

public struct WeeklyPlan: Sendable, Equatable {
    public var weekInterval: DateInterval
    public var weeklyGoals: [String]
    public var dailyPlans: [DailyPlan]
    public var conflicts: [ScheduleConflict]
    public var overdueCount: Int
}

public struct MonthlyPlan: Sendable, Equatable {
    public var monthInterval: DateInterval
    public var projectSummaries: [ProjectSnapshot]
    public var upcomingDeadlines: [TaskSnapshot]
    public var mediumTermPriorities: [PrioritizedTask]
    public var warnings: [String]
}

public struct PersonalPlanner: Sendable {
    public let prioritizer = TaskPrioritizer()
    public let conflictDetector = ScheduleConflictDetector()

    public init() {}

    public func buildDailyPlan(
        for day: Date,
        tasks: [TaskSnapshot],
        events: [EventSnapshot],
        preferences: WorkSchedulePreferences = WorkSchedulePreferences(),
        calendar: Calendar = .current,
        now: Date = Date(),
        language: AppLanguage = .indonesian
    ) -> DailyPlan {
        let dayInterval = calendar.dayInterval(for: day)
        let dayEvents = events.filter { $0.start < dayInterval.end && $0.end > dayInterval.start }
        let conflicts = conflictDetector.detectConflicts(in: dayEvents)
        let ranked = prioritizer.prioritize(tasks, now: now, calendar: calendar, language: language)
        let topPriorities = Array(ranked.prefix(5))

        // Select tasks due today/overdue or top unblocked priorities.
        let candidates = ranked.filter { item in
            guard !item.isBlockedByDependency else { return false }
            if let due = item.task.dueDate {
                return due < dayInterval.end
            }
            return true
        }

        let notBefore = calendar.isDate(day, inSameDayAs: now) ? now : nil
        let freeWindows = conflictDetector.freeSlots(
            on: day,
            events: dayEvents,
            durationMinutes: 15,
            preferences: preferences,
            calendar: calendar,
            notBefore: notBefore
        )

        var blocks: [PlannedTimeBlock] = dayEvents
            .filter { !$0.isAllDay }
            .map { PlannedTimeBlock(taskID: nil, title: $0.title, interval: $0.interval, priority: nil, isExistingEvent: true) }

        var remainingWindows = freeWindows.map(\.interval)
        var unscheduled: [TaskSnapshot] = []
        let buffer = TimeInterval(preferences.bufferBetweenBlocksMinutes * 60)

        for item in candidates {
            let needed = TimeInterval((item.task.estimatedMinutes ?? preferences.defaultTaskBlockMinutes) * 60)
            if let idx = remainingWindows.firstIndex(where: { $0.duration >= needed }) {
                let win = remainingWindows[idx]
                let blockEnd = win.start.addingTimeInterval(needed)
                blocks.append(PlannedTimeBlock(
                    taskID: item.task.id,
                    title: item.task.title,
                    interval: DateInterval(start: win.start, end: blockEnd),
                    priority: item.task.priority,
                    isExistingEvent: false
                ))
                let nextStart = blockEnd.addingTimeInterval(buffer)
                if nextStart < win.end {
                    remainingWindows[idx] = DateInterval(start: nextStart, end: win.end)
                } else {
                    remainingWindows.remove(at: idx)
                }
            } else {
                unscheduled.append(item.task)
            }
        }

        var warnings: [String] = []
        let id = language == .indonesian
        if !conflicts.isEmpty {
            warnings.append(id
                ? "Terdeteksi \(conflicts.count) benturan jadwal pada hari ini. Mohon tinjau atau jadwalkan ulang."
                : "Detected \(conflicts.count) schedule conflict(s) on this day. Please review or reschedule.")
        }
        if !unscheduled.isEmpty {
            warnings.append(id
                ? "\(unscheduled.count) tugas tidak cukup masuk ke jam kerja hari ini tanpa melampaui waktu istirahat."
                : "\(unscheduled.count) task(s) did not fit into today's available work hours without overlapping rest time.")
        }

        return DailyPlan(
            date: calendar.startOfDay(for: day),
            topPriorities: topPriorities,
            scheduledBlocks: blocks.sorted { $0.interval.start < $1.interval.start },
            unscheduledTasks: unscheduled,
            conflicts: conflicts,
            warnings: warnings
        )
    }

    public func buildWeeklyPlan(
        containing referenceDate: Date,
        tasks: [TaskSnapshot],
        events: [EventSnapshot],
        preferences: WorkSchedulePreferences = WorkSchedulePreferences(),
        calendar: Calendar = .current,
        now: Date = Date(),
        language: AppLanguage = .indonesian
    ) -> WeeklyPlan {
        let week = calendar.weekInterval(for: referenceDate)
        let weekEvents = events.filter { $0.start < week.end && $0.end > week.start }
        let weekConflicts = conflictDetector.detectConflicts(in: weekEvents)
        let overdueCount = tasks.filter { $0.effectiveStatus(now: now, calendar: calendar) == .overdue }.count

        var remainingTasks = tasks.filter(\.isOpen)
        var days: [DailyPlan] = []
        for offset in 0 ..< 7 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: week.start) else { continue }
            let dayPlan = buildDailyPlan(
                for: day,
                tasks: remainingTasks,
                events: weekEvents,
                preferences: preferences,
                calendar: calendar,
                now: now,
                language: language
            )
            let scheduledIDs = Set(dayPlan.scheduledBlocks.compactMap(\.taskID))
            remainingTasks.removeAll { scheduledIDs.contains($0.id) }
            days.append(dayPlan)
        }

        let topGoals = prioritizer.prioritize(tasks, now: now, calendar: calendar, language: language)
            .prefix(4)
            .map(\.task.title)

        return WeeklyPlan(
            weekInterval: week,
            weeklyGoals: topGoals,
            dailyPlans: days,
            conflicts: weekConflicts,
            overdueCount: overdueCount
        )
    }

    public func buildMonthlyPlan(
        containing referenceDate: Date,
        tasks: [TaskSnapshot],
        projects: [ProjectSnapshot],
        calendar: Calendar = .current,
        now: Date = Date(),
        language: AppLanguage = .indonesian
    ) -> MonthlyPlan {
        let month = calendar.monthInterval(for: referenceDate)
        let deadlines = tasks.filter { task in
            guard task.isOpen, let due = task.dueDate else { return false }
            return month.contains(due)
        }.sorted { ($0.dueDate ?? .distantFuture) < ($1.dueDate ?? .distantFuture) }

        let ranked = Array(prioritizer.prioritize(tasks, now: now, calendar: calendar, language: language).prefix(8))
        var warnings: [String] = []
        let id = language == .indonesian
        for proj in projects {
            if let d = proj.deadline, month.contains(d), let p = proj.progress, p < 0.5 {
                warnings.append(id
                    ? "Proyek '\(proj.name)' memiliki tenggat bulan ini dengan progres \(Int(p * 100))%."
                    : "Project '\(proj.name)' is due this month at \(Int(p * 100))% completion.")
            }
        }
        return MonthlyPlan(
            monthInterval: month,
            projectSummaries: projects,
            upcomingDeadlines: deadlines,
            mediumTermPriorities: ranked,
            warnings: warnings
        )
    }
}

// MARK: - Proactive Assistant Suggestions (spec §19)

public struct ProactiveSuggestion: Sendable, Identifiable, Equatable {
    public enum Kind: String, Sendable, Codable {
        case approachingDeadline, overdueFollowUp, scheduleConflict, unpreparedMeeting, procrastinationRisk, morningBriefing, eveningReview
    }

    public var id: UUID = UUID()
    public var kind: Kind
    public var title: String
    public var detail: String
    public var recommendedActionTitle: String
    public var relatedTaskID: UUID?
    public var relatedEventID: String?
}

public struct ProactiveAssistantAnalyzer: Sendable {
    public init() {}

    public func analyze(
        tasks: [TaskSnapshot],
        events: [EventSnapshot],
        noteTitlesAndBodies: [(title: String, body: String)],
        now: Date,
        calendar: Calendar = .current,
        language: AppLanguage = .indonesian
    ) -> [ProactiveSuggestion] {
        var suggestions: [ProactiveSuggestion] = []
        let id = language == .indonesian

        // 1. Overdue tasks
        let overdue = tasks.filter { $0.effectiveStatus(now: now, calendar: calendar) == .overdue }
        if !overdue.isEmpty {
            suggestions.append(ProactiveSuggestion(
                kind: .overdueFollowUp,
                title: id ? "\(overdue.count) tugas melewati tenggat" : "\(overdue.count) overdue task(s)",
                detail: overdue.prefix(3).map(\.title).joined(separator: ", "),
                recommendedActionTitle: id ? "Jadwalkan ulang atau selesaikan" : "Reschedule or complete",
                relatedTaskID: overdue.first?.id
            ))
        }

        // 2. Approaching deadlines within 24h
        let soon = tasks.filter { t in
            guard t.isOpen, let due = t.dueDate else { return false }
            let dt = due.timeIntervalSince(now)
            return dt > 0 && dt <= 86_400
        }
        for task in soon.prefix(2) {
            suggestions.append(ProactiveSuggestion(
                kind: .approachingDeadline,
                title: id ? "Tenggat mendekat: \(task.title)" : "Approaching deadline: \(task.title)",
                detail: id ? "Jatuh tempo dalam 24 jam ke depan." : "Due within the next 24 hours.",
                recommendedActionTitle: id ? "Alokasikan waktu fokus" : "Block focus time",
                relatedTaskID: task.id
            ))
        }

        // 3. Schedule conflicts today/tomorrow
        let horizon = now.addingTimeInterval(48 * 3600)
        let nearEvents = events.filter { $0.end >= now && $0.start <= horizon }
        let conflicts = ScheduleConflictDetector().detectConflicts(in: nearEvents)
        for c in conflicts.prefix(2) {
            suggestions.append(ProactiveSuggestion(
                kind: .scheduleConflict,
                title: id ? "Benturan jadwal terdeteksi" : "Schedule conflict detected",
                detail: "\(c.first.title) ↔ \(c.second.title)",
                recommendedActionTitle: id ? "Lihat alternatif jadwal" : "View alternative slots",
                relatedEventID: c.second.id
            ))
        }

        // 4. Upcoming meetings without matching preparation notes
        let upcomingMeetings = nearEvents.filter { $0.isMeeting && $0.start > now }
        for meeting in upcomingMeetings.prefix(2) {
            let keywords = Set(TextNormalizer.indexTokens(meeting.title))
            let hasPrep = noteTitlesAndBodies.contains { note in
                let nt = Set(TextNormalizer.indexTokens(note.title + " " + note.body))
                return !keywords.isEmpty && !keywords.intersection(nt).isEmpty
            }
            if !hasPrep {
                suggestions.append(ProactiveSuggestion(
                    kind: .unpreparedMeeting,
                    title: id ? "Persiapan rapat: \(meeting.title)" : "Unprepared meeting: \(meeting.title)",
                    detail: id ? "Belum ditemukan catatan persiapan untuk agenda ini." : "No preparation notes found for this meeting yet.",
                    recommendedActionTitle: id ? "Buat daftar persiapan" : "Generate prep checklist",
                    relatedEventID: meeting.id
                ))
            }
        }

        // 5. Procrastination / stale open tasks (> 7 days old, not started)
        let stale = tasks.filter {
            $0.status == .notStarted && now.timeIntervalSince($0.createdAt) > 7 * 86_400
        }
        if let firstStale = stale.first {
            suggestions.append(ProactiveSuggestion(
                kind: .procrastinationRisk,
                title: id ? "Risiko penundaan: \(firstStale.title)" : "Stale task risk: \(firstStale.title)",
                detail: id ? "Belum dimulai selama lebih dari 7 hari. Pecah menjadi langkah kecil?" : "Not started for over 7 days. Break it into subtasks?",
                recommendedActionTitle: id ? "Pecah tugas" : "Break down task",
                relatedTaskID: firstStale.id
            ))
        }

        return suggestions
    }
}
