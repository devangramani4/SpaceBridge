import SwiftUI

/// A log file plus whether it's safe to remove.
struct LogRow: Identifiable, Hashable {
    var file: FileItem
    var importance: LogImportance

    var id: Int64 { file.id }
    var name: String { file.name }
    var bytes: Int64 { file.allocatedSize }
    var modifiedSortKey: Date { file.modifiedSortKey }
    var folderPath: String { file.folderPath }
    var isImportant: Bool { importance.isImportant }
    var statusSortKey: Int { isImportant ? 0 : 1 }

    static func == (lhs: LogRow, rhs: LogRow) -> Bool { lhs.id == rhs.id && lhs.importance == rhs.importance }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// Every log file from the last scan. Unused ones are shown by default; important ones are
/// tagged and can't be removed (macOS-protected, database logs, in use, recent crash reports,
/// or files you marked yourself).
struct LogFilesView: View {
    @Environment(AppModel.self) private var model

    enum Age: Int, CaseIterable, Identifiable {
        case week = 7, month = 30, quarter = 90, year = 365, all = 0
        var id: Int { rawValue }
        var title: String {
            switch self {
            case .week: return "Unused 7+ days"
            case .month: return "Unused 30+ days"
            case .quarter: return "Unused 90+ days"
            case .year: return "Unused 1+ year"
            case .all: return "All log files"
            }
        }
    }

    enum MinimumSize: Int64, CaseIterable, Identifiable {
        case any = 0, oneMB = 1_000_000, tenMB = 10_000_000, hundredMB = 100_000_000
        var id: Int64 { rawValue }
        var title: String {
            switch self {
            case .any: return "Any size"
            case .oneMB: return "Over 1 MB"
            case .tenMB: return "Over 10 MB"
            case .hundredMB: return "Over 100 MB"
            }
        }
    }

    enum Kind: String, CaseIterable, Identifiable {
        case all = "Everything", removable = "Removable", important = "Important"
        var id: String { rawValue }
    }

    @AppStorage("logFilesAge") private var ageRaw = Age.month.rawValue
    @AppStorage("logFilesMinimumSize") private var minimumRaw = Int(MinimumSize.any.rawValue)
    @State private var kind: Kind = .all
    @State private var rows: [LogRow] = []
    @State private var marked = ImportantMarks.all()
    @State private var selection = Set<LogRow.ID>()
    @State private var sortOrder: [KeyPathComparator<LogRow>] = [KeyPathComparator(\.bytes, order: .reverse)]
    @State private var isLoading = false

    private var age: Age { Age(rawValue: ageRaw) ?? .month }
    private var minimum: MinimumSize { MinimumSize(rawValue: Int64(minimumRaw)) ?? .any }

    private var visible: [LogRow] {
        let filtered: [LogRow]
        switch kind {
        case .all: filtered = rows
        case .removable: filtered = rows.filter { !$0.isImportant }
        case .important: filtered = rows.filter(\.isImportant)
        }
        return filtered.sorted(using: sortOrder)
    }

    private var removable: [LogRow] { rows.filter { !$0.isImportant && $0.file.hasValidName } }
    private var chosen: [LogRow] { removable.filter { selection.contains($0.id) } }

