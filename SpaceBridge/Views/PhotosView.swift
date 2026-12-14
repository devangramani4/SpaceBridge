import AppKit
import Photos
import SwiftUI

/// Photos library on the Mac: browse everything, sort screenshots by type, and group photos by face.
/// Same on-device analysis as the iPhone app; deleting goes through Photos (Recently Deleted, 30 days).
struct PhotosView: View {
    @Environment(AppModel.self) private var model

    enum Tab: String, CaseIterable, Identifiable {
        case all = "All Photos & Videos", screenshots = "Screenshots by Type", people = "People"
        var id: String { rawValue }
        var symbolName: String {
            switch self {
            case .all: return "square.grid.3x3"
            case .screenshots: return "rectangle.stack.badge.person.crop"
            case .people: return "person.2.crop.square.stack"
            }
        }
    }

    @State private var tab: Tab = .all

    var body: some View {
        let photos = model.photos
        VStack(spacing: 0) {
            if photos.access == .denied || photos.access == .restricted {
                accessOff
            } else if let report = photos.report {
                header(report, photos: photos)
                Divider()
                switch tab {
                case .all: AllPhotosTab()
                case .screenshots: ScreenshotTypesTab()
                case .people: PeopleTab()
                }
            } else {
                start(photos)
            }
        }
        .navigationTitle("Photos")
        .alert("Couldn't delete", isPresented: Binding(get: { photos.errorMessage != nil }, set: { if !$0 { photos.errorMessage = nil } })) {
            Button("OK") { photos.errorMessage = nil }
        } message: {
            Text(photos.errorMessage ?? "")
        }
    }

