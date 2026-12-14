import SwiftUI

/// A titled container with the standard card look used across the app.
struct SectionCard<Content: View, Accessory: View>: View {
    var title: String
    var systemImage: String?
    @ViewBuilder var accessory: () -> Accessory
    @ViewBuilder var content: () -> Content

    init(_ title: String, systemImage: String? = nil, @ViewBuilder accessory: @escaping () -> Accessory, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.systemImage = systemImage
        self.accessory = accessory
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                if let systemImage {
                    IconBadge(systemImage: systemImage, tint: .accentColor, size: 24)
                }
                Text(title).font(.headline)
                Spacer()
                accessory()
            }
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.separator.opacity(0.5)))
        .hoverLift(cornerRadius: 14, tint: .accentColor.opacity(0.6), scale: 1.0)
    }
}

/// SF Symbol in a soft tinted rounded square. Bounces when `trigger` changes.
struct IconBadge: View {
    var systemImage: String
    var tint: Color
    var size: CGFloat = 28
    var trigger: Bool = false

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: size * 0.5, weight: .semibold))
            .foregroundStyle(tint)
            .symbolEffect(.bounce, value: trigger)
            .frame(width: size, height: size)
            .background(tint.opacity(0.15), in: RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
    }
}

extension SectionCard where Accessory == EmptyView {
    init(_ title: String, systemImage: String? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.init(title, systemImage: systemImage, accessory: { EmptyView() }, content: content)
    }
}

/// A single headline figure with a tinted icon, rolling numbers and hover feedback.
struct MetricCard: View {
    var title: String
    var value: String
    var detail: String?
    var systemImage: String
    var tint: Color = .accentColor
    var action: (() -> Void)?
    @State private var hovering = false

    var body: some View {
        let card = VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                IconBadge(systemImage: systemImage, tint: tint, size: 26, trigger: hovering)
                Text(title).font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                if action != nil {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .offset(x: hovering ? 2 : 0)
                }
            }
            Text(value)
                .font(.system(.title2, design: .rounded).weight(.bold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .contentTransition(.numericText())
                .animation(Motion.data, value: value)
            if let detail {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .truncationMode(.middle)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 98, alignment: .topLeading)
        .background(
            LinearGradient(colors: [tint.opacity(hovering ? 0.14 : 0.07), .clear], startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.separator.opacity(0.5)))
        .hoverLift(cornerRadius: 14, tint: tint)
        .onHover { hovering = $0 }
        .animation(Motion.spring, value: hovering)

        if let action {
            Button(action: action) { card.contentShape(Rectangle()) }
                .buttonStyle(PressableButtonStyle())
                .help("Show details")
        } else {
            card
        }
    }
}

struct TintedLabelStyle: LabelStyle {
    var tint: Color
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon.foregroundStyle(tint)
            configuration.title
        }
    }
}

/// Horizontal capacity bar.
struct UsageBar: View {
    var fraction: Double
    var tint: Color = .accentColor
    var height: CGFloat = 10
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let clamped = max(0, min(1, fraction.isFinite ? fraction : 0))
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule().fill(tint.gradient)
                    .frame(width: (shown || reduceMotion ? clamped : 0) * geometry.size.width)
                    .shadow(color: tint.opacity(0.35), radius: 3)
            }
        }
        .frame(height: height)
        .animation(Motion.reveal, value: clamped)
        .onAppear { withAnimation(Motion.reveal) { shown = true } }
        .accessibilityElement()
        .accessibilityValue(PercentFormatter.string(fraction))
    }
}

/// Text-style block meter, e.g. ██████████░░░░ for memory pressure.
struct PressureMeter: View {
    var fraction: Double
    var label: String
    var tint: Color

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 2) {
                ForEach(0..<20, id: \.self) { index in
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Double(index) / 20 < fraction ? AnyShapeStyle(tint.gradient) : AnyShapeStyle(HierarchicalShapeStyle.quaternary))
                        .frame(width: 10, height: 16)
                        .animation(Motion.data.delay(Double(index) * 0.015), value: fraction)
                }
            }
            Text(label).font(.headline).foregroundStyle(tint)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Memory pressure \(label)")
    }
}

/// Placeholder shown when a screen needs scan data first.
struct ScanRequiredView: View {
    @Environment(AppModel.self) private var model
    var title = "No scan data yet"
    var message = "Scan your Mac to see what's using space. Scanning is read-only and runs on this Mac only."

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: "internaldrive")
        } description: {
            Text(message)
        } actions: {
            Button("Scan Mac") { model.scan.startScan() }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(model.scan.isScanning || model.database == nil)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .appearAnimation()
    }
}

struct PrivacyNotice: View {
    var compact = false
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "lock.shield.fill").foregroundStyle(.green).font(compact ? .body : .title3)
            VStack(alignment: .leading, spacing: 2) {
                Text("Works offline. Your data stays on this Mac.").font(.subheadline.weight(.semibold))
                Text(compact ? "Nothing is uploaded — not even to the developer."
                     : "SpaceBridge does not upload your files or filesystem information. No one — including the developer — can see or share your data.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

extension StorageCategory {
    var color: Color {
        switch self {
        case .other: return .gray
        case .applications: return .blue
        case .documents: return .indigo
        case .downloads: return .cyan
        case .desktop: return .teal
        case .photos: return .pink
        case .videos: return .purple
        case .music: return .red
        case .developer: return .orange
        case .xcode: return Color(red: 0.20, green: 0.55, blue: 0.95)
        case .docker: return Color(red: 0.10, green: 0.60, blue: 0.85)
        case .nodeJS: return .green
        case .npm: return Color(red: 0.80, green: 0.20, blue: 0.20)
        case .yarn: return Color(red: 0.17, green: 0.55, blue: 0.75)
        case .pnpm: return Color(red: 0.95, green: 0.65, blue: 0.10)
        case .git: return Color(red: 0.94, green: 0.32, blue: 0.20)
        case .caches: return .yellow
        case .logs: return .brown
        case .iOSBackups: return .mint
        case .android: return Color(red: 0.24, green: 0.70, blue: 0.40)
        case .virtualMachines: return Color(red: 0.45, green: 0.35, blue: 0.75)
        case .archives: return Color(red: 0.60, green: 0.50, blue: 0.35)
        case .system: return Color(white: 0.45)
        case .trash: return Color(white: 0.65)
        case .mail: return Color(red: 0.25, green: 0.45, blue: 0.85)
        case .cloudStorage: return Color(red: 0.40, green: 0.70, blue: 0.95)
        }
    }
}
