import SwiftUI
import DayNoteCore

/// TAB 3 – TASKS (spec §4, §9.1, §10, §22.3)
/// Supports all 7 views (Today, Tomorrow, Upcoming, This Week, All, Overdue, Completed),
/// Projects + progress, Subtasks, Recurring Tasks, Dependencies, Automatic To-Do Extraction,
/// Drag & Drop reordering, and AI prioritization recommendations.
public struct TasksView: View {
    @EnvironmentObject private var app: AppContainer
    @EnvironmentObject private var store: DayNoteStore
    @Environment(\.colorScheme) private var scheme

    @State private var selectedFilter: TaskListFilter = .today
    @State private var selectedProjectID: UUID? = nil
    @State private var quickTitle: String = ""
    @State private var showAddTaskSheet = false
    @State private var showAddProjectSheet = false
    @State private var showExtractSheet = false
    @State private var selectedTaskForDetail: TaskItem? = nil

    private let prioritizer = TaskPrioritizer()

    public init() {}

    public var body: some View {
        let prefs = store.fetchPreferences()
        let lang = prefs.defaultLanguage
        let id = lang == .indonesian
        let allTasks = store.fetchTasks()
        let projects = store.projectSnapshots()
        let filteredIDs = Set(prioritizer.filter(allTasks.map(\.snapshot), by: selectedFilter, now: Date(), calendar: Calendar.current).map(\.id))
        let visibleTasks = allTasks.filter { t in
            filteredIDs.contains(t.id) && (selectedProjectID == nil || t.projectID == selectedProjectID)
        }

        NavigationStack {
            VStack(spacing: 0) {
                // Smart Filter Bar (all 7 spec views)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(TaskListFilter.allCases, id: \.self) { filter in
                            Button {
                                selectedFilter = filter
                            } label: {
                                Text(filter.title(lang))
                                    .font(DayNoteTypography.caption)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .background(selectedFilter == filter ? DayNoteTheme.primary(scheme) : DayNoteTheme.surface(scheme), in: Capsule())
                                    .foregroundStyle(selectedFilter == filter ? Color.white : DayNoteTheme.primaryText(scheme))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 8)
                }

                // Projects Strip
                if !projects.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            Button { selectedProjectID = nil } label: {
                                Text(id ? "Semua Proyek" : "All Projects")
                                    .font(.caption2)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(selectedProjectID == nil ? DayNoteTheme.secondary(scheme) : DayNoteTheme.elevatedSurface(scheme), in: Capsule())
                                    .foregroundStyle(selectedProjectID == nil ? .white : DayNoteTheme.primaryText(scheme))
                            }
                            .buttonStyle(.plain)

                            ForEach(projects) { proj in
                                Button {
                                    selectedProjectID = (selectedProjectID == proj.id) ? nil : proj.id
                                } label: {
                                    HStack(spacing: 6) {
                                        Text(proj.name).font(.caption2).bold()
                                        if let p = proj.progress {
                                            Text("\(Int(p * 100))%").font(.caption2)
                                        }
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(selectedProjectID == proj.id ? DayNoteTheme.secondary(scheme) : DayNoteTheme.elevatedSurface(scheme), in: Capsule())
                                    .foregroundStyle(selectedProjectID == proj.id ? .white : DayNoteTheme.primaryText(scheme))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal)
                        .padding(.bottom, 6)
                    }
                }

                // Quick Add Bar
                HStack(spacing: 8) {
                    TextField(id ? "Tambah cepat (contoh: Kirim laporan besok pukul 09.00)..." : "Quick add (e.g. Send report tomorrow at 9 AM)...", text: $quickTitle)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { quickAddTask() }
                    Button { quickAddTask() } label: {
                        Image(systemName: "plus.circle.fill")
                            .font(.title2)
                            .foregroundStyle(DayNoteTheme.primary(scheme))
                    }
                    .disabled(quickTitle.trimmed.isEmpty)
                }
                .padding(.horizontal)
                .padding(.bottom, 8)

                // Task List with Drag & Drop reordering
                List {
                    if visibleTasks.isEmpty {
                        Text(id ? "Belum ada tugas pada tampilan ini." : "No tasks in this view.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(visibleTasks, id: \.id) { task in
                            TaskRowView(task: task, language: lang) {
                                store.toggleTaskCompletion(task)
                                DayNoteHaptics.success(enabled: prefs.hapticsEnabled)
                            } onOpen: {
                                selectedTaskForDetail = task
                            }
                        }
                        .onMove { from, to in
                            var reordered = visibleTasks
                            reordered.move(fromOffsets: from, toOffset: to)
                            for (index, item) in reordered.enumerated() { item.sortOrder = index }
                            store.save()
                        }
                        .onDelete { offsets in
                            for idx in offsets { store.deleteTask(visibleTasks[idx]) }
                        }
                    }
                }
                .listStyle(.plain)
            }
            .background(DayNoteTheme.background(scheme).ignoresSafeArea())
            .navigationTitle(id ? "Tasks & Projects" : "Tasks & Projects")
            .toolbar {
                ToolbarItemGroup(placement: .automatic) {
                    Button { showExtractSheet = true } label: {
                        Image(systemName: "wand.and.stars")
                    }
                    .accessibilityLabel(id ? "Ekstrak Tugas Otomatis" : "Automatic Task Extraction")

                    Button { showAddProjectSheet = true } label: {
                        Image(systemName: "folder.badge.plus")
                    }
                    .accessibilityLabel(id ? "Proyek Baru" : "New Project")

                    Button { showAddTaskSheet = true } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel(id ? "Tambah Tugas" : "New Task")
                }
            }
            .sheet(isPresented: $showAddTaskSheet) { AddTaskSheet() }
            .sheet(isPresented: $showAddProjectSheet) { AddProjectSheet() }
            .sheet(isPresented: $showExtractSheet) { AutomaticTaskExtractionSheet(initialText: "") }
            .sheet(item: $selectedTaskForDetail) { task in TaskDetailSheet(task: task) }
        }
    }

    /// Parses natural-language date/priority directly when quick-adding, without setting a firm deadline if vague.
    private func quickAddTask() {
        let raw = quickTitle.trimmed
        guard !raw.isEmpty else { return }
        let extractor = TaskExtractor(calendar: Calendar.current, now: Date())
        let extracted = extractor.extractActionable(from: raw)
        if let first = extracted.first {
            _ = store.createTask(
                title: first.title,
                priority: first.priorityHint ?? .medium,
                dueDate: first.firmDate,
                hasDueTime: first.hasTime,
                projectID: selectedProjectID
            )
        } else {
            _ = store.createTask(title: raw, projectID: selectedProjectID)
        }
        quickTitle = ""
    }
}

