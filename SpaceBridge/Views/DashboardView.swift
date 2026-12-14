import SwiftUI

struct DashboardView: View {
    @Environment(AppModel.self) private var model

    private func categoryCard(_ summary: StorageSummary) -> some View {
        SectionCard("Storage by Category", systemImage: "chart.pie") {
            CategoryOverview(summary: summary)
        }
    }

    private func recentCard(_ summary: StorageSummary) -> some View {
        SectionCard("Recently Modified Large Files", systemImage: "clock.arrow.circlepath") {
            RecentFilesList(files: summary.recentLargeFiles)
        }
    }

    private let columns = [GridItem(.adaptive(minimum: 150), spacing: 10)]

    var body: some View {
        let summary = model.scan.summary
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let error = model.databaseError {
                    Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                if model.scan.isScanning || model.scan.progress.phase == .cancelled {
                    ScanProgressView()
                        .transition(.asymmetric(insertion: .move(edge: .top).combined(with: .opacity),
                                                removal: .scale(scale: 0.96).combined(with: .opacity)))
                }
                DiskOverviewCard(summary: summary)
                    .appearAnimation(0)

                LazyVGrid(columns: columns, spacing: 12) {
                    MetricCard(title: "Files", value: summary.hasScanData ? CountFormatter.string(summary.totals.fileCount) : "—",
                               detail: summary.hasScanData ? nil : "Run a scan", systemImage: "doc.on.doc")
                        .appearAnimation(1)
                    MetricCard(title: "Folders", value: summary.hasScanData ? CountFormatter.string(summary.totals.folderCount) : "—",
                               detail: summary.totals.restrictedFolders > 0 ? "\(summary.totals.restrictedFolders.formatted()) access restricted" : nil,
                               systemImage: "folder", tint: .blue)
                        .appearAnimation(2)
                    MetricCard(title: "Applications", value: model.apps.isLoading ? "…" : CountFormatter.string(model.apps.apps.count),
                               detail: "Installed .app bundles", systemImage: "square.grid.2x2", tint: .purple) {
                        model.selection = .applications
                    }
                    .appearAnimation(3)
                    MetricCard(title: "Largest File", value: summary.largestFile.map { ByteFormatter.string($0.allocatedSize) } ?? "—",
                               detail: summary.largestFile?.name, systemImage: "doc.badge.ellipsis", tint: .orange) {
                        model.showCategory(nil)
                    }
                    .appearAnimation(4)
                    MetricCard(title: "Largest Folder", value: summary.largestFolder.map { ByteFormatter.string($0.totalAllocated) } ?? "—",
                               detail: summary.largestFolder?.path.abbreviatingHome, systemImage: "folder.badge.gearshape", tint: .teal) {
                        if let path = summary.largestFolder?.path { model.showFolder(path) }
                    }
                    .appearAnimation(5)
                }

                if summary.hasScanData {
                    // Side by side on wide windows, stacked on small ones.
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: 12) {
                            categoryCard(summary).frame(minWidth: 440)
                            recentCard(summary).frame(minWidth: 300)
                        }
                        VStack(spacing: 12) {
                            categoryCard(summary)
                            recentCard(summary)
                        }
                    }
                    .appearAnimation(6)
                    SectionCard("Storage Trend", systemImage: "chart.xyaxis.line") {
                        if summary.history.count >= 2 {
                            StorageTrendChart(history: summary.history).frame(height: 160)
                        } else {
                            Text("A trend appears after two or more completed scans. Each scan records how much of your disk was used.")
                                .foregroundStyle(.secondary)
                        }
                    }
                } else if !model.scan.isScanning {
                    SectionCard("Get Started", systemImage: "sparkle.magnifyingglass") {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("SpaceBridge scans the folders on your Mac to show exactly what uses space. The first scan may take a few minutes; later scans only update what changed.")
                            Text("macOS may ask for permission to read Documents, Desktop and Downloads. For a complete picture (Mail, Messages, Safari, backups), grant Full Disk Access.")
                                .foregroundStyle(.secondary)
                            HStack {
                                Button { model.scan.startScan() } label: {
                                    Label("Scan Mac", systemImage: "sparkle.magnifyingglass")
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.large)
                                Button("Storage Access…") { model.selection = .permissions }
                            }
                        }
                    }
                }
                PrivacyNotice().padding(.top, 4).appearAnimation(8)
            }
            .padding(16)
            .animation(Motion.spring, value: model.scan.isScanning)
            .animation(Motion.spring, value: summary.hasScanData)
        }
        .navigationTitle("Dashboard")
        .task { await model.scan.refreshSummary() }
    }
}

private struct DiskOverviewCard: View {
    var summary: StorageSummary

