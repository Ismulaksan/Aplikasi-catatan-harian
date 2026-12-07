import SwiftUI
import DayNoteCore

/// Reusable Hybrid Design rounded card container.
public struct DayNoteCard<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    private let padding: CGFloat
    private let content: Content

    public init(padding: CGFloat = 16, @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.content = content()
    }

    public var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(DayNoteTheme.surface(scheme))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(DayNoteTheme.border(scheme), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(scheme == .dark ? 0.24 : 0.04), radius: 10, x: 0, y: 4)
    }
}

public struct PriorityPill: View {
    public let priority: TaskPriority
    public let language: AppLanguage

    public init(priority: TaskPriority, language: AppLanguage = .indonesian) {
        self.priority = priority
        self.language = language
    }

    public var body: some View {
        Text(priority.title(language))
            .font(DayNoteTypography.badge)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.16), in: Capsule())
            .foregroundStyle(color)
    }

    private var color: Color {
        switch priority {
        case .urgent: DayNoteTheme.urgentColor
        case .high: DayNoteTheme.highColor
        case .medium: DayNoteTheme.mediumColor
        case .low: DayNoteTheme.lowColor
        }
    }
}

public struct RiskPill: View {
    public let risk: RiskLevel

    public init(risk: RiskLevel) { self.risk = risk }

    public var body: some View {
        let color: Color = switch risk {
        case .low: DayNoteTheme.lowColor
        case .medium: DayNoteTheme.warningColor
        case .high: DayNoteTheme.urgentColor
        }
        Text(risk.rawValue.uppercased())
            .font(DayNoteTypography.badge)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.18), in: Capsule())
            .foregroundStyle(color)
    }
}

public struct StatusBadge: View {
    public let text: String
    public let systemImage: String
    public let tint: Color

    public init(text: String, systemImage: String, tint: Color) {
        self.text = text
        self.systemImage = systemImage
        self.tint = tint
    }

    public var body: some View {
        Label(text, systemImage: systemImage)
            .font(DayNoteTypography.caption)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(tint.opacity(0.14), in: Capsule())
            .foregroundStyle(tint)
    }
}