    private func header(_ report: PhotoLibraryReport, photos: PhotosModel) -> some View {
        HStack(spacing: 12) {
            Picker("View", selection: $tab) {
                ForEach(Tab.allCases) { Label($0.rawValue, systemImage: $0.symbolName).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            Spacer(minLength: 8)
            Text("\(report.photoCount.formatted()) photos · \(report.videoCount.formatted()) videos · \(ByteFormatter.string(report.totalBytes))")
                .foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
            if photos.isAnalyzing {
                ProgressView(value: photos.progress).frame(width: 80)
            } else {
                Button { photos.analyze() } label: { Label("Analyze Again", systemImage: "arrow.clockwise") }
                    .help("Read the Photos library again")
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }

    private func start(_ photos: PhotosModel) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "photo.on.rectangle.angled").font(.system(size: 48)).foregroundStyle(.tint)
            Text("Organize your Photos library").font(.title2.weight(.semibold))
            Text("Browse every photo and video, sort screenshots into Payments, IDs, Chats, Shopping and Travel, and group photos by face. Everything runs on this Mac; nothing is uploaded.")
                .multilineTextAlignment(.center).foregroundStyle(.secondary).frame(maxWidth: 460)
            if photos.isAnalyzing {
                ProgressView(value: photos.progress) { Text("Reading your library…").font(.caption) }.frame(width: 280)
            } else {
                Button { photos.analyze() } label: { Label("Analyze Photos Library", systemImage: "sparkle.magnifyingglass") }
                    .buttonStyle(.borderedProminent).controlSize(.large)
            }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .appearAnimation()
    }

    private var accessOff: some View {
        ContentUnavailableView {
            Label("Photos access is off", systemImage: "photo.badge.exclamationmark")
        } description: {
            Text("Turn on SpaceBridge in System Settings › Privacy & Security › Photos, then come back here.")
        } actions: {
            Button("Open Privacy Settings") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Photos") {
                    NSWorkspace.shared.open(url)
                }
            }
            .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - All Photos & Videos

private struct AllPhotosTab: View {
    @Environment(AppModel.self) private var model

    enum Filter: String, CaseIterable, Identifiable {
        case all = "All", photos = "Photos", videos = "Videos", screenshots = "Screenshots", live = "Live", favorites = "Favorites"
        var id: String { rawValue }
    }
    enum Sort: String, CaseIterable, Identifiable {
        case newest = "Newest", oldest = "Oldest", largest = "Largest"
        var id: String { rawValue }
    }

    @State private var filter: Filter = .all
    @State private var sort: Sort = .newest

    private var items: [MediaItem] {
        let all = model.photos.report?.allItems ?? []
        let filtered: [MediaItem]
        switch filter {
        case .all: filtered = all
        case .photos: filtered = all.filter { $0.kind == .photo }
        case .videos: filtered = all.filter { $0.kind == .video }
        case .screenshots: filtered = all.filter { $0.kind == .screenshot }
        case .live: filtered = all.filter { $0.kind == .livePhoto }
        case .favorites: filtered = all.filter(\.isFavorite)
        }
        switch sort {
        case .newest: return filtered
        case .oldest: return filtered.reversed()
        case .largest: return filtered.sorted { ($0.bytes ?? 0) > ($1.bytes ?? 0) }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Picker("Show", selection: $filter) { ForEach(Filter.allCases) { Text($0.rawValue).tag($0) } }
                    .pickerStyle(.menu).fixedSize()
                Picker("Sort", selection: $sort) { ForEach(Sort.allCases) { Text($0.rawValue).tag($0) } }
                    .pickerStyle(.menu).fixedSize()
                Spacer()
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            PhotoGrid(items: items).id("\(filter.rawValue)|\(sort.rawValue)")
        }
    }
}

// MARK: - Screenshots by Type

private struct ScreenshotTypesTab: View {
    @Environment(AppModel.self) private var model
    @State private var topic: PhotoTopic? = .payments

    var body: some View {
        let photos = model.photos
        if let topics = photos.screenshotTopics {
            let screenshots = photos.report?.screenshots ?? []
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    List(PhotoTopic.allCases, selection: $topic) { topic in
                        let matching = screenshots.filter { topics[$0.id] == topic }
                        HStack(spacing: 10) {
                            Image(systemName: topic.symbolName).foregroundStyle(color(topic)).frame(width: 22)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(topic.rawValue).lineLimit(1)
                                Text("\(matching.count) · \(ByteFormatter.string(matching.reduce(0) { $0 + ($1.bytes ?? 0) }))")
                                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                            }
                        }
                        .padding(.vertical, 2)
                        .tag(topic)
                    }
                    Divider()
                    Button(photos.isClassifying ? "Sorting…" : "Sort Again") { photos.classifyScreenshots() }
                        .disabled(photos.isClassifying).padding(8)
                }
                .frame(width: 250)
                Divider()
                if let topic {
                    PhotoGrid(items: screenshots.filter { topics[$0.id] == topic },
                              note: topic == .documents ? "These may contain personal ID numbers. Consider keeping them somewhere safer than Photos." : nil,
                              emptyText: "No screenshots of this type.")
                        .id(topic)
                } else {
                    ContentUnavailableView("Pick a type", systemImage: "sidebar.left").frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        } else {
            VStack(spacing: 14) {
                Image(systemName: "rectangle.stack.badge.person.crop").font(.system(size: 44)).foregroundStyle(.orange)
                Text("Sort your screenshots").font(.title2.weight(.semibold))
                Text("SpaceBridge reads the text in each screenshot, on this Mac, to file it under Payments & Receipts, IDs & Government Documents, Chats, Shopping, Travel or Other. The text isn't saved or sent anywhere. Screenshots that are only in iCloud go under Other.")
                    .multilineTextAlignment(.center).foregroundStyle(.secondary).frame(maxWidth: 480)
                if photos.isClassifying {
                    ProgressView(value: photos.classifyProgress) { Text("Reading screenshots…").font(.caption) }.frame(width: 280)
                } else {
                    let count = photos.report?.screenshotCount ?? 0
                    Button { photos.classifyScreenshots() } label: { Label("Sort \(count.formatted()) Screenshots", systemImage: "wand.and.stars") }
                        .buttonStyle(.borderedProminent).controlSize(.large).disabled(count == 0)
                }
            }
            .padding(40)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .appearAnimation()
        }
    }

    private func color(_ topic: PhotoTopic) -> Color {
        switch topic {
        case .payments: return .green
        case .documents: return .red
        case .chats: return .blue
        case .shopping: return .orange
        case .travel: return .purple
        case .other: return .gray
        }
    }
}

// MARK: - People

private struct PeopleTab: View {
    @Environment(AppModel.self) private var model
    @AppStorage("faceGroupingLimit") private var limit = 1500
    @AppStorage("faceGroupingStrictness") private var strictness = 0.5
    @State private var openGroup: Int?
    private let columns = [GridItem(.adaptive(minimum: 110), spacing: 18)]

    var body: some View {
        let photos = model.photos
        if let openGroup, let groups = photos.faceGroups, let index = groups.firstIndex(where: { $0.id == openGroup }) {
            VStack(spacing: 0) {
                HStack {
                    Button { self.openGroup = nil } label: { Label("All People", systemImage: "chevron.left") }
                    Text("Person \(index + 1) · \(groups[index].assetIDs.count) photos").font(.headline)
                    Spacer()
                }
                .padding(.horizontal, 12).padding(.vertical, 6)
                PhotoGrid(items: photos.items(for: groups[index].assetIDs)).id(openGroup)
            }
        } else {
            VStack(spacing: 0) {
                controls(photos)
                Divider()
                ScrollView {
                    if let groups = photos.faceGroups {
                        if groups.isEmpty {
                            ContentUnavailableView("No groups yet", systemImage: "person.2.slash",
                                                   description: Text("No face appeared in two or more photos. Try lowering Strictness or looking at more photos."))
                                .padding(.top, 40)
                        } else {
                            LazyVGrid(columns: columns, spacing: 20) {
                                ForEach(Array(groups.enumerated()), id: \.element.id) { index, group in
                                    Button { openGroup = group.id } label: {
                                        VStack(spacing: 6) {
                                            FaceCircle(data: group.thumbnail)
                                            Text("Person \(index + 1)").font(.callout)
                                            Text("\(group.assetIDs.count) photos").font(.caption).foregroundStyle(.secondary)
                                        }
                                    }
                                    .buttonStyle(PressableButtonStyle())
                                    .appearAnimation(index % 24)
                                }
                            }
                            .padding(20)
                        }
                    } else {
                        Text("Click Find People to group the faces in your newest photos.")
                            .foregroundStyle(.secondary).padding(.top, 60)
                    }
                }
            }
        }
    }

    private func controls(_ photos: PhotosModel) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 16) {
                Stepper("Look at the newest \(limit.formatted()) photos", value: $limit, in: 200...20_000, step: 500).fixedSize()
                HStack(spacing: 6) {
                    Text("Strictness")
                    Text("Merge").font(.caption).foregroundStyle(.secondary)
                    Slider(value: $strictness, in: 0...1).frame(width: 160)
                    Text("Split").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if photos.isGroupingFaces {
                    ProgressView(value: photos.faceProgress) { Text("Finding faces…").font(.caption) }.frame(width: 160)
                } else {
                    Button { photos.groupFaces(limit: limit, strictness: strictness) } label: {
                        Label(photos.faceGroups == nil ? "Find People" : "Group Again", systemImage: "person.crop.rectangle.stack")
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            Label("Apple doesn't let other apps read the People album in Photos, so SpaceBridge finds and groups faces itself, privately on this Mac. Groups are approximate; use Strictness to split or merge them.",
                  systemImage: "info.circle")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }
}

private struct FaceCircle: View {
    var data: Data?

    var body: some View {
        Group {
            if let data, let image = NSImage(data: data) {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "person.fill").font(.largeTitle).foregroundStyle(.secondary)
            }
        }
        .frame(width: 92, height: 92)
        .background(.quaternary)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(.white.opacity(0.6), lineWidth: 2))
        .shadow(color: .black.opacity(0.2), radius: 6, y: 3)
        .hoverLift(cornerRadius: 46)
    }
}

// MARK: - Grid

/// Thumbnail grid. Click to select; delete goes through Photos (Recently Deleted, 30 days).
private struct PhotoGrid: View {
    @Environment(AppModel.self) private var model
    var items: [MediaItem]
    var note: String?
    var emptyText = "No photos match."

    @State private var selection = Set<String>()
    @State private var confirm = false
    private let columns = [GridItem(.adaptive(minimum: 120, maximum: 200), spacing: 6)]

    private var selectedBytes: Int64 { items.filter { selection.contains($0.id) }.reduce(0) { $0 + ($1.bytes ?? 0) } }

    var body: some View {
        VStack(spacing: 0) {
            if let note {
                Label(note, systemImage: "lock.shield").font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Color.red.opacity(0.07))
            }
            if items.isEmpty {
                ContentUnavailableView("Nothing here", systemImage: "photo.on.rectangle", description: Text(emptyText))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 6) {
                        ForEach(items) { item in
                            PhotoCell(item: item, selected: selection.contains(item.id))
                                .onTapGesture {
                                    withAnimation(Motion.bouncy) {
                                        if selection.contains(item.id) { selection.remove(item.id) } else { selection.insert(item.id) }
                                    }
                                }
                        }
                    }
                    .padding(8)
                }
            }
            Divider()
            HStack(spacing: 10) {
                Text(selection.isEmpty ? "\(items.count.formatted()) items · click to select" :
                        "\(selection.count) selected · \(ByteFormatter.string(selectedBytes))")
                    .foregroundStyle(.secondary).monospacedDigit()
                Spacer()
                Button(selection.count == items.count && !items.isEmpty ? "Deselect All" : "Select All") {
                    selection = selection.count == items.count ? [] : Set(items.map(\.id))
                }
                .disabled(items.isEmpty)
                Button(role: .destructive) { confirm = true } label: {
                    Label("Delete…", systemImage: "trash")
                }
                .disabled(selection.isEmpty)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
        }
        .confirmationDialog("Delete \(selection.count) item\(selection.count == 1 ? "" : "s") (\(ByteFormatter.string(selectedBytes)))?",
                            isPresented: $confirm, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                let ids = Array(selection)
                selection.removeAll()
                Task { await model.photos.delete(ids) }
            }
        } message: {
            Text("Photos will ask you to confirm. Deleted items stay in Recently Deleted for 30 days, and deleting from an iCloud library removes them from your other devices too.")
        }
    }
}