    var body: some View {
        Group {
            if let volume = summary.volume {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(alignment: .center, spacing: 20) {
                        UsageRing(fraction: volume.usedFraction)
                            .frame(width: 112, height: 112)
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                Image(systemName: "internaldrive.fill").foregroundStyle(.secondary)
                                Text(volume.name).font(.title2.weight(.bold))
                                Text(volume.formatDescription ?? "").font(.subheadline).foregroundStyle(.secondary)
                            }
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                AnimatedBytes(bytes: volume.available)
                                    .font(.system(size: 30, weight: .bold, design: .rounded))
                                Text("available of \(ByteFormatter.string(volume.totalCapacity))")
                                    .foregroundStyle(.secondary)
                            }
                            if volume.usedFraction > 0.9 {
                                Label("Your disk is almost full. macOS needs free space to run smoothly.", systemImage: "exclamationmark.triangle.fill")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.orange)
                                    .transition(.opacity.combined(with: .move(edge: .top)))
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    StackedCapacityBar(volume: volume, categories: summary.categories)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 12, alignment: .leading)], alignment: .leading, spacing: 10) {
                        figure("Used", volume.used, .primary)
                        figure("Available", volume.available, .green)
                        figure("Total", volume.totalCapacity, .secondary)
                        if volume.purgeable > 0 {
                            figure("Purgeable", volume.purgeable, .teal).help("Space macOS can free automatically (included in Available).")
                        }
                        if let unattributed = summary.unattributedBytes {
                            figure("System & Unscanned", unattributed, .gray)
                                .help("Used space the scan could not attribute to files: macOS system volumes, APFS snapshots, purgeable data and folders macOS doesn't let SpaceBridge read.")
                        }
                    }
                }
            } else {
                Text("Disk capacity is unavailable.").foregroundStyle(.secondary)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.background.secondary)
                BrandGlow().clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.separator.opacity(0.5)))
        .hoverLift(cornerRadius: 18, scale: 1.0)
    }

    private func figure(_ title: String, _ bytes: Int64, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                Circle().fill(tint).frame(width: 6, height: 6)
                Text(title).font(.caption).foregroundStyle(.secondary)
            }
            AnimatedBytes(bytes: bytes).font(.headline)
        }
    }
}

/// Circular usage gauge that sweeps from zero and shifts from blue to orange to red as it fills.
struct UsageRing: View {
    var fraction: Double
    var lineWidth: CGFloat = 12
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var tint: Color { fraction > 0.9 ? .red : fraction > 0.75 ? .orange : .accentColor }

    var body: some View {
        let value = shown || reduceMotion ? min(max(fraction, 0), 1) : 0
        ZStack {
            Circle().stroke(.quaternary, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: value)
                .stroke(AngularGradient(colors: [tint.opacity(0.55), tint], center: .center, startAngle: .degrees(0), endAngle: .degrees(360 * max(value, 0.01))),
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .shadow(color: tint.opacity(0.45), radius: 6)
            VStack(spacing: 0) {
                Text(PercentFormatter.string(value))
                    .font(.system(size: 24, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText(value: value))
                Text("used").font(.caption).foregroundStyle(.secondary)
            }
        }
        .animation(Motion.reveal, value: value)
        .onAppear { shown = true }
    }
}

/// Capacity bar segmented by the largest categories. Fills left to right on appear;
/// hovering a segment highlights it.
struct StackedCapacityBar: View {
    var volume: VolumeInfo
    var categories: [CategoryUsage]
    @State private var revealed = false
    @State private var hovered: StorageCategory?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geometry in
                let total = max(Double(volume.totalCapacity), 1)
                let top = Array(categories.prefix(8))
                let attributed = top.reduce(Int64(0)) { $0 + $1.bytes }
                let rest = max(volume.used - attributed, 0)
                HStack(spacing: 1.5) {
                    ForEach(top) { usage in
                        Rectangle().fill(usage.category.color.gradient)
                            .frame(width: max(geometry.size.width * Double(min(usage.bytes, volume.totalCapacity)) / total - 1.5, 0))
                            .opacity(hovered == nil || hovered == usage.category ? 1 : 0.35)
                            .onHover { inside in hovered = inside ? usage.category : (hovered == usage.category ? nil : hovered) }
                            .help("\(usage.category.displayName): \(ByteFormatter.string(usage.bytes))")
                    }
                    Rectangle().fill(Color.gray.opacity(0.45))
                        .frame(width: max(geometry.size.width * Double(rest) / total, 0))
                        .help("Other used space: \(ByteFormatter.string(rest))")
                    Rectangle().fill(.quaternary)
                }
                .clipShape(Capsule())
                .mask(alignment: .leading) {
                    Rectangle().frame(width: revealed || reduceMotion ? geometry.size.width : 0)
                }
            }
            .frame(height: 16)
            .animation(Motion.spring, value: hovered)
            Text(hovered.map { category in
                "\(category.displayName) · \(ByteFormatter.string(categories.first { $0.category == category }?.bytes ?? 0))"
            } ?? " ")
            .font(.caption)
            .foregroundStyle(.secondary)
            .contentTransition(.opacity)
            .animation(Motion.spring, value: hovered)
        }
        .onAppear { withAnimation(Motion.reveal.delay(0.15)) { revealed = true } }
    }
}

