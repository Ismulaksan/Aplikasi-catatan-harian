import Foundation
import DayNoteCore

/// Manages native Apple Ecosystem & modular external integrations (spec §20).
/// Never simulates fake connections: services requiring OAuth/backend setup accurately display
/// `.notConnected` or `.pendingConfiguration` with clear guidance.
@MainActor
public final class ExternalIntegrationManager: ObservableObject {
    @Published public private(set) var lastStatusMessage: String?

    public init() {}

    public func refreshStatuses(store: DayNoteStore, calendarService: CalendarService) {
        let connections = store.fetchIntegrations()
        for conn in connections {
            switch conn.provider {
            case .appleCalendar:
                conn.status = calendarService.isCalendarAuthorized ? .connected : .notConnected
                conn.permissionsSummary = calendarService.isCalendarAuthorized ? "Read & Confirmed Write (EventKit)" : "Not Authorized"
            case .appleReminders:
                conn.status = calendarService.isRemindersAuthorized ? .connected : .notConnected
                conn.permissionsSummary = calendarService.isRemindersAuthorized ? "EventKit Reminders Access" : "Not Authorized"
            case .appleSiri:
                conn.status = .connected
                conn.permissionsSummary = "App Intents & AppShortcutsProvider Active"
            case .appleWidgets:
                conn.status = .connected
                conn.permissionsSummary = "WidgetKit Extension Enabled"
            case .iCloudSync:
                let enabled = store.fetchPreferences().cloudSyncEnabled
                conn.status = enabled ? .pendingConfiguration : .notConnected
                conn.permissionsSummary = enabled ? "Requires iCloud Capability in Xcode Signing" : "Local-Only Storage"
            case .appleContacts:
                conn.status = .notConnected
                conn.permissionsSummary = "Optional — request when needed"
            case .gmail, .googleCalendar, .cloudStorage, .documentServices:
                if conn.status != .connected {
                    conn.status = .notConnected
                    conn.permissionsSummary = "Requires OAuth 2.0 & Backend Configuration"
                }
            }
        }
        store.save()
    }

    public func connect(provider: IntegrationProvider, store: DayNoteStore, calendarService: CalendarService) async {
        let connections = store.fetchIntegrations()
        guard let conn = connections.first(where: { $0.provider == provider }) else { return }

        switch provider {
        case .appleCalendar:
            let ok = await calendarService.requestCalendarAccess()
            conn.status = ok ? .connected : .permissionDenied
            conn.lastSyncedAt = ok ? Date() : nil
            conn.lastError = ok ? nil : "Calendar permission was denied in iOS Settings."
            lastStatusMessage = ok ? "Apple Calendar connected." : "Calendar access denied."
        case .appleReminders:
            let ok = await calendarService.requestRemindersAccess()
            conn.status = ok ? .connected : .permissionDenied
            conn.lastSyncedAt = ok ? Date() : nil
            conn.lastError = ok ? nil : "Reminders permission was denied in iOS Settings."
            lastStatusMessage = ok ? "Apple Reminders connected." : "Reminders access denied."
        case .appleSiri, .appleWidgets:
            conn.status = .connected
            lastStatusMessage = "\(provider.displayName) is built into DayNote AI."
        case .iCloudSync, .appleContacts, .gmail, .googleCalendar, .cloudStorage, .documentServices:
            // Transparently report missing external OAuth / capability setup (spec §20 & §32 #18).
            conn.status = .pendingConfiguration
            conn.lastError = provider.requiredExternalSetupNote
            lastStatusMessage = provider.requiredExternalSetupNote
        }
        conn.updatedAt = Date()
        store.save()
    }

    public func disconnect(provider: IntegrationProvider, store: DayNoteStore) {
        guard let conn = store.fetchIntegrations().first(where: { $0.provider == provider }) else { return }
        conn.status = .notConnected
        conn.lastSyncedAt = nil
        conn.lastError = nil
        conn.permissionsSummary = "Disconnected by user"
        conn.updatedAt = Date()
        store.save()
        lastStatusMessage = "\(provider.displayName) disconnected."
    }
}
