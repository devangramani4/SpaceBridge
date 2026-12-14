import SwiftUI

/// Selectable thumbnail grid with delete. Deletion goes through iOS (Recently Deleted, 30 days).
struct MediaGridView: View {
    @Environment(MobileModel.self) private var model
    var title: String
    var items: [MediaItem]
    var note: String?

    @State private var selecting = false
    @State private var selection = Set<String>()
    @State private var confirm = false
    private let columns = [GridItem(.adaptive(minimum: 96), spacing: 3)]

    private var selectedBytes: Int64 { items.filter { selection.contains($0.id) }.reduce(0) { $0 + ($1.bytes ?? 0) } }

    var body: some View {
        ScrollView {
            if let note {
                Label(note, systemImage: "lock.shield").font(.footnote).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal).padding(.top, 8)
            }
            LazyVGrid(columns: columns, spacing: 3) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    GridCell(item: item, selecting: selecting, selected: selection.contains(item.id))
                        .onTapGesture {
                            guard selecting else { return }
                            withAnimation(Motion.bouncy) {
                                if selection.contains(item.id) { selection.remove(item.id) } else { selection.insert(item.id) }
                            }
                        }
                        .appearAnimation(index % 30, distance: 6)
                }
            }
            .padding(.horizontal, 3)
        }
        .navigationTitle(title)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(selecting ? "Done" : "Select") {
                    withAnimation(Motion.spring) {
                        selecting.toggle()
                        if !selecting { selection.removeAll() }
                    }
                }
            }
            if selecting {
                ToolbarItem(placement: .bottomBar) {
                    HStack {
                        Button(selection.count == items.count ? "Deselect All" : "Select All") {
                            withAnimation { selection = selection.count == items.count ? [] : Set(items.map(\.id)) }
                        }
                        Spacer()
                        Button(role: .destructive) { confirm = true } label: {
                            Text(selection.isEmpty ? "Delete" : "Delete \(selection.count) (\(ByteFormatter.string(selectedBytes)))")
                        }
                        .disabled(selection.isEmpty)
                    }
                }
            }
        }
        .sensoryFeedback(.selection, trigger: selection.count)
        .confirmationDialog("Delete \(selection.count) item\(selection.count == 1 ? "" : "s")?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                let ids = Array(selection)
                selection.removeAll()
                selecting = false
                Task { await model.deletePhotos(ids) }
            }
        } message: {
            Text("They move to Recently Deleted in Photos, where you can recover them for 30 days.")
        }
        .overlay {
            if items.isEmpty {
                ContentUnavailableView("Nothing here", systemImage: "photo.on.rectangle", description: Text("No photos match."))
            }
        }
    }
}

private struct GridCell: View {
    var item: MediaItem
    var selecting: Bool
    var selected: Bool

    var body: some View {
        MediaThumbnail(id: item.id)
            .aspectRatio(1, contentMode: .fill)
            .clipped()
            .overlay(alignment: .bottomLeading) {
                if item.kind == .video {
                    Text(Duration.seconds(item.duration).formatted(.time(pattern: .minuteSecond)))
                        .font(.caption2.weight(.semibold)).foregroundStyle(.white)
                        .padding(4).shadow(radius: 2)
                }
            }
            .overlay(alignment: .topTrailing) {
                if selecting {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(selected ? Color.accentColor : Color.white)
                        .background(Circle().fill(selected ? Color.white : Color.black.opacity(0.25)))
                        .padding(5)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .scaleEffect(selected ? 0.9 : 1)
            .animation(Motion.bouncy, value: selected)
            .contentShape(Rectangle())
    }
}

/// Every photo and video, with filter and sort.
struct AllPhotosView: View {
    @Environment(MobileModel.self) private var model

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
        let all = model.photoReport?.allItems ?? []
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
        MediaGridView(title: "All Photos & Videos", items: items)
            .safeAreaInset(edge: .top) {
                HStack {
                    Picker("Filter", selection: $filter) { ForEach(Filter.allCases) { Text($0.rawValue).tag($0) } }
                    Spacer()
                    Picker("Sort", selection: $sort) { ForEach(Sort.allCases) { Text($0.rawValue).tag($0) } }
                }
                .pickerStyle(.menu)
                .padding(.horizontal)
                .padding(.vertical, 6)
                .background(.bar)
            }
            .animation(Motion.spring, value: filter)
            .animation(Motion.spring, value: sort)
    }
}

/// Screenshots sorted by what they show: payments, ID documents, chats, shopping, travel.
struct ScreenshotTypesView: View {
    @Environment(MobileModel.self) private var model

