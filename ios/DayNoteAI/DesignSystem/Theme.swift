import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Hybrid Design System combining Apple Premium Minimalism and Futuristic AI Experience (spec §22).
public enum DayNoteTheme {
    // MARK: - Adaptive Palette

    public static func background(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.043, green: 0.063, blue: 0.125) // Deep Navy #0B1020
            : Color(red: 0.976, green: 0.973, blue: 0.965) // Warm White #F9F8F6
    }

    public static func surface(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.082, green: 0.106, blue: 0.180) // Dark Graphite #151B2E
            : Color.white                                  // Clean White #FFFFFF
    }

    public static func elevatedSurface(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.118, green: 0.149, blue: 0.243)
            : Color(red: 0.953, green: 0.949, blue: 0.969)
    }

    public static func primary(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.486, green: 0.361, blue: 1.000) // Electric Violet #7C5CFF
            : Color(red: 0.357, green: 0.129, blue: 0.714) // Deep Violet #5B21B6
    }

    public static func secondary(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.231, green: 0.510, blue: 0.965) // Blue #3B82F6
            : Color(red: 0.231, green: 0.431, blue: 0.647) // Muted Blue #3B6EA5
    }

    public static func highlight(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.718, green: 0.580, blue: 0.957) // Soft Purple #B794F4
            : Color(red: 0.486, green: 0.361, blue: 1.000)
    }

    public static func primaryText(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.95, green: 0.96, blue: 0.99)
            : Color(red: 0.110, green: 0.122, blue: 0.165) // Dark Graphite #1C1F2A
    }

    public static func secondaryText(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.65, green: 0.70, blue: 0.82)
            : Color(red: 0.38, green: 0.41, blue: 0.49)
    }

    public static func border(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.09)
            : Color.black.opacity(0.07)
    }

    public static func aiGradient(_ scheme: ColorScheme) -> LinearGradient {
        LinearGradient(
            colors: [primary(scheme), secondary(scheme), highlight(scheme)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    // MARK: - Semantic Status Colors

    public static let urgentColor = Color(red: 0.94, green: 0.27, blue: 0.27)
    public static let highColor = Color(red: 0.96, green: 0.55, blue: 0.15)
    public static let mediumColor = Color(red: 0.23, green: 0.51, blue: 0.96)
    public static let lowColor = Color(red: 0.16, green: 0.71, blue: 0.49)
    public static let warningColor = Color(red: 0.92, green: 0.66, blue: 0.12)
}

/// Accessible Dynamic Type scale built on SF Pro.
public enum DayNoteTypography {
    public static let displayTitle = Font.system(.largeTitle, design: .rounded, weight: .bold)
    public static let sectionTitle = Font.system(.title3, design: .default, weight: .semibold)
    public static let cardTitle = Font.system(.headline, design: .default, weight: .semibold)
    public static let body = Font.system(.body, design: .default, weight: .regular)
    public static let subheadline = Font.system(.subheadline, design: .default, weight: .regular)
    public static let caption = Font.system(.caption, design: .default, weight: .medium)
    public static let badge = Font.system(.caption2, design: .rounded, weight: .semibold)
}

@MainActor
public enum DayNoteHaptics {
    public static func impact(_ style: Style = .light, enabled: Bool = true) {
        guard enabled else { return }
        #if canImport(UIKit)
        let uiStyle: UIImpactFeedbackGenerator.FeedbackStyle
        switch style {
        case .light: uiStyle = .light
        case .medium: uiStyle = .medium
        case .soft: uiStyle = .soft
        }
        let generator = UIImpactFeedbackGenerator(style: uiStyle)
        generator.impactOccurred()
        #endif
    }

    public static func success(enabled: Bool = true) {
        guard enabled else { return }
        #if canImport(UIKit)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        #endif
    }

    public enum Style { case light, medium, soft }
}
