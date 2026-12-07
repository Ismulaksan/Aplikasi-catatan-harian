import Foundation
import SwiftData
import DayNoteCore

// MARK: - 19. AIActionLogs

@Model
public final class AIActionLog {
    public var id: UUID = UUID()
    public var actionID: UUID = UUID()
    public var userID: UUID = UUID()
    public var toolName: String = ""
    public var authorizationScope: String = ""
    public var riskLevelRaw: String = RiskLevel.low.rawValue
    public var executionStatusRaw: String = ExecutionStatus.proposed.rawValue
    public var parametersJSON: String = "{}"
    public var resultSummary: String = ""
    public var errorMessage: String?
    public var createdAt: Date = Date()
    public var updatedAt: Date = Date()

    public init(
        actionID: UUID,
        userID: UUID,
        toolName: String,
        authorizationScope: String,
        riskLevel: RiskLevel,
        status: ExecutionStatus,
        parametersJSON: String,
        resultSummary: String,
        errorMessage: String? = nil
    ) {
        self.id = UUID()
        self.actionID = actionID
        self.userID = userID
        self.toolName = toolName
        self.authorizationScope = authorizationScope
        self.riskLevelRaw = riskLevel.rawValue
        self.executionStatusRaw = status.rawValue
        self.parametersJSON = parametersJSON
        self.resultSummary = resultSummary
        self.errorMessage = errorMessage
        self.createdAt = Date()
        self.updatedAt = Date()
    }

    public var riskLevel: RiskLevel { RiskLevel(rawValue: riskLevelRaw) ?? .low }
    public var executionStatus: ExecutionStatus { ExecutionStatus(rawValue: executionStatusRaw) ?? .proposed }
}

// MARK: - 20. Integrations

public enum IntegrationProvider: String, Codable, CaseIterable, Sendable, Identifiable {
    case appleCalendar = "apple_calendar"
    case appleReminders = "apple_reminders"
    case iCloudSync = "icloud"
    case appleSiri = "siri_shortcuts"
    case appleWidgets = "widgets"
    case appleContacts = "contacts"
    case gmail = "gmail"
    case googleCalendar = "google_calendar"
    case cloudStorage = "cloud_storage"
    case documentServices = "document_services"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .appleCalendar: "Apple Calendar"
        case .appleReminders: "Apple Reminders"
        case .iCloudSync: "iCloud Sync"
        case .appleSiri: "Siri & App Shortcuts"
        case .appleWidgets: "Home Screen Widgets"
        case .appleContacts: "Apple Contacts"
        case .gmail: "Gmail"
        case .googleCalendar: "Google Calendar"
        case .cloudStorage: "Cloud Storage (Drive / iCloud Drive)"
        case .documentServices: "Document Services"
        }
    }

    public var isAppleEcosystem: Bool {
        switch self {
        case .appleCalendar, .appleReminders, .iCloudSync, .appleSiri, .appleWidgets, .appleContacts: true
        default: false
        }
    }

    public var iconName: String {
        switch self {
        case .appleCalendar: "calendar"
        case .appleReminders: "checklist"
        case .iCloudSync: "icloud"
        case .appleSiri: "waveform.circle"
        case .appleWidgets: "rectangle.grid.2x2"
        case .appleContacts: "person.crop.circle"
        case .gmail: "envelope"
        case .googleCalendar: "calendar.badge.clock"
        case .cloudStorage: "externaldrive.badge.icloud"
        case .documentServices: "doc.text.magnifyingglass"
        }
    }

    public var requiredExternalSetupNote: String {
        switch self {
        case .appleCalendar: "Uses native EventKit authorization on-device."
        case .appleReminders: "Uses native EventKit Reminders authorization on-device."
        case .iCloudSync: "Requires iCloud + CloudKit container entitlement in Xcode Signing & Capabilities."
        case .appleSiri: "Built-in via App Intents & AppShortcutsProvider."
        case .appleWidgets: "Built-in via WidgetKit extension sharing the App Group container."
        case .appleContacts: "Requires Contacts usage permission when enabled."
        case .gmail: "Pending OAuth 2.0 integration: configure GOOGLE_CLIENT_ID & backend /api/v1/integrations/connect."
        case .googleCalendar: "Pending OAuth 2.0 integration: configure GOOGLE_CLIENT_ID & backend /api/v1/integrations/connect."
        case .cloudStorage: "Pending OAuth / provider SDK setup; local file import works offline via Files."
        case .documentServices: "Pending external document API setup; local PDF/DOCX/TXT/MD/OCR extraction works offline."
        }
    }
}

public enum IntegrationConnectionStatus: String, Codable, Sendable {
    case connected
    case notConnected
    case permissionDenied
    case pendingConfiguration
    case syncError
}

@Model
public final class IntegrationConnection {
    public var id: UUID = UUID()
    public var userID: UUID = UUID()
    public var providerRaw: String = IntegrationProvider.appleCalendar.rawValue
    public var statusRaw: String = IntegrationConnectionStatus.notConnected.rawValue
    public var permissionsSummary: String = ""
    public var lastSyncedAt: Date?
    public var lastError: String?
    public var createdAt: Date = Date()
    public var updatedAt: Date = Date()

    public init(
        userID: UUID,
        provider: IntegrationProvider,
        status: IntegrationConnectionStatus = .notConnected,
        permissionsSummary: String = ""
    ) {
        self.id = UUID()
        self.userID = userID
        self.providerRaw = provider.rawValue
        self.statusRaw = status.rawValue
        self.permissionsSummary = permissionsSummary
        self.createdAt = Date()
        self.updatedAt = Date()
    }

    public var provider: IntegrationProvider {
        IntegrationProvider(rawValue: providerRaw) ?? .appleCalendar
    }

    public var status: IntegrationConnectionStatus {
        get { IntegrationConnectionStatus(rawValue: statusRaw) ?? .notConnected }
        set { statusRaw = newValue.rawValue; updatedAt = Date() }
    }
}

// MARK: - Complete 21-Entity Schema Registration

public enum DayNoteSchema {
    public static let allModels: [any PersistentModel.Type] = [
        UserAccount.self,
        UserProfile.self,
        UserPreference.self,
        AutonomyRule.self,
        NoteRecord.self,
        JournalEntry.self,
        TaskItem.self,
        SubtaskItem.self,
        ProjectRecord.self,
        ReminderRecord.self,
        CalendarReference.self,
        ConversationRecord.self,
        MessageRecord.self,
        MemoryFact.self,
        MemorySource.self,
        DocumentRecord.self,
        AttachmentRecord.self,
        KnowledgeChunk.self,
        AIActionLog.self,
        IntegrationConnection.self,
        NotificationPreference.self,
    ]
}
