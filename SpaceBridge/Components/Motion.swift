import SwiftUI

/// SpaceBridge's motion system. One place for timing so the whole app feels consistent.
///
/// Rules:
/// - Everything honors Reduce Motion (System Settings ▸ Accessibility ▸ Display).
/// - Nothing loops while the app is idle; continuous effects run only while work is in progress.
enum Motion {
    /// Default UI spring: quick, no overshoot you'd notice.
    static let spring = Animation.spring(response: 0.42, dampingFraction: 0.86)
    /// Playful spring for small elements (icons, badges).
    static let bouncy = Animation.spring(response: 0.38, dampingFraction: 0.62)
    /// Screen-to-screen changes.
    static let page = Animation.smooth(duration: 0.32)
    /// Number and chart updates.
    static let data = Animation.snappy(duration: 0.55)
    /// Long, eased reveal for hero elements (rings, capacity bars).
    static let reveal = Animation.timingCurve(0.22, 1, 0.36, 1, duration: 1.1)
    /// Delay between items in a staggered entrance.
    static let stagger: Double = 0.045
}

// MARK: - Entrance

/// Fades, lifts and un-blurs a view into place the first time it appears, optionally staggered.
private struct AppearEffect: ViewModifier {
    var index: Int
    var distance: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : distance)
            .scaleEffect(shown || reduceMotion ? 1 : 0.985, anchor: .top)
            .blur(radius: shown || reduceMotion ? 0 : 6)
            .onAppear {
                guard !shown else { return }
                if reduceMotion {
                    withAnimation(.easeOut(duration: 0.2)) { shown = true }
                } else {
                    withAnimation(Motion.spring.delay(Double(min(index, 12)) * Motion.stagger)) { shown = true }
                }
            }
    }
}

extension View {
    /// Animated entrance. Pass increasing indexes to stagger siblings.
    func appearAnimation(_ index: Int = 0, distance: CGFloat = 14) -> some View {
        modifier(AppearEffect(index: index, distance: distance))
    }
}

// MARK: - Hover

/// Lifts a card toward the pointer: slight scale, deeper shadow, brighter border.
private struct HoverLift: ViewModifier {
    var cornerRadius: CGFloat
    var tint: Color
    var scale: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .scaleEffect(hovering && !reduceMotion ? scale : 1)
            .shadow(color: .black.opacity(hovering ? 0.18 : 0.06), radius: hovering ? 14 : 4, y: hovering ? 8 : 2)
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(tint.opacity(hovering ? 0.55 : 0), lineWidth: 1)
            )
            .animation(Motion.spring, value: hovering)
            .onHover { hovering = $0 }
    }
}

extension View {
    func hoverLift(cornerRadius: CGFloat = 12, tint: Color = .accentColor, scale: CGFloat = 1.015) -> some View {
        modifier(HoverLift(cornerRadius: cornerRadius, tint: tint, scale: scale))
    }

    /// Cards gently fade and shrink as they scroll toward the edges.
    func scrollFade() -> some View {
        scrollTransition(.interactive, axis: .vertical) { content, phase in
            content
                .opacity(phase.isIdentity ? 1 : 0.55)
                .scaleEffect(phase.isIdentity ? 1 : 0.97)
        }
    }
}

// MARK: - Buttons

/// Press-down feedback for prominent buttons and tappable cards.
struct PressableButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(Motion.bouncy, value: configuration.isPressed)
    }
}

// MARK: - Numbers

/// A byte count that rolls digit-by-digit when it changes.
struct AnimatedBytes: View {
    var bytes: Int64
    var body: some View {
        Text(ByteFormatter.string(bytes))
            .monospacedDigit()
            .contentTransition(.numericText(value: Double(bytes)))
            .animation(Motion.data, value: bytes)
    }
}

/// An integer that rolls digit-by-digit when it changes.
struct AnimatedCount: View {
    var value: Int64
    var body: some View {
        Text(value.formatted())
            .monospacedDigit()
            .contentTransition(.numericText(value: Double(value)))
            .animation(Motion.data, value: value)
    }
}

// MARK: - Loading

/// Sweeping highlight for placeholders while content loads.
private struct Shimmer: ViewModifier {
    var active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase: CGFloat = -1

    @ViewBuilder
    func body(content: Content) -> some View {
        if active && !reduceMotion {
            content
                .overlay(
                    GeometryReader { geometry in
                        LinearGradient(colors: [.clear, .white.opacity(0.18), .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: geometry.size.width * 0.6)
                            .offset(x: phase * geometry.size.width * 1.4)
                    }
                    .mask(content)
                    .allowsHitTesting(false)
                )
                .onAppear {
                    phase = -1
                    withAnimation(.linear(duration: 1.3).repeatForever(autoreverses: false)) { phase = 1 }
                }
        } else {
            content
        }
    }
}

extension View {
    func shimmer(_ active: Bool = true) -> some View { modifier(Shimmer(active: active)) }
}

/// Rows of shimmering placeholders shown instead of a spinner.
struct SkeletonList: View {
    var rows = 8
    var body: some View {
        VStack(spacing: 10) {
            ForEach(0..<rows, id: \.self) { index in
                HStack(spacing: 12) {
                    RoundedRectangle(cornerRadius: 6).fill(.quaternary).frame(width: 22, height: 22)
                    RoundedRectangle(cornerRadius: 4).fill(.quaternary).frame(height: 12)
                        .frame(maxWidth: CGFloat([220, 160, 260, 190, 240][index % 5]))
                    Spacer()
                    RoundedRectangle(cornerRadius: 4).fill(.quaternary).frame(width: 64, height: 12)
                }
                .appearAnimation(index, distance: 6)
            }
        }
        .padding(16)
        .shimmer()
    }
}

// MARK: - Activity

/// Radar-style pulse used while scanning. Runs only while `active` is true.
struct PulseRings: View {
    var active: Bool
    var tint: Color = .accentColor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if active && !reduceMotion {
                ForEach(0..<3, id: \.self) { ring in
                    Circle()
                        .stroke(tint.opacity(0.5), lineWidth: 1.5)
                        .phaseAnimator([0.0, 1.0]) { view, phase in
                            view.scaleEffect(0.4 + phase * 1.1).opacity(1 - phase)
                        } animation: { _ in
                            .easeOut(duration: 1.8).delay(Double(ring) * 0.6)
                        }
                }
            }
            Circle().fill(tint.gradient).frame(width: 10, height: 10)
                .shadow(color: tint.opacity(0.7), radius: active ? 6 : 0)
        }
        .frame(width: 34, height: 34)
    }
}

/// Soft brand gradient used behind hero areas.
struct BrandGlow: View {
    var body: some View {
        ZStack {
            Circle().fill(Color.blue.opacity(0.22)).frame(width: 260).blur(radius: 70).offset(x: -120, y: -60)
            Circle().fill(Color.purple.opacity(0.18)).frame(width: 220).blur(radius: 70).offset(x: 160, y: 30)
            Circle().fill(Color.teal.opacity(0.14)).frame(width: 180).blur(radius: 60).offset(x: 20, y: 80)
        }
        // Fill the container so a clipShape applied by the caller matches the card, not the blobs' own small bounds
        // (otherwise the blur is cut into a visible rounded box in the middle of the card).
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(false)
    }
}