private struct PhotoCell: View {
    var item: MediaItem
    var selected: Bool

    var body: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay { PhotoThumbnail(id: item.id) }
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(alignment: .bottomLeading) {
                HStack(spacing: 4) {
                    if item.kind == .video {
                        Text(Duration.seconds(item.duration).formatted(.time(pattern: .minuteSecond)))
                    }
                    if item.isFavorite { Image(systemName: "heart.fill") }
                }
                .font(.caption2.weight(.semibold)).foregroundStyle(.white).shadow(radius: 2).padding(5)
            }
            .overlay(alignment: .topTrailing) {
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.title3).foregroundStyle(.white, Color.accentColor)
                        .padding(5)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Color.accentColor, lineWidth: selected ? 3 : 0)
            }
            .scaleEffect(selected ? 0.94 : 1)
            .animation(Motion.bouncy, value: selected)
            .contentShape(Rectangle())
            .help([item.filename, item.kind.rawValue, item.bytes.map { ByteFormatter.string($0) },
                   item.created?.formatted(date: .abbreviated, time: .shortened)].compactMap { $0 }.joined(separator: " · "))
    }
}

/// Loads a small thumbnail on demand. Never downloads from iCloud (offline by design).
private struct PhotoThumbnail: View {
    var id: String
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            Rectangle().fill(.quaternary)
            if let image {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "photo").foregroundStyle(.secondary)
            }
        }
        .task(id: id) { image = await Self.load(id) }
    }

    static func load(_ id: String) async -> NSImage? {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else { return nil }
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat // one callback
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = false
        return await withCheckedContinuation { continuation in
            let once = ThumbnailResumeOnce()
            PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: 300, height: 300),
                                                  contentMode: .aspectFill, options: options) { image, _ in
                if once.claim() { continuation.resume(returning: image) }
            }
        }
    }
}

/// Guards a continuation against being resumed twice.
private final class ThumbnailResumeOnce: @unchecked Sendable {
    private var done = false
    private let lock = NSLock()
    func claim() -> Bool {
        lock.lock(); defer { lock.unlock() }
        if done { return false }
        done = true
        return true
    }
}
