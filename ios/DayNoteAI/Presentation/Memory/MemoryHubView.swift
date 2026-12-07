import SwiftUI
import UniformTypeIdentifiers
import DayNoteCore

/// TAB 5 – MEMORY & PERSONAL KNOWLEDGE CENTER (spec §4, §6, §9, §14, §18, §22.4)
/// Contains: Personal Profile, Personal/Work/Project Memory Management (approve/edit/delete),
/// Smart Notes (rich markdown, checklists, folders, tags, pins, history, AI task extraction),
/// Daily Journal (Morning Planning + Evening Reflection + Mood + Gratitude),
/// Knowledge Library (PDF/DOCX/TXT/MD/Image import + extraction status + RAG Q&A with citations),
/// and Global Search across all personal archives.
public struct MemoryHubView: View {
    @EnvironmentObject private var app: AppContainer
    @EnvironmentObject private var store: DayNoteStore
    @Environment(\.colorScheme) private var scheme

    @State private var section: HubSection = .memories
    @State private var searchQuery: String = ""
    @State private var showAddMemorySheet = false
    @State private var showNewNoteSheet = false
    @State private var editingNote: NoteRecord? = nil
    @State private var showJournalSheet = false
    @State private var showProfileSheet = false
    @State private var showFileImporter = false
    @State private var importFeedback: String? = nil

    enum HubSection: String, CaseIterable {
        case memories = "Memory"
        case notes = "Notes"
        case knowledge = "Library"
        case journal = "Journal"
    }

    private let retriever = KnowledgeRetriever()

    public init() {}

