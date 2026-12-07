import Foundation
import SwiftData
import DayNoteCore

// MARK: - 12. Conversations

@Model
public final class ConversationRecord {
    public var id: UUID = UUID()
    public var userID: UUID = UUID()
    public var title: String = ""
    public var activeLanguageRaw: String = AppLanguage.indonesian.rawValue
    public var activePersonalityRaw: String = PersonalityMode.adaptive.rawValue
    public var isArchived: Bool = false
    public var createdAt: Date = Date()
    public var updatedAt: Date = Date()

    @Relationship(deleteRule: .cascade, inverse: \MessageRecord.conversation)
    public var messages: [MessageRecord]? = []

    public init(userID: UUID, title: String = "New Conversation", language: AppLanguage = .indonesian) {
        self.id = UUID()
        self.userID = userID
        self.title = title
        self.activeLanguageRaw = language.rawValue
        self.createdAt = Date()
        self.updatedAt = Date()
    }
}

// MARK: - 13. Messages

@Model
public final class MessageRecord {
    public var id: UUID = UUID()
    public var userID: UUID = UUID()
    /// "user", "assistant", "system"
    public var role: String = "user"
    public var content: String = ""
    public var agentUsed: String?
    public var inferenceTargetRaw: String?
    public var citationsSummary: String?
    public var actionID: UUID?
    public var createdAt: Date = Date()
    public var updatedAt: Date = Date()

    public var conversation: ConversationRecord?

    public init(
        userID: UUID,
        role: String,
        content: String,
        conversation: ConversationRecord? = nil,
        agentUsed: String? = nil,
        inferenceTargetRaw: String? = nil,
        citationsSummary: String? = nil,
        actionID: UUID? = nil
    ) {
        self.id = UUID()
        self.userID = userID
        self.role = role
        self.content = content
        self.conversation = conversation
        self.agentUsed = agentUsed
        self.inferenceTargetRaw = inferenceTargetRaw
        self.citationsSummary = citationsSummary
        self.actionID = actionID
        self.createdAt = Date()
        self.updatedAt = Date()
    }
}

// MARK: - 14. MemoryFacts

@Model
public final class MemoryFact {
    public var id: UUID = UUID()
    public var userID: UUID = UUID()
    public var content: String = ""
    public var categoryRaw: String = MemoryCategory.other.rawValue
    public var sourceKindRaw: String = MemorySourceKind.userStatement.rawValue
    public var confidence: Double = 0.9
    public var approvalStatusRaw: String = ApprovalStatus.pending.rawValue
    public var sensitivityRaw: String = Sensitivity.normal.rawValue
    public var expiresAt: Date?
    public var createdAt: Date = Date()
    public var updatedAt: Date = Date()

    @Relationship(deleteRule: .cascade, inverse: \MemorySource.memoryFact)
    public var sources: [MemorySource]? = []

    public init(
        userID: UUID,
        content: String,
        category: MemoryCategory,
        sourceKind: MemorySourceKind,
        confidence: Double = 0.9,
        approvalStatus: ApprovalStatus = .pending,
        sensitivity: Sensitivity = .normal,
        expiresAt: Date? = nil
    ) {
        self.id = UUID()
        self.userID = userID
        self.content = content
        self.categoryRaw = category.rawValue
        self.sourceKindRaw = sourceKind.rawValue
        self.confidence = confidence
        self.approvalStatusRaw = approvalStatus.rawValue
        self.sensitivityRaw = sensitivity.rawValue
        self.expiresAt = expiresAt
        self.createdAt = Date()
        self.updatedAt = Date()
    }

    public var category: MemoryCategory {
        get { MemoryCategory(rawValue: categoryRaw) ?? .other }
        set { categoryRaw = newValue.rawValue; updatedAt = Date() }
    }

    public var sourceKind: MemorySourceKind {
        get { MemorySourceKind(rawValue: sourceKindRaw) ?? .userStatement }
        set { sourceKindRaw = newValue.rawValue; updatedAt = Date() }
    }

    public var approvalStatus: ApprovalStatus {
        get { ApprovalStatus(rawValue: approvalStatusRaw) ?? .pending }
        set { approvalStatusRaw = newValue.rawValue; updatedAt = Date() }
    }

    public var sensitivity: Sensitivity {
        get { Sensitivity(rawValue: sensitivityRaw) ?? .normal }
        set { sensitivityRaw = newValue.rawValue; updatedAt = Date() }
    }

    public var snapshot: MemoryFactSnapshot {
        MemoryFactSnapshot(
            id: id,
            content: content,
            category: category,
            sourceKind: sourceKind,
            sourceTitle: sources?.first?.referenceTitle,
            confidence: confidence,
            approvalStatus: approvalStatus,
            sensitivity: sensitivity,
            expiresAt: expiresAt,
            createdAt: createdAt,
            updatedAt: updatedAt
        )
    }
}

// MARK: - 15. MemorySources

@Model
public final class MemorySource {
    public var id: UUID = UUID()
    public var userID: UUID = UUID()
    public var sourceTypeRaw: String = MemorySourceKind.userStatement.rawValue
    public var referenceID: UUID?
    public var referenceTitle: String = ""
    public var excerpt: String = ""
    public var createdAt: Date = Date()
    public var updatedAt: Date = Date()

    public var memoryFact: MemoryFact?

