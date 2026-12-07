import Foundation

// MARK: - Tasks

public enum TaskPriority: String, Codable, CaseIterable, Sendable, Comparable {
    case urgent, high, medium, low

    /// Higher rank = more important.
    public var rank: Int {
        switch self {
        case .urgent: 4
        case .high: 3
        case .medium: 2
        case .low: 1
        }
    }

    public static func < (lhs: TaskPriority, rhs: TaskPriority) -> Bool { lhs.rank < rhs.rank }

    public func title(_ lang: AppLanguage) -> String {
        switch (self, lang) {
        case (.urgent, .indonesian): "Mendesak"
        case (.high, .indonesian): "Tinggi"
        case (.medium, .indonesian): "Sedang"
        case (.low, .indonesian): "Rendah"
        case (.urgent, .english): "Urgent"
        case (.high, .english): "High"
        case (.medium, .english): "Medium"
        case (.low, .english): "Low"
        }
    }
}

public enum TaskStatus: String, Codable, CaseIterable, Sendable {
    case notStarted, inProgress, completed, overdue, cancelled

    public var isOpen: Bool { self == .notStarted || self == .inProgress || self == .overdue }

    public func title(_ lang: AppLanguage) -> String {
        switch (self, lang) {
        case (.notStarted, .indonesian): "Belum Dimulai"
        case (.inProgress, .indonesian): "Sedang Dikerjakan"
        case (.completed, .indonesian): "Selesai"
        case (.overdue, .indonesian): "Terlambat"
        case (.cancelled, .indonesian): "Dibatalkan"
        case (.notStarted, .english): "Not Started"
        case (.inProgress, .english): "In Progress"
        case (.completed, .english): "Completed"
        case (.overdue, .english): "Overdue"
        case (.cancelled, .english): "Cancelled"
        }
    }
}

/// Smart task lists shown in the Tasks tab.
public enum TaskListFilter: String, CaseIterable, Sendable, Codable {
    case today, tomorrow, upcoming, thisWeek, all, overdue, completed

    public func title(_ lang: AppLanguage) -> String {
        switch (self, lang) {
        case (.today, .indonesian): "Hari Ini"
        case (.tomorrow, .indonesian): "Besok"
        case (.upcoming, .indonesian): "Mendatang"
        case (.thisWeek, .indonesian): "Minggu Ini"
        case (.all, .indonesian): "Semua"
        case (.overdue, .indonesian): "Terlambat"
        case (.completed, .indonesian): "Selesai"
        case (.today, .english): "Today"
        case (.tomorrow, .english): "Tomorrow"
        case (.upcoming, .english): "Upcoming"
        case (.thisWeek, .english): "This Week"
        case (.all, .english): "All Tasks"
        case (.overdue, .english): "Overdue"
        case (.completed, .english): "Completed"
        }
    }
}

// MARK: - Memory

public enum MemoryLayer: String, Codable, CaseIterable, Sendable {
    case working, personal, project, knowledge
}

public enum MemoryCategory: String, Codable, CaseIterable, Sendable {
    case profile, preference, habit, goal, routine, communicationStyle, productivity
    case work, project, conversation, knowledge, other

    public var layer: MemoryLayer {
        switch self {
        case .profile, .preference, .habit, .goal, .routine, .communicationStyle, .productivity: .personal
        case .work, .project: .project
        case .knowledge: .knowledge
        case .conversation, .other: .personal
        }
    }

    public func title(_ lang: AppLanguage) -> String {
        let id: [MemoryCategory: String] = [
            .profile: "Profil", .preference: "Preferensi", .habit: "Kebiasaan", .goal: "Tujuan",
            .routine: "Rutinitas", .communicationStyle: "Gaya Komunikasi", .productivity: "Produktivitas",
            .work: "Pekerjaan", .project: "Proyek", .conversation: "Percakapan", .knowledge: "Pengetahuan", .other: "Lainnya",
        ]
        let en: [MemoryCategory: String] = [
            .profile: "Profile", .preference: "Preference", .habit: "Habit", .goal: "Goal",
            .routine: "Routine", .communicationStyle: "Communication Style", .productivity: "Productivity",
            .work: "Work", .project: "Project", .conversation: "Conversation", .knowledge: "Knowledge", .other: "Other",
        ]
        return (lang == .indonesian ? id[self] : en[self]) ?? rawValue
    }
}

public enum Sensitivity: String, Codable, CaseIterable, Sendable, Comparable {
    case low, normal, sensitive, highlySensitive

    var rank: Int {
        switch self {
        case .low: 0
        case .normal: 1
        case .sensitive: 2
        case .highlySensitive: 3
        }
    }

    public static func < (lhs: Sensitivity, rhs: Sensitivity) -> Bool { lhs.rank < rhs.rank }
}

public enum ApprovalStatus: String, Codable, CaseIterable, Sendable {
    case pending, approved, rejected
}

/// Where a memory came from. AI must never store its own assumptions as facts:
/// `inferred` memories are always created as `pending` and labelled as such.
public enum MemorySourceKind: String, Codable, CaseIterable, Sendable {
    case userStatement      // user explicitly said it ("ingat bahwa ...")
    case userManualEntry    // user typed it in the Memory screen
    case inferred           // AI suggested it from context (needs approval)
    case document           // extracted from an imported document
    case note               // extracted from a note
    case journal            // extracted from a journal entry
}