    var body: some View {
        VStack(spacing: 0) {
            header
            banner
            Divider()
            if !model.scan.summary.hasScanData {
                ScanRequiredView(message: "Scan your Mac once to find every log file. The list comes from the local index, so it loads instantly.")
            } else if visible.isEmpty && !isLoading {
                ContentUnavailableView {
                    Label(kind == .important ? "No important log files" : "No log files here", systemImage: "checkmark.seal")
                } description: {
                    Text(age == .all ? "Nothing matches these filters." : "No logs have been left unused for \(age.rawValue)+ days. Try a shorter period.")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .appearAnimation()
            } else {
                table
                Divider()
                footer
            }
        }
        .navigationTitle("Log Files")
        .task(id: "\(ageRaw)|\(minimumRaw)|\(model.scan.dataVersion)") { await load() }
    }

    // MARK: - Parts

    private var header: some View {
        HStack(spacing: 10) {
            Picker("Show", selection: $ageRaw) {
                ForEach(Age.allCases) { Text($0.title).tag($0.rawValue) }
            }
            .pickerStyle(.menu).labelsHidden().fixedSize()
            Picker("Size", selection: $minimumRaw) {
                ForEach(MinimumSize.allCases) { Text($0.title).tag(Int($0.rawValue)) }
            }
            .pickerStyle(.menu).labelsHidden().fixedSize()
            Picker("Kind", selection: $kind) {
                ForEach(Kind.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.menu).labelsHidden().fixedSize()
            Spacer(minLength: 8)
            if isLoading { ProgressView().controlSize(.small) }
            HStack(spacing: 4) {
                AnimatedCount(value: Int64(visible.count))
                Text("files ·")
                AnimatedBytes(bytes: visible.reduce(0) { $0 + $1.bytes })
            }
            .foregroundStyle(.secondary).lineLimit(1)
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
    }

    private var banner: some View {
        HStack(spacing: 8) {
            Image(systemName: "info.circle.fill").foregroundStyle(.blue)
            Text("Logs only help diagnose problems; apps create new ones when needed. Files tagged **Important** (protected, database, in use, recent crash reports, or marked by you) can't be removed.")
                .font(.caption).foregroundStyle(.secondary).lineLimit(2)
            Spacer()
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .background(Color.blue.opacity(0.07))
    }

    private var table: some View {
        Table(visible, selection: $selection, sortOrder: $sortOrder) {
            TableColumn("Status", value: \.statusSortKey) { row in
                StatusTag(importance: row.importance, userMarked: marked.contains(row.file.path))
            }
            .width(min: 90, ideal: 104)
            TableColumn("Name", value: \.name) { row in
                HStack(spacing: 6) {
                    Image(systemName: LogFileService.crashReportExtensions.contains(row.file.fileExtension) ? "exclamationmark.triangle" : "doc.text")
                        .foregroundStyle(row.isImportant ? Color.orange : Color.secondary)
                    Text(row.name).lineLimit(1).truncationMode(.middle)
                }
                .help(row.importance.reason ?? row.file.path)
            }
            .width(min: 150, ideal: 260)
            TableColumn("Size", value: \.bytes) { row in
                Text(ByteFormatter.string(row.bytes)).monospacedDigit()
            }
            .width(min: 64, ideal: 84).alignment(.trailing)
            TableColumn("Last Written", value: \.modifiedSortKey) { row in
                Text(row.file.modified.map { $0.formatted(.relative(presentation: .named)) } ?? "—").foregroundStyle(.secondary)
            }
            .width(min: 90, ideal: 120)
            TableColumn("Location", value: \.folderPath) { row in
                Text(row.folderPath.abbreviatingHome).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
            }
            .width(min: 120, ideal: 280)
        }
        .contextMenu(forSelectionType: LogRow.ID.self) { ids in
            let picked = rows.filter { ids.contains($0.id) }
            if !picked.isEmpty { contextMenu(for: picked) }
        } primaryAction: { ids in
            FinderActions.reveal(rows.filter { ids.contains($0.id) }.map(\.file.path))
        }
    }

    @ViewBuilder
    private func contextMenu(for picked: [LogRow]) -> some View {
        let allMarked = picked.allSatisfy { marked.contains($0.file.path) }
        Button(allMarked ? "Remove Important Mark" : "Mark as Important") {
            for row in picked { ImportantMarks.set(row.file.path, important: !allMarked) }
            refreshImportance()
        }
        Divider()
        Button("Reveal in Finder") { FinderActions.reveal(picked.map(\.file.path)) }
        Button(picked.count == 1 ? "Copy Path" : "Copy \(picked.count) Paths") { FinderActions.copyPaths(picked.map(\.file.path)) }
        Divider()
        let deletable = picked.filter { !$0.isImportant }
        Button(deletable.count == picked.count ? "Move to Trash…" : "Move \(deletable.count) Removable to Trash…") {
            trash(deletable)
        }
        .disabled(deletable.isEmpty)
        if deletable.isEmpty, let reason = picked.first?.importance.reason {
            Text("Important: \(reason)")
        }
    }

    private var footer: some View {
        HStack {
            Button("Select All Removable") { selection = Set(removable.map(\.id)) }
                .disabled(removable.isEmpty)
            if !selection.isEmpty {
                Button("Deselect") { selection.removeAll() }
            }
            let importantSelected = selection.count - chosen.count
            if importantSelected > 0 {
                Label("\(importantSelected) important file\(importantSelected == 1 ? "" : "s") will be kept", systemImage: "star.fill")
                    .font(.caption).foregroundStyle(.orange)
                    .transition(.opacity)
            }
            Spacer()
            Button(role: .destructive) { trash(chosen) } label: {
                Label(chosen.isEmpty ? "Move to Trash…" : "Move \(chosen.count) to Trash (\(ByteFormatter.string(chosen.reduce(0) { $0 + $1.bytes })))…",
                      systemImage: "trash")
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .disabled(chosen.isEmpty)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .animation(Motion.spring, value: selection.count)
    }

    // MARK: - Actions

    private func trash(_ picked: [LogRow]) {
        let safe = picked.filter { !$0.isImportant }
        guard !safe.isEmpty else { return }
        model.requestTrash(safe.map { TrashCandidate(path: $0.file.path, size: $0.bytes, isDirectory: false, note: "Unused log file") })
    }

    private func refreshImportance() {
        marked = ImportantMarks.all()
        withAnimation(Motion.spring) {
            rows = rows.map { LogRow(file: $0.file, importance: LogFileService.importance(of: $0.file, marked: marked)) }
        }
    }

    private func load() async {
        guard let database = model.database else { return }
        isLoading = true
        let cutoff = age == .all ? nil : Date().addingTimeInterval(-Double(age.rawValue) * 86_400)
        let files = (try? await database.logFiles(extensions: LogFileService.allLogExtensions, modifiedBefore: cutoff,
                                                  minimumSize: minimum.rawValue, limit: 5_000)) ?? []
        marked = ImportantMarks.all()
        rows = files.map { LogRow(file: $0, importance: LogFileService.importance(of: $0, marked: marked)) }
        selection = selection.filter { id in rows.contains { $0.id == id } }
        isLoading = false
    }
}

/// Colored status pill: ★ Important (orange) or Removable (green).
private struct StatusTag: View {
    var importance: LogImportance
    var userMarked: Bool

    var body: some View {
        Group {
            if importance.isImportant {
                Label("Important", systemImage: userMarked ? "star.fill" : "lock.fill")
                    .foregroundStyle(.orange)
                    .background(Color.orange.opacity(0.15), in: Capsule())
            } else {
                Label("Removable", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .background(Color.green.opacity(0.12), in: Capsule())
            }
        }
        .font(.caption.weight(.semibold))
        .labelStyle(TagLabelStyle())
        .help(importance.reason ?? "Not written to recently and not protected — safe to remove.")
        .contentTransition(.symbolEffect(.replace))
    }
}

private struct TagLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon
            configuration.title
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
    }
}