    var body: some View {
        List {
            if let topics = model.screenshotTopics {
                Section {
                    ForEach(Array(PhotoTopic.allCases.enumerated()), id: \.element.id) { index, topic in
                        let items = (model.photoReport?.screenshots ?? []).filter { topics[$0.id] == topic }
                        NavigationLink {
                            MediaGridView(title: topic.rawValue, items: items,
                                          note: topic == .documents ? "These may contain personal ID numbers. Consider keeping them in a secure place rather than in Photos." : nil)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: topic.symbolName)
                                    .font(.title3)
                                    .foregroundStyle(color(topic))
                                    .frame(width: 30)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(topic.rawValue)
                                    Text("\(items.count) screenshot\(items.count == 1 ? "" : "s")").font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(ByteFormatter.string(items.reduce(0) { $0 + ($1.bytes ?? 0) })).monospacedDigit().foregroundStyle(.secondary)
                            }
                        }
                        .appearAnimation(index)
                    }
                } footer: {
                    Text("Sorted by reading the text in each screenshot on this device. The text isn't saved or sent anywhere. Screenshots that are only in iCloud are listed under Other.")
                }
                Section { Button("Sort Again") { model.classifyScreenshots() }.disabled(model.isClassifying) }
            } else {
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("Sort your screenshots", systemImage: "rectangle.stack.badge.person.crop").font(.headline)
                        Text("SpaceBridge reads the text in each screenshot, on this device, to file it under Payments & Receipts, IDs & Government Documents, Chats, Shopping, Travel or Other.")
                            .font(.subheadline).foregroundStyle(.secondary)
                        if model.isClassifying {
                            ProgressView(value: model.classifyProgress) { Text("Reading screenshots…").font(.caption) }
                                .animation(Motion.spring, value: model.classifyProgress)
                        } else {
                            Button { model.classifyScreenshots() } label: {
                                Label("Sort \(model.photoReport?.screenshotCount ?? 0) Screenshots", systemImage: "wand.and.stars").frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled((model.photoReport?.screenshotCount ?? 0) == 0)
                        }
                    }
                    .padding(.vertical, 6)
                }
            }
        }
        .navigationTitle("Screenshots by Type")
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

/// Photos grouped by face (on-device, approximate).
struct PeopleView: View {
    @Environment(MobileModel.self) private var model
    @AppStorage("faceGroupingLimit") private var limit = 1500
    @AppStorage("faceGroupingStrictness") private var strictness = 0.5
    private let columns = [GridItem(.adaptive(minimum: 92), spacing: 16)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Label("Apple doesn't let other apps read the People album in Photos, so SpaceBridge finds and groups faces itself — privately, on this device. Groups are approximate; use Strictness to split or merge them.",
                      systemImage: "info.circle")
                    .font(.footnote).foregroundStyle(.secondary)

                VStack(alignment: .leading, spacing: 8) {
                    Stepper("Look at the newest \(limit.formatted()) photos", value: $limit, in: 200...10_000, step: 500)
                    HStack {
                        Text("Strictness")
                        Slider(value: $strictness, in: 0...1)
                    }
                    if model.isGroupingFaces {
                        ProgressView(value: model.faceProgress) { Text("Finding faces…").font(.caption) }
                            .animation(Motion.spring, value: model.faceProgress)
                    } else {
                        Button { model.groupFaces(limit: limit, strictness: strictness) } label: {
                            Label(model.faceGroups == nil ? "Find People" : "Group Again", systemImage: "person.crop.rectangle.stack")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
                .padding()
                .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14))

                if let groups = model.faceGroups {
                    if groups.isEmpty {
                        ContentUnavailableView("No groups yet", systemImage: "person.2.slash",
                                               description: Text("No face appeared in two or more photos. Try lowering Strictness or looking at more photos."))
                    } else {
                        LazyVGrid(columns: columns, spacing: 18) {
                            ForEach(Array(groups.enumerated()), id: \.element.id) { index, group in
                                NavigationLink {
                                    MediaGridView(title: "Person \(index + 1)", items: model.items(for: group.assetIDs))
                                } label: {
                                    VStack(spacing: 6) {
                                        FaceCircle(data: group.thumbnail)
                                        Text("\(group.assetIDs.count) photos").font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                .buttonStyle(PressableButtonStyle())
                                .appearAnimation(index % 24)
                            }
                        }
                    }
                }
            }
            .padding()
        }
        .navigationTitle("People")
    }
}

private struct FaceCircle: View {
    var data: Data?

    var body: some View {
        Group {
            if let data, let image = UIImage(data: data) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "person.fill").font(.largeTitle).foregroundStyle(.secondary)
            }
        }
        .frame(width: 84, height: 84)
        .background(.quaternary)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(.white.opacity(0.6), lineWidth: 2))
        .shadow(color: .black.opacity(0.2), radius: 6, y: 3)
    }
}