public struct TaskRowView: View {
    public let task: TaskItem
    public let language: AppLanguage
    public let onToggle: () -> Void
    public let onOpen: () -> Void

    @Environment(\.colorScheme) private var scheme

    public var body: some View {
        let subtasks = task.subtasks ?? []
        let doneSubs = subtasks.filter(\.isCompleted).count

        HStack(alignment: .top, spacing: 12) {
            Button(action: onToggle) {
                Image(systemName: task.status == .completed ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(task.status == .completed ? DayNoteTheme.lowColor : DayNoteTheme.primary(scheme))
            }
            .buttonStyle(.plain)

            Button(action: onOpen) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(task.title)
                            .font(DayNoteTypography.cardTitle)
                            .strikethrough(task.status == .completed)
                            .foregroundStyle(task.status == .completed ? DayNoteTheme.secondaryText(scheme) : DayNoteTheme.primaryText(scheme))
                        Spacer()
                        PriorityPill(priority: task.priority, language: language)
                    }
                    HStack(spacing: 10) {
                        if let due = task.dueDate {
                            let overdue = task.snapshot.effectiveStatus(now: Date(), calendar: Calendar.current) == .overdue
                            Label(due.formatted(date: .abbreviated, time: task.hasDueTime ? .shortened : .omitted), systemImage: "calendar")
                                .font(.caption2)
                                .foregroundStyle(overdue ? DayNoteTheme.urgentColor : DayNoteTheme.secondaryText(scheme))
                        }
                        if !subtasks.isEmpty {
                            Label("\(doneSubs)/\(subtasks.count)", systemImage: "checklist")
                                .font(.caption2)
                                .foregroundStyle(DayNoteTheme.secondaryText(scheme))
                        }
                        if task.recurrenceRule != nil {
                            Image(systemName: "repeat")
                                .font(.caption2)
                                .foregroundStyle(DayNoteTheme.secondary(scheme))
                        }
                        if !task.dependencyIDs.isEmpty {
                            Image(systemName: "link")
                                .font(.caption2)
                                .foregroundStyle(DayNoteTheme.warningColor)
                        }
                    }
                }
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 4)
    }
}

public struct AddTaskSheet: View {
    @EnvironmentObject private var store: DayNoteStore
    @Environment(\.dismiss) private var dismiss

