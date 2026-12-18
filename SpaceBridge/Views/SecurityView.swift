import AppKit
import Observation
import SwiftUI

/// Keeps the last security report while the user moves between screens.
@MainActor
@Observable
final class SecurityModel {
    var report: SecurityReport?
    var isScanning = false
    var current = ""

    func scan() async {
        guard !isScanning else { return }
        isScanning = true
        current = ""
        let progress: @Sendable (String) -> Void = { [weak self] step in
            Task { @MainActor in self?.current = step }
        }
        report = await Task.detached(priority: .userInitiated) {
            SecurityAuditor.run(progress: progress)
        }.value
        isScanning = false
    }
}

struct SecurityView: View {
    @Environment(AppModel.self) private var model
    @State private var showOK = false

    private var security: SecurityModel { model.security }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                SecuritySummary(report: security.report, isScanning: security.isScanning, current: security.current) {
                    Task { await security.scan() }
                }
                .appearAnimation(0)

                if let report = security.report {
                    Toggle("Show items that are OK", isOn: $showOK).toggleStyle(.switch).controlSize(.small)
                    ForEach(SecurityArea.allCases) { area in
                        let all = report.findings.filter { $0.area == area }
                        let shown = all.filter { showOK || $0.level != .ok }.sorted { $0.level < $1.level }
                        if !all.isEmpty {
                            SectionCard(area.rawValue, systemImage: area.symbolName) {
                                AreaBadge(findings: all)
                            } content: {
                                Text(area.explanation).font(.caption).foregroundStyle(.secondary)
                                if shown.isEmpty {
                                    Label("Nothing needs attention here.", systemImage: "checkmark.circle.fill")
                                        .font(.callout).foregroundStyle(.green)
                                }
                                ForEach(shown) { finding in
                                    SecurityRow(finding: finding)
                                    if finding.id != shown.last?.id { Divider() }
                                }
                            }
                        }
                    }
                }
            }
            .padding(16)
        }
        .navigationTitle("Security")
        .toolbar {
            Button { Task { await security.scan() } } label: { Label("Scan Again", systemImage: "arrow.clockwise") }
                .disabled(security.isScanning)
        }
        .task { if security.report == nil { await security.scan() } }
    }
}

private struct SecuritySummary: View {
    var report: SecurityReport?
    var isScanning: Bool
    var current: String
    var scan: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 14) {
                IconBadge(systemImage: headlineSymbol, tint: headlineColor, size: 44, trigger: isScanning)
                VStack(alignment: .leading, spacing: 4) {
                    Text(headline).font(.title2.weight(.bold))
                    Text(subtitle).font(.callout).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Button(isScanning ? "Scanning…" : "Scan Again", action: scan).disabled(isScanning)
            }
            if isScanning {
                HStack { ProgressView().controlSize(.small); Text("Checking \(current)…").foregroundStyle(.secondary) }
            } else if let report {
                HStack(spacing: 24) {
                    figure("Risky", report.count(.risky), .red)
                    figure("Review", report.count(.review), .orange)
                    figure("OK", report.count(.ok), .green)
                    Spacer(minLength: 0)
                }
            }
            Label("SpaceBridge looks for signs of malware and unwanted access: risky settings, remote-control apps, apps that can watch your screen or keystrokes, suspicious startup items and broken app signatures. It isn't a full antivirus; macOS's built-in XProtect checks files against Apple's list of known malware. Everything is checked on this Mac, nothing is changed without asking, and nothing is sent anywhere.",
                  systemImage: "lock.shield")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .background(BrandGlow().clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.separator.opacity(0.5)))
    }

    private var headline: String {
        guard let report else { return isScanning ? "Checking your Mac…" : "Security check" }
        let risky = report.count(.risky), review = report.count(.review)
        if risky > 0 { return "\(risky) risky item\(risky == 1 ? "" : "s") found" }
        if review > 0 { return "No threats found · \(review) to review" }
        return "No threats found"
    }

    private var subtitle: String {
        guard let report else { return "Checks protection settings, remote access, privacy permissions, startup items and app signatures." }
        return "Last checked " + report.date.formatted(date: .omitted, time: .shortened) + ". Review items are usually fine; just make sure you recognise them."
    }

    private var headlineSymbol: String {
        guard let report else { return "shield" }
        if report.count(.risky) > 0 { return "exclamationmark.shield.fill" }
        return report.count(.review) > 0 ? "checkmark.shield" : "checkmark.shield.fill"
    }

    private var headlineColor: Color {
        guard let report else { return .accentColor }
        if report.count(.risky) > 0 { return .red }
        return report.count(.review) > 0 ? .orange : .green
    }

    private func figure(_ title: String, _ count: Int, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                Circle().fill(tint).frame(width: 7, height: 7)
                Text(title).font(.caption).foregroundStyle(.secondary)
            }
            AnimatedCount(value: Int64(count)).font(.title2.weight(.bold))
        }
    }
}

private struct AreaBadge: View {
    var findings: [SecurityFinding]

    var body: some View {
        let worst = findings.map(\.level).min() ?? .ok
        let count = findings.filter { $0.level == worst }.count
        Label(worst == .ok ? "OK" : "\(count) \(worst.title)", systemImage: worst.symbolName)
            .font(.caption.weight(.semibold))
            .foregroundStyle(worst.color)
    }
}

private struct SecurityRow: View {
    @Environment(AppModel.self) private var model
    var finding: SecurityFinding

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: finding.level.symbolName).frame(width: 22).foregroundStyle(finding.level.color)
            if let path = finding.path, finding.area == .apps || finding.area == .permissions || finding.area == .remoteAccess,
               FileManager.default.fileExists(atPath: path) {
                Image(nsImage: FinderActions.icon(for: path)).resizable().frame(width: 20, height: 20)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(finding.title).fontWeight(.medium)
                Text(finding.detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if let path = finding.path {
                    Text(path.abbreviatingHome).font(.caption2.monospaced()).foregroundStyle(.tertiary)
                        .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 6) {
                Text(finding.level.title).font(.caption.weight(.bold)).foregroundStyle(finding.level.color)
                    .padding(.horizontal, 6).padding(.vertical, 1)
                    .background(finding.level.color.opacity(0.15), in: Capsule())
                if let settings = finding.settingsURL, finding.level != .ok || finding.area == .startup {
                    Button("Open Settings") {
                        if let url = URL(string: settings) { NSWorkspace.shared.open(url) }
                    }
                    .controlSize(.small)
                }
                if finding.canTrash, finding.level != .ok, let path = finding.path {
                    Button("Move to Trash…") {
                        model.requestTrash([TrashCandidate(path: path, size: nil, isDirectory: path.hasSuffix(".app"), note: finding.detail)])
                    }
                    .controlSize(.small)
                }
                if let path = finding.path, FileManager.default.fileExists(atPath: path) {
                    Button("Reveal") { FinderActions.reveal(path) }.buttonStyle(.link).controlSize(.small)
                }
            }
        }
        .padding(.vertical, 4)
        .contextMenu {
            if let path = finding.path {
                Button("Reveal in Finder") { FinderActions.reveal(path) }
                Button("Copy Path") { FinderActions.copyPaths([path]) }
            }
        }
    }
}

extension SecurityLevel {
    var color: Color {
        switch self {
        case .risky: return .red
        case .review: return .orange
        case .ok: return .green
        }
    }
}
