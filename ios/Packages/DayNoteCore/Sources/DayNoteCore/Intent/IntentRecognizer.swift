import Foundation

public enum AssistantIntentKind: String, Codable, CaseIterable, Sendable {
    case createTask, createNote, createReminder, createEvent, completeTask
    case listTasks, showSchedule, planDay, planWeek, planMonth
    case summarizeDay, summarizeWeek, summarizeMonth, summarizeDocument
    case searchNotes, searchKnowledge, recallMemory, remember, forget
    case createJournal, createProject, draftWriting, prioritize, prepareMeeting
    case changeLanguage, changePersonality
    case greeting, thanks, help, generalQuestion

    /// Intents that only read data.
    public var isReadOnly: Bool {
        switch self {
        case .listTasks, .showSchedule, .summarizeDay, .summarizeWeek, .summarizeMonth, .searchNotes,
             .searchKnowledge, .recallMemory, .prioritize, .greeting, .thanks, .help, .generalQuestion, .prepareMeeting:
            true
        default:
            false
        }
    }
}

public enum WritingKind: String, Codable, CaseIterable, Sendable {
    case email, report, meetingMinutes, executiveSummary, academic, proofread, translation, general

    public func title(_ lang: AppLanguage) -> String {
        switch (self, lang) {
        case (.email, .indonesian): "Email"
        case (.report, .indonesian): "Laporan"
        case (.meetingMinutes, .indonesian): "Notulen Rapat"
        case (.executiveSummary, .indonesian): "Ringkasan Eksekutif"
        case (.academic, .indonesian): "Tulisan Akademik"
        case (.proofread, .indonesian): "Perbaikan Tata Bahasa"
        case (.translation, .indonesian): "Terjemahan"
        case (.general, .indonesian): "Draf Umum"
        case (.email, .english): "Email"
        case (.report, .english): "Report"
        case (.meetingMinutes, .english): "Meeting Minutes"
        case (.executiveSummary, .english): "Executive Summary"
        case (.academic, .english): "Academic Writing"
        case (.proofread, .english): "Grammar & Style"
        case (.translation, .english): "Translation"
        case (.general, .english): "General Draft"
        }
    }
}

public struct IntentSlots: Sendable, Equatable {
    public var title: String?
    public var body: String?
    public var query: String?
    public var date: DateExpression?
    public var taskFilter: TaskListFilter?
    public var language: AppLanguage?
    public var personality: PersonalityMode?
    public var writingKind: WritingKind?
    public var priority: TaskPriority?

    public init() {}
}

public struct RecognizedIntent: Sendable, Equatable {
    public var kind: AssistantIntentKind
    public var confidence: Double
    public var slots: IntentSlots
    /// Set when required information is missing; the assistant must ask instead of guessing.
    public var clarificationNeeded: ClarificationReason?

    public enum ClarificationReason: String, Sendable, Equatable {
        case missingTitle, missingDate, ambiguousDate, missingTarget, missingContent
    }
}

/// Rule-based, bilingual intent recogniser. Used as the deterministic on-device path when no
/// language model is available, and as a routing hint for the orchestrator.
public struct IntentRecognizer: Sendable {
    public let calendar: Calendar
    public let now: Date

    public init(calendar: Calendar = .current, now: Date = Date()) {
        self.calendar = calendar
        self.now = now
    }

    struct Rule {
        let kind: AssistantIntentKind
        let patterns: [String]
        let confidence: Double
    }

