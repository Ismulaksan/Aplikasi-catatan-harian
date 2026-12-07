import SwiftUI
import Charts
import DayNoteCore

/// TAB 2 – MY DAY (spec §4, §13, §18, §19, §22.2)
/// Morning Briefing, Today's Priorities, Daily Focus, Daily Agenda, Upcoming Reminders,
/// Deadline Monitoring, Daily Progress, Evening Reflection, Proactive AI Recommendations,
/// plus Daily/Weekly/Monthly Planner & Productivity Reports (Swift Charts).
public struct MyDayView: View {
    @EnvironmentObject private var app: AppContainer
    @EnvironmentObject private var store: DayNoteStore
    @Environment(\.colorScheme) private var scheme

    @State private var showPlannerSheet = false
    @State private var showReportsSheet = false
    @State private var showJournalSheet = false
    @State private var showAddReminderSheet = false

    private let personality = PersonalityEngine()
    private let planner = PersonalPlanner()
    private let proactive = ProactiveAssistantAnalyzer()

    public init() {}

    public var body: some View {
        let prefs = store.fetchPreferences()
        let profile = store.fetchProfile()
        let lang = prefs.defaultLanguage
        let id = lang == .indonesian
        let now = Date()
        let cal = Calendar.current

        let tasks = store.fetchTasks()
        let taskSnaps = tasks.map(\.snapshot)
        let events = store.fetchCalendarReferences().map(\.snapshot) + app.calendarService.externalEvents
        let reminders = store.fetchReminders().filter { !$0.isCompleted && $0.isEnabled && $0.fireDate >= cal.startOfDay(for: now) }
        let notes = store.fetchNotes()

        let dailyPlan = planner.buildDailyPlan(for: now, tasks: taskSnaps, events: events, preferences: profile.workPreferences, calendar: cal, now: now, language: lang)
        let suggestions = proactive.analyze(
            tasks: taskSnaps,
            events: events,
            noteTitlesAndBodies: notes.map { ($0.title, $0.bodyMarkdown) },
            now: now,
            calendar: cal,
            language: lang
        )

        let todayTasks = planner.prioritizer.filter(taskSnaps, by: .today, now: now, calendar: cal)
        let completedToday = taskSnaps.filter { $0.completedAt.map { cal.isDate($0, inSameDayAs: now) } ?? false }.count
        let progressDenom = todayTasks.count + completedToday
        let progressRatio: Double = progressDenom == 0 ? 0 : Double(completedToday) / Double(progressDenom)
        let deadlinesSoon = taskSnaps.filter { t in
            guard t.isOpen, let d = t.dueDate else { return false }
            return d.timeIntervalSince(now) <= 72 * 3600
        }.sorted { ($0.dueDate ?? .distantFuture) < ($1.dueDate ?? .distantFuture) }

        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    // Date, Greeting & Morning Briefing Progress Card
                    DayNoteCard {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(now.formatted(date: .complete, time: .omitted))
                                .font(DayNoteTypography.caption)
                                .foregroundStyle(DayNoteTheme.primary(scheme))
                            Text(personality.timeOfDayGreeting(for: now, language: lang, name: profile.fullName.trimmed.isEmpty ? store.currentUser.displayName : profile.fullName))
                                .font(DayNoteTypography.sectionTitle)

                            // Daily Progress Indicator
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(id ? "Progres Hari Ini" : "Daily Progress")
                                        .font(DayNoteTypography.caption)
                                        .foregroundStyle(DayNoteTheme.secondaryText(scheme))
                                    Spacer()
                                    Text(progressDenom == 0 ? (id ? "Belum ada tugas hari ini" : "No tasks scheduled today") : "\(completedToday)/\(progressDenom) (\(Int(progressRatio * 100))%)")
                                        .font(DayNoteTypography.caption)
                                        .foregroundStyle(DayNoteTheme.primary(scheme))
                                }
                                ProgressView(value: progressRatio)
                                    .tint(DayNoteTheme.primary(scheme))
                            }

