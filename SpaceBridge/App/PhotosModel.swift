import Foundation
import Observation
import Photos

/// State for the Mac Photos screen. Uses the same on-device analysis as the iPhone app
/// (PhotoLibraryAnalyzer, PhotoClassifier, FaceGrouper): nothing is uploaded or saved.
@MainActor
@Observable
final class PhotosModel {
    var access: PHAuthorizationStatus = PhotoLibraryAnalyzer.authorizationStatus()
    var report: PhotoLibraryReport?
    var isAnalyzing = false
    var progress = 0.0
    var errorMessage: String?

    var screenshotTopics: [String: PhotoTopic]?
    var isClassifying = false
    var classifyProgress = 0.0
    var faceGroups: [FaceGroup]?
    var isGroupingFaces = false
    var faceProgress = 0.0

    var hasAccess: Bool { access == .authorized || access == .limited }

    func analyze() {
        guard !isAnalyzing else { return }
        Task {
            if access == .notDetermined { access = await PhotoLibraryAnalyzer.requestAccess() }
            guard hasAccess else { return }
            isAnalyzing = true
            progress = 0
            let result = await PhotoLibraryAnalyzer.analyze { value in
                Task { @MainActor [weak self] in self?.progress = value }
            }
            report = result
            // Topics and faces refer to the old item list; keep only what still exists.
            let ids = Set(result.allItems.map(\.id))
            screenshotTopics = screenshotTopics?.filter { ids.contains($0.key) }
            isAnalyzing = false
        }
    }

    /// Deletes through Photos, which asks for confirmation and keeps items in Recently Deleted for 30 days.
    func delete(_ ids: [String]) async {
        do {
            try await PhotoLibraryAnalyzer.delete(ids: ids)
            guard var current = report else { return }
            let removed = Set(ids)
            current.allItems.removeAll { removed.contains($0.id) }
            current.largestItems.removeAll { removed.contains($0.id) }
            current.largestVideos.removeAll { removed.contains($0.id) }
            current.screenshots.removeAll { removed.contains($0.id) }
            current.duplicateGroups = current.duplicateGroups.compactMap { group in
                var group = group
                group.items.removeAll { removed.contains($0.id) }
                return group.items.count > 1 ? group : nil
            }
            for id in removed { screenshotTopics?[id] = nil }
            faceGroups = faceGroups?.compactMap { group in
                var group = group
                group.assetIDs.removeAll { removed.contains($0) }
                return group.assetIDs.count >= 2 ? group : nil
            }
            report = current
        } catch {
            let nsError = error as NSError
            if nsError.code != 3072 { errorMessage = error.localizedDescription } // 3072 = cancelled in the Photos prompt
        }
    }

    func classifyScreenshots() {
        guard !isClassifying, let screenshots = report?.screenshots, !screenshots.isEmpty else { return }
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

    func groupFaces(limit: Int, strictness: Double) {
        guard !isGroupingFaces, let items = report?.allItems else { return }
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
        guard let all = report?.allItems else { return [] }
        let wanted = Set(ids)
        return all.filter { wanted.contains($0.id) }
    }
}
