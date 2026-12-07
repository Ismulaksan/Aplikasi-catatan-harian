import Foundation

/// Contextual communication style adaptation (spec §5.2).
/// Default user preference is `.adaptive`, which resolves dynamically per request context.
public struct PersonalityProfile: Sendable, Equatable {
    public var resolvedMode: PersonalityMode
    public var systemDirectives: String
    public var greetingPrefix: String
    public var closingStyle: String
    public var maxBulletConciseness: Bool
}

public struct PersonalityEngine: Sendable {
    public init() {}

    /// Resolves the active personality mode from user preference + detected intent + text signals.
    public func resolve(
        preference: PersonalityMode,
        intent: AssistantIntentKind,
        message: String,
        language: AppLanguage
    ) -> PersonalityProfile {
        let mode: PersonalityMode
        if preference != .adaptive {
            mode = preference
        } else {
            mode = inferMode(intent: intent, message: message)
        }
        return profile(for: mode, language: language)
    }

    private func inferMode(intent: AssistantIntentKind, message: String) -> PersonalityMode {
        let lc = TextNormalizer.normalize(message)
        let academicMarkers = ["penelitian", "riset", "jurnal", "teori", "metodologi", "referensi", "skripsi", "tesis", "disertasi", "literatur", "research", "paper", "thesis", "citation", "literature", "methodology", "hypothesis"]
        if academicMarkers.contains(where: { lc.contains($0) }) || intent == .summarizeDocument {
            return .academic
        }
        let strategicMarkers = ["strategi", "prioritas", "analisis", "dampak", "target", "rencana bulanan", "strategy", "prioritize", "impact", "roadmap", "quarterly", "monthly"]
        if strategicMarkers.contains(where: { lc.contains($0) }) || intent == .prioritize || intent == .planMonth || intent == .planWeek {
            return .strategic
        }
        switch intent {
        case .createReminder, .completeTask:
            return .concise
        case .draftWriting, .prepareMeeting, .createProject, .summarizeWeek, .summarizeMonth:
            return .professional
        case .createJournal, .greeting, .thanks, .remember, .recallMemory:
            return .friendly
        default:
            let workMarkers = ["rapat", "klien", "laporan", "spi", "keuangan", "direktur", "meeting", "client", "report", "executive", "proposal"]
            if workMarkers.contains(where: { lc.contains($0) }) { return .professional }
            return .friendly
        }
    }

    public func profile(for mode: PersonalityMode, language: AppLanguage) -> PersonalityProfile {
        let id = language == .indonesian
        switch mode {
        case .professional:
            return PersonalityProfile(
                resolvedMode: .professional,
                systemDirectives: id
                    ? "Gunakan bahasa Indonesia yang formal, objektif, terstruktur, dan sistematis."
                    : "Use formal, objective, well-structured, executive communication.",
                greetingPrefix: id ? "Baik," : "Understood.",
                closingStyle: id ? "Beri tahu jika perlu penyesuaian lebih lanjut." : "Let me know if you would like any adjustments.",
                maxBulletConciseness: false
            )
        case .friendly:
            return PersonalityProfile(
                resolvedMode: .friendly,
                systemDirectives: id
                    ? "Gunakan gaya yang natural, hangat, komunikatif, dan suportif tanpa bertele-tele."
                    : "Use a warm, natural, supportive, and conversational tone.",
                greetingPrefix: id ? "Siap!" : "Got it!",
                closingStyle: id ? "Ada lagi yang ingin dibantu?" : "Anything else I can help with?",
                maxBulletConciseness: false
            )
        case .strategic:
            return PersonalityProfile(
                resolvedMode: .strategic,
                systemDirectives: id
                    ? "Fokus pada dampak tertinggi, trade-off, ketergantungan, dan langkah eksekusi yang jelas."
                    : "Focus on highest-impact priorities, trade-offs, dependencies, and crisp next actions.",
                greetingPrefix: id ? "Berikut analisis strategisnya:" : "Here is the strategic breakdown:",
                closingStyle: id ? "Rekomendasi langkah pertama telah ditandai." : "Recommended first move is highlighted above.",
                maxBulletConciseness: false
            )
        case .academic:
            return PersonalityProfile(
                resolvedMode: .academic,
                systemDirectives: id
                    ? "Gunakan pendekatan analitis dan akademik. Pisahkan fakta dari sumber dokumen, penalaran, dan rekomendasi. Jangan pernah membuat kutipan, DOI, atau bibliografi fiktif."
                    : "Use an analytical academic tone. Separate document-grounded facts, reasoning, and recommendations. Never fabricate citations, DOIs, or references.",
                greetingPrefix: id ? "Berdasarkan analisis yang tersedia:" : "Based on the available evidence:",
                closingStyle: id ? "Catatan: klaim yang tidak berasal dari dokumen Anda ditandai sebagai usulan analisis." : "Note: items outside your imported documents are marked as analytical suggestions.",
                maxBulletConciseness: false
            )
        case .concise, .adaptive:
            return PersonalityProfile(
                resolvedMode: .concise,
                systemDirectives: id
                    ? "Gunakan kalimat singkat, langsung pada inti, dan padat informasi."
                    : "Be brief, direct, and action-oriented.",
                greetingPrefix: "",
                closingStyle: "",
                maxBulletConciseness: true
            )
        }
    }

    public func timeOfDayGreeting(for date: Date, calendar: Calendar = .current, language: AppLanguage, name: String?) -> String {
        let hour = calendar.component(.hour, from: date)
        let suffix = name.flatMap { $0.trimmed.isEmpty ? nil : ", \($0.trimmed)" } ?? ""
        if language == .indonesian {
            switch hour {
            case 4 ..< 11: return "Selamat pagi\(suffix)"
            case 11 ..< 15: return "Selamat siang\(suffix)"
            case 15 ..< 19: return "Selamat sore\(suffix)"
            default: return "Selamat malam\(suffix)"
            }
        } else {
            switch hour {
            case 4 ..< 12: return "Good morning\(suffix)"
            case 12 ..< 17: return "Good afternoon\(suffix)"
            default: return "Good evening\(suffix)"
            }
        }
    }
}
