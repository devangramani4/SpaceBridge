import CoreServices
import Foundation

/// Keeps what the app shows in sync with the disk.
///
/// The scan cache is a snapshot, so anything deleted outside SpaceBridge (Finder, Terminal, an uninstaller)
/// would keep showing until the next scan. Two mechanisms close that gap:
/// - `FileChangeWatcher` listens to FSEvents and reports paths that were removed or renamed.
/// - `Freshness.pruneMissing` double-checks the rows a screen is about to show.
enum Freshness {
    /// True only when the item is definitely gone (ENOENT / ENOTDIR). Permission errors and
    /// disconnected volumes are NOT treated as missing, so the cache is never emptied by mistake.
    static func isMissing(_ path: String) -> Bool {
        var info = stat()
        if lstat(path, &info) == 0 { return false }
        guard errno == ENOENT || errno == ENOTDIR else { return false }
        if path.hasPrefix("/Volumes/") {
            let parts = path.split(separator: "/", omittingEmptySubsequences: true)
            if parts.count >= 2, !FileManager.default.fileExists(atPath: "/Volumes/" + parts[1]) { return false }
        }
        return true
    }

    /// Splits `items` into those still on disk and the paths that vanished, and removes the vanished
    /// ones from the cache so totals stay right. Runs the file checks off the main thread.
    static func pruneMissing<T: Sendable>(_ items: [T], path: @escaping @Sendable (T) -> String,
                                          database: StorageDatabase?) async -> (kept: [T], removed: [String]) {
        let result = await Task.detached(priority: .userInitiated) { () -> ([T], [String]) in
            var kept: [T] = []
            var removed: [String] = []
            for item in items {
                let itemPath = path(item)
                if isMissing(itemPath) { removed.append(itemPath) } else { kept.append(item) }
            }
            return (kept, removed)
        }.value
        if !result.1.isEmpty { _ = try? await database?.removeItems(paths: result.1) }
        return (result.0, result.1)
    }

    /// Paths that don't need live tracking: our own cache and high-churn folders.
    static func isNoise(_ path: String) -> Bool {
        path.contains("/Library/Application Support/SpaceBridge")
            || path.contains("/Library/Caches/")
            || path.contains("/.git/")
            || path.contains("/DerivedData/")
            || path.hasSuffix(".sqlite-wal") || path.hasSuffix(".sqlite-shm")
    }
}

/// Watches folders with FSEvents and reports removed or renamed paths shortly after they happen.
final class FileChangeWatcher: @unchecked Sendable {
    private var stream: FSEventStreamRef?
    private let queue = DispatchQueue(label: "com.geniusbridge.SpaceBridge.fsevents", qos: .utility)
    private let paths: [String]
    private let latency: TimeInterval
    private let ignoreSelf: Bool
    private let handler: @Sendable ([String]) -> Void

    init(paths: [String], latency: TimeInterval = 1.0, ignoreSelf: Bool = true, handler: @escaping @Sendable ([String]) -> Void) {
        self.paths = paths
        self.latency = latency
        self.ignoreSelf = ignoreSelf
        self.handler = handler
    }

    deinit { stop() }

    func start() {
        guard stream == nil, !paths.isEmpty else { return }
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, eventPaths, eventFlags, _ in
            guard let info else { return }
            let watcher = Unmanaged<FileChangeWatcher>.fromOpaque(info).takeUnretainedValue()
            let list = unsafeBitCast(eventPaths, to: NSArray.self)
            let removedMask = FSEventStreamEventFlags(kFSEventStreamEventFlagItemRemoved | kFSEventStreamEventFlagItemRenamed)
            var changed: [String] = []
            for index in 0..<count {
                guard eventFlags[index] & removedMask != 0, let path = list[index] as? String else { continue }
                changed.append(path)
            }
            if !changed.isEmpty { watcher.handler(changed) }
        }
        // Our own changes (cache writes, Move to Trash) are handled directly, so by default they are ignored here.
        var rawFlags = kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes
        if ignoreSelf { rawFlags |= kFSEventStreamCreateFlagIgnoreSelf }
        let flags = FSEventStreamCreateFlags(rawFlags)
        guard let stream = FSEventStreamCreate(nil, callback, &context, paths as CFArray,
                                               FSEventStreamEventId(kFSEventStreamEventIdSinceNow), latency, flags) else { return }
        FSEventStreamSetDispatchQueue(stream, queue)
        FSEventStreamStart(stream)
        self.stream = stream
    }

    func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }
}
