import SwiftUI
import DayNoteCore

/// Futuristic interactive AI Orb visualization supporting all states:
/// Idle, Listening, Thinking, Speaking, Executing, and Confirmation Required (spec §22.1).
/// Honours Accessibility Reduce Motion and VoiceOver.
public struct AIOrbView: View {
    public let state: AIOrbState
    public let audioLevel: Double
    public var size: CGFloat = 112
    public var onTap: (() -> Void)? = nil

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulsePhase: Bool = false
    @State private var rotationAngle: Double = 0

    public init(state: AIOrbState, audioLevel: Double = 0, size: CGFloat = 112, onTap: (() -> Void)? = nil) {
        self.state = state
        self.audioLevel = audioLevel
        self.size = size
        self.onTap = onTap
    }

    public var body: some View {
        Button {
            onTap?()
        } label: {
            ZStack {
                // Outer ambient glow halo
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [stateAccentColor.opacity(0.42), stateAccentColor.opacity(0.0)],
                            center: .center,
                            startRadius: size * 0.25,
                            endRadius: size * 0.72
                        )
                    )
                    .frame(width: size * haloScale, height: size * haloScale)

                // Rotating conic orbital ring
                Circle()
                    .strokeBorder(
                        AngularGradient(
                            colors: [
                                DayNoteTheme.primary(scheme),
                                DayNoteTheme.secondary(scheme),
                                DayNoteTheme.highlight(scheme),
                                stateAccentColor,
                                DayNoteTheme.primary(scheme),
                            ],
                            center: .center
                        ),
                        lineWidth: state == .idle ? 2.5 : 4.0
                    )
                    .frame(width: size * 0.92, height: size * 0.92)
                    .rotationEffect(.degrees(reduceMotion ? 0 : rotationAngle))

                // Core glassmorphic sphere
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [
                                DayNoteTheme.primary(scheme).opacity(0.95),
                                DayNoteTheme.secondary(scheme).opacity(0.88),
                                stateAccentColor.opacity(0.9),
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: size * 0.76, height: size * 0.76)
                    .overlay(
                        Circle()
                            .stroke(Color.white.opacity(0.35), lineWidth: 1)
                    )
                    .shadow(color: stateAccentColor.opacity(0.45), radius: 18, x: 0, y: 6)

                // State icon inside orb
                Image(systemName: stateIcon)
                    .font(.system(size: size * 0.26, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: size * 1.35, height: size * 1.35)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("DayNote AI Assistant Orb")
        .accessibilityValue(state.rawValue)
        .accessibilityHint("Double tap to toggle voice conversation")
        .onAppear { startAnimations() }
        .onChange(of: state) { _, _ in startAnimations() }
    }

    private var haloScale: CGFloat {
        if reduceMotion { return 1.15 }
        switch state {
        case .listening: return 1.15 + CGFloat(min(max(audioLevel, 0), 1)) * 0.35
        case .speaking, .executing: return pulsePhase ? 1.34 : 1.12
        case .thinking: return pulsePhase ? 1.28 : 1.08
        case .confirmationRequired: return 1.25
        case .idle: return pulsePhase ? 1.18 : 1.06
        }
    }

    private var stateAccentColor: Color {
        switch state {
        case .idle: DayNoteTheme.primary(scheme)
        case .listening: Color(red: 0.20, green: 0.78, blue: 0.98)
        case .thinking: DayNoteTheme.highlight(scheme)
        case .speaking: DayNoteTheme.secondary(scheme)
        case .executing: DayNoteTheme.lowColor
        case .confirmationRequired: DayNoteTheme.warningColor
        }
    }

    private var stateIcon: String {
        switch state {
        case .idle: "sparkles"
        case .listening: "waveform"
        case .thinking: "brain.head.profile"
        case .speaking: "speaker.wave.2.fill"
        case .executing: "bolt.fill"
        case .confirmationRequired: "hand.raised.fill"
        }
    }

    private func startAnimations() {
        guard !reduceMotion else { return }
        withAnimation(.easeInOut(duration: state == .idle ? 2.4 : 0.9).repeatForever(autoreverses: true)) {
            pulsePhase.toggle()
        }
        withAnimation(.linear(duration: state == .thinking || state == .executing ? 2.5 : 10.0).repeatForever(autoreverses: false)) {
            rotationAngle += 360
        }
    }
}