    // Order matters: more specific rules first.
    static let rules: [Rule] = [
        Rule(kind: .forget, patterns: [#"^(tolong\s+)?(lupakan|hapus (dari )?memori|hapus ingatan)\b"#, #"^(please\s+)?forget\b"#], confidence: 0.9),
        Rule(kind: .remember, patterns: [#"^(tolong\s+)?(ingat(lah)?|ingat ya)\s+(bahwa|kalau)\b"#, #"^(tolong\s+)?simpan (ke|di|dalam) memori\b"#, #"^(please\s+)?remember (that|this)\b"#, #"^remember:"#, #"^(tolong\s+)?ingat:"#], confidence: 0.92),
        Rule(kind: .changePersonality, patterns: [#"\b(mode|gaya)\s+(adaptif|profesional|ramah|strategis|akademik|ringkas|formal|santai)\b"#, #"\b(professional|friendly|strategic|academic|concise|adaptive)\s+mode\b"#, #"\b(lebih ringkas|be more concise|be concise|lebih santai|lebih formal|more formal|more casual)\b"#], confidence: 0.85),
        Rule(kind: .completeTask, patterns: [#"\btandai\b.*\b(selesai|beres|done)\b"#, #"\bmark\b.*\b(as )?(done|complete|completed|finished)\b"#, #"^(saya|aku) sudah (menyelesaikan|selesai|beres)\b"#, #"^i (have )?(finished|completed|done)\b"#, #"^(complete|selesaikan) (task|tugas)\b"#], confidence: 0.85),
        Rule(kind: .createReminder, patterns: [#"\b(ingatkan|ingetin) (saya|aku|gue)\b"#, #"\bremind me\b"#, #"\b(buat|buatkan|pasang|set|setel|atur) (sebuah )?(pengingat|reminder|alarm)\b"#, #"^(pengingat|reminder)\b"#], confidence: 0.9),
        Rule(kind: .prepareMeeting, patterns: [#"\b(siapkan|siapin|persiapkan)\b.*\b(bawa|rapat|meeting)\b"#, #"\b(prepare|get ready)\b.*\b(meeting|bring)\b"#, #"\bwhat (should|do) i (need to )?bring\b"#], confidence: 0.8),
        Rule(kind: .summarizeDocument, patterns: [#"\b(ringkas|rangkum|ringkaskan|rangkumkan|summarize|summarise)\b.*\b(dokumen|document|pdf|file|artikel|article|jurnal paper|paper)\b"#], confidence: 0.85),
        Rule(kind: .draftWriting, patterns: [#"\b(buat|buatkan|tulis|tuliskan|susun|susunkan|draft|draf|write|compose)\b.*\b(email|surel|surat|letter)\b"#, #"\b(notulen|notula|meeting minutes|minutes of meeting)\b"#, #"\b(executive summary|ringkasan eksekutif)\b"#, #"\b(perbaiki|koreksi|proofread|improve|perbaikan)\b.*\b(tulisan|kalimat|paragraf|grammar|tata bahasa|text|writing)\b"#, #"\b(terjemahkan|translate)\b"#, #"\b(buatkan|susun|tulis|write|draft)\b.*\b(laporan|report|artikel|essay|esai|abstrak|abstract|proposal)\b"#], confidence: 0.82),
        Rule(kind: .createProject, patterns: [#"\b(buat|buatkan|tambah|tambahkan|bikin)\s+proyek\b"#, #"\bproyek baru\b"#, #"\b(create|add|start)\s+(a\s+|new\s+)*project\b"#, #"\bnew project\b"#], confidence: 0.85),
        Rule(kind: .createJournal, patterns: [#"\b(buat|tulis|isi|mulai)\s+(jurnal|refleksi|diary|catatan harian)\b"#, #"\b(write|start|create)\s+(a\s+|my\s+)?(journal|reflection|diary)\b"#, #"^(jurnal|journal|refleksi)\b"#], confidence: 0.85),
        Rule(kind: .createEvent, patterns: [#"\b(jadwalkan|agendakan)\b"#, #"\b(buat|buatkan|tambah|tambahkan|atur)\s+(jadwal|agenda|acara|event|rapat|meeting|janji)\b"#, #"\b(tambahkan|masukkan)\b.*\bkalender\b"#, #"\bschedule (a|an|the)\b"#, #"\b(add|create|book)\s+(a\s+|an\s+)?(event|meeting|appointment)\b"#, #"\badd\b.*\bto (my )?calendar\b"#], confidence: 0.85),
        Rule(kind: .createTask, patterns: [#"\b(buat|buatkan|tambah|tambahkan|bikin|masukkan)\s+(sebuah\s+)?(tugas|to-?do|pekerjaan|task)\b"#, #"\btugas baru\b"#, #"\b(add|create|new)\s+(a\s+)?(task|to-?do)\b"#, #"^(todo|to-do|tugas|task):"#], confidence: 0.9),
        Rule(kind: .createNote, patterns: [#"^(tolong\s+)?(catat|catatkan|simpan catatan)\b"#, #"\b(buat|buatkan|tulis|tambah|tambahkan)\s+(sebuah\s+)?catatan\b"#, #"\b(take|make|create|add|write)\s+(a\s+)?note\b"#, #"^note( that|:)"#, #"\bjot down\b"#], confidence: 0.88),
        Rule(kind: .planWeek, patterns: [#"\b(atur|susun|rencanakan|buatkan|buat)\b.*\b(minggu ini|minggu depan|pekan ini|pekan depan|mingguan)\b"#, #"\bplan\b.*\b(this|next) week\b"#, #"\bweekly plan\b"#], confidence: 0.85),
        Rule(kind: .planMonth, patterns: [#"\b(atur|susun|rencanakan|target)\b.*\b(bulan ini|bulan depan|bulanan)\b"#, #"\bplan\b.*\b(this|next) month\b"#, #"\bmonthly (plan|goals)\b"#], confidence: 0.8),
        Rule(kind: .planDay, patterns: [#"\b(atur|aturkan|susun|susunkan|rencanakan|organisir)\b.*\b(pekerjaan|jadwal|hari|kegiatan|aktivitas|tugas)\b"#, #"\b(buatkan|buat)\s+(jadwal|rencana)\b"#, #"\b(plan|organize|organise)\s+(my|the)?\s*(day|tomorrow|today|work|schedule|tasks)\b"#, #"\bdaily plan\b"#], confidence: 0.85),
        Rule(kind: .summarizeWeek, patterns: [#"\b(ringkas|rangkum|rekap|ringkasan|rangkuman|laporan|evaluasi)\b.*\b(minggu|pekan|mingguan)\b"#, #"\b(summarize|summarise|summary|recap|report|review)\b.*\bweek(ly)?\b"#], confidence: 0.85),
        Rule(kind: .summarizeMonth, patterns: [#"\b(ringkas|rangkum|rekap|ringkasan|laporan|evaluasi)\b.*\b(bulan|bulanan)\b"#, #"\b(summarize|summary|recap|report|review)\b.*\bmonth(ly)?\b"#], confidence: 0.85),
        Rule(kind: .summarizeDay, patterns: [#"\b(ringkas|rangkum|rekap|ringkasan|laporan|evaluasi)\b.*\b(hari|harian|aktivitas|kegiatan)\b"#, #"\b(summarize|summarise|summary|recap|report|review)\b.*\b(day|daily|today|activities)\b"#, #"\bbriefing\b"#], confidence: 0.85),
        Rule(kind: .prioritize, patterns: [#"\bprioritas\b"#, #"\bpaling (penting|mendesak|butuh|membutuhkan perhatian)\b"#, #"\bwhat should i (do|work on|focus on)\b"#, #"\b(prioriti[sz]e|most important|needs (the most )?attention)\b"#, #"\banalisis pekerjaan\b"#], confidence: 0.8),
        Rule(kind: .listTasks, patterns: [#"\b(tugas|pekerjaan|to-?do)\b.*\b(apa|belum|tertunda|terlambat|hari ini|besok|minggu ini|selesai)\b"#, #"\b(apa|daftar|lihat|tampilkan|tunjukkan)\b.*\b(tugas|pekerjaan|to-?do)\b"#, #"\b(show|list|what are|what's|whats)\b.*\b(tasks?|to-?dos?)\b"#, #"\b(overdue|pending|unfinished|outstanding)\b"#], confidence: 0.82),
        Rule(kind: .showSchedule, patterns: [#"\b(jadwal|agenda|acara|kalender|rapat)\b.*\b(apa|hari ini|besok|lusa|minggu|saya|aku|ku)\b"#, #"\b(apa|lihat|tampilkan|tunjukkan|cek)\b.*\b(jadwal|agenda|acara|kalender)\b"#, #"\b(schedule|agenda|calendar|meetings?|events?)\b.*\b(today|tomorrow|this week|next week|my)\b"#, #"\bwhat'?s on\b"#], confidence: 0.82),
        Rule(kind: .searchNotes, patterns: [#"\b(cari|carikan|temukan|tampilkan)\b.*\bcatatan\b"#, #"\bcatatan (tentang|mengenai|soal)\b"#, #"\b(find|search|look up|show)\b.*\bnotes?\b"#, #"\bnotes? (about|on)\b"#], confidence: 0.85),
        Rule(kind: .searchKnowledge, patterns: [#"\b(cari|carikan|temukan)\b.*\b(dokumen|arsip|referensi|file)\b"#, #"\b(berdasarkan|menurut|dari)\s+(dokumen|arsip|catatan saya)\b"#, #"\b(find|search)\b.*\b(documents?|archive|references?|files?)\b"#, #"\baccording to (my )?(documents?|notes?)\b"#], confidence: 0.8),
        Rule(kind: .recallMemory, patterns: [#"\bapa (saja )?yang (kamu|anda) (ingat|ketahui|tahu)\b"#, #"\bwhat do you (remember|know) about me\b"#, #"\b(kamu|anda) ingat\b"#], confidence: 0.85),
        Rule(kind: .help, patterns: [#"\b(apa yang bisa (kamu|anda) lakukan|bisa bantu apa|bantuan)\b"#, #"\b(what can you do|help me understand what you do|^help$)\b"#], confidence: 0.8),
        Rule(kind: .thanks, patterns: [#"^(terima kasih|makasih|thanks|thank you|thx|tq)\b"#], confidence: 0.9),
        Rule(kind: .greeting, patterns: [#"^(halo|hai|hi|hello|hey|selamat (pagi|siang|sore|malam)|good (morning|afternoon|evening)|assalamualaikum)\b[\s!.,]*$"#], confidence: 0.9),
    ]

    public func recognize(_ message: String) -> RecognizedIntent {
        let text = TextNormalizer.normalize(message).trimmed
        var slots = IntentSlots()
        let parser = NaturalDateParser(calendar: calendar, now: now)
        slots.date = parser.parse(message)

        if let lang = LanguageDetector().explicitLanguageRequest(in: message) {
            slots.language = lang
            return RecognizedIntent(kind: .changeLanguage, confidence: 0.9, slots: slots, clarificationNeeded: nil)
        }

        guard let (rule, matchRange) = matchRule(text) else {
            return RecognizedIntent(kind: .generalQuestion, confidence: 0.4, slots: slots, clarificationNeeded: nil)
        }

        var clarification: RecognizedIntent.ClarificationReason?
        let remainder = remainderText(original: message, normalized: text, matchRange: matchRange, date: slots.date, parser: parser)

        switch rule.kind {
        case .createTask, .createNote, .createReminder, .createEvent, .createProject:
            slots.title = remainder.isEmpty ? nil : remainder
            if rule.kind == .createNote { slots.body = remainder }
            slots.priority = priorityHint(text)
            if slots.title == nil { clarification = .missingTitle }
            if rule.kind == .createReminder {
                if slots.date == nil { clarification = clarification ?? .missingDate }
                else if slots.date?.needsConfirmation == true { clarification = clarification ?? .ambiguousDate }
            }
            if rule.kind == .createEvent {
                if slots.date == nil { clarification = clarification ?? .missingDate }
                else if slots.date?.needsConfirmation == true { clarification = clarification ?? .ambiguousDate }
            }
        case .remember:
            slots.body = remainder.isEmpty ? nil : remainder
            if slots.body == nil { clarification = .missingContent }
        case .forget, .completeTask, .searchNotes, .searchKnowledge, .summarizeDocument:
            slots.query = remainder.isEmpty ? nil : remainder
            if slots.query == nil && rule.kind != .summarizeDocument && rule.kind != .searchKnowledge { clarification = .missingTarget }
        case .listTasks:
            slots.taskFilter = taskFilter(text)
        case .draftWriting:
            slots.writingKind = writingKind(text)
            slots.body = message
        case .changePersonality:
            slots.personality = personality(text)
        case .createJournal:
            slots.body = remainder.isEmpty ? nil : remainder
        default:
            break
        }
        return RecognizedIntent(kind: rule.kind, confidence: rule.confidence, slots: slots, clarificationNeeded: clarification)
    }

    // MARK: Helpers

    private func matchRule(_ text: String) -> (Rule, Range<String.Index>)? {
        for rule in Self.rules {
            for p in rule.patterns {
                if let r = text.range(of: p, options: [.regularExpression, .caseInsensitive]) {
                    return (rule, r)
                }
            }
        }
        return nil
    }

    /// Text after the trigger phrase with temporal phrases and filler words removed.
    private func remainderText(original: String, normalized: String, matchRange: Range<String.Index>, date: DateExpression?, parser: NaturalDateParser) -> String {
        // Prefer text after the trigger; fall back to text before it (e.g. "laporan SPI, tambahkan ke tugas").
        var after = String(normalized[matchRange.upperBound...]).trimmed
        if after.isEmpty { after = String(normalized[..<matchRange.lowerBound]).trimmed }
        // Map back to original casing when possible.
        if let r = original.range(of: after, options: [.caseInsensitive, .diacriticInsensitive]) {
            after = String(original[r])
        }
        if let d = date { after = parser.stripTemporalPhrases(from: after, expression: d) }
        let fillers = #"^(untuk|bahwa|kalau|tentang|mengenai|soal|agar|supaya|to|that|about|for|me|saya|aku|ya|dong|:|-)\s+"#
        var cleaned = after
        while let r = cleaned.range(of: fillers, options: [.regularExpression, .caseInsensitive]) {
            cleaned.removeSubrange(r)
        }
        cleaned = cleaned.trimmingCharacters(in: CharacterSet(charactersIn: " ,.;:!?-\"'"))
        return cleaned.capitalizedFirst
    }

    private func priorityHint(_ text: String) -> TaskPriority? {
        if TaskExtractor.urgentMarkers.contains(where: { text.contains($0) }) { return .urgent }
        if TaskExtractor.highMarkers.contains(where: { text.contains($0) }) { return .high }
        return nil
    }

    private func taskFilter(_ text: String) -> TaskListFilter {
        if text.contains("terlambat") || text.contains("overdue") || text.contains("lewat") { return .overdue }
        if text.contains("besok") || text.contains("tomorrow") { return .tomorrow }
        if text.contains("hari ini") || text.contains("today") { return .today }
        if text.contains("minggu ini") || text.contains("pekan ini") || text.contains("this week") { return .thisWeek }
        if text.contains("sudah selesai") || text.contains("completed") || text.contains("done") { return .completed }
        if text.contains("mendatang") || text.contains("upcoming") { return .upcoming }
        return .all
    }

    private func writingKind(_ text: String) -> WritingKind {
        if text.contains("email") || text.contains("surel") || text.contains("surat") || text.contains("letter") { return .email }
        if text.contains("notulen") || text.contains("notula") || text.contains("minutes") { return .meetingMinutes }
        if text.contains("executive summary") || text.contains("ringkasan eksekutif") { return .executiveSummary }
        if text.contains("terjemah") || text.contains("translate") { return .translation }
        if text.contains("perbaiki") || text.contains("koreksi") || text.contains("proofread") || text.contains("grammar") || text.contains("tata bahasa") { return .proofread }
        if text.contains("laporan") || text.contains("report") { return .report }
        if text.contains("artikel") || text.contains("abstrak") || text.contains("abstract") || text.contains("proposal") || text.contains("esai") || text.contains("essay") { return .academic }
        return .general
    }

    private func personality(_ text: String) -> PersonalityMode {
        if text.contains("profesional") || text.contains("professional") || text.contains("formal") { return .professional }
        if text.contains("ramah") || text.contains("friendly") || text.contains("santai") || text.contains("casual") { return .friendly }
        if text.contains("strategis") || text.contains("strategic") { return .strategic }
        if text.contains("akademik") || text.contains("academic") { return .academic }
        if text.contains("ringkas") || text.contains("concise") { return .concise }
        return .adaptive
    }
}
