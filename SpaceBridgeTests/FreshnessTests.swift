import XCTest
@testable import SpaceBridge

/// Covers the "deleted file still shows in the list" fixes. All files live in a temporary folder.
final class FreshnessTests: XCTestCase {
    var tree: TemporaryTree!
    var database: StorageDatabase!
    var databaseURL: URL!

    override func setUp() async throws {
        tree = try TemporaryTree()
        let (db, url) = try makeDatabase()
        database = db
        databaseURL = url
    }

    override func tearDown() async throws {
        tree.remove()
        database = nil
        removeDatabase(databaseURL)
    }

    private func scan() async throws {
        _ = try await makeScanner(tree, database).scan(progress: { _ in })
    }

    func testIsMissingOnlyForPathsThatAreReallyGone() throws {
        let file = try tree.file("here.bin", size: 10)
        XCTAssertFalse(Freshness.isMissing(file.path))
        try FileManager.default.removeItem(at: file)
        XCTAssertTrue(Freshness.isMissing(file.path))
        XCTAssertFalse(Freshness.isMissing("/Volumes/NoSuchDisk-\(UUID().uuidString)/file.bin"),
                       "a disconnected volume must not wipe cached rows")
    }

    func testPruneMissingDropsDeletedFilesAndFixesTotals() async throws {
        try tree.file("keep.bin", size: 40_000)
        let doomed = try tree.file("sub/delete.bin", size: 60_000)
        try await scan()
        let before = try await database.largestFiles(limit: 10, within: tree.realRoot)
        XCTAssertEqual(before.count, 2)
        let rootBeforeFolder = try await database.folder(path: tree.realRoot)
        let rootBefore = try XCTUnwrap(rootBeforeFolder)

        try FileManager.default.removeItem(at: doomed) // deleted outside SpaceBridge

        let result = await Freshness.pruneMissing(before, path: { $0.path }, database: database)
        XCTAssertEqual(result.kept.map(\.name), ["keep.bin"])
        XCTAssertEqual(result.removed.count, 1)

        let after = try await database.largestFiles(limit: 10, within: tree.realRoot)
        XCTAssertEqual(after.map(\.name), ["keep.bin"], "cache no longer returns the deleted file")
        let rootAfterFolder = try await database.folder(path: tree.realRoot)
        let rootAfter = try XCTUnwrap(rootAfterFolder)
        XCTAssertEqual(rootAfter.fileCount, rootBefore.fileCount - 1)
        XCTAssertLessThan(rootAfter.totalAllocated, rootBefore.totalAllocated)
    }

    func testRemoveItemsHandlesFoldersFilesAndUnknownPaths() async throws {
        try tree.file("a.bin", size: 10_000)
        try tree.file("dir/b.bin", size: 20_000)
        try tree.file("dir/deep/c.bin", size: 30_000)
        try await scan()

        let removed = try await database.removeItems(paths: [
            tree.path("dir"), // whole subtree
            tree.path("dir/deep/c.bin"), // already covered by the folder: ignored
            tree.path("never-existed.bin"),
        ])
        XCTAssertEqual(removed, 1)
        let files = try await database.largestFiles(limit: 10, within: tree.realRoot)
        XCTAssertEqual(files.map(\.name), ["a.bin"])
        let rootFolder = try await database.folder(path: tree.realRoot)
        let root = try XCTUnwrap(rootFolder)
        XCTAssertEqual(root.fileCount, 1)
    }

    func testDuplicateGroupsLoseDeletedCopies() throws {
        let one = try tree.file("a/copy.bin", size: 5)
        let two = try tree.file("b/copy.bin", size: 5)
        XCTAssertFalse(Freshness.isMissing(one.path))
        try FileManager.default.removeItem(at: two)
        XCTAssertTrue(Freshness.isMissing(two.path))
    }
}

final class FileChangeWatcherTests: XCTestCase {
    func testReportsFilesDeletedOutsideTheApp() async throws {
        let tree = try TemporaryTree()
        let file = try tree.file("watched.bin", size: 100)
        let expectation = expectation(description: "removal reported")
        let target = tree.path("watched.bin")
        let watcher = FileChangeWatcher(paths: [tree.realRoot], latency: 0.2, ignoreSelf: false) { paths in
            if paths.contains(target) { expectation.fulfill() }
        }
        watcher.start()
        try await Task.sleep(for: .milliseconds(500)) // let the stream settle before changing anything
        try FileManager.default.removeItem(at: file)
        await fulfillment(of: [expectation], timeout: 10)
        watcher.stop()
    }
}

final class AppVerifierTests: XCTestCase {
    func testVerifyReportsMissingBundle() {
        let app = ApplicationInfo(name: "Ghost", path: "/Applications/DoesNotExist-\(UUID().uuidString).app", bundleIdentifier: nil, version: nil,
                                  build: nil, minimumSystemVersion: nil, copyright: nil, executableName: nil, architectures: [],
                                  developer: nil, teamIdentifier: nil, signature: .notChecked, isAppStoreApp: false, isSystemApp: false, lastUsed: nil)
        let result = AppVerifier.verify(app)
        XCTAssertEqual(result.verdict, .problem)
        XCTAssertEqual(result.checks.first?.status, .failure)
    }

    func testVerifyPassesAppleSystemApp() throws {
        let path = "/System/Applications/Calculator.app"
        try XCTSkipUnless(FileManager.default.fileExists(atPath: path))
        let app = try XCTUnwrap(ApplicationScanner.readApplication(at: path))
        let result = AppVerifier.verify(app)
        XCTAssertNotEqual(result.verdict, .problem, result.report(appName: app.name))
        XCTAssertTrue(result.checks.contains { $0.title == "Signature integrity" && $0.status == .pass })
    }
}
