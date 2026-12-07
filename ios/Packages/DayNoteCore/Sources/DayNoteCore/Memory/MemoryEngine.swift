import Foundation

/// Value snapshot of a MemoryFact for policy, deduplication, and retrieval.
public struct MemoryFactSnapshot: Sendable, Identifiable, Equatable, Codable {
    public var id: UUID
    public var content: String
    public var category: MemoryCategory
    public var sourceKind: MemorySourceKind
    public var sourceTitle: String?
    public var confidence: Double
    public var approvalStatus: ApprovalStatus
    public var sensitivity: Sensitivity
    public var expiresAt: Date?
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        content: String,
        category: MemoryCategory,
        sourceKind: MemorySourceKind,
        sourceTitle: String? = nil,
        confidence: Double = 0.9,
        approvalStatus: ApprovalStatus = .pending,
        sensitivity: Sensitivity = .normal,
        expiresAt: Date? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.content = content
        self.category = category
        self.sourceKind = sourceKind
        self.sourceTitle = sourceTitle
        self.confidence = min(1, max(0, confidence))
        self.approvalStatus = approvalStatus
        self.sensitivity = sensitivity
        self.expiresAt = expiresAt
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public func isActive(at now: Date) -> Bool {
        guard approvalStatus == .approved else { return false }
        if let exp = expiresAt, exp <= now { return false }
        return true
    }
}

/// Governs personal memory sensitivity detection, consent, deduplication, and expiry (spec §6.5).
public struct MemoryPolicyEngine: Sendable {
    private static let sensitivePatterns: [String] = [
        #"\b(password|kata sandi|pin|otp|cvv|passcode|secret|api[ _-]?key|token)\b"#,
        #"\b(nik|ktp|npwp|passport|paspor|ssn|rekening|bank account|credit card|kartu kredit)\b"#,
        #"\b(diagnosis|penyakit|obat|medical|kesehatan|gaji|salary|penghasilan|income|hutang|debt)\b"#,
        #"\b\d{12,19}\b"#, // long numeric IDs / card numbers
    ]

    public init() {}

    /// Classifies sensitivity of a candidate memory statement.
    public func classifySensitivity(_ content: String) -> Sensitivity {
        let lower = TextNormalizer.normalize(content)
        for pattern in Self.sensitivePatterns {
            if lower.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil {
                if pattern.contains("password") || pattern.contains("nik") || pattern.contains("\\d{12") {
                    return .highlySensitive
                }
                return .sensitive
            }
        }
        return .normal
    }

    /// Infers memory category from natural language text.
    public func inferCategory(_ content: String) -> MemoryCategory {
        let lower = TextNormalizer.normalize(content)
        if lower.contains("nama saya") || lower.contains("my name") || lower.contains("bekerja sebagai") || lower.contains("work as") || lower.contains("profesi") {
            return .profile
        }
        if lower.contains("proyek") || lower.contains("project") { return .project }
        if lower.contains("kantor") || lower.contains("tim ") || lower.contains("klien") || lower.contains("work") || lower.contains("office") { return .work }
        if lower.contains("target") || lower.contains("tujuan") || lower.contains("goal") { return .goal }
        if lower.contains("setiap pagi") || lower.contains("rutinitas") || lower.contains("routine") || lower.contains("jam kerja") { return .routine }
        if lower.contains("biasanya") || lower.contains("kebiasaan") || lower.contains("habit") { return .habit }
        if lower.contains("bahasa") || lower.contains("gaya") || lower.contains("ringkas") || lower.contains("formal") || lower.contains("style") { return .communicationStyle }
        if lower.contains("suka") || lower.contains("lebih pilih") || lower.contains("prefer") || lower.contains("favorite") { return .preference }
        return .other
    }

    /// Determines initial approval status according to spec §6.5:
    /// - AI assumptions (`.inferred`) are NEVER stored as approved facts.
    /// - Sensitive memories ALWAYS require explicit approval.
    public func initialApprovalStatus(
        source: MemorySourceKind,
        sensitivity: Sensitivity,
        autoApproveExplicitNonSensitive: Bool
    ) -> ApprovalStatus {
        if sensitivity >= .sensitive { return .pending }
        switch source {
        case .userManualEntry:
            return .approved
        case .userStatement:
            return autoApproveExplicitNonSensitive ? .approved : .pending
        case .inferred, .document, .note, .journal:
            return .pending
        }
    }