    public init(
        userID: UUID,
        sourceType: MemorySourceKind,
        referenceID: UUID? = nil,
        referenceTitle: String,
        excerpt: String = "",
        memoryFact: MemoryFact? = nil
    ) {
        self.id = UUID()
        self.userID = userID
        self.sourceTypeRaw = sourceType.rawValue
        self.referenceID = referenceID
        self.referenceTitle = referenceTitle
        self.excerpt = excerpt
        self.memoryFact = memoryFact
        self.createdAt = Date()
        self.updatedAt = Date()
    }
}

// MARK: - 16. Documents

@Model
public final class DocumentRecord {
    public var id: UUID = UUID()
    public var userID: UUID = UUID()
    public var title: String = ""
    public var fileName: String = ""
    public var fileExtension: String = ""
    public var localRelativePath: String = ""
    public var fileSizeBytes: Int64 = 0
    public var categoryRaw: String = KnowledgeCategory.documents.rawValue
    public var processingStatusRaw: String = DocumentProcessingStatus.imported.rawValue
    public var processingError: String?
    public var extractedText: String = ""
    public var aiSummary: String?
    public var projectID: UUID?
    public var createdAt: Date = Date()
    public var updatedAt: Date = Date()

    public init(
        userID: UUID,
        title: String,
        fileName: String,
        fileExtension: String,
        localRelativePath: String,
        fileSizeBytes: Int64,
        category: KnowledgeCategory = .documents,
        projectID: UUID? = nil
    ) {
        self.id = UUID()
        self.userID = userID
        self.title = title
        self.fileName = fileName
        self.fileExtension = fileExtension.lowercased()
        self.localRelativePath = localRelativePath
        self.fileSizeBytes = fileSizeBytes
        self.categoryRaw = category.rawValue
        self.projectID = projectID
        self.createdAt = Date()
        self.updatedAt = Date()
    }

    public var category: KnowledgeCategory {
        get { KnowledgeCategory(rawValue: categoryRaw) ?? .documents }
        set { categoryRaw = newValue.rawValue; updatedAt = Date() }
    }

    public var processingStatus: DocumentProcessingStatus {
        get { DocumentProcessingStatus(rawValue: processingStatusRaw) ?? .imported }
        set { processingStatusRaw = newValue.rawValue; updatedAt = Date() }
    }
}

// MARK: - 17. Attachments

@Model
public final class AttachmentRecord {
    public var id: UUID = UUID()
    public var userID: UUID = UUID()
    public var fileName: String = ""
    public var mimeType: String = "application/octet-stream"
    public var localRelativePath: String = ""
    public var isEncryptedAtRest: Bool = true
    public var fileSizeBytes: Int64 = 0
    public var linkedNoteID: UUID?
    public var linkedTaskID: UUID?
    public var linkedDocumentID: UUID?
    public var createdAt: Date = Date()
    public var updatedAt: Date = Date()

    public init(
        userID: UUID,
        fileName: String,
        mimeType: String,
        localRelativePath: String,
        fileSizeBytes: Int64,
        linkedNoteID: UUID? = nil,
        linkedTaskID: UUID? = nil,
        linkedDocumentID: UUID? = nil
    ) {
        self.id = UUID()
        self.userID = userID
        self.fileName = fileName
        self.mimeType = mimeType
        self.localRelativePath = localRelativePath
        self.fileSizeBytes = fileSizeBytes
        self.linkedNoteID = linkedNoteID
        self.linkedTaskID = linkedTaskID
        self.linkedDocumentID = linkedDocumentID
        self.createdAt = Date()
        self.updatedAt = Date()
    }
}

// MARK: - 18. KnowledgeChunks

@Model
public final class KnowledgeChunk {
    public var id: UUID = UUID()
    public var userID: UUID = UUID()
    public var sourceID: UUID = UUID()
    public var sourceTypeRaw: String = KnowledgeChunkSnapshot.SourceType.document.rawValue
    public var sourceTitle: String = ""
    public var sourceDate: Date = Date()
    public var categoryRaw: String = KnowledgeCategory.documents.rawValue
    public var chunkIndex: Int = 0
    public var contentText: String = ""
    public var embeddingData: Data?
    public var createdAt: Date = Date()
    public var updatedAt: Date = Date()

    public init(
        userID: UUID,
        sourceID: UUID,
        sourceType: KnowledgeChunkSnapshot.SourceType,
        sourceTitle: String,
        sourceDate: Date,
        category: KnowledgeCategory,
        chunkIndex: Int,
        contentText: String,
        embeddingData: Data? = nil
    ) {
        self.id = UUID()
        self.userID = userID
        self.sourceID = sourceID
        self.sourceTypeRaw = sourceType.rawValue
        self.sourceTitle = sourceTitle
        self.sourceDate = sourceDate
        self.categoryRaw = category.rawValue
        self.chunkIndex = chunkIndex
        self.contentText = contentText
        self.embeddingData = embeddingData
        self.createdAt = Date()
        self.updatedAt = Date()
    }

    public var snapshot: KnowledgeChunkSnapshot {
        KnowledgeChunkSnapshot(
            id: id,
            sourceID: sourceID,
            sourceType: KnowledgeChunkSnapshot.SourceType(rawValue: sourceTypeRaw) ?? .document,
            sourceTitle: sourceTitle,
            sourceDate: sourceDate,
            category: KnowledgeCategory(rawValue: categoryRaw) ?? .documents,
            chunkIndex: chunkIndex,
            text: contentText,
            embedding: decodeEmbedding(embeddingData)
        )
    }

    private func decodeEmbedding(_ data: Data?) -> [Float]? {
        guard let data, data.count >= 4, data.count % MemoryLayout<Float>.size == 0 else { return nil }
        return data.withUnsafeBytes { buf in
            Array(buf.bindMemory(to: Float.self))
        }
    }
}
