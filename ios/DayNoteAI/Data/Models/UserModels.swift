import Foundation
import SwiftData
import DayNoteCore

// MARK: - 1. Users

@Model
public final class UserAccount {
    public var id: UUID = UUID()
    public var appleUserIdentifier: String?
    public var email: String?
    public var displayName: String = ""
    public var isLocalGuest: Bool = true
    public var lastSyncedAt: Date?
    public var createdAt: Date = Date()
    public var updatedAt: Date = Date()

    public init(
        id: UUID = UUID(),
        appleUserIdentifier: String? = nil,
        email: String? = nil,
        displayName: String = "",
        isLocalGuest: Bool = true
    ) {
        self.id = id
        self.appleUserIdentifier = appleUserIdentifier
        self.email = email
        self.displayName = displayName
        self.isLocalGuest = isLocalGuest
        self.createdAt = Date()
        self.updatedAt = Date()
    }
}

// MARK: - 2. UserProfiles

@Model
public final class UserProfile {
    public var id: UUID = UUID()
    public var userID: UUID = UUID()
    public var fullName: String = ""
    public var roleTitle: String = ""
    public var organization: String = ""
    public var bioSummary: String = ""
    public var primaryGoalsJSON: String = "[]"
    public var workStartHour: Int = 9
    public var workEndHour: Int = 17
    public var breakStartHour: Int = 12
    public var breakDurationMinutes: Int = 60
    public var timeZoneIdentifier: String = TimeZone.current.identifier
    public var createdAt: Date = Date()
    public var updatedAt: Date = Date()

    public init(userID: UUID, fullName: String = "", roleTitle: String = "", organization: String = "") {
        self.id = UUID()
        self.userID = userID
        self.fullName = fullName
        self.roleTitle = roleTitle
        self.organization = organization
        self.createdAt = Date()
        self.updatedAt = Date()
    }

    public var workPreferences: WorkSchedulePreferences {
        WorkSchedulePreferences(
            workStartHour: workStartHour,
            workEndHour: workEndHour,
            breakStartHour: breakStartHour,
            breakDurationMinutes: breakDurationMinutes
        )
    }
}

// MARK: - 3. UserPreferences

@Model
public final class UserPreference {
    public var id: UUID = UUID()
    public var userID: UUID = UUID()
    /// "system", "light", "dark"
    public var themeModeRaw: String = "system"
    public var personalityModeRaw: String = PersonalityMode.adaptive.rawValue
    public var languagePreferenceRaw: String = LanguagePreference.automatic.rawValue
    public var defaultLanguageRaw: String = AppLanguage.indonesian.rawValue
    public var routingModeRaw: String = PreferredRoutingMode.hybridAuto.rawValue
    public var cloudAIProcessingConsented: Bool = false
    public var cloudSyncEnabled: Bool = false
    public var backendBaseURLString: String = ""
    public var voiceEnabled: Bool = true
    public var voiceAutoSpeakReplies: Bool = true
    public var voiceSpeakingRate: Double = 0.5
    public var autoExtractTasksFromNotes: Bool = false
    public var hapticsEnabled: Bool = true
    public var createdAt: Date = Date()
    public var updatedAt: Date = Date()

    public init(userID: UUID) {
        self.id = UUID()
        self.userID = userID
        self.createdAt = Date()
        self.updatedAt = Date()
    }

    public var personalityMode: PersonalityMode {
        get { PersonalityMode(rawValue: personalityModeRaw) ?? .adaptive }
        set { personalityModeRaw = newValue.rawValue; updatedAt = Date() }
    }

    public var languagePreference: LanguagePreference {
        get { LanguagePreference(rawValue: languagePreferenceRaw) ?? .automatic }
        set { languagePreferenceRaw = newValue.rawValue; updatedAt = Date() }
    }

    public var defaultLanguage: AppLanguage {
        get { AppLanguage(rawValue: defaultLanguageRaw) ?? .indonesian }
        set { defaultLanguageRaw = newValue.rawValue; updatedAt = Date() }
    }

    public var routingMode: PreferredRoutingMode {
        get { PreferredRoutingMode(rawValue: routingModeRaw) ?? .hybridAuto }
        set { routingModeRaw = newValue.rawValue; updatedAt = Date() }
    }
}

// MARK: - 4. AutonomyRules

@Model
public final class AutonomyRule {
    public var id: UUID = UUID()
    public var userID: UUID = UUID()
    public var autoExecuteLowRisk: Bool = true
    public var autoExecuteAuthorizedMemoryWrites: Bool = false
    public var confirmMediumRisk: Bool = true
    public var allowAutoTaskExtractionFromNotes: Bool = false
    public var allowedScopesCSV: String = "notes,tasks,reminders,journal,projects,calendar.internal,documents,reports,writing,memory"
    public var createdAt: Date = Date()
    public var updatedAt: Date = Date()

    public init(userID: UUID) {
        self.id = UUID()
        self.userID = userID
        self.createdAt = Date()
        self.updatedAt = Date()
    }

    public var configuration: AutonomyConfiguration {
        get {
            let scopes = Set(allowedScopesCSV.split(separator: ",").map { String($0).trimmed }.filter { !$0.isEmpty })
            return AutonomyConfiguration(
                autoExecuteLowRisk: autoExecuteLowRisk,
                autoExecuteAuthorizedMemoryWrites: autoExecuteAuthorizedMemoryWrites,
                confirmMediumRisk: confirmMediumRisk,
                allowAutoTaskExtractionFromNotes: allowAutoTaskExtractionFromNotes,
                allowedScopes: scopes
            )
        }
        set {
            autoExecuteLowRisk = newValue.autoExecuteLowRisk
            autoExecuteAuthorizedMemoryWrites = newValue.autoExecuteAuthorizedMemoryWrites
            confirmMediumRisk = newValue.confirmMediumRisk
            allowAutoTaskExtractionFromNotes = newValue.allowAutoTaskExtractionFromNotes
            allowedScopesCSV = newValue.allowedScopes.sorted().joined(separator: ",")
            updatedAt = Date()
        }
    }
}

// MARK: - 21. NotificationPreferences

@Model
public final class NotificationPreference {
    public var id: UUID = UUID()
    public var userID: UUID = UUID()
    public var morningBriefingEnabled: Bool = true
    public var morningBriefingHour: Int = 7
    public var morningBriefingMinute: Int = 30
    public var deadlineAlertsEnabled: Bool = true
    public var taskRemindersEnabled: Bool = true
    public var eveningReviewEnabled: Bool = true
    public var eveningReviewHour: Int = 20
    public var eveningReviewMinute: Int = 30
    public var weeklySummaryEnabled: Bool = true
    public var smartSuggestionsEnabled: Bool = true
    public var createdAt: Date = Date()
    public var updatedAt: Date = Date()

    public init(userID: UUID) {
        self.id = UUID()
        self.userID = userID
        self.createdAt = Date()
        self.updatedAt = Date()
    }
}