    /// Detects near-duplicate memories using Jaccard token similarity (threshold 0.72).
    public func findDuplicate(candidate: String, existing: [MemoryFactSnapshot], threshold: Double = 0.72) -> MemoryFactSnapshot? {
        let candTokens = Set(TextNormalizer.indexTokens(candidate))
        guard !candTokens.isEmpty else { return nil }
        var best: (MemoryFactSnapshot, Double)?
        for item in existing where item.approvalStatus != .rejected {
            let tokens = Set(TextNormalizer.indexTokens(item.content))
            guard !tokens.isEmpty else { continue }
            let inter = Double(candTokens.intersection(tokens).count)
            let union = Double(candTokens.union(tokens).count)
            let jaccard = inter / union
            if jaccard >= threshold, jaccard > (best?.1 ?? 0) {
                best = (item, jaccard)
            }
        }
        return best?.0
    }
}

// MARK: - RAG / Knowledge Retrieval (BM25 + Optional Cosine Vector Hybrid)

public struct KnowledgeChunkSnapshot: Sendable, Identifiable, Equatable, Codable {
    public var id: UUID
    public var sourceID: UUID
    public var sourceType: SourceType
    public var sourceTitle: String
    public var sourceDate: Date
    public var category: KnowledgeCategory
    public var chunkIndex: Int
    public var text: String
    /// Optional dense embedding vector (e.g. from backend pgvector or on-device NLEmbedding).
    public var embedding: [Float]?

    public enum SourceType: String, Codable, Sendable {
        case note, document, journal, project, memory
    }

    public init(
        id: UUID = UUID(),
        sourceID: UUID,
        sourceType: SourceType,
        sourceTitle: String,
        sourceDate: Date,
        category: KnowledgeCategory = .documents,
        chunkIndex: Int = 0,
        text: String,
        embedding: [Float]? = nil
    ) {
        self.id = id
        self.sourceID = sourceID
        self.sourceType = sourceType
        self.sourceTitle = sourceTitle
        self.sourceDate = sourceDate
        self.category = category
        self.chunkIndex = chunkIndex
        self.text = text
        self.embedding = embedding
    }
}

public struct RetrievedCitation: Sendable, Identifiable, Equatable {
    public var id: UUID { chunk.id }
    public var chunk: KnowledgeChunkSnapshot
    public var score: Double
    public var excerpt: String

    /// Formatted source attribution required by spec §14.
    public func formattedAttribution(language: AppLanguage, calendar: Calendar = .current) -> String {
        let df = DateFormatter()
        df.calendar = calendar
        df.locale = Locale(identifier: language.localeIdentifier)
        df.dateStyle = .medium
        df.timeStyle = .none
        let dateStr = df.string(from: chunk.sourceDate)
        return "[\(chunk.sourceTitle) — \(dateStr)]"
    }
}

/// Deterministic chunker + hybrid lexical (BM25) / vector (cosine) retriever for local-first RAG.
public struct KnowledgeRetriever: Sendable {
    public init() {}

    /// Splits a document into overlapping paragraph-aware chunks suitable for retrieval.
    public func chunkText(
        _ text: String,
        sourceID: UUID,
        sourceType: KnowledgeChunkSnapshot.SourceType,
        sourceTitle: String,
        sourceDate: Date,
        category: KnowledgeCategory = .documents,
        maxCharacters: Int = 550,
        overlap: Int = 80
    ) -> [KnowledgeChunkSnapshot] {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n").trimmed
        guard !normalized.isEmpty else { return [] }
        let paragraphs = normalized.components(separatedBy: "\n\n").map(\.trimmed).filter { !$0.isEmpty }
        var buffers: [String] = []
        var current = ""

        for para in paragraphs {
            if current.isEmpty {
                if para.count <= maxCharacters {
                    current = para
                } else {
                    buffers.append(contentsOf: sliceLongText(para, maxCharacters: maxCharacters, overlap: overlap))
                }
            } else if current.count + 2 + para.count <= maxCharacters {
                current += "\n\n" + para
            } else {
                buffers.append(current)
                if para.count <= maxCharacters {
                    let tail = String(current.suffix(overlap)).trimmed
                    current = tail.isEmpty ? para : (tail + "\n" + para)
                } else {
                    buffers.append(contentsOf: sliceLongText(para, maxCharacters: maxCharacters, overlap: overlap))
                    current = ""
                }
            }
        }
        if !current.isEmpty { buffers.append(current) }

        return buffers.enumerated().map { idx, chunk in
            KnowledgeChunkSnapshot(
                sourceID: sourceID,
                sourceType: sourceType,
                sourceTitle: sourceTitle,
                sourceDate: sourceDate,
                category: category,
                chunkIndex: idx,
                text: chunk
            )
        }
    }

