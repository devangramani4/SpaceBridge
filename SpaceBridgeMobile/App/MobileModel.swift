import Foundation
import Observation
import Photos
import SwiftUI

enum MobileSection: String, CaseIterable, Identifiable, Hashable {
    case overview, photos, files, device, tips, privacy, settings, support

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return "Overview"
        case .photos: return "Photos & Videos"
        case .files: return "Files"
        case .device: return "Device"
        case .tips: return "Storage Tips"
        case .privacy: return "Privacy"
        case .settings: return "Settings"
        case .support: return "Support Developer"
        }
    }

    var symbolName: String {
        switch self {
        case .overview: return "gauge.with.dots.needle.33percent"
        case .photos: return "photo.on.rectangle.angled"
        case .files: return "folder"
        case .device: return "cpu"
        case .tips: return "lightbulb"
        case .privacy: return "hand.raised"
        case .settings: return "gearshape"
        case .support: return "heart"
        }
    }
}

@MainActor
@Observable
final class MobileModel {
    var selection: MobileSection? = .overview
    var storage: DeviceStorage?
    var photoAccess: PHAuthorizationStatus = PhotoLibraryAnalyzer.authorizationStatus()
    var photoReport: PhotoLibraryReport?
    var isAnalyzingPhotos = false
    var photoProgress = 0.0
    var folderURL: URL?
    var folderReport: FolderScanReport?
    var isScanningFolder = false
    var errorMessage: String?

    // Photo organizing (all on-device)
    var screenshotTopics: [String: PhotoTopic]?
    var isClassifying = false
    var classifyProgress = 0.0
    var faceGroups: [FaceGroup]?
    var isGroupingFaces = false
    var faceProgress = 0.0

    @ObservationIgnored private var photoTask: Task<Void, Never>?

    init() {
        WatchSync.shared.activate()
        refreshStorage()
        folderURL = FolderScanner.rememberedFolder()
    }

    func refreshStorage() {
        storage = DeviceInfoService.storage()
        pushWatchSummary()
    }

    func analyzePhotos() {
        guard !isAnalyzingPhotos else { return }
        photoTask = Task {
            if photoAccess == .notDetermined { photoAccess = await PhotoLibraryAnalyzer.requestAccess() }
            guard photoAccess == .authorized || photoAccess == .limited else { return }
            isAnalyzingPhotos = true
            photoProgress = 0
            let report = await PhotoLibraryAnalyzer.analyze { value in
                Task { @MainActor [weak self] in self?.photoProgress = value }
            }
            photoReport = report
            isAnalyzingPhotos = false
            refreshStorage()
        }
    }

    func deletePhotos(_ ids: [String]) async {
        do {
            try await PhotoLibraryAnalyzer.delete(ids: ids)
            // Update the report locally instead of re-reading the whole library.
            if var report = photoReport {
                let removed = Set(ids)
                report.largestItems.removeAll { removed.contains($0.id) }
                report.largestVideos.removeAll { removed.contains($0.id) }
                report.screenshots.removeAll { removed.contains($0.id) }
                report.allItems.removeAll { removed.contains($0.id) }
                for id in removed { screenshotTopics?[id] = nil }
                faceGroups = faceGroups?.compactMap { group in
                    var group = group
                    group.assetIDs.removeAll { removed.contains($0) }
                    return group.assetIDs.count >= 2 ? group : nil
                }
                report.duplicateGroups = report.duplicateGroups.compactMap { group in
                    var group = group
                    group.items.removeAll { removed.contains($0.id) }
                    return group.items.count > 1 ? group : nil
                }
                photoReport = report
            }
            refreshStorage()
        } catch {
            // The user tapped "Don't Allow" in the iOS confirmation, or iOS refused.
            let nsError = error as NSError
            if nsError.code != 3072 { errorMessage = error.localizedDescription } // 3072 = user cancelled
        }
    }

    /// Reads the text in each screenshot on-device and files it under a topic.
    func classifyScreenshots() {
        guard !isClassifying, let screenshots = photoReport?.screenshots, !screenshots.isEmpty else { return }
        isClassifying = true
        classifyProgress = 0
        Task {
            let topics = await PhotoClassifier.classify(screenshots) { value in
                Task { @MainActor [weak self] in self?.classifyProgress = value }
            }
            screenshotTopics = topics
            isClassifying = false
        }
    }

    /// Groups photos by the faces in them, on-device.
    func groupFaces(limit: Int, strictness: Double) {
        guard !isGroupingFaces, let items = photoReport?.allItems else { return }
        isGroupingFaces = true
        faceProgress = 0
        Task {
            let groups = await FaceGrouper.group(items, limit: limit, strictness: strictness) { value in
                Task { @MainActor [weak self] in self?.faceProgress = value }
            }
            faceGroups = groups
            isGroupingFaces = false
        }
    }

    func items(for ids: [String]) -> [MediaItem] {
        guard let all = photoReport?.allItems else { return [] }
        let wanted = Set(ids)
        return all.filter { wanted.contains($0.id) }
    }

    func scanFolder(_ url: URL) {
        folderURL = url
        FolderScanner.rememberFolder(url)
        isScanningFolder = true
        Task {
            folderReport = await FolderScanner.scan(url)
            isScanningFolder = false
        }
    }

    func pushWatchSummary() {
        guard let storage else { return }
        let report = photoReport
        WatchSync.shared.send(WatchSummary(
            totalBytes: storage.total, usedBytes: storage.used, availableBytes: storage.available,
            photoLibraryBytes: report?.totalBytes,
            reclaimableBytes: report.map { $0.duplicateSavings + $0.screenshotBytes },
            duplicateCount: report.map { $0.duplicateGroups.reduce(0) { $0 + $1.items.count - 1 } },
            largeVideoCount: report?.largestVideos.filter { ($0.bytes ?? 0) > 500_000_000 }.count))
    }
}
