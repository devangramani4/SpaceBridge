import Darwin
import Foundation

/// Finds oversized log files and empties them safely.
///
/// Runaway logs (for example a MySQL/MariaDB `<hostname>.err` that grew to tens of GB) are common.
/// Moving such a file to the Trash does NOT free space while a program still has it open, so
/// SpaceBridge offers "Empty Log" instead: the file stays, its contents are cleared, and the
/// space is released immediately.
enum LogFileService {
    static let logExtensions: Set<String> = ["log", "err", "out"]
    /// Everything shown on the Log Files screen, including crash and diagnostic reports.
    static let allLogExtensions: [String] = ["log", "err", "out", "ips", "crash", "diag", "hang", "spin", "panic"]
    static let minimumSize: Int64 = 200_000_000

    /// Folders where server and tool logs usually live, checked directly so results appear even
    /// before the first full scan.
    static func knownLogFolders(home: String = NSHomeDirectory()) -> [String] {
        [
            "/opt/homebrew/var/mysql", "/opt/homebrew/var/log", "/opt/homebrew/var/postgres", "/opt/homebrew/var/mongodb",
            "/usr/local/var/mysql", "/usr/local/var/log", "/usr/local/var/postgres", "/usr/local/var/mongodb",
            "/Library/Logs", home + "/Library/Logs", home + "/Library/Application Support/MySQL",
        ]
    }

    static func isLogFile(name: String) -> Bool {
        let lower = name.lowercased()
        if logExtensions.contains((lower as NSString).pathExtension) { return true }
        // Rotated logs such as system.log.1 or mysql.log.2
        return lower.contains(".log.")
    }

    /// Large log files: from the scan index (anywhere on disk) plus a quick look in known log folders.
    static func findLargeLogs(database: StorageDatabase?) async -> [(path: String, bytes: Int64)] {
        var found: [String: Int64] = [:]
        if let database, let indexed = try? await database.largeFiles(extensions: Array(logExtensions), minimumSize: minimumSize, limit: 100) {
            for file in indexed where isLogFile(name: file.name) { found[file.path] = file.allocatedSize }
        }
        let direct = await Task.detached(priority: .utility) { () -> [String: Int64] in
            var result: [String: Int64] = [:]
            for folder in knownLogFolders() {
                // The folder itself and one level below (e.g. /opt/homebrew/var/log/nginx).
                var folders = [folder]
                _ = DirectoryReader.read(path: folder) { entry in
                    if entry.kind == .directory { folders.append(folder + "/" + entry.name) }
                }
                for directory in folders {
                    _ = DirectoryReader.read(path: directory) { entry in
                        guard entry.kind == .file, entry.hasValidName, entry.allocatedSize >= minimumSize, isLogFile(name: entry.name) else { return }
                        result[directory + "/" + entry.name] = entry.allocatedSize
                    }
                }
            }
            return result
        }.value
        found.merge(direct) { current, _ in current }
        return found.map { (path: $0.key, bytes: $0.value) }.sorted { $0.bytes > $1.bytes }
    }

    /// Database and server processes that commonly keep a log open.
    static let logWritingServers: [String: String] = [
        "mysqld": "brew services stop mysql",
        "mariadbd": "brew services stop mariadb",
        "postgres": "brew services stop postgresql",
        "mongod": "brew services stop mongodb-community",
        "redis-server": "brew services stop redis",
        "nginx": "brew services stop nginx",
        "httpd": "brew services stop httpd",
    ]

    /// Names of running servers from `logWritingServers`.
    static func runningServers() -> [String] {
        var names = Set<String>()
        for pid in ProcessMonitor.allPIDs() where pid > 0 {
            if let name = ProcessMonitor.executablePath(pid: pid)?.lastPathComponentString, logWritingServers[name] != nil {
                names.insert(name)
            }
        }
        return names.sorted()
    }

    enum EmptyError: LocalizedError {
        case notALogFile
        case protected(String)
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .notALogFile: return "Only log files (.log, .err, .out) can be emptied."
            case .protected(let reason): return reason
            case .failed(let reason): return "The log couldn't be emptied: \(reason)"
            }
        }
    }

    /// Clears a log file's contents (truncates to 0 bytes). Called only after the user confirms.
    /// Returns the number of bytes freed.
    @discardableResult
    static func empty(path: String) throws -> Int64 {
        guard isLogFile(name: path.lastPathComponentString) else { throw EmptyError.notALogFile }
        let safety = SecurityUtils.evaluate(path: path)
        guard safety.allowsDestructiveActions else { throw EmptyError.protected(safety.message ?? SecurityUtils.protectedLabel) }
        guard case .success(let entry) = DirectoryReader.stat(path: path), entry.kind == .file else {
            throw EmptyError.failed("The file no longer exists or isn't a regular file.")
        }
        guard Darwin.truncate(path, 0) == 0 else {
            throw EmptyError.failed(String(cString: strerror(errno)))
        }
        return entry.allocatedSize
    }
}

// MARK: - Importance

/// Why a log file should be kept. Important files are never offered for removal.
enum LogImportance: Equatable, Sendable {
    case removable
    case important(String)

    var isImportant: Bool { if case .important = self { return true } else { return false } }
    var reason: String? { if case .important(let reason) = self { return reason } else { return nil } }
}

/// Files the user marked as Important (stored locally in preferences, paths only).
enum ImportantMarks {
    private static let key = "importantFilePaths"

    static func all() -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
    }

    static func contains(_ path: String) -> Bool { all().contains(path) }

    static func set(_ path: String, important: Bool) {
        var paths = all()
        if important { paths.insert(path) } else { paths.remove(path) }
        UserDefaults.standard.set(Array(paths).sorted(), forKey: key)
    }
}

extension LogFileService {
    /// Folders holding database files whose "logs" are part of the data (transaction / redo logs).
    static let databaseFolderMarkers = ["/mysql/", "/mariadb/", "/postgres", "/pg_wal/", "/pg_xlog/", "/mongodb/", "/journal/", "/redis/"]
    static let crashReportExtensions: Set<String> = ["ips", "crash", "panic", "diag", "hang", "spin"]

    /// Decides whether a log file is important. Checked in order; the first match wins.
    static func importance(of file: FileItem, marked: Set<String>, now: Date = Date()) -> LogImportance {
        if marked.contains(file.path) {
            return .important("You marked this file as Important.")
        }
        if case .protected(let reason) = SecurityUtils.evaluate(path: file.path, checkFileSystem: false) {
            return .important(reason)
        }
        let lowerPath = file.path.lowercased()
        let isServerErrorLog = file.fileExtension == "err"
        if !isServerErrorLog, databaseFolderMarkers.contains(where: { lowerPath.contains($0) }) {
            return .important("Database transaction log. Removing it can corrupt the database.")
        }
        if let modified = file.modified, now.timeIntervalSince(modified) < 2 * 86_400 {
            return .important("In use: written in the last 2 days. A program may still need it.")
        }
        if crashReportExtensions.contains(file.fileExtension), let modified = file.modified, now.timeIntervalSince(modified) < 30 * 86_400 {
            return .important("Recent crash report. Keep it if you're troubleshooting or reporting a bug.")
        }
        return .removable
    }
}
