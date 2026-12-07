import Foundation

/// Detects whether a message is Indonesian, English or mixed.
/// Deterministic and offline. The app may combine it with `NLLanguageRecognizer`.
public struct LanguageDetector: Sendable {
    public struct Result: Sendable, Equatable {
        public var language: AppLanguage
        public var confidence: Double
        public var isMixed: Bool
    }

    private static let idMarkers: Set<String> = Stopwords.indonesian.union([
        "besok", "lusa", "kemarin", "jam", "pukul", "tugas", "catatan", "rapat", "jadwal", "pengingat",
        "ingatkan", "catat", "selesaikan", "kirim", "hubungi", "minggu", "bulan", "tahun", "pagi", "siang",
        "sore", "malam", "senin", "selasa", "rabu", "kamis", "jumat", "sabtu", "terima", "kasih", "halo",
        "hai", "selamat", "laporan", "pekerjaan", "proyek", "ringkas", "ringkasan", "rencana", "carikan",
        "tampilkan", "buatkan", "aturkan", "atur", "belum", "selesai", "depan",
    ])

    private static let enMarkers: Set<String> = Stopwords.english.union([
        "tomorrow", "today", "yesterday", "task", "tasks", "note", "notes", "meeting", "schedule", "remind",
        "reminder", "finish", "send", "call", "week", "month", "year", "morning", "afternoon", "evening",
        "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday", "thanks", "thank",
        "hello", "hi", "hey", "report", "work", "project", "summarize", "summary", "plan", "show", "create",
        "make", "add", "next", "done", "pending", "remember",
    ])

    public init() {}

    public func detect(_ text: String, fallback: AppLanguage = .indonesian) -> Result {
        let words = TextNormalizer.words(text)
        guard !words.isEmpty else { return Result(language: fallback, confidence: 0, isMixed: false) }
        var id = 0.0, en = 0.0
        for w in words {
            let inID = Self.idMarkers.contains(w)
            let inEN = Self.enMarkers.contains(w)
            if inID && !inEN { id += 1 }
            if inEN && !inID { en += 1 }
            // Indonesian morphology hints
            if !inID && !inEN && w.count > 5 {
                if w.hasPrefix("meng") || w.hasPrefix("meny") || w.hasPrefix("mem") || w.hasPrefix("ber") || w.hasSuffix("kan") || w.hasSuffix("nya") {
                    id += 0.5
                } else if w.hasSuffix("ing") || w.hasSuffix("tion") || w.hasSuffix("ly") {
                    en += 0.5
                }
            }
        }
        let total = id + en
        guard total > 0 else { return Result(language: fallback, confidence: 0.2, isMixed: false) }
        let lang: AppLanguage = id == en ? fallback : (id > en ? .indonesian : .english)
        let dominant = max(id, en)
        let minor = min(id, en)
        let confidence = min(1, dominant / Double(words.count) + 0.3) * (dominant / total)
        let mixed = minor >= 2 && minor / total > 0.3
        return Result(language: lang, confidence: confidence, isMixed: mixed)
    }

    /// Detects explicit requests to switch language, e.g. "jawab dalam bahasa inggris", "reply in Indonesian".
    public func explicitLanguageRequest(in text: String) -> AppLanguage? {
        let t = TextNormalizer.normalize(text)
        let wantsEN = ["bahasa inggris", "in english", "speak english", "use english", "english please"]
        let wantsID = ["bahasa indonesia", "in indonesian", "speak indonesian", "use indonesian", "pakai indonesia"]
        let switchVerbs = ["jawab", "gunakan", "pakai", "balas", "bicara", "ganti", "ubah", "reply", "respond", "answer", "speak", "use", "switch", "talk", "please"]
        let hasVerb = switchVerbs.contains { t.contains($0) }
        guard hasVerb else { return nil }
        if wantsEN.contains(where: { t.contains($0) }) { return .english }
        if wantsID.contains(where: { t.contains($0) }) { return .indonesian }
        return nil
    }
}

/// Resolves the reply language from preference, explicit request, detected language and conversation history.
public struct LanguageResolver: Sendable {
    public init() {}

    public func resolve(
        preference: LanguagePreference,
        message: String,
        lastReplyLanguage: AppLanguage?,
        defaultLanguage: AppLanguage
    ) -> AppLanguage {
        let detector = LanguageDetector()
        if let explicit = detector.explicitLanguageRequest(in: message) { return explicit }
        if let fixed = preference.fixedLanguage { return fixed }
        let detected = detector.detect(message, fallback: lastReplyLanguage ?? defaultLanguage)
        // Very short / ambiguous inputs keep the conversation language.
        if detected.confidence < 0.35, let last = lastReplyLanguage { return last }
        return detected.language
    }
}