    @State private var title = ""
    @State private var details = ""
    @State private var category = "Work"
    @State private var priority: TaskPriority = .medium
    @State private var hasDueDate = false
    @State private var dueDate = Date()
    @State private var hasDueTime = false
    @State private var estimatedMinutes = 45
    @State private var selectedProjectID: UUID? = nil
    @State private var recurrenceFreq: RecurrenceRule.Frequency? = nil

    public var body: some View {
        let lang = store.fetchPreferences().defaultLanguage
        let projects = store.fetchProjects()

        NavigationStack {
            Form {
                Section("Task") {
                    TextField("Title", text: $title)
                    TextField("Description", text: $details, axis: .vertical)
                    TextField("Category", text: $category)
                    Picker("Priority", selection: $priority) {
                        ForEach(TaskPriority.allCases, id: \.self) { p in Text(p.title(lang)).tag(p) }
                    }
                }
                Section("Schedule") {
                    Toggle("Set Due Date", isOn: $hasDueDate)
                    if hasDueDate {
                        DatePicker("Due", selection: $dueDate, displayedComponents: hasDueTime ? [.date, .hourAndMinute] : [.date])
                        Toggle("Specific Time", isOn: $hasDueTime)
                    }
                    Stepper("Estimate: \(estimatedMinutes) min", value: $estimatedMinutes, in: 15 ... 240, step: 15)
                    Picker("Recurrence", selection: $recurrenceFreq) {
                        Text("None").tag(Optional<RecurrenceRule.Frequency>.none)
                        ForEach(RecurrenceRule.Frequency.allCases, id: \.self) { f in
                            Text(RecurrenceRule(frequency: f).title(lang)).tag(Optional(f))
                        }
                    }
                }
                Section("Project") {
                    Picker("Project", selection: $selectedProjectID) {
                        Text("No Project").tag(Optional<UUID>.none)
                        ForEach(projects, id: \.id) { p in Text(p.name).tag(Optional(p.id)) }
                    }
                }
            }
            .navigationTitle("New Task")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        _ = store.createTask(
                            title: title,
                            details: details,
                            category: category,
                            priority: priority,
                            dueDate: hasDueDate ? dueDate : nil,
                            hasDueTime: hasDueTime,
                            estimatedMinutes: estimatedMinutes,
                            projectID: selectedProjectID,
                            recurrence: recurrenceFreq.map { RecurrenceRule(frequency: $0) }
                        )
                        dismiss()
                    }
                    .disabled(title.trimmed.isEmpty)
                }
            }
        }
    }
}

public struct TaskDetailSheet: View {
    @EnvironmentObject private var store: DayNoteStore
    @Environment(\.dismiss) private var dismiss
    public let task: TaskItem

    @State private var newSubtaskTitle = ""
    @State private var title: String
    @State private var details: String
    @State private var priority: TaskPriority
    @State private var status: TaskStatus

    public init(task: TaskItem) {
        self.task = task
        _title = State(initialValue: task.title)
        _details = State(initialValue: task.details)
        _priority = State(initialValue: task.priority)
        _status = State(initialValue: task.status)
    }

    public var body: some View {
        let lang = store.fetchPreferences().defaultLanguage
        let subtasks = (task.subtasks ?? []).sorted { $0.sortOrder < $1.sortOrder }

        NavigationStack {
            Form {
                Section("Details") {
                    TextField("Title", text: $title)
                    TextField("Notes", text: $details, axis: .vertical)
                    Picker("Priority", selection: $priority) {
                        ForEach(TaskPriority.allCases, id: \.self) { p in Text(p.title(lang)).tag(p) }
                    }
                    Picker("Status", selection: $status) {
                        ForEach(TaskStatus.allCases, id: \.self) { s in Text(s.title(lang)).tag(s) }
                    }
                }
                Section("Subtasks") {
                    ForEach(subtasks, id: \.id) { sub in
                        HStack {
                            Button {
                                sub.isCompleted.toggle()
                                store.save()
                            } label: {
                                Image(systemName: sub.isCompleted ? "checkmark.square.fill" : "square")
                            }
                            .buttonStyle(.plain)
                            Text(sub.title).strikethrough(sub.isCompleted)
                        }
                    }
                    HStack {
                        TextField("Add subtask...", text: $newSubtaskTitle)
                        Button("Add") {
                            guard !newSubtaskTitle.trimmed.isEmpty else { return }
                            store.addSubtask(to: task, title: newSubtaskTitle)
                            newSubtaskTitle = ""
                        }
                    }
                }
            }
            .navigationTitle("Task Details")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        task.title = title.trimmed
                        task.details = details
                        task.priority = priority
                        task.status = status
                        store.save()
                        dismiss()
                    }
                }
            }
        }
    }
}

