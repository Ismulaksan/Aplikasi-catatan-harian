import Foundation

/// One actionable or informational item detected in free text.
public struct ExtractedItem: Sendable, Identifiable, Equatable {
    public var id: UUID
    public var kind: ExtractedItemKind
    public var title: String
    public var sourceText: String
    public var dateExpression: DateExpression?
    public var priorityHint: TaskPriority?
    public var confidence: Double

    public init(
        id: UUID = UUID(), kind: ExtractedItemKind, title: String, sourceText: String,
        dateExpression: DateExpression? = nil, priorityHint: TaskPriority? = nil, confidence: Double
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.sourceText = sourceText
        self.dateExpression = dateExpression
        self.priorityHint = priorityHint
        self.confidence = confidence
    }

    /// Firm due date. nil when the text did not contain a precise enough date (spec §9.1:
    /// "Jangan menetapkan deadline pasti ketika informasi tanggal tidak cukup jelas").
    public var firmDate: Date? {
        guard let e = dateExpression, !e.needsConfirmation else { return nil }
        return e.date
    }

    public var hasTime: Bool { dateExpression?.hasTime ?? false }

    /// A date that may be offered to the user for confirmation.
    public var suggestedDate: Date? { dateExpression?.suggestedDueDate }

    public var requiresDateConfirmation: Bool { dateExpression?.needsConfirmation ?? false }

    public var isActionable: Bool { kind == .task || kind == .deadline || kind == .followUp || kind == .agenda }
}

/// Converts notes / voice transcripts / chat messages into tasks, agenda items, deadlines,
/// follow-ups, ideas and information (spec §9.1). Deterministic, bilingual and offline.
public struct TaskExtractor: Sendable {
    public let calendar: Calendar
    public let now: Date

    public init(calendar: Calendar = .current, now: Date = Date()) {
        self.calendar = calendar
        self.now = now
    }

    // MARK: Lexicon

    static let taskVerbs: Set<String> = [
        // Indonesian (base + me- forms)
        "selesaikan", "menyelesaikan", "hubungi", "menghubungi", "kirim", "mengirim", "kirimkan", "mengirimkan",
        "buat", "membuat", "buatkan", "siapkan", "menyiapkan", "persiapkan", "mempersiapkan", "telepon", "menelepon",
        "telpon", "nelpon", "beli", "membeli", "bayar", "membayar", "cek", "mengecek", "periksa", "memeriksa",
        "review", "mereview", "revisi", "merevisi", "tulis", "menulis", "kerjakan", "mengerjakan", "submit",
        "kumpulkan", "mengumpulkan", "ambil", "mengambil", "jemput", "menjemput", "antar", "mengantar", "balas",
        "membalas", "susun", "menyusun", "perbarui", "memperbarui", "daftar", "mendaftar", "urus", "mengurus",
        "temui", "menemui", "diskusikan", "mendiskusikan", "baca", "membaca", "pelajari", "mempelajari",
        "analisis", "menganalisis", "unggah", "mengunggah", "upload", "cetak", "mencetak", "print", "isi", "mengisi",
        "tandatangani", "menandatangani", "setor", "menyetor", "laporkan", "melaporkan", "konfirmasi",
        "mengonfirmasi", "mengkonfirmasi", "pesan", "memesan", "booking", "rapikan", "merapikan", "presentasikan",
        "mempresentasikan", "lengkapi", "melengkapi", "koreksi", "mengoreksi", "follow", "email", "kabari",
        "mengabari", "tanyakan", "menanyakan", "ingatkan", "mengingatkan", "minta", "meminta", "ajukan", "mengajukan",
        "rencanakan", "merencanakan", "beres", "bereskan", "membereskan", "perbaiki", "memperbaiki", "transfer",
        // English
        "finish", "complete", "call", "send", "prepare", "buy", "pay", "check", "revise", "write", "collect",
        "pick", "drop", "reply", "update", "register", "book", "meet", "discuss", "read", "study", "analyze",
        "analyse", "fill", "sign", "schedule", "contact", "fix", "clean", "draft", "plan", "organize", "organise",
        "research", "order", "return", "renew", "cancel", "confirm", "ask", "remind", "submit", "deliver", "share",
        "present", "attend", "visit", "text", "message", "file", "renew",
    ]

    static let modalPrefixes: [String] = [
        "saya harus", "aku harus", "gue harus", "kita harus", "saya perlu", "aku perlu", "kita perlu", "saya wajib",
        "saya mau", "aku mau", "saya akan", "aku akan", "jangan lupa untuk", "jangan lupa", "ingat untuk",
        "ingatkan saya untuk", "ingatkan aku untuk", "ingatkan saya", "tolong", "mohon", "harus", "perlu", "wajib",
        "i need to", "i have to", "i must", "i should", "i will", "i'll", "we need to", "we have to", "need to",
        "have to", "must", "should", "remember to", "don't forget to", "dont forget to", "remind me to",
        "todo:", "to do:", "to-do:", "tugas:", "task:",
    ]

