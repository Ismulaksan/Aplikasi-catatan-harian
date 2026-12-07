import SwiftUI

/// Animated audio waveform reacting to real microphone RMS metering (spec §22).
/// Falls back to a clean static indicator when Reduce Motion is enabled.
public struct AudioWaveformView: View {
    public let level: Double
    public let isActive: Bool
    public var barCount: Int = 16

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(level: Double, isActive: Bool, barCount: Int = 16) {
        self.level = level
        self.isActive = isActive
        self.barCount = barCount
    }

    public var body: some View {
        HStack(spacing: 4) {
            ForEach(0 ..< barCount, id: \.self) { index in
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(DayNoteTheme.aiGradient(scheme))
                    .frame(width: 4, height: barHeight(for: index))
                    .animation(reduceMotion ? nil : .spring(response: 0.18, dampingFraction: 0.7), value: level)
            }
        }
        .frame(height: 36)
        .accessibilityHidden(true)
    }

    private func barHeight(for index: Int) -> CGFloat {
        guard isActive else { return 6 }
        let center = Double(barCount - 1) / 2.0
        let distance = abs(Double(index) - center) / max(1.0, center)
        let envelope = max(0.2, 1.0 - distance * 0.75)
        let clamped = min(1.0, max(0.12, level))
        return CGFloat(6.0 + clamped * envelope * 30.0)
    }
}