                            HStack(spacing: 10) {
                                Button { showPlannerSheet = true } label: {
                                    Label(id ? "AI Planner" : "AI Planner", systemImage: "calendar.badge.clock")
                                        .font(DayNoteTypography.caption)
                                        .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(DayNoteTheme.primary(scheme))

                                Button { showReportsSheet = true } label: {
                                    Label(id ? "Laporan" : "Reports", systemImage: "chart.bar.fill")
                                        .font(DayNoteTypography.caption)
                                        .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.bordered)

                                Button { showJournalSheet = true } label: {
                                    Label(id ? "Refleksi" : "Journal", systemImage: "book.pages.fill")
                                        .font(DayNoteTypography.caption)
                                        .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.bordered)
                            }
                        }
                    }

                    // Today's Focus (Top Ranked Unblocked Priority)
                    if let focus = dailyPlan.topPriorities.first {
                        DayNoteCard {
                            VStack(alignment: .leading, spacing: 8) {
                                Label(id ? "Fokus Utama Hari Ini" : "Today's Focus", systemImage: "scope")
                                    .font(DayNoteTypography.caption)
                                    .foregroundStyle(DayNoteTheme.primary(scheme))
                                HStack {
                                    Text(focus.task.title)
                                        .font(DayNoteTypography.cardTitle)
                                    Spacer()
                                    PriorityPill(priority: focus.task.priority, language: lang)
                                }
                                Text(focus.rationale)
                                    .font(DayNoteTypography.caption)
                                    .foregroundStyle(DayNoteTheme.secondaryText(scheme))
                            }
                        }
                    }

                    // Proactive AI Recommendations
                    if !suggestions.isEmpty {
                        DayNoteCard {
                            VStack(alignment: .leading, spacing: 10) {
                                Label(id ? "Rekomendasi Proaktif AI" : "Proactive AI Recommendations", systemImage: "sparkles")
                                    .font(DayNoteTypography.cardTitle)
                                    .foregroundStyle(DayNoteTheme.primary(scheme))
                                ForEach(suggestions) { item in
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(item.title).font(DayNoteTypography.subheadline).bold()
                                        Text(item.detail).font(DayNoteTypography.caption).foregroundStyle(DayNoteTheme.secondaryText(scheme))
                                    }
                                    .padding(.vertical, 4)
                                }
                            }
                        }
                    }

                    // Today's Priority Tasks
                    DayNoteCard {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Label(id ? "Prioritas Hari Ini" : "Today's Priorities", systemImage: "flag.fill")
                                    .font(DayNoteTypography.cardTitle)
                                Spacer()
                                Button(id ? "Semua Tugas" : "All Tasks") { app.selectedTab = .tasks }
                                    .font(DayNoteTypography.caption)
                            }
                            if dailyPlan.topPriorities.isEmpty {
                                Text(id ? "Tidak ada tugas terbuka." : "No open tasks.")
                                    .font(DayNoteTypography.subheadline)
                                    .foregroundStyle(DayNoteTheme.secondaryText(scheme))
                            } else {
                                ForEach(dailyPlan.topPriorities) { ranked in
                                    if let model = tasks.first(where: { $0.id == ranked.task.id }) {
                                        HStack(spacing: 12) {
                                            Button {
                                                store.toggleTaskCompletion(model)
                                                DayNoteHaptics.success(enabled: prefs.hapticsEnabled)
                                            } label: {
                                                Image(systemName: model.status == .completed ? "checkmark.circle.fill" : "circle")
                                                    .foregroundStyle(model.status == .completed ? DayNoteTheme.lowColor : DayNoteTheme.primary(scheme))
                                            }
                                            .buttonStyle(.plain)
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(model.title).font(DayNoteTypography.subheadline)
                                                Text(ranked.rationale).font(.caption2).foregroundStyle(DayNoteTheme.secondaryText(scheme))
                                            }
                                            Spacer()
                                            PriorityPill(priority: model.priority, language: lang)
                                        }
                                        .padding(.vertical, 3)
                                    }
                                }
                            }
                        }
                    }

                    // Daily Agenda & Schedule Blocks
                    DayNoteCard {
                        VStack(alignment: .leading, spacing: 10) {
                            Label(id ? "Agenda & Alokasi Waktu" : "Daily Schedule & Focus Blocks", systemImage: "clock.fill")
                                .font(DayNoteTypography.cardTitle)
                            if dailyPlan.scheduledBlocks.isEmpty {
                                Text(id ? "Belum ada agenda hari ini." : "No scheduled events today.")
                                    .font(DayNoteTypography.subheadline)
                                    .foregroundStyle(DayNoteTheme.secondaryText(scheme))
                            } else {
                                ForEach(dailyPlan.scheduledBlocks) { block in
                                    HStack {
                                        Text("\(block.interval.start.formatted(date: .omitted, time: .shortened))–\(block.interval.end.formatted(date: .omitted, time: .shortened))")
                                            .font(.caption.monospacedDigit())
                                            .foregroundStyle(DayNoteTheme.primary(scheme))
                                            .frame(width: 96, alignment: .leading)
                                        Text(block.title)
                                            .font(DayNoteTypography.subheadline)
                                        Spacer()
                                        Text(block.isExistingEvent ? (id ? "Agenda" : "Event") : (id ? "Fokus" : "Focus"))
                                            .font(.caption2)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(DayNoteTheme.elevatedSurface(scheme), in: Capsule())
                                    }
                                }
                            }
                            ForEach(dailyPlan.warnings, id: \.self) { warning in
                                Text("⚠️ \(warning)")
                                    .font(DayNoteTypography.caption)
                                    .foregroundStyle(DayNoteTheme.warningColor)
                            }
                        }
                    }

                    // Upcoming Reminders & Deadline Monitoring
                    DayNoteCard {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Label(id ? "Pengingat & Pantauan Tenggat" : "Reminders & Deadlines", systemImage: "bell.badge.fill")
                                    .font(DayNoteTypography.cardTitle)
                                Spacer()
                                Button { showAddReminderSheet = true } label: {
                                    Image(systemName: "plus.circle.fill")
                                }
                            }
                            if reminders.isEmpty && deadlinesSoon.isEmpty {
                                Text(id ? "Belum ada pengingat atau tenggat mendesak." : "No upcoming reminders or urgent deadlines.")
                                    .font(DayNoteTypography.subheadline)
                                    .foregroundStyle(DayNoteTheme.secondaryText(scheme))
                            } else {
                                ForEach(reminders.prefix(4), id: \.id) { rem in
                                    HStack {
                                        Image(systemName: "bell.fill").foregroundStyle(DayNoteTheme.secondary(scheme))
                                        Text(rem.title).font(DayNoteTypography.subheadline)
                                        Spacer()
                                        Text(rem.fireDate.formatted(date: .abbreviated, time: .shortened))
                                            .font(.caption2)
                                            .foregroundStyle(DayNoteTheme.secondaryText(scheme))
                                    }
                                }
                                ForEach(deadlinesSoon.prefix(3)) { dl in
                                    HStack {
                                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(DayNoteTheme.urgentColor)
                                        Text(dl.title).font(DayNoteTypography.subheadline)
                                        Spacer()
                                        if let due = dl.dueDate {
                                            Text(due.formatted(date: .abbreviated, time: dl.hasDueTime ? .shortened : .omitted))
                                                .font(.caption2)
                                                .foregroundStyle(DayNoteTheme.urgentColor)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                .padding()
            }
            .background(DayNoteTheme.background(scheme).ignoresSafeArea())
            .navigationTitle(id ? "My Day" : "My Day")
            .toolbar {
                ToolbarItem(placement: .automatic) {
                    Button { app.showSettings = true } label: { Image(systemName: "gearshape") }
                }
            }
            .sheet(isPresented: $showPlannerSheet) { PersonalPlannerSheet() }
            .sheet(isPresented: $showReportsSheet) { ProductivityReportsSheet() }
            .sheet(isPresented: $showJournalSheet) { DailyJournalEditorSheet(date: Date()) }
            .sheet(isPresented: $showAddReminderSheet) { AddReminderSheet() }
        }
    }
}