    static let meetingNouns = ["rapat", "meeting", "pertemuan", "janji temu", "appointment", "webinar", "seminar", "konsultasi", "bimbingan", "sidang", "interview", "wawancara", "call dengan", "call with", "kelas", "class"]
    static let followUpMarkers = ["tindak lanjut", "tindaklanjut", "follow up", "follow-up", "followup", "tanyakan lagi", "cek lagi", "kabari lagi", "check back"]
    static let ideaMarkers = ["ide:", "ide ", "idea:", "idea ", "gimana kalau", "bagaimana kalau", "bagaimana jika", "what if", "mungkin bisa", "maybe we could", "brainstorm", "konsep:"]
    static let urgentMarkers = ["urgent", "mendesak", "segera", "asap", "secepatnya", "darurat"]
    static let highMarkers = ["penting", "important", "prioritas", "priority", "krusial", "crucial"]

    // MARK: Public API

    public func extract(from text: String) -> [ExtractedItem] {
        var items: [ExtractedItem] = []
        for sentence in splitSentences(text) {
            items.append(contentsOf: extract(sentence: sentence))
        }
        return items
    }

    /// Only actionable results (tasks, deadlines, follow-ups, agenda).
    public func extractActionable(from text: String) -> [ExtractedItem] {
        extract(from: text).filter(\.isActionable)
    }

    // MARK: Sentence processing

    func extract(sentence: String) -> [ExtractedItem] {
        let parser = NaturalDateParser(calendar: calendar, now: now)
        let lowered = sentence.lowercased()
        let isChecklist = sentence.hasPrefix("[ ]") || sentence.hasPrefix("☐")
        let cleanedSentence = sentence
            .replacingOccurrences(of: #"^(\[ \]|☐|[-•*]|\d+[.)])\s*"#, with: "", options: .regularExpression)
            .trimmed
        guard !cleanedSentence.isEmpty else { return [] }

        // Ideas / information are classified at sentence level (not split into clauses).
        if Self.ideaMarkers.contains(where: { lowered.hasPrefix($0) || lowered.contains(" " + $0) }) {
            return [ExtractedItem(kind: .idea, title: stripLeadIn(cleanedSentence, markers: Self.ideaMarkers), sourceText: sentence, confidence: 0.7)]
        }

        let clauses = splitClauses(cleanedSentence)
        // A date phrase at the start of the sentence ("Besok saya harus …") is shared by all clauses.
        var sharedDate: DateExpression?
        if let first = clauses.first, let expr = parser.parse(first), !expr.isDeadline,
           let fragment = expr.matchedFragments.first,
           let fragRange = first.lowercased().range(of: fragment),
           let verbIndex = firstVerbOffset(in: first.lowercased()) {
            let fragOffset = first.lowercased().distance(from: first.lowercased().startIndex, to: fragRange.lowerBound)
            if fragOffset < verbIndex { sharedDate = expr }
        }

        var results: [ExtractedItem] = []
        for clause in clauses {
            let lc = clause.lowercased()
            let ownDate = parser.parse(clause)
            let date = ownDate ?? sharedDate
            let hasVerb = firstVerbOffset(in: lc) != nil
            let hasModal = Self.modalPrefixes.contains { lc.hasPrefix($0) || lc.contains(" " + $0 + " ") }
            let isMeeting = Self.meetingNouns.contains { lc.contains($0) }
            let isFollowUp = Self.followUpMarkers.contains { lc.contains($0) }
            let priority = Self.urgentMarkers.contains(where: { lc.contains($0) }) ? TaskPriority.urgent
                : (Self.highMarkers.contains(where: { lc.contains($0) }) ? .high : nil)

            var title = clause
            if let own = ownDate { title = parser.stripTemporalPhrases(from: title, expression: own) }
            if let shared = sharedDate, ownDate == nil || ownDate != shared {
                title = parser.stripTemporalPhrases(from: title, expression: shared)
            }
            title = stripLeadIn(title, markers: Self.modalPrefixes)
            title = title.replacingOccurrences(of: #"\s*\b(yang penting|penting|urgent|segera|asap|secepatnya|mendesak)\b\s*"#, with: " ", options: [.regularExpression, .caseInsensitive]).trimmed
            title = title.trimmingCharacters(in: CharacterSet(charactersIn: " ,.;:-")).capitalizedFirst
            guard title.count >= 2 else { continue }

            let kind: ExtractedItemKind
            var confidence: Double
            if isFollowUp {
                kind = .followUp
                confidence = 0.8
            } else if isMeeting && !hasModal && (date?.hasTime ?? false || lc.contains("ada ") || lc.contains("with ") || lc.contains("dengan ")) {
                kind = .agenda
                confidence = date?.hasTime == true ? 0.85 : 0.65
            } else if hasVerb || hasModal || isChecklist {
                kind = (date?.isDeadline ?? false) && !hasVerb ? .deadline : .task
                confidence = (hasVerb ? 0.75 : 0.6) + (date != nil ? 0.15 : 0)
            } else if date?.isDeadline == true || lc.contains("deadline") || lc.contains("tenggat") {
                kind = .deadline
                confidence = 0.7
            } else if isMeeting {
                kind = .agenda
                confidence = 0.55
            } else if looksLikeInformation(lc) {
                kind = .information
                confidence = 0.6
            } else {
                kind = .note
                confidence = 0.5
            }
            if kind == .deadline {
                title = title.replacingOccurrences(of: #"^(deadline|tenggat|batas waktu)\s*"#, with: "", options: [.regularExpression, .caseInsensitive]).capitalizedFirst
            }
            results.append(ExtractedItem(
                kind: kind, title: title, sourceText: clause, dateExpression: date,
                priorityHint: priority, confidence: min(confidence, 0.95)
            ))
        }
        return results
    }

    // MARK: Splitting

    func splitSentences(_ text: String) -> [String] {
        var sentences: [String] = []
        for line in text.components(separatedBy: .newlines) {
            let trimmedLine = line.trimmed
            guard !trimmedLine.isEmpty else { continue }
            // Split on . ! ? ; when not between digits (keeps "09.00" and "3.5").
            var current = ""
            let chars = Array(trimmedLine)
            for (i, ch) in chars.enumerated() {
                current.append(ch)
                guard ".!?;".contains(ch) else { continue }
                let prev = i > 0 ? chars[i - 1] : " "
                let next = i + 1 < chars.count ? chars[i + 1] : " "
                if ch == ".", prev.isNumber, next.isNumber { continue }
                if next == " " || i + 1 == chars.count {
                    sentences.append(current.trimmed)
                    current = ""
                }
            }
            if !current.trimmed.isEmpty { sentences.append(current.trimmed) }
        }
        return sentences.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " .!?;")) }.filter { !$0.isEmpty }
    }

