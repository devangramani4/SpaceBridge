import SwiftUI

/// Advanced app verification: signature integrity, Gatekeeper, notarization, entitlements and more.
struct VerifyView: View {
    @Environment(AppModel.self) private var model

    private enum Filter: String, CaseIterable, Identifiable {
        case all = "All", problems = "Problems", review = "Review", verified = "Verified", unchecked = "Not checked"
        var id: String { rawValue }
    }

    @State private var filter: Filter = .all
    @State private var includeSystem = false
    @State private var selection: String?
    @State private var searchText = ""

    private var verifier: VerificationStore { model.verifier }

    private var candidates: [ApplicationInfo] {
        model.apps.apps.filter { includeSystem || !$0.isSystemApp }
    }

    private var visible: [ApplicationInfo] {
        candidates.filter { app in
            if !searchText.isEmpty, !app.name.localizedCaseInsensitiveContains(searchText) { return false }
            let verdict = verifier.results[app.path]?.verdict
            switch filter {
            case .all: return true
            case .problems: return verdict == .problem
            case .review: return verdict == .caution
            case .verified: return verdict == .trusted
            case .unchecked: return verdict == nil
            }
        }
    }

    private func count(_ verdict: VerificationVerdict) -> Int {
        candidates.filter { verifier.results[$0.path]?.verdict == verdict }.count
    }

    var body: some View {
        VStack(spacing: 0) {
            summaryBar
            Divider()
            HStack(spacing: 0) {
                list.frame(minWidth: 300, idealWidth: 360, maxWidth: 440)
                Divider()
                detail.frame(maxWidth: .infinity)
            }
        }
        .navigationTitle("Verify Apps")
        .task { await model.apps.loadIfNeeded(database: model.database) }
        .searchable(text: $searchText, placement: .toolbar, prompt: "Filter apps")
    }

    // MARK: Summary

    private var summaryBar: some View {
        HStack(spacing: 16) {
            tile("Verified", count(.trusted), "checkmark.shield.fill", .green)
            tile("Review", count(.caution), "exclamationmark.shield.fill", .orange)
            tile("Problems", count(.problem), "xmark.shield.fill", .red)
            Spacer()
            if verifier.isRunning {
                ProgressView(value: Double(verifier.progress.done), total: Double(max(verifier.progress.total, 1))).frame(width: 140)
                Text("\(verifier.progress.done) of \(verifier.progress.total)").font(.caption).monospacedDigit().foregroundStyle(.secondary)
                Button("Stop") { verifier.cancel() }
            } else {
                Toggle("Include system apps", isOn: $includeSystem).toggleStyle(.checkbox)
                    .help("Apple's own apps in /System/Applications. Usually unnecessary.")
                Button {
                    verifier.verifyAll(candidates)
                } label: { Label("Verify All", systemImage: "checkmark.shield") }
                .buttonStyle(.borderedProminent)
                .disabled(candidates.isEmpty)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }

    private func tile(_ title: String, _ value: Int, _ symbol: String, _ color: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.title2).foregroundStyle(color)
            VStack(alignment: .leading, spacing: 0) {
                Text("\(value)").font(.title3.weight(.semibold)).monospacedDigit()
                Text(title).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: List

    private var list: some View {
        VStack(spacing: 0) {
            Picker("Show", selection: $filter) {
                ForEach(Filter.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.menu).labelsHidden()
            .padding(.horizontal, 12).padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            Divider()
            if model.apps.isLoading && model.apps.apps.isEmpty {
                ProgressView("Finding applications…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if visible.isEmpty {
                ContentUnavailableView(candidates.isEmpty ? "No apps found" : "Nothing matches", systemImage: "checkmark.shield",
                                       description: Text(candidates.isEmpty ? "SpaceBridge looks in /Applications and ~/Applications." : "Try another filter, or choose Verify All."))
            } else {
                List(visible, selection: $selection) { app in
                    row(app).tag(app.path)
                }
                .listStyle(.inset)
            }
        }
    }

    private func row(_ app: ApplicationInfo) -> some View {
        HStack(spacing: 10) {
            Image(nsImage: FinderActions.icon(for: app.path)).resizable().frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(app.name).lineLimit(1)
                Text(app.developer ?? app.bundleIdentifier ?? "Unknown developer").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if verifier.running.contains(app.path) {
                ProgressView().controlSize(.small)
            } else if let result = verifier.results[app.path] {
                Image(systemName: result.verdict.symbolName).foregroundStyle(color(result.verdict)).help(result.verdict.title)
            } else {
                Text("—").foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 2)
    }

    private func color(_ verdict: VerificationVerdict) -> Color {
        switch verdict {
        case .trusted: return .green
        case .caution: return .orange
        case .problem: return .red
        }
    }

    // MARK: Detail

    @ViewBuilder
    private var detail: some View {
        if let path = selection, let app = model.apps.apps.first(where: { $0.path == path }) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 14) {
                        Image(nsImage: FinderActions.icon(for: app.path)).resizable().frame(width: 56, height: 56)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(app.name).font(.title2.weight(.semibold))
                            Text("\(app.displayVersion) · \(app.path.abbreviatingHome)").font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }
                        Spacer()
                    }
                    if let result = verifier.results[path] {
                        HStack(spacing: 8) {
                            Image(systemName: result.verdict.symbolName).foregroundStyle(color(result.verdict))
                            Text(headline(result.verdict)).font(.headline)
                        }
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(result.checks) { check in
                                HStack(alignment: .top, spacing: 10) {
                                    Image(systemName: check.status.symbolName).foregroundStyle(statusColor(check.status)).frame(width: 20)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(check.title).font(.subheadline.weight(.semibold))
                                        Text(check.detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(.vertical, 8)
                                Divider()
                            }
                        }
                        Text("Checked \(result.date.formatted(.relative(presentation: .named))) in \(String(format: "%.1f", result.duration)) s. Read-only: nothing was changed or sent anywhere.")
                            .font(.caption).foregroundStyle(.tertiary)
                    } else if verifier.running.contains(path) {
                        ProgressView("Verifying…")
                    } else {
                        ContentUnavailableView("Not verified yet", systemImage: "checkmark.shield",
                                               description: Text("Verification checks the signature of every file in the app, asks macOS if it would open it, and reviews notarization and entitlements."))
                            .frame(maxWidth: .infinity)
                    }
                    HStack {
                        Button { verifier.verify(app) } label: { Label(verifier.results[path] == nil ? "Verify" : "Verify Again", systemImage: "checkmark.shield") }
                            .disabled(verifier.running.contains(path))
                        Button { FinderActions.reveal(app.path) } label: { Label("Reveal in Finder", systemImage: "folder") }
                        if let result = verifier.results[path] {
                            Button { FinderActions.copyPaths([result.report(appName: app.name)]) } label: { Label("Copy Report", systemImage: "doc.on.doc") }
                        }
                    }
                    .buttonStyle(.link)
                }
                .padding(20)
            }
        } else {
            ContentUnavailableView("Select an app", systemImage: "checkmark.shield",
                                   description: Text("Choose an app to see its report, or use Verify All to check every installed app."))
        }
    }

    private func headline(_ verdict: VerificationVerdict) -> String {
        switch verdict {
        case .trusted: return "This app passed every check"
        case .caution: return "This app works but has points to review"
        case .problem: return "This app failed a security check"
        }
    }

    private func statusColor(_ status: VerificationCheck.Status) -> Color {
        switch status {
        case .pass: return .green
        case .info: return .blue
        case .warning: return .orange
        case .failure: return .red
        }
    }
}