// MARK: - Daily / Weekly / Monthly AI Planner Sheet (Spec §13)

public struct PersonalPlannerSheet: View {
    @EnvironmentObject private var app: AppContainer
    @EnvironmentObject private var store: DayNoteStore
    @Environment(\.dismiss) private var dismiss

    @State private var scope: PlannerScope = .daily
    enum PlannerScope: String, CaseIterable { case daily = "Daily", weekly = "Weekly", monthly = "Monthly" }

    private let planner = PersonalPlanner()

    public var body: some View {
        let lang = store.fetchPreferences().defaultLanguage
        let profile = store.fetchProfile()
        let tasks = store.fetchTasks().map(\.snapshot)
        let events = store.fetchCalendarReferences().map(\.snapshot) + app.calendarService.externalEvents
        let projects = store.projectSnapshots()
        let now = Date()

        NavigationStack {
            List {
                Picker("Horizon", selection: $scope) {
                    ForEach(PlannerScope.allCases, id: \.self) { s in Text(s.rawValue).tag(s) }
                }
                .pickerStyle(.segmented)

                switch scope {
                case .daily:
                    let plan = planner.buildDailyPlan(for: now, tasks: tasks, events: events, preferences: profile.workPreferences, now: now, language: lang)
                    Section("Scheduled Blocks") {
                        if plan.scheduledBlocks.isEmpty { Text("No items scheduled for today.").foregroundStyle(.secondary) }
                        ForEach(plan.scheduledBlocks) { b in
                            VStack(alignment: .leading) {
                                Text(b.title).font(DayNoteTypography.cardTitle)
                                Text("\(b.interval.start.formatted(date: .omitted, time: .shortened)) – \(b.interval.end.formatted(date: .omitted, time: .shortened))")
                                    .font(DayNoteTypography.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    if !plan.unscheduledTasks.isEmpty {
                        Section("Overflow (Needs Rescheduling)") {
                            ForEach(plan.unscheduledTasks) { t in Text(t.title) }
                        }
                    }

                case .weekly:
                    let plan = planner.buildWeeklyPlan(containing: now, tasks: tasks, events: events, preferences: profile.workPreferences, now: now, language: lang)
                    Section("Weekly Targets") {
                        if plan.weeklyGoals.isEmpty { Text("No open tasks for this week.").foregroundStyle(.secondary) }
                        ForEach(plan.weeklyGoals, id: \.self) { g in Label(g, systemImage: "target") }
                    }
                    Section("Day-by-Day Distribution") {
                        ForEach(plan.dailyPlans, id: \.date) { day in
                            HStack {
                                Text(day.date.formatted(.dateTime.weekday(.abbreviated).day().month()))
                                Spacer()
                                Text("\(day.scheduledBlocks.count) block(s)").foregroundStyle(.secondary)
                            }
                        }
                    }

                case .monthly:
                    let plan = planner.buildMonthlyPlan(containing: now, tasks: tasks, projects: projects, now: now, language: lang)
                    Section("Projects Progress") {
                        if plan.projectSummaries.isEmpty { Text("No active projects.").foregroundStyle(.secondary) }
                        ForEach(plan.projectSummaries) { proj in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(proj.name).font(DayNoteTypography.cardTitle)
                                    Spacer()
                                    Text(proj.progress.map { "\(Int($0 * 100))%" } ?? "No tasks")
                                        .font(DayNoteTypography.caption).foregroundStyle(.secondary)
                                }
                                if let p = proj.progress { ProgressView(value: p) }
                            }
                        }
                    }
                    Section("Upcoming Month Deadlines") {
                        if plan.upcomingDeadlines.isEmpty { Text("No deadlines this month.").foregroundStyle(.secondary) }
                        ForEach(plan.upcomingDeadlines) { t in
                            HStack {
                                Text(t.title)
                                Spacer()
                                Text(t.dueDate?.formatted(date: .abbreviated, time: .omitted) ?? "").foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Personal AI Planner")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
        }
    }
}

// MARK: - Productivity Reports with Swift Charts (Spec §18)

public struct ProductivityReportsSheet: View {
    @EnvironmentObject private var app: AppContainer
    @EnvironmentObject private var store: DayNoteStore
    @Environment(\.dismiss) private var dismiss

    @State private var period: ReportPeriod = .weekly
    enum ReportPeriod: String, CaseIterable { case daily = "Daily", weekly = "Weekly", monthly = "Monthly" }

    private let engine = ProductivityReportEngine()

    public var body: some View {
        let lang = store.fetchPreferences().defaultLanguage
        let tasks = store.fetchTasks().map(\.snapshot)
        let events = store.fetchCalendarReferences().map(\.snapshot) + app.calendarService.externalEvents
        let projects = store.projectSnapshots()
        let journals = store.fetchJournals().map(\.snapshot)
        let now = Date()

        NavigationStack {
            List {
                Picker("Report", selection: $period) {
                    ForEach(ReportPeriod.allCases, id: \.self) { p in Text(p.rawValue).tag(p) }
                }
                .pickerStyle(.segmented)

                switch period {
                case .daily:
                    let rep = engine.dailyReport(for: now, tasks: tasks, events: events, now: now, language: lang)
                    Section("Metrics") {
                        LabeledContent("Tasks Created", value: "\(rep.tasksCreated)")
                        LabeledContent("Tasks Completed", value: "\(rep.tasksCompleted)")
                        LabeledContent("Overdue Tasks", value: "\(rep.overdueTasks)")
                        LabeledContent("Events Attended", value: "\(rep.eventsAttended)")
                    }
                    Section("Insights") {
                        ForEach(rep.insights, id: \.self) { Text($0) }
                    }

                case .weekly:
                    let rep = engine.weeklyReport(containing: now, tasks: tasks, projects: projects, now: now, language: lang)
                    Section("Weekly Completion Chart") {
                        if rep.hasSufficientData {
                            let labels = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
                            Chart(0 ..< min(labels.count, rep.dailyCompletedCounts.count), id: \.self) { i in
                                BarMark(x: .value("Day", labels[i]), y: .value("Completed", rep.dailyCompletedCounts[i]))
                                    .foregroundStyle(Color.purple.gradient)
                            }
                            .frame(height: 170)
                        } else {
                            Text("No completed tasks recorded this week yet.").foregroundStyle(.secondary)
                        }
                        LabeledContent("Completed", value: "\(rep.tasksCompleted)")
                        LabeledContent("Completion Rate", value: rep.completionRate.map { "\(Int($0 * 100))%" } ?? "Insufficient Data")
                    }
                    Section("Recommended Actions") {
                        ForEach(rep.recommendedActions, id: \.self) { Text($0) }
                    }

                case .monthly:
                    let rep = engine.monthlyReport(containing: now, tasks: tasks, projects: projects, journals: journals, language: lang)
                    Section("Monthly Trend") {
                        if rep.hasSufficientData {
                            Chart(Array(rep.weeklyCompletedCounts.enumerated()), id: \.offset) { idx, count in
                                LineMark(x: .value("Week", "W\(idx + 1)"), y: .value("Completed", count))
                                    .foregroundStyle(Color.indigo)
                                PointMark(x: .value("Week", "W\(idx + 1)"), y: .value("Completed", count))
                                    .foregroundStyle(Color.purple)
                            }
                            .frame(height: 170)
                        } else {
                            Text("Insufficient monthly data to draw trends.").foregroundStyle(.secondary)
                        }
                        LabeledContent("Journal Days", value: "\(rep.journalDaysLogged)")
                        LabeledContent("Average Mood", value: rep.averageMood.map { String(format: "%.1f / 5", $0) } ?? "No Mood Data")
                    }
                    Section("Suggestions") {
                        ForEach(rep.improvementSuggestions, id: \.self) { Text($0) }
                    }
                }
            }
            .navigationTitle("Productivity Reports")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
        }
    }
}

public struct AddReminderSheet: View {
    @EnvironmentObject private var app: AppContainer
    @EnvironmentObject private var store: DayNoteStore
    @Environment(\.dismiss) private var dismiss

    @State private var title = ""
    @State private var bodyText = ""
    @State private var fireDate = Date().addingTimeInterval(3600)
    @State private var selectedOffsetMinutes = 0

    private let offsets = [0, 5, 15, 30, 60, 1440]

    public var body: some View {
        let lang = store.fetchPreferences().defaultLanguage
        NavigationStack {
            Form {
                TextField("Reminder title", text: $title)
                TextField("Details (optional)", text: $bodyText)
                DatePicker("Time", selection: $fireDate)
                Picker("Notify before", selection: $selectedOffsetMinutes) {
                    ForEach(offsets, id: \.self) { mins in
                        let opt: ReminderOffset = mins == 0 ? .atTime : .minutesBefore(mins)
                        Text(opt.title(lang)).tag(mins)
                    }
                }
            }
            .navigationTitle("New Reminder")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let effectiveFire = fireDate.addingTimeInterval(TimeInterval(-selectedOffsetMinutes * 60))
                        let rem = store.createReminder(title: title, body: bodyText, fireDate: effectiveFire, offsetMinutes: selectedOffsetMinutes)
                        Task { _ = await app.notificationService.scheduleSingleReminder(rem, language: lang) }
                        dismiss()
                    }
                    .disabled(title.trimmed.isEmpty)
                }
            }
        }
    }
}