public struct AddProjectSheet: View {
    @EnvironmentObject private var store: DayNoteStore
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var objective = ""
    @State private var details = ""
    @State private var hasDeadline = false
    @State private var deadline = Date().addingTimeInterval(14 * 86_400)

    public var body: some View {
        NavigationStack {
            Form {
                TextField("Project Name", text: $name)
                TextField("Objective", text: $objective)
                TextField("Description", text: $details, axis: .vertical)
                Toggle("Project Deadline", isOn: $hasDeadline)
                if hasDeadline {
                    DatePicker("Deadline", selection: $deadline, displayedComponents: [.date])
                }
            }
            .navigationTitle("New Project")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") {
                        _ = store.createProject(name: name, objective: objective, details: details, deadline: hasDeadline ? deadline : nil)
                        dismiss()
                    }
                    .disabled(name.trimmed.isEmpty)
                }
            }
        }
    }
}

/// Automatic Task Extraction confirmation UI (spec §9.1).
public struct AutomaticTaskExtractionSheet: View {
    @EnvironmentObject private var store: DayNoteStore
    @Environment(\.dismiss) private var dismiss

    @State private var inputText: String
    @State private var extracted: [ExtractedItem] = []
    @State private var selectedIDs: Set<UUID> = []
    public var sourceNoteID: UUID?

    public init(initialText: String, sourceNoteID: UUID? = nil) {
        _inputText = State(initialValue: initialText)
        self.sourceNoteID = sourceNoteID
    }

    public var body: some View {
        let lang = store.fetchPreferences().defaultLanguage
        let id = lang == .indonesian

        NavigationStack {
            Form {
                Section(id ? "Teks Catatan" : "Source Note Text") {
                    TextEditor(text: $inputText)
                        .frame(minHeight: 100)
                    Button(id ? "Analisis & Ekstrak Pekerjaan" : "Analyze & Extract Tasks") {
                        let extractor = TaskExtractor(calendar: Calendar.current, now: Date())
                        extracted = extractor.extract(from: inputText)
                        selectedIDs = Set(extracted.filter(\.isActionable).map(\.id))
                    }
                    .disabled(inputText.trimmed.isEmpty)
                }

                if !extracted.isEmpty {
                    Section(id ? "Hasil Klasifikasi (Konfirmasi sebelum disimpan)" : "Classified Items (Confirm before saving)") {
                        ForEach(extracted) { item in
                            HStack(alignment: .top, spacing: 10) {
                                Button {
                                    if selectedIDs.contains(item.id) { selectedIDs.remove(item.id) } else { selectedIDs.insert(item.id) }
                                } label: {
                                    Image(systemName: selectedIDs.contains(item.id) ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(selectedIDs.contains(item.id) ? Color.purple : Color.secondary)
                                }
                                .buttonStyle(.plain)

                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.title).font(DayNoteTypography.cardTitle)
                                    HStack(spacing: 8) {
                                        Text(item.kind.rawValue.uppercased()).font(.caption2).foregroundStyle(.purple)
                                        if let firm = item.firmDate {
                                            Text(firm.formatted(date: .abbreviated, time: item.hasTime ? .shortened : .omitted))
                                                .font(.caption2).foregroundStyle(.secondary)
                                        } else if item.requiresDateConfirmation {
                                            Text(id ? "Tanggal perkiraan — tidak ditetapkan otomatis" : "Approximate date — not auto-assigned")
                                                .font(.caption2).foregroundStyle(DayNoteTheme.warningColor)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle(id ? "Ekstraksi Tugas AI" : "AI Task Extraction")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(id ? "Batal" : "Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(id ? "Buat \(selectedIDs.count) Tugas" : "Create \(selectedIDs.count) Task(s)") {
                        for item in extracted where selectedIDs.contains(item.id) {
                            _ = store.createTask(
                                title: item.title,
                                priority: item.priorityHint ?? .medium,
                                dueDate: item.firmDate,
                                hasDueTime: item.hasTime,
                                sourceNoteID: sourceNoteID
                            )
                        }
                        dismiss()
                    }
                    .disabled(selectedIDs.isEmpty)
                }
            }
            .onAppear {
                if !inputText.trimmed.isEmpty {
                    let extractor = TaskExtractor(calendar: Calendar.current, now: Date())
                    extracted = extractor.extract(from: inputText)
                    selectedIDs = Set(extracted.filter(\.isActionable).map(\.id))
                }
            }
        }
    }
}