    func splitClauses(_ sentence: String) -> [String] {
        // Split on commas first, then on conjunctions only when the next part starts with a verb/modal.
        let commaParts = sentence.components(separatedBy: ",").map(\.trimmed).filter { !$0.isEmpty }
        var clauses: [String] = []
        for part in commaParts {
            var p = part
            for prefix in ["dan ", "and ", "serta ", "lalu ", "kemudian ", "then ", "juga ", "also "] where p.lowercased().hasPrefix(prefix) {
                p = String(p.dropFirst(prefix.count)).trimmed
            }
            clauses.append(contentsOf: splitOnConjunction(p))
        }
        // Merge clauses that carry no verb into the previous one (e.g. "laporan A, B" lists).
        var merged: [String] = []
        for c in clauses {
            let lc = c.lowercased()
            let standalone = firstVerbOffset(in: lc) != nil || Self.modalPrefixes.contains { lc.hasPrefix($0) }
                || Self.meetingNouns.contains { lc.contains($0) } || NaturalDateParser(calendar: calendar, now: now).parse(c) != nil
            if !standalone, let last = merged.popLast() {
                merged.append(last + ", " + c)
            } else {
                merged.append(c)
            }
        }
        return merged
    }

    private func splitOnConjunction(_ text: String) -> [String] {
        let separators = [" dan ", " and ", " serta ", " lalu ", " kemudian ", " then "]
        let lower = text.lowercased()
        for sep in separators {
            guard let r = lower.range(of: sep) else { continue }
            let head = String(text[text.startIndex ..< r.lowerBound])
            let tailStart = text.index(text.startIndex, offsetBy: lower.distance(from: lower.startIndex, to: r.upperBound))
            let tail = String(text[tailStart...])
            if firstVerbOffset(in: tail.lowercased()) == 0 || Self.modalPrefixes.contains(where: { tail.lowercased().hasPrefix($0) }) {
                return splitOnConjunction(head) + splitOnConjunction(tail)
            }
        }
        return [text.trimmed]
    }

    /// Word offset (character distance) of the first task verb, or nil.
    func firstVerbOffset(in lowered: String) -> Int? {
        var offset = 0
        for word in lowered.split(separator: " ", omittingEmptySubsequences: false) {
            let w = word.trimmingCharacters(in: .punctuationCharacters)
            if Self.taskVerbs.contains(w) { return offset }
            offset += word.count + 1
        }
        return nil
    }

    private func stripLeadIn(_ text: String, markers: [String]) -> String {
        var t = text.trimmed
        var changed = true
        while changed {
            changed = false
            for m in markers.sorted(by: { $0.count > $1.count }) where t.lowercased().hasPrefix(m) {
                t = String(t.dropFirst(m.count)).trimmed
                changed = true
            }
        }
        return t.trimmingCharacters(in: CharacterSet(charactersIn: " ,.;:-")).capitalizedFirst
    }

    private func looksLikeInformation(_ lc: String) -> Bool {
        if lc.contains(":") { return true }
        let infoWords = ["nomor", "alamat", "kode", "number", "address", "adalah", "yaitu", "merupakan", " is ", "harga", "price", "link", "http"]
        return infoWords.contains { lc.contains($0) }
    }
}