// MARK: - Actions / autonomy

public enum RiskLevel: String, Codable, CaseIterable, Sendable, Comparable {
    case low, medium, high

    var rank: Int {
        switch self {
        case .low: 0
        case .medium: 1
        case .high: 2
        }
    }

    public static func < (lhs: RiskLevel, rhs: RiskLevel) -> Bool { lhs.rank < rhs.rank }
}

public enum ExecutionStatus: String, Codable, CaseIterable, Sendable {
    case proposed, awaitingApproval, approved, executing, succeeded, failed, rejected, cancelled

    public var isTerminal: Bool {
        switch self {
        case .succeeded, .failed, .rejected, .cancelled: true
        default: false
        }
    }
}

// MARK: - Personality / language

public enum PersonalityMode: String, Codable, CaseIterable, Sendable {
    case adaptive, professional, friendly, strategic, academic, concise

    public func title(_ lang: AppLanguage) -> String {
        switch (self, lang) {
        case (.adaptive, .indonesian): "Adaptif"
        case (.professional, .indonesian): "Profesional"
        case (.friendly, .indonesian): "Ramah"
        case (.strategic, .indonesian): "Strategis"
        case (.academic, .indonesian): "Akademik"
        case (.concise, .indonesian): "Ringkas"
        case (.adaptive, .english): "Adaptive"
        case (.professional, .english): "Professional"
        case (.friendly, .english): "Friendly"
        case (.strategic, .english): "Strategic"
        case (.academic, .english): "Academic"
        case (.concise, .english): "Concise"
        }
    }
}

public enum AppLanguage: String, Codable, CaseIterable, Sendable {
    case indonesian = "id"
    case english = "en"

    public var localeIdentifier: String { self == .indonesian ? "id-ID" : "en-US" }
    public var displayName: String { self == .indonesian ? "Bahasa Indonesia" : "English" }
}

/// User-facing language setting. `.automatic` follows the language the user writes/speaks in.
public enum LanguagePreference: String, Codable, CaseIterable, Sendable {
    case automatic, indonesian, english

    public var fixedLanguage: AppLanguage? {
        switch self {
        case .automatic: nil
        case .indonesian: .indonesian
        case .english: .english
        }
    }
}

// MARK: - Knowledge

public enum KnowledgeCategory: String, Codable, CaseIterable, Sendable {
    case personal, work, academic, research, finance, meeting, project, ideas, documents, journal

    public func title(_ lang: AppLanguage) -> String {
        let id: [KnowledgeCategory: String] = [
            .personal: "Pribadi", .work: "Pekerjaan", .academic: "Akademik", .research: "Riset",
            .finance: "Keuangan", .meeting: "Rapat", .project: "Proyek", .ideas: "Ide",
            .documents: "Dokumen", .journal: "Jurnal",
        ]
        let en: [KnowledgeCategory: String] = [
            .personal: "Personal", .work: "Work", .academic: "Academic", .research: "Research",
            .finance: "Finance", .meeting: "Meeting", .project: "Project", .ideas: "Ideas",
            .documents: "Documents", .journal: "Journal",
        ]
        return (lang == .indonesian ? id[self] : en[self]) ?? rawValue
    }
}

public enum DocumentProcessingStatus: String, Codable, CaseIterable, Sendable {
    case imported, extracting, indexed, failed, unsupported
}

// MARK: - Reminders

public enum ReminderOffset: Codable, Hashable, Sendable {
    case atTime
    case minutesBefore(Int)
    case custom(Date)

    public static let presets: [ReminderOffset] = [
        .atTime, .minutesBefore(5), .minutesBefore(15), .minutesBefore(30), .minutesBefore(60), .minutesBefore(1440),
    ]

    /// Fire date for an event/due date. Returns nil for custom offsets without anchor semantics.
    public func fireDate(for anchor: Date) -> Date {
        switch self {
        case .atTime: anchor
        case let .minutesBefore(m): anchor.addingTimeInterval(TimeInterval(-m * 60))
        case let .custom(date): date
        }
    }

    public func title(_ lang: AppLanguage) -> String {
        let id = lang == .indonesian
        switch self {
        case .atTime: return id ? "Tepat waktu" : "At the time"
        case let .minutesBefore(m):
            if m >= 1440, m % 1440 == 0 { return id ? "\(m / 1440) hari sebelumnya" : "\(m / 1440) day\(m / 1440 > 1 ? "s" : "") before" }
            if m >= 60, m % 60 == 0 { return id ? "\(m / 60) jam sebelumnya" : "\(m / 60) hour\(m / 60 > 1 ? "s" : "") before" }
            return id ? "\(m) menit sebelumnya" : "\(m) minutes before"
        case let .custom(d):
            let f = DateFormatter()
            f.locale = Locale(identifier: lang.localeIdentifier)
            f.dateStyle = .medium
            f.timeStyle = .short
            return f.string(from: d)
        }
    }
}

// MARK: - Classified note content

public enum ExtractedItemKind: String, Codable, CaseIterable, Sendable {
    case task, agenda, deadline, followUp, idea, information, note
}