    public var body: some View {
        let lang = store.fetchPreferences().defaultLanguage
        let id = lang == .indonesian
        let profile = store.fetchProfile()
        let memories = store.fetchMemories()
        let notes = store.fetchNotes()
        let docs = store.fetchDocuments()
        let journals = store.fetchJournals()
        let chunks = store.fetchKnowledgeChunks().map(\.snapshot)

        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    // Global Semantic/Keyword Search Results when searching
                    if !searchQuery.trimmed.isEmpty {
                        globalSearchResults(query: searchQuery, chunks: chunks, memories: memories, lang: lang)
                    } else {
                        // Personal Profile Header Card
                        DayNoteCard(padding: 14) {
                            HStack(spacing: 12) {
                                Circle()
                                    .fill(DayNoteTheme.aiGradient(scheme))
                                    .frame(width: 48, height: 48)
                                    .overlay(Image(systemName: "person.fill").foregroundStyle(.white))
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(profile.fullName.trimmed.isEmpty ? (id ? "Atur Profil Pribadi" : "Set Up Personal Profile") : profile.fullName)
                                        .font(DayNoteTypography.cardTitle)
                                    Text(profile.roleTitle.trimmed.isEmpty ? (id ? "Preferensi & jam kerja Anda" : "Your role, goals & work hours") : "\(profile.roleTitle) • \(profile.workStartHour):00–\(profile.workEndHour):00")
                                        .font(DayNoteTypography.caption)
                                        .foregroundStyle(DayNoteTheme.secondaryText(scheme))
                                }
                                Spacer()
                                Button(id ? "Edit" : "Edit") { showProfileSheet = true }
                                    .buttonStyle(.bordered)
                            }
                        }

                        Picker("Section", selection: $section) {
                            ForEach(HubSection.allCases, id: \.self) { s in Text(s.rawValue).tag(s) }
                        }
                        .pickerStyle(.segmented)

                        switch section {
                        case .memories:
                            memoryManagementSection(memories: memories, lang: lang)
                        case .notes:
                            smartNotesSection(notes: notes, lang: lang)
                        case .knowledge:
                            knowledgeLibrarySection(documents: docs, lang: lang)
                        case .journal:
                            journalListSection(journals: journals, lang: lang)
                        }
                    }
                }
                .padding()
            }
            .background(DayNoteTheme.background(scheme).ignoresSafeArea())
            .navigationTitle(id ? "Memory & Knowledge" : "Memory & Knowledge")
            .searchable(text: $searchQuery, prompt: id ? "Cari memori, catatan, dokumen..." : "Search memory, notes, documents...")
            .toolbar {
                ToolbarItemGroup(placement: .automatic) {
                    Button {
                        switch section {
                        case .memories: showAddMemorySheet = true
                        case .notes: showNewNoteSheet = true
                        case .knowledge: showFileImporter = true
                        case .journal: showJournalSheet = true
                        }
                    } label: {
                        Image(systemName: "plus")
                    }
                    Button { app.showSettings = true } label: { Image(systemName: "gearshape") }
                }
            }
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: [.pdf, .plainText, .image, .data],
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    if let first = urls.first {
                        Task {
                            let doc = await store.importDocument(from: first)
                            importFeedback = doc.processingStatus == .indexed
                                ? "Imported & indexed \"\(doc.title)\"."
                                : (doc.processingError ?? "Document imported with status: \(doc.processingStatus.rawValue).")
                        }
                    }
                case .failure(let error):
                    importFeedback = "Import failed: \(error.localizedDescription)"
                }
            }
            .sheet(isPresented: $showAddMemorySheet) { AddMemoryFactSheet() }
            .sheet(isPresented: $showNewNoteSheet) { SmartNoteEditorSheet(note: nil) }
            .sheet(item: $editingNote) { note in SmartNoteEditorSheet(note: note) }
            .sheet(isPresented: $showJournalSheet) { DailyJournalEditorSheet(date: Date()) }
            .sheet(isPresented: $showProfileSheet) { ProfileEditorSheet() }
            .sheet(isPresented: $app.showQuickNoteSheet) { SmartNoteEditorSheet(note: nil) }
        }
    }

    // MARK: - Sections

    @ViewBuilder
    private func globalSearchResults(query: String, chunks: [KnowledgeChunkSnapshot], memories: [MemoryFact], lang: AppLanguage) -> some View {
        let citations = retriever.search(query: query, in: chunks, limit: 8)
        let memHits = memories.filter { $0.content.localizedCaseInsensitiveContains(query) }

        DayNoteCard {
            VStack(alignment: .leading, spacing: 10) {
                Label("Global Knowledge Search", systemImage: "magnifyingglass")
                    .font(DayNoteTypography.cardTitle)
                if citations.isEmpty && memHits.isEmpty {
                    Text("No matching notes, documents, or memories found.").foregroundStyle(.secondary)
                }
                ForEach(memHits, id: \.id) { mem in
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Memory • \(mem.category.title(lang))").font(.caption2).foregroundStyle(.purple)
                        Text(mem.content).font(DayNoteTypography.subheadline)
                    }
                }
                ForEach(citations) { c in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(c.formattedAttribution(language: lang)).font(.caption2).foregroundStyle(DayNoteTheme.primary(scheme))
                        Text(c.excerpt).font(DayNoteTypography.subheadline)
                    }
                    .padding(.vertical, 3)
                }
            }
        }
    }

    @ViewBuilder
    private func memoryManagementSection(memories: [MemoryFact], lang: AppLanguage) -> some View {
        let id = lang == .indonesian
        let pending = memories.filter { $0.approvalStatus == .pending }
        let approved = memories.filter { $0.approvalStatus == .approved }

        if !pending.isEmpty {
            DayNoteCard {
                VStack(alignment: .leading, spacing: 10) {
                    Label(id ? "Menunggu Persetujuan Memori (\(pending.count))" : "Pending Memory Approval (\(pending.count))", systemImage: "hand.raised.fill")
                        .font(DayNoteTypography.cardTitle)
                        .foregroundStyle(DayNoteTheme.warningColor)
                    ForEach(pending, id: \.id) { mem in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(mem.content).font(DayNoteTypography.subheadline)
                            HStack {
                                Text("\(mem.category.title(lang)) • \(mem.sensitivity.rawValue) • \(mem.sourceKind.rawValue)")
                                    .font(.caption2).foregroundStyle(.secondary)
                                Spacer()
                                Button(id ? "Tolak" : "Delete", role: .destructive) { store.deleteMemoryPermanently(mem) }
                                    .font(.caption2).buttonStyle(.bordered)
                                Button(id ? "Setujui" : "Approve") { store.approveMemory(mem) }
                                    .font(.caption2).buttonStyle(.borderedProminent)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
        }

        DayNoteCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label(id ? "Memori Aktif (\(approved.count))" : "Approved Memories (\(approved.count))", systemImage: "brain")
                        .font(DayNoteTypography.cardTitle)
                    Spacer()
                    Button(id ? "+ Tambah" : "+ Add") { showAddMemorySheet = true }
                        .font(DayNoteTypography.caption)
                }
                if approved.isEmpty {
                    Text(id ? "Belum ada memori pribadi yang disimpan. AI tidak pernah menyimpan asumsi tanpa izin Anda." : "No approved memories yet. AI never stores assumptions without your consent.")
                        .font(DayNoteTypography.subheadline)
                        .foregroundStyle(DayNoteTheme.secondaryText(scheme))
                } else {
                    ForEach(approved, id: \.id) { mem in
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(mem.content).font(DayNoteTypography.subheadline)
                                Text("\(mem.category.title(lang)) • \(Int(mem.confidence * 100))% • \(mem.sensitivity.rawValue)")
                                    .font(.caption2).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button(role: .destructive) {
                                store.deleteMemoryPermanently(mem)
                                app.syncEngine.enqueue(entityType: "memory", entityID: mem.id, operation: "delete")
                            } label: {
                                Image(systemName: "trash").font(.caption)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func smartNotesSection(notes: [NoteRecord], lang: AppLanguage) -> some View {
        let id = lang == .indonesian
        let sorted = notes.sorted { a, b in
            if a.isPinned != b.isPinned { return a.isPinned }
            return a.updatedAt > b.updatedAt
        }
        DayNoteCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label(id ? "Smart Notes (\(notes.count))" : "Smart Notes (\(notes.count))", systemImage: "note.text")
                        .font(DayNoteTypography.cardTitle)
                    Spacer()
                    Button(id ? "+ Catatan" : "+ Note") { showNewNoteSheet = true }
                        .font(DayNoteTypography.caption)
                }
                if sorted.isEmpty {
                    Text(id ? "Buat catatan baru dan ubah langsung menjadi tugas otomatis." : "Create a note and extract tasks automatically.")
                        .font(DayNoteTypography.subheadline)
                        .foregroundStyle(DayNoteTheme.secondaryText(scheme))
                } else {
                    ForEach(sorted, id: \.id) { note in
                        Button { editingNote = note } label: {
                            HStack(alignment: .top) {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        if note.isPinned { Image(systemName: "pin.fill").font(.caption2).foregroundStyle(.orange) }
                                        Text(note.title).font(DayNoteTypography.cardTitle).foregroundStyle(DayNoteTheme.primaryText(scheme))
                                    }
                                    Text(note.bodyMarkdown)
                                        .font(DayNoteTypography.caption)
                                        .foregroundStyle(DayNoteTheme.secondaryText(scheme))
                                        .lineLimit(2)
                                    Text("\(note.folderName) • \(note.category.title(lang)) • \(note.updatedAt.formatted(date: .abbreviated, time: .shortened))")
                                        .font(.caption2).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 4)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func knowledgeLibrarySection(documents: [DocumentRecord], lang: AppLanguage) -> some View {
        let id = lang == .indonesian
        DayNoteCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label(id ? "Perpustakaan Dokumen (\(documents.count))" : "Knowledge Library (\(documents.count))", systemImage: "doc.on.doc.fill")
                        .font(DayNoteTypography.cardTitle)
                    Spacer()
                    Button(id ? "Impor File" : "Import File") { showFileImporter = true }
                        .buttonStyle(.borderedProminent)
                        .tint(DayNoteTheme.primary(scheme))
                }
                Text(id ? "Mendukung ekstraksi teks lokal: PDF, DOCX, TXT, Markdown, dan OCR Gambar." : "Supports controlled local extraction: PDF, DOCX, TXT, Markdown, and Image OCR.")
                    .font(.caption2).foregroundStyle(.secondary)

                if let feedback = importFeedback {
                    Text(feedback).font(DayNoteTypography.caption).foregroundStyle(DayNoteTheme.primary(scheme))
                }

                if documents.isEmpty {
                    Text(id ? "Belum ada dokumen diimpor." : "No documents imported yet.")
                        .font(DayNoteTypography.subheadline).foregroundStyle(.secondary)
                } else {
                    ForEach(documents, id: \.id) { doc in
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(doc.title).font(DayNoteTypography.cardTitle)
                                Text(".\(doc.fileExtension.uppercased()) • \(doc.processingStatus.rawValue.uppercased()) • \(doc.extractedText.count) chars")
                                    .font(.caption2).foregroundStyle(doc.processingStatus == .indexed ? DayNoteTheme.lowColor : DayNoteTheme.warningColor)
                                if let err = doc.processingError {
                                    Text(err).font(.caption2).foregroundStyle(DayNoteTheme.urgentColor)
                                }
                            }
                            Spacer()
                            Button(role: .destructive) { store.deleteDocument(doc) } label: { Image(systemName: "trash").font(.caption) }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func journalListSection(journals: [JournalEntry], lang: AppLanguage) -> some View {
        let id = lang == .indonesian
        DayNoteCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label(id ? "Jurnal Harian" : "Daily Journal", systemImage: "book.closed.fill")
                        .font(DayNoteTypography.cardTitle)
                    Spacer()
                    Button(id ? "Tulis Hari Ini" : "Write Today") { showJournalSheet = true }
                        .buttonStyle(.borderedProminent)
                        .tint(DayNoteTheme.primary(scheme))
                }
                if journals.isEmpty {
                    Text(id ? "Mulai Morning Planning atau Evening Reflection Anda." : "Start your Morning Planning or Evening Reflection.")
                        .font(DayNoteTypography.subheadline).foregroundStyle(.secondary)
                } else {
                    ForEach(journals, id: \.id) { entry in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(entry.date.formatted(date: .abbreviated, time: .omitted)).font(DayNoteTypography.cardTitle)
                                Spacer()
                                if let mood = entry.moodScore { Text("Mood: \(mood)/5").font(.caption2).foregroundStyle(.purple) }
                            }
                            if !entry.mainGoals.isEmpty { Text("Goals: \(entry.mainGoals)").font(DayNoteTypography.caption).lineLimit(2) }
                            if !entry.lessonsLearned.isEmpty { Text("Reflection: \(entry.lessonsLearned)").font(DayNoteTypography.caption).foregroundStyle(.secondary).lineLimit(2) }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
        }
    }
}

// MARK: - Editors & Sheets

public struct SmartNoteEditorSheet: View {
    @EnvironmentObject private var store: DayNoteStore
    @Environment(\.dismiss) private var dismiss

    public let note: NoteRecord?
    @State private var title: String
    @State private var bodyText: String
    @State private var category: KnowledgeCategory
    @State private var folder: String
    @State private var tagsText: String
    @State private var isPinned: Bool
    @State private var showExtractSheet = false
    @State private var aiSummaryText: String?

    public init(note: NoteRecord?) {
        self.note = note
        _title = State(initialValue: note?.title ?? "")
        _bodyText = State(initialValue: note?.bodyMarkdown ?? "")
        _category = State(initialValue: note?.category ?? .personal)
        _folder = State(initialValue: note?.folderName ?? "General")
        _tagsText = State(initialValue: note?.tagsCSV ?? "")
        _isPinned = State(initialValue: note?.isPinned ?? false)
        _aiSummaryText = State(initialValue: note?.aiSummary)
    }

    public var body: some View {
        let lang = store.fetchPreferences().defaultLanguage
        let id = lang == .indonesian

        NavigationStack {
            Form {
                Section("Note") {
                    TextField(id ? "Judul catatan" : "Note title", text: $title)
                    TextEditor(text: $bodyText)
                        .frame(minHeight: 170)
                    Toggle(id ? "Sematkan Catatan" : "Pin Note", isOn: $isPinned)
                }

                Section("Organization") {
                    Picker("Category", selection: $category) {
                        ForEach(KnowledgeCategory.allCases, id: \.self) { c in Text(c.title(lang)).tag(c) }
                    }
                    TextField("Folder", text: $folder)
                    TextField("Tags (comma separated)", text: $tagsText)
                }

                Section("AI Smart Actions") {
                    Button {
                        showExtractSheet = true
                    } label: {
                        Label(id ? "Ekstrak Tugas Otomatis dari Catatan" : "Extract Tasks Automatically", systemImage: "wand.and.stars")
                    }
                    .disabled(bodyText.trimmed.isEmpty)

                    Button {
                        let sentences = bodyText.components(separatedBy: CharacterSet(charactersIn: ".\n")).map(\.trimmed).filter { !$0.isEmpty }
                        aiSummaryText = sentences.prefix(2).joined(separator: ". ")
                    } label: {
                        Label(id ? "Buat Ringkasan Lokal" : "Generate Local Summary", systemImage: "text.quote")
                    }
                    .disabled(bodyText.trimmed.isEmpty)

                    if let sum = aiSummaryText, !sum.isEmpty {
                        Text(sum).font(DayNoteTypography.caption).foregroundStyle(.secondary)
                    }
                }

                if let note {
                    let history = store.decodeNoteHistory(note)
                    if !history.isEmpty {
                        Section("Note History (\(history.count))") {
                            ForEach(history.prefix(5)) { rev in
                                VStack(alignment: .leading) {
                                    Text(rev.savedAt.formatted(date: .abbreviated, time: .shortened)).font(.caption2).foregroundStyle(.secondary)
                                    Text(rev.bodyPreview).font(DayNoteTypography.caption).lineLimit(2)
                                }
                            }
                        }
                    }
                    Section {
                        Button("Delete Note", role: .destructive) {
                            store.deleteNote(note)
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle(note == nil ? (id ? "Catatan Baru" : "New Note") : (id ? "Edit Catatan" : "Edit Note"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let tags = tagsText.split(separator: ",").map { String($0).trimmed }.filter { !$0.isEmpty }
                        if let existing = note {
                            existing.isPinned = isPinned
                            existing.aiSummary = aiSummaryText
                            store.updateNote(existing, title: title, body: bodyText, category: category, folder: folder, tags: tags)
                        } else {
                            let created = store.createNote(title: title, body: bodyText, category: category, folder: folder, tags: tags)
                            created.isPinned = isPinned
                            created.aiSummary = aiSummaryText
                            store.save()
                        }
                        dismiss()
                    }
                    .disabled(title.trimmed.isEmpty && bodyText.trimmed.isEmpty)
                }
            }
            .sheet(isPresented: $showExtractSheet) {
                AutomaticTaskExtractionSheet(initialText: bodyText, sourceNoteID: note?.id)
            }
        }
    }
}

public struct DailyJournalEditorSheet: View {
    @EnvironmentObject private var store: DayNoteStore
    @Environment(\.dismiss) private var dismiss

    public let date: Date
    @State private var entry: JournalEntry? = nil
    @State private var mainGoals = ""
    @State private var todayPriorities = ""
    @State private var importantActivities = ""
    @State private var expectedAchievements = ""
    @State private var completedActivities = ""
    @State private var unfinishedTasks = ""
    @State private var challenges = ""
    @State private var lessonsLearned = ""
    @State private var tomorrowPriorities = ""
    @State private var gratitudeText = ""
    @State private var moodScore: Int = 4
    @State private var trackMood = false

    public init(date: Date) { self.date = date }

    public var body: some View {
        NavigationStack {
            Form {
                Section("Morning Planning") {
                    TextField("Main Goals", text: $mainGoals, axis: .vertical)
                    TextField("Today's Priorities", text: $todayPriorities, axis: .vertical)
                    TextField("Important Activities", text: $importantActivities, axis: .vertical)
                    TextField("Expected Achievements", text: $expectedAchievements, axis: .vertical)
                }
                Section("Evening Reflection") {
                    TextField("Completed Activities", text: $completedActivities, axis: .vertical)
                    TextField("Unfinished Tasks", text: $unfinishedTasks, axis: .vertical)
                    TextField("Challenges", text: $challenges, axis: .vertical)
                    TextField("Lessons Learned", text: $lessonsLearned, axis: .vertical)
                    TextField("Tomorrow's Priorities", text: $tomorrowPriorities, axis: .vertical)
                }
                Section("Optional Wellbeing") {
                    Toggle("Track Mood", isOn: $trackMood)
                    if trackMood {
                        Stepper("Mood Score: \(moodScore) / 5", value: $moodScore, in: 1 ... 5)
                    }
                    TextField("Gratitude Journal (optional)", text: $gratitudeText, axis: .vertical)
                }
            }
            .navigationTitle("Daily Journal")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let target = entry ?? store.journalForDay(date)
                        target.mainGoals = mainGoals
                        target.todayPriorities = todayPriorities
                        target.importantActivities = importantActivities
                        target.expectedAchievements = expectedAchievements
                        target.completedActivities = completedActivities
                        target.unfinishedTasks = unfinishedTasks
                        target.challenges = challenges
                        target.lessonsLearned = lessonsLearned
                        target.tomorrowPriorities = tomorrowPriorities
                        target.gratitudeText = gratitudeText
                        target.moodScore = trackMood ? moodScore : nil
                        store.saveJournal(target)
                        dismiss()
                    }
                }
            }
            .onAppear {
                let loaded = store.journalForDay(date)
                entry = loaded
                mainGoals = loaded.mainGoals
                todayPriorities = loaded.todayPriorities
                importantActivities = loaded.importantActivities
                expectedAchievements = loaded.expectedAchievements
                completedActivities = loaded.completedActivities
                unfinishedTasks = loaded.unfinishedTasks
                challenges = loaded.challenges
                lessonsLearned = loaded.lessonsLearned
                tomorrowPriorities = loaded.tomorrowPriorities
                gratitudeText = loaded.gratitudeText
                if let m = loaded.moodScore { trackMood = true; moodScore = m }
            }
        }
    }
}

public struct AddMemoryFactSheet: View {
    @EnvironmentObject private var store: DayNoteStore
    @Environment(\.dismiss) private var dismiss

    @State private var content = ""
    @State private var category: MemoryCategory = .preference
    @State private var hasExpiry = false
    @State private var expiresAt = Date().addingTimeInterval(30 * 86_400)

    public var body: some View {
        let lang = store.fetchPreferences().defaultLanguage
        NavigationStack {
            Form {
                TextField("Information to remember", text: $content, axis: .vertical)
                Picker("Category", selection: $category) {
                    ForEach(MemoryCategory.allCases, id: \.self) { c in Text(c.title(lang)).tag(c) }
                }
                Toggle("Set Expiry Date", isOn: $hasExpiry)
                if hasExpiry { DatePicker("Expires", selection: $expiresAt, displayedComponents: [.date]) }
            }
            .navigationTitle("Add Personal Memory")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        _ = store.saveMemory(
                            content: content,
                            category: category,
                            sourceKind: .userManualEntry,
                            sourceTitle: "Manual Entry",
                            explicitApproval: .approved,
                            expiresAt: hasExpiry ? expiresAt : nil
                        )
                        dismiss()
                    }
                    .disabled(content.trimmed.isEmpty)
                }
            }
        }
    }
}

public struct ProfileEditorSheet: View {
    @EnvironmentObject private var store: DayNoteStore
    @Environment(\.dismiss) private var dismiss

    @State private var fullName = ""
    @State private var roleTitle = ""
    @State private var organization = ""
    @State private var workStart = 9
    @State private var workEnd = 17
    @State private var breakStart = 12

    public var body: some View {
        NavigationStack {
            Form {
                Section("Identity") {
                    TextField("Full Name", text: $fullName)
                    TextField("Role / Profession", text: $roleTitle)
                    TextField("Organization", text: $organization)
                }
                Section("Work Hours & Break") {
                    Stepper("Work Start: \(workStart):00", value: $workStart, in: 5 ... 12)
                    Stepper("Work End: \(workEnd):00", value: $workEnd, in: 13 ... 22)
                    Stepper("Rest/Lunch Break: \(breakStart):00", value: $breakStart, in: 11 ... 15)
                }
            }
            .navigationTitle("Personal Profile")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let p = store.fetchProfile()
                        p.fullName = fullName.trimmed
                        p.roleTitle = roleTitle.trimmed
                        p.organization = organization.trimmed
                        p.workStartHour = workStart
                        p.workEndHour = max(workStart + 1, workEnd)
                        p.breakStartHour = breakStart
                        p.updatedAt = Date()
                        store.currentUser.displayName = p.fullName
                        store.save()
                        dismiss()
                    }
                }
            }
            .onAppear {
                let p = store.fetchProfile()
                fullName = p.fullName
                roleTitle = p.roleTitle
                organization = p.organization
                workStart = p.workStartHour
                workEnd = p.workEndHour
                breakStart = p.breakStartHour
            }
        }
    }
}