/// Donut chart plus legend; clicking opens Largest Files filtered by that category.
struct CategoryOverview: View {
    @Environment(AppModel.self) private var model
    var summary: StorageSummary
    var limit = 10

    var body: some View {
        let shown = Array(summary.categories.prefix(limit))
        let total = summary.categories.reduce(Int64(0)) { $0 + $1.bytes }
        HStack(alignment: .top, spacing: 20) {
            CategoryDonutChart(usages: shown, centerTitle: "Scanned", centerValue: ByteFormatter.string(total)) { category in
                model.showCategory(category)
            }
            .frame(width: 170, height: 170)
            VStack(alignment: .leading, spacing: 5) {
                ForEach(shown) { usage in
                    Button {
                        model.showCategory(usage.category)
                    } label: {
                        HStack {
                            Circle().fill(usage.category.color).frame(width: 9, height: 9)
                            Text(usage.category.displayName)
                            Spacer()
                            Text(ByteFormatter.string(usage.bytes)).monospacedDigit().foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(usage.category.detectionNote)
                }
                Text("Categories come from folder locations and file types. Unmatched files are counted as Other.")
                    .font(.caption2).foregroundStyle(.tertiary).padding(.top, 4)
            }
        }
    }
}

private struct RecentFilesList: View {
    @Environment(AppModel.self) private var model
    var files: [FileItem]

    var body: some View {
        if files.isEmpty {
            Text("No files over 100 MB were modified in the last 30 days.").foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(files) { file in
                    HStack {
                        Image(systemName: file.category.symbolName).foregroundStyle(file.category.color).frame(width: 18)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(file.name).lineLimit(1).truncationMode(.middle)
                            Text(file.modified.map { $0.formatted(.relative(presentation: .named)) } ?? "")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(ByteFormatter.string(file.allocatedSize)).monospacedDigit()
                    }
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { FinderActions.reveal(file.path) }
                    .contextMenu { FileContextMenu(files: [file]) }
                    .help(file.path)
                }
            }
        }
    }
}

struct ScanProgressView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let progress = model.scan.progress
        SectionCard(title, systemImage: "magnifyingglass") {
            HStack(spacing: 12) {
                PulseRings(active: progress.phase == .scanning || progress.phase == .preparing)
                if progress.phase == .cancelled {
                    Button("Resume") { model.scan.startScan(resume: true) }.disabled(model.scan.resumableScanID == nil)
                } else {
                    Button(model.scan.isPaused ? "Continue" : "Pause") {
                        model.scan.isPaused ? model.scan.resume() : model.scan.pause()
                    }
                    Button("Cancel", role: .cancel) { model.scan.cancel() }
                }
            }
        } content: {
            VStack(alignment: .leading, spacing: 10) {
                if progress.phase.isActive {
                    ScanActivityBar(paused: progress.phase == .paused)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 12, alignment: .leading)], alignment: .leading, spacing: 8) {
                    stat("Files scanned", CountFormatter.string(progress.filesScanned))
                    stat("Folders scanned", CountFormatter.string(progress.foldersScanned))
                    stat("Storage analyzed", ByteFormatter.string(progress.bytesAnalyzed))
                    stat("Elapsed", Duration.seconds(progress.elapsed).formatted(.time(pattern: .minuteSecond)))
                    stat("New", CountFormatter.string(progress.newFiles))
                    stat("Changed", CountFormatter.string(progress.changedFiles))
                    stat("Removed", CountFormatter.string(progress.deletedFiles))
                    stat("Access restricted", CountFormatter.string(progress.restrictedFolders))
                }
                if !progress.currentPath.isEmpty && progress.phase.isActive {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Current location:").font(.caption).foregroundStyle(.secondary)
                        Text(progress.currentPath.abbreviatingHome).font(.caption.monospaced()).lineLimit(1).truncationMode(.middle)
                    }
                }
                if progress.phase == .cancelled {
                    Text("The scan was stopped. Results so far are saved; Resume continues where it left off.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var title: String {
        switch model.scan.progress.phase {
        case .preparing: return "Preparing scan…"
        case .scanning: return model.scan.progress.isResumed ? "Resuming scan…" : "Scanning…"
        case .paused: return "Scan paused"
        case .finalizing: return "Calculating folder totals…"
        case .cancelled: return "Scan stopped"
        default: return "Scan"
        }
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.headline).monospacedDigit()
                .contentTransition(.numericText())
                .animation(Motion.data, value: value)
        }
    }
}

/// Indeterminate progress bar with a moving highlight; freezes while paused.
struct ScanActivityBar: View {
    var paused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Capsule().fill(Color.accentColor.opacity(0.18))
            Capsule().fill(LinearGradient(colors: [.blue, .purple, .teal], startPoint: .leading, endPoint: .trailing))
                .opacity(paused ? 0.35 : 0.85)
                .shimmer(!paused && !reduceMotion)
        }
        .frame(height: 6)
        .animation(Motion.spring, value: paused)
    }
}
