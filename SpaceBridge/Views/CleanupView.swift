import SwiftUI

struct CleanupView: View {
    @Environment(AppModel.self) private var model
    @State private var recommendations: [CleanupRecommendation] = []
    @State private var isLoading = false
    @State private var current = ""
    @State private var copiedCommand: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                CleanupSummary(recommendations: recommendations)
                    .appearAnimation(0)

                if isLoading {
                    HStack { ProgressView().controlSize(.small); Text("Checking \(current)…").foregroundStyle(.secondary) }
                }
                ForEach(CleanupSafety.allCases) { safety in
                    // Items that can be acted on first; Important ones last.
                    let items = recommendations.filter { $0.safety == safety }.sorted { ($0.isImportant ? 1 : 0, -$0.bytes) < ($1.isImportant ? 1 : 0, -$1.bytes) }
                    if !items.isEmpty {
                        SectionCard(safety.rawValue, systemImage: safety.symbolName) {
                            Text(ByteFormatter.string(items.reduce(0) { $0 + $1.bytes })).monospacedDigit().foregroundStyle(.secondary)
                        } content: {
                            ForEach(items) { item in
                                CleanupRow(item: item, copiedCommand: $copiedCommand) { Task { await load() } }
                                if item.id != items.last?.id { Divider() }
                            }
                        }
                    }
                }
                if !isLoading && recommendations.isEmpty {
                    ContentUnavailableView("Nothing to recommend", systemImage: "sparkles", description: Text("No caches, logs or developer artifacts above the reporting thresholds were found."))
                        .frame(maxWidth: .infinity, minHeight: 300)
                }
            }
            .padding(16)
        }
        .navigationTitle("Cleanup")
        .toolbar {
            Button { Task { await load() } } label: { Label("Refresh", systemImage: "arrow.clockwise") }.disabled(isLoading)
        }
        .task(id: model.scan.dataVersion) { await load() }
    }

    private func load() async {
        isLoading = true
        let analyzer = CleanupAnalyzer(database: model.database)
        recommendations = await analyzer.analyze { name in
            Task { @MainActor in current = name }
        }
        isLoading = false
    }
}

private struct CleanupRow: View {
    @Environment(AppModel.self) private var model
    var item: CleanupRecommendation
    @Binding var copiedCommand: String?
    var onMarksChanged: () -> Void = {}
    @State private var confirmEmpty = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: item.symbolName).frame(width: 22).foregroundStyle(color)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(item.title).fontWeight(.medium)
                    if item.isImportant {
                        Label("Important", systemImage: ImportantMarks.contains(item.paths.first ?? "") ? "star.fill" : "lock.fill")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .background(Color.orange.opacity(0.15), in: Capsule())
                    }
                }
                if let reason = item.importantReason {
                    Label(reason, systemImage: "info.circle").font(.caption).foregroundStyle(.orange)
                }
                Text(item.detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                ForEach(item.paths, id: \.self) { path in
                    Text(path.abbreviatingHome).font(.caption2.monospaced()).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle)
                }
                if case .command(let command) = item.action {
                    HStack {
                        Text(command).font(.caption.monospaced()).padding(.horizontal, 6).padding(.vertical, 2)
                            .background(.quaternary, in: RoundedRectangle(cornerRadius: 4))
                            .textSelection(.enabled)
                        Button(copiedCommand == command ? "Copied" : "Copy Command") {
                            FinderActions.copyPaths([command])
                            copiedCommand = command
                        }
                        .controlSize(.small)
                    }
                    Text("Run this in Terminal. SpaceBridge doesn't run cleanup commands for you.").font(.caption2).foregroundStyle(.tertiary)
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 6) {
                Text(ByteFormatter.string(item.bytes) + (item.isPartial ? "+" : "")).font(.headline).monospacedDigit()
                if item.isImportant {
                    Text("Kept").font(.caption.weight(.semibold)).foregroundStyle(.orange)
                } else {
                switch item.action {
                case .moveToTrash:
                    Button("Move to Trash…") {
                        model.requestTrash(item.paths.map { TrashCandidate(path: $0, size: item.paths.count == 1 ? item.bytes : nil, isDirectory: true, note: item.detail) })
                    }
                    .controlSize(.small)
                case .emptyLog:
                    Button("Empty Log…") { confirmEmpty = true }.controlSize(.small)
                case .openInFinder:
                    Button("Open Trash") { FinderActions.openTrash() }.controlSize(.small)
                case .command, .none:
                    EmptyView()
                }
                }
                if let path = item.paths.first {
                    Button("Reveal") { FinderActions.reveal(path) }.buttonStyle(.link).controlSize(.small)
                }
            }
        }
        .padding(.vertical, 4)
        .opacity(item.isImportant ? 0.8 : 1)
        .contextMenu {
            let isMarked = item.paths.contains { ImportantMarks.contains($0) }
            Button(isMarked ? "Remove Important Mark" : "Mark as Important") {
                for path in item.paths { ImportantMarks.set(path, important: !isMarked) }
                onMarksChanged()
            }
            if let path = item.paths.first {
                Button("Reveal in Finder") { FinderActions.reveal(path) }
                Button("Copy Path") { FinderActions.copyPaths(item.paths) }
            }
        }
        .confirmationDialog("Empty “\(item.paths.first?.lastPathComponentString ?? "")”?", isPresented: $confirmEmpty, titleVisibility: .visible) {
            Button("Empty Log", role: .destructive) { emptyLog() }
        } message: {
            Text("This clears the log's contents and frees \(ByteFormatter.string(item.bytes)) right away. The file stays in place, so the program that writes it keeps working. Old log text can't be recovered.")
        }
    }

    private func emptyLog() {
        guard let path = item.paths.first else { return }
        do {
            try LogFileService.empty(path: path)
            Task {
                try? await model.database?.removeItem(path: path)
                await model.scan.dataChanged()
            }
        } catch {
            model.alert = AppAlert(title: "Couldn't empty the log", message: error.localizedDescription)
        }
    }

    private var color: Color {
        switch item.safety {
        case .safe: return .green
        case .review: return .orange
        case .doNotRemove: return .red
        }
    }
}


/// Headline numbers for the Cleanup screen.
private struct CleanupSummary: View {
    var recommendations: [CleanupRecommendation]

    var body: some View {
        let actionable = recommendations.filter { !$0.isImportant && $0.safety != .doNotRemove }
        let safe = actionable.filter { $0.safety == .safe }.reduce(Int64(0)) { $0 + $1.bytes }
        let review = actionable.filter { $0.safety == .review }.reduce(Int64(0)) { $0 + $1.bytes }
        let kept = recommendations.filter(\.isImportant).count
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 24) {
                figure("Safe to free", safe, .green)
                figure("Review first", review, .orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Important, kept").font(.caption).foregroundStyle(.secondary)
                    AnimatedCount(value: Int64(kept)).font(.title2.weight(.bold))
                }
                Spacer(minLength: 0)
            }
            Label("Nothing is deleted automatically. Every action asks first and uses the Trash. Items used by a running app (like Android Studio or Xcode) are tagged Important and kept.",
                  systemImage: "hand.raised.fill")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .background(BrandGlow().clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.separator.opacity(0.5)))
    }

    private func figure(_ title: String, _ bytes: Int64, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                Circle().fill(tint).frame(width: 7, height: 7)
                Text(title).font(.caption).foregroundStyle(.secondary)
            }
            AnimatedBytes(bytes: bytes).font(.title2.weight(.bold))
        }
    }
}