    private func sliceLongText(_ text: String, maxCharacters: Int, overlap: Int) -> [String] {
        var result: [String] = []
        var start = text.startIndex
        while start < text.endIndex {
            let end = text.index(start, offsetBy: maxCharacters, limitedBy: text.endIndex) ?? text.endIndex
            result.append(String(text[start ..< end]).trimmed)
            if end == text.endIndex { break }
            let step = max(1, maxCharacters - overlap)
            start = text.index(start, offsetBy: step, limitedBy: text.endIndex) ?? text.endIndex
        }
        return result.filter { !$0.isEmpty }
    }

    /// Hybrid BM25 + Cosine Vector search returning top-K attributed citations.
    public func search(
        query: String,
        queryEmbedding: [Float]? = nil,
        in chunks: [KnowledgeChunkSnapshot],
        limit: Int = 5,
        minimumScore: Double = 0.05
    ) -> [RetrievedCitation] {
        guard !chunks.isEmpty else { return [] }
        let queryTerms = TextNormalizer.indexTokens(query)
        let rawQuery = TextNormalizer.normalize(query).trimmed
        guard !queryTerms.isEmpty || queryEmbedding != nil else { return [] }

        // Precompute document token frequencies for BM25
        let docsTokens: [[String]] = chunks.map { TextNormalizer.indexTokens($0.sourceTitle + " " + $0.text) }
        let n = Double(chunks.count)
        let avgdl = max(1.0, Double(docsTokens.reduce(0) { $0 + $1.count }) / n)

        var df: [String: Int] = [:]
        for tokens in docsTokens {
            for term in Set(tokens) { df[term, default: 0] += 1 }
        }

        let k1 = 1.5
        let b = 0.75
        var scored: [RetrievedCitation] = []

        for (i, chunk) in chunks.enumerated() {
            let tokens = docsTokens[i]
            let dl = Double(tokens.count)
            var tf: [String: Int] = [:]
            for t in tokens { tf[t, default: 0] += 1 }

            var bm25 = 0.0
            for q in queryTerms {
                let freq = Double(tf[q] ?? 0)
                guard freq > 0 else { continue }
                let docFreq = Double(df[q] ?? 0)
                let idf = log((n - docFreq + 0.5) / (docFreq + 0.5) + 1.0)
                bm25 += idf * ((freq * (k1 + 1.0)) / (freq + k1 * (1.0 - b + b * dl / avgdl)))
            }

            // Title boost for exact or partial phrase hits
            let normTitle = TextNormalizer.normalize(chunk.sourceTitle)
            if !rawQuery.isEmpty && normTitle.contains(rawQuery) {
                bm25 += 2.0
            }

            var cosine = 0.0
            if let qv = queryEmbedding, let dv = chunk.embedding, qv.count == dv.count, !qv.isEmpty {
                cosine = max(0, Self.cosineSimilarity(qv, dv))
            }

            let combined = (queryEmbedding != nil) ? (bm25 * 0.55 + cosine * 3.0) : bm25
            if combined >= minimumScore {
                let excerpt = String(chunk.text.prefix(240)).trimmed
                scored.append(RetrievedCitation(chunk: chunk, score: combined, excerpt: excerpt))
            }
        }

        return scored.sorted { $0.score > $1.score }.prefix(limit).map { $0 }
    }

    public static func cosineSimilarity(_ a: [Float], _ b: [Float]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        var dot = 0.0, magA = 0.0, magB = 0.0
        for i in 0 ..< a.count {
            let x = Double(a[i]), y = Double(b[i])
            dot += x * y
            magA += x * x
            magB += y * y
        }
        let denom = sqrt(magA) * sqrt(magB)
        return denom > 0 ? dot / denom : 0
    }
}
