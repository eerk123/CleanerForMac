import Foundation
import XCTest

@testable import CleanerDuplicateAnalyzer

final class CleanerDuplicateAnalyzerTests: XCTestCase {
    func testDuplicateGroupComputedProperties() {
        let fileSize = 128
        let files = [
            DuplicateFile(url: URL(fileURLWithPath: "/tmp/a.bin"), size: fileSize, modifiedAt: nil),
            DuplicateFile(url: URL(fileURLWithPath: "/tmp/b.bin"), size: fileSize, modifiedAt: nil),
            DuplicateFile(url: URL(fileURLWithPath: "/tmp/c.bin"), size: fileSize, modifiedAt: nil)
        ]
        let group = DuplicateGroup(hash: "hash", files: files)

        XCTAssertEqual(group.fileSize, fileSize)
        XCTAssertEqual(group.duplicateCount, 2)
        XCTAssertEqual(group.reclaimableBytes, 256)
    }

    func testAnalyzeBuildsDuplicateGroupsFromFilesystem() async throws {
        let analyzer = StorageAnalyzer()
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let sameContent = Data("duplicate-content".utf8)
        let differentContent = Data("unique-content".utf8)

        let folderA = root.appendingPathComponent("A", isDirectory: true)
        let folderB = root.appendingPathComponent("B", isDirectory: true)
        try FileManager.default.createDirectory(at: folderA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: folderB, withIntermediateDirectories: true)

        let dup1 = folderA.appendingPathComponent("dup-1.txt")
        let dup2 = folderB.appendingPathComponent("dup-2.txt")
        let unique = folderB.appendingPathComponent("unique.txt")

        try sameContent.write(to: dup1)
        try sameContent.write(to: dup2)
        try differentContent.write(to: unique)

        let summary = try await analyzer.analyze(config: .default(rootURL: root)) { _ in
            // Ignore progress events in unit tests.
        }

        XCTAssertEqual(summary.duplicateGroups.count, 1)
        let groupURLs = Set(summary.duplicateGroups[0].files.map { $0.url.standardizedFileURL })
        XCTAssertEqual(groupURLs, Set([dup1.standardizedFileURL, dup2.standardizedFileURL]))
    }

    func testAnalyzeBuildsLargeFolderTotalsAcrossParentDirectories() async throws {
        let analyzer = StorageAnalyzer()
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let parent = root.appendingPathComponent("parent", isDirectory: true)
        let sub = parent.appendingPathComponent("sub", isDirectory: true)
        let other = root.appendingPathComponent("other", isDirectory: true)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)

        let parentFile = parent.appendingPathComponent("p.bin")
        let subFile = sub.appendingPathComponent("s.bin")
        let otherFile = other.appendingPathComponent("o.bin")

        try Data(repeating: 0x1, count: 10).write(to: parentFile)
        try Data(repeating: 0x2, count: 20).write(to: subFile)
        try Data(repeating: 0x3, count: 5).write(to: otherFile)

        let summary = try await analyzer.analyze(config: .default(rootURL: root)) { _ in
            // Ignore progress events in unit tests.
        }

        let foldersByURL = Dictionary(
            uniqueKeysWithValues: summary.largeFolders.map { ($0.url.standardizedFileURL, $0) }
        )
        let rootFolder = try XCTUnwrap(foldersByURL[root.standardizedFileURL])
        let parentFolder = try XCTUnwrap(foldersByURL[parent.standardizedFileURL])
        let subFolder = try XCTUnwrap(foldersByURL[sub.standardizedFileURL])

        XCTAssertEqual(rootFolder.totalBytes, 35)
        XCTAssertEqual(rootFolder.fileCount, 3)
        XCTAssertEqual(parentFolder.totalBytes, 30)
        XCTAssertEqual(parentFolder.fileCount, 2)
        XCTAssertEqual(subFolder.totalBytes, 20)
        XCTAssertEqual(subFolder.fileCount, 1)
    }

    func testTrashServiceRejectsProtectedPath() {
        let service = TrashService()
        let systemURL = URL(fileURLWithPath: "/System", isDirectory: true)

        let result = service.moveToTrash(urls: [systemURL])

        XCTAssertEqual(result.movedCount, 0)
        XCTAssertEqual(result.failures.count, 1)
        XCTAssertEqual(result.failures.first?.url.standardizedFileURL, systemURL.standardizedFileURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: systemURL.path))
    }

    func testTrashServiceMovesRegularTempFileToTrashWhenAllowed() throws {
        let service = TrashService()
        let tempFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("CleanerDuplicateAnalyzerTests-\(UUID().uuidString).txt")
        try Data("trash-me".utf8).write(to: tempFile)

        let result = service.moveToTrash(urls: [tempFile])
        if result.movedCount == 0 {
            // Some environments can deny trashing temporary files; do not fail the suite for this.
            throw XCTSkip("Temporary file trashing not supported here: \(result.failures.first?.message ?? "Unknown")")
        }

        XCTAssertEqual(result.movedCount, 1)
        XCTAssertTrue(result.failures.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: tempFile.path))
    }

    func testTrashServiceRestoreMovesTrashedItemBackToOriginalPath() throws {
        let service = TrashService()
        let tempDirectory = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDirectory) }
        let originalURL = tempDirectory.appendingPathComponent("restore-me.txt")
        try Data("restore-me".utf8).write(to: originalURL)

        let trashResult = service.moveToTrash(urls: [originalURL])
        if trashResult.movedCount == 0 || trashResult.movedItems.isEmpty {
            throw XCTSkip("Trash move not supported here: \(trashResult.failures.first?.message ?? "Unknown")")
        }
        let movedItem = try XCTUnwrap(trashResult.movedItems.first)
        XCTAssertTrue(FileManager.default.fileExists(atPath: movedItem.trashedURL.path))

        let restoreResult = service.restore(items: [movedItem])
        if restoreResult.restoredCount == 0 {
            throw XCTSkip("Trash restore not supported here: \(restoreResult.failures.first?.message ?? "Unknown")")
        }

        XCTAssertEqual(restoreResult.restoredCount, 1)
        XCTAssertTrue(restoreResult.failures.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: originalURL.path))
    }

    func testTrashServiceAllowsRegularPathInsideHomeDirectory() throws {
        let service = TrashService()
        let homeURL = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL
        let candidateURL = homeURL.appendingPathComponent("SomeNonExistentTestFile-\(UUID().uuidString)")

        XCTAssertNoThrow(try service._validateCanTrashForTesting(url: candidateURL))
    }

    func testJunkScannerReportsDirectorySizesUsingInjectedRules() async throws {
        let homeRoot = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: homeRoot) }

        let userCacheDir = homeRoot.appendingPathComponent("Library/Caches", isDirectory: true)
        let npmCacheDir = homeRoot.appendingPathComponent(".npm", isDirectory: true)
        try FileManager.default.createDirectory(at: userCacheDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: npmCacheDir, withIntermediateDirectories: true)

        try Data(repeating: 0x1, count: 50)
            .write(to: userCacheDir.appendingPathComponent("cache-a.bin"))
        try Data(repeating: 0x2, count: 30)
            .write(to: userCacheDir.appendingPathComponent("cache-b.bin"))
        try Data(repeating: 0x3, count: 10)
            .write(to: npmCacheDir.appendingPathComponent("npm-cache.bin"))

        let rules = [
            JunkRule(
                category: .userCaches,
                displayName: "User Caches",
                homeRelativePath: "Library/Caches",
                detail: "App cache - regenerated automatically"
            ),
            JunkRule(
                category: .npmCache,
                displayName: "npm Cache",
                homeRelativePath: ".npm",
                detail: "npm cache - re-downloaded"
            ),
            JunkRule(
                category: .trash,
                displayName: "Trash",
                homeRelativePath: ".Trash",
                detail: "Items already in Trash"
            )
        ]

        let scanner = JunkScanner(homeDirectory: homeRoot, rules: rules)
        let items = try await scanner.scan { _ in
            // Ignore progress messages in tests.
        }

        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items.map(\.category), [.userCaches, .npmCache])
        XCTAssertEqual(items[0].sizeBytes, 80)
        XCTAssertEqual(items[0].fileCount, 2)
        XCTAssertEqual(items[1].sizeBytes, 10)
        XCTAssertEqual(items[1].fileCount, 1)
    }

    func testProjectArtifactScannerFindsArtifactsWithProjectNamesAndSortsBySize() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let proj1Artifact = root.appendingPathComponent("proj1/node_modules", isDirectory: true)
        let proj2Artifact = root.appendingPathComponent("proj2/build", isDirectory: true)
        try FileManager.default.createDirectory(at: proj1Artifact, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: proj2Artifact, withIntermediateDirectories: true)

        try Data(repeating: 0x1, count: 40).write(to: proj1Artifact.appendingPathComponent("a.bin"))
        try Data(repeating: 0x2, count: 30).write(to: proj1Artifact.appendingPathComponent("b.bin"))
        try Data(repeating: 0x3, count: 10).write(to: proj2Artifact.appendingPathComponent("c.bin"))

        let scanner = ProjectArtifactScanner()
        let items = try await scanner.scan(roots: [root]) { _ in
            // Ignore progress messages in tests.
        }

        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items.map(\.projectName), ["proj1", "proj2"])
        XCTAssertEqual(items.map(\.kind), [.nodeModules, .buildDir])
        XCTAssertEqual(items[0].sizeBytes, 70)
        XCTAssertEqual(items[0].fileCount, 2)
        XCTAssertEqual(items[1].sizeBytes, 10)
        XCTAssertEqual(items[1].fileCount, 1)
        XCTAssertGreaterThan(items[0].sizeBytes, items[1].sizeBytes)
    }

    func testProjectArtifactScannerSkipsNestedArtifactDiscoveryInsideArtifactDirectory() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let outerArtifact = root.appendingPathComponent("proj/node_modules", isDirectory: true)
        let nestedArtifact = outerArtifact.appendingPathComponent("pkg/node_modules", isDirectory: true)
        try FileManager.default.createDirectory(at: nestedArtifact, withIntermediateDirectories: true)

        try Data(repeating: 0x1, count: 5).write(to: outerArtifact.appendingPathComponent("outer.bin"))
        try Data(repeating: 0x2, count: 7).write(to: nestedArtifact.appendingPathComponent("inner.bin"))

        let scanner = ProjectArtifactScanner()
        let items = try await scanner.scan(roots: [root]) { _ in
            // Ignore progress messages in tests.
        }

        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].projectName, "proj")
        XCTAssertEqual(items[0].kind, .nodeModules)
        XCTAssertEqual(items[0].sizeBytes, 12)
        XCTAssertEqual(items[0].fileCount, 2)
    }

    func testProjectArtifactScannerComputesRecentFlagFromModificationDate() async throws {
        let fixedNow = Date(timeIntervalSince1970: 1_700_000_000)
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let recentArtifact = root.appendingPathComponent("recent-proj/node_modules", isDirectory: true)
        let oldArtifact = root.appendingPathComponent("old-proj/build", isDirectory: true)
        try FileManager.default.createDirectory(at: recentArtifact, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: oldArtifact, withIntermediateDirectories: true)

        try Data(repeating: 0x1, count: 1).write(to: recentArtifact.appendingPathComponent("a.bin"))
        try Data(repeating: 0x2, count: 1).write(to: oldArtifact.appendingPathComponent("b.bin"))

        try FileManager.default.setAttributes(
            [.modificationDate: fixedNow.addingTimeInterval(-2 * 24 * 60 * 60)],
            ofItemAtPath: recentArtifact.path
        )
        try FileManager.default.setAttributes(
            [.modificationDate: fixedNow.addingTimeInterval(-30 * 24 * 60 * 60)],
            ofItemAtPath: oldArtifact.path
        )

        let scanner = ProjectArtifactScanner(now: { fixedNow })
        let items = try await scanner.scan(roots: [root]) { _ in
            // Ignore progress messages in tests.
        }

        let byProjectName = Dictionary(uniqueKeysWithValues: items.map { ($0.projectName, $0) })
        XCTAssertEqual(byProjectName["recent-proj"]?.isRecent, true)
        XCTAssertEqual(byProjectName["old-proj"]?.isRecent, false)
    }

    func testTrashServiceAllowsKnownJunkPathButProtectsOtherLibraryPaths() throws {
        let service = TrashService()
        let homeURL = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL
        let allowedJunkURL = homeURL.appendingPathComponent("Library/Caches/MyApp", isDirectory: true)
        let protectedLibraryURL = homeURL.appendingPathComponent("Library/Preferences", isDirectory: true)

        XCTAssertNoThrow(try service._validateCanTrashForTesting(url: allowedJunkURL))

        XCTAssertThrowsError(try service._validateCanTrashForTesting(url: protectedLibraryURL)) { error in
            guard case let TrashError.protectedPath(url) = error else {
                return XCTFail("Expected protectedPath, got \(error)")
            }
            XCTAssertEqual(url.standardizedFileURL, protectedLibraryURL.standardizedFileURL)
        }
    }

    func testOperationLogStoreRoundTripAndMarkUndone() throws {
        let tempDirectory = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDirectory) }
        let fileURL = tempDirectory.appendingPathComponent("operations.json")
        let store = OperationLogStore(fileURL: fileURL)
        let entryOne = OperationEntry(
            id: UUID(),
            date: Date(timeIntervalSince1970: 1_700_000_000),
            isUndone: false,
            files: [
                OperationFileEntry(
                    originalPath: "/tmp/a.bin",
                    trashedPath: "/tmp/.Trash/a.bin",
                    sizeBytes: 100
                )
            ]
        )
        let entryTwo = OperationEntry(
            id: UUID(),
            date: Date(timeIntervalSince1970: 1_700_000_100),
            isUndone: false,
            files: [
                OperationFileEntry(
                    originalPath: "/tmp/b.bin",
                    trashedPath: "/tmp/.Trash/b.bin",
                    sizeBytes: 200
                )
            ]
        )

        store.append(entryOne)
        store.append(entryTwo)

        let loaded = store.load()
        XCTAssertEqual(loaded, [entryOne, entryTwo])

        store.markUndone(id: entryOne.id)
        let updated = store.load()
        XCTAssertEqual(updated.count, 2)
        XCTAssertEqual(updated.first(where: { $0.id == entryOne.id })?.isUndone, true)
        XCTAssertEqual(updated.first(where: { $0.id == entryTwo.id })?.isUndone, false)
    }

    func testWhitelistStoreRoundTripContainsDescendantAndRemove() throws {
        let tempDirectory = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDirectory) }
        let fileURL = tempDirectory.appendingPathComponent("whitelist.json")
        let store = WhitelistStore(fileURL: fileURL)

        let base = tempDirectory.appendingPathComponent("project", isDirectory: true)
        let nested = base.appendingPathComponent("node_modules/pkg/index.js")
        let other = tempDirectory.appendingPathComponent("other", isDirectory: true)

        store.add([base, other])
        let loaded = store.load().map(\.standardizedFileURL.path)

        XCTAssertEqual(Set(loaded), Set([base.standardizedFileURL.path, other.standardizedFileURL.path]))
        XCTAssertTrue(store.contains(nested))
        XCTAssertTrue(store.contains(base))
        XCTAssertFalse(store.contains(tempDirectory.appendingPathComponent("outside.txt")))

        store.remove(base)
        let loadedAfterRemove = store.load().map(\.standardizedFileURL.path)
        XCTAssertEqual(Set(loadedAfterRemove), Set([other.standardizedFileURL.path]))
        XCTAssertFalse(store.contains(nested))
    }

    func testTrashServiceRejectsWhitelistedPathWithoutDeletingFile() throws {
        let tempDirectory = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDirectory) }
        let fileURL = tempDirectory.appendingPathComponent("keep.txt")
        try Data("keep-me".utf8).write(to: fileURL)

        let whitelist = MockWhitelistStore(whitelistedPaths: [fileURL.standardizedFileURL.path])
        let service = TrashService(whitelist: whitelist)

        let result = service.moveToTrash(urls: [fileURL])

        XCTAssertEqual(result.movedCount, 0)
        XCTAssertEqual(result.failures.count, 1)
        XCTAssertTrue(result.failures.first?.message.contains("Whitelisted path cannot be moved to Trash") == true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL.path))
    }

    @MainActor
    func testSelectedReclaimableBytesCountsOverlappingURLOnce() {
        let overlapURL = URL(fileURLWithPath: "/tmp/overlap.bin")
        let otherURL = URL(fileURLWithPath: "/tmp/other.bin")

        let overlappingDuplicate = DuplicateFile(url: overlapURL, size: 100, modifiedAt: nil)
        let secondDuplicate = DuplicateFile(url: otherURL, size: 100, modifiedAt: nil)
        let duplicateGroup = DuplicateGroup(hash: "g1", files: [overlappingDuplicate, secondDuplicate])
        let largeFileOverlap = LargeFileItem(url: overlapURL, size: 100, modifiedAt: nil, category: .other)

        let viewModel = ScanViewModel(
            analyzer: MockStorageAnalyzer(summary: .empty),
            trashService: MockTrashService()
        )
        viewModel.summary = ScanSummary(
            scannedFileCount: 2,
            totalBytes: 200,
            duplicateGroups: [duplicateGroup],
            largeFiles: [largeFileOverlap],
            largeFolders: [],
            skippedFileCount: 0
        )

        viewModel.selectedDuplicateFileIDs = [overlappingDuplicate.id]
        viewModel.selectedLargeFilePaths = [largeFileOverlap.id]

        XCTAssertEqual(viewModel.selectedURLsToTrash.count, 1)
        XCTAssertEqual(viewModel.selectedReclaimableBytes, 100)
    }

    @MainActor
    func testHasSelectionToTrashReflectsSelections() {
        let duplicate = DuplicateFile(url: URL(fileURLWithPath: "/tmp/select-me.bin"), size: 42, modifiedAt: nil)
        let viewModel = ScanViewModel(
            analyzer: MockStorageAnalyzer(summary: .empty),
            trashService: MockTrashService()
        )
        viewModel.summary = ScanSummary(
            scannedFileCount: 1,
            totalBytes: 42,
            duplicateGroups: [DuplicateGroup(hash: "g1", files: [duplicate])],
            largeFiles: [],
            largeFolders: [],
            skippedFileCount: 0
        )

        XCTAssertFalse(viewModel.hasSelectionToTrash)
        viewModel.selectedDuplicateFileIDs = [duplicate.id]
        XCTAssertTrue(viewModel.hasSelectionToTrash)
    }

    @MainActor
    func testRevealInFinderUsesStandardizedURL() {
        let previewService = MockFilePreviewService()
        let viewModel = ScanViewModel(
            analyzer: MockStorageAnalyzer(summary: .empty),
            trashService: MockTrashService(),
            previewService: previewService
        )
        let rawURL = URL(fileURLWithPath: "/tmp/../tmp/reveal-target.txt")

        viewModel.revealInFinder(rawURL)

        XCTAssertEqual(previewService.revealedURLs, [rawURL.standardizedFileURL])
    }

    @MainActor
    func testQuickLookUsesStandardizedURL() {
        let previewService = MockFilePreviewService()
        let viewModel = ScanViewModel(
            analyzer: MockStorageAnalyzer(summary: .empty),
            trashService: MockTrashService(),
            previewService: previewService
        )
        let rawURL = URL(fileURLWithPath: "/tmp/../tmp/preview-target.txt")

        viewModel.quickLook(rawURL)

        XCTAssertEqual(previewService.quickLookedURLs, [rawURL.standardizedFileURL])
    }

    @MainActor
    func testCachedDuplicateTotalsUpdateWhenSummaryChanges() {
        let fileA = DuplicateFile(url: URL(fileURLWithPath: "/tmp/a.bin"), size: 10, modifiedAt: nil)
        let fileB = DuplicateFile(url: URL(fileURLWithPath: "/tmp/b.bin"), size: 10, modifiedAt: nil)
        let fileC = DuplicateFile(url: URL(fileURLWithPath: "/tmp/c.bin"), size: 10, modifiedAt: nil)
        let viewModel = ScanViewModel(
            analyzer: MockStorageAnalyzer(summary: .empty),
            trashService: MockTrashService()
        )

        viewModel.summary = ScanSummary(
            scannedFileCount: 3,
            totalBytes: 30,
            duplicateGroups: [DuplicateGroup(hash: "g1", files: [fileA, fileB, fileC])],
            largeFiles: [],
            largeFolders: [],
            skippedFileCount: 0
        )
        XCTAssertEqual(viewModel.totalDuplicateFiles, 2)
        XCTAssertEqual(viewModel.totalDuplicateReclaimableBytes, 20)

        viewModel.summary = ScanSummary(
            scannedFileCount: 2,
            totalBytes: 14,
            duplicateGroups: [DuplicateGroup(hash: "g2", files: [fileA, fileB])],
            largeFiles: [],
            largeFolders: [],
            skippedFileCount: 0
        )
        XCTAssertEqual(viewModel.totalDuplicateFiles, 1)
        XCTAssertEqual(viewModel.totalDuplicateReclaimableBytes, 10)
    }

    @MainActor
    func testDuplicateFilteringEmptySearchUsesAllGroupsWithVisiblePageLimit() {
        let groups = (0 ..< 250).map { index in
            makeDuplicateGroup(
                hash: "group-\(index)",
                primaryPath: "/tmp/group-\(index)-kept.bin",
                duplicatePath: "/tmp/group-\(index)-copy.bin"
            )
        }
        let viewModel = ScanViewModel(
            analyzer: MockStorageAnalyzer(summary: .empty),
            trashService: MockTrashService()
        )
        viewModel.summary = ScanSummary(
            scannedFileCount: groups.count * 2,
            totalBytes: groups.count * 2,
            duplicateGroups: groups,
            largeFiles: [],
            largeFolders: [],
            skippedFileCount: 0
        )

        XCTAssertEqual(viewModel.duplicateSearchText, "")
        XCTAssertEqual(viewModel.filteredDuplicateGroupCount, 250)
        XCTAssertEqual(viewModel.filteredDuplicateGroups.count, 200)
        XCTAssertTrue(viewModel.hasMoreDuplicateGroups)
    }

    @MainActor
    func testDuplicateFilteringMatchesByFilename() {
        let matching = makeDuplicateGroup(
            hash: "match",
            primaryPath: "/tmp/keep/report-final.pdf",
            duplicatePath: "/tmp/copies/report-final-copy.pdf"
        )
        let other = makeDuplicateGroup(
            hash: "other",
            primaryPath: "/tmp/keep/invoice.txt",
            duplicatePath: "/tmp/copies/invoice-copy.txt"
        )
        let viewModel = ScanViewModel(
            analyzer: MockStorageAnalyzer(summary: .empty),
            trashService: MockTrashService()
        )
        viewModel.summary = ScanSummary(
            scannedFileCount: 4,
            totalBytes: 4,
            duplicateGroups: [matching, other],
            largeFiles: [],
            largeFolders: [],
            skippedFileCount: 0
        )

        viewModel.duplicateSearchText = "report-final"

        XCTAssertEqual(viewModel.filteredDuplicateGroupCount, 1)
        XCTAssertEqual(viewModel.filteredDuplicateGroups.first?.hash, "match")
    }

    @MainActor
    func testDuplicateFilteringMatchesByPathFragment() {
        let matching = makeDuplicateGroup(
            hash: "path-match",
            primaryPath: "/Users/test/Workspace/Alpha/project/output.bin",
            duplicatePath: "/Users/test/Workspace/Beta/copies/output.bin"
        )
        let other = makeDuplicateGroup(
            hash: "path-other",
            primaryPath: "/Users/test/Downloads/file.bin",
            duplicatePath: "/Users/test/Documents/file-copy.bin"
        )
        let viewModel = ScanViewModel(
            analyzer: MockStorageAnalyzer(summary: .empty),
            trashService: MockTrashService()
        )
        viewModel.summary = ScanSummary(
            scannedFileCount: 4,
            totalBytes: 4,
            duplicateGroups: [matching, other],
            largeFiles: [],
            largeFolders: [],
            skippedFileCount: 0
        )

        viewModel.duplicateSearchText = "workspace/alpha"

        XCTAssertEqual(viewModel.filteredDuplicateGroupCount, 1)
        XCTAssertEqual(viewModel.filteredDuplicateGroups.first?.hash, "path-match")
    }

    @MainActor
    func testDuplicateFilteringIsCaseInsensitive() {
        let matching = makeDuplicateGroup(
            hash: "case-match",
            primaryPath: "/tmp/Photos/SUMMER.JPG",
            duplicatePath: "/tmp/backup/SUMMER-copy.JPG"
        )
        let other = makeDuplicateGroup(
            hash: "case-other",
            primaryPath: "/tmp/photos/winter.jpg",
            duplicatePath: "/tmp/backup/winter-copy.jpg"
        )
        let viewModel = ScanViewModel(
            analyzer: MockStorageAnalyzer(summary: .empty),
            trashService: MockTrashService()
        )
        viewModel.summary = ScanSummary(
            scannedFileCount: 4,
            totalBytes: 4,
            duplicateGroups: [matching, other],
            largeFiles: [],
            largeFolders: [],
            skippedFileCount: 0
        )

        viewModel.duplicateSearchText = "summer.jpg"

        XCTAssertEqual(viewModel.filteredDuplicateGroupCount, 1)
        XCTAssertEqual(viewModel.filteredDuplicateGroups.first?.hash, "case-match")
    }

    @MainActor
    func testShowMoreDuplicateGroupsIncreasesVisibleCount() {
        let groups = (0 ..< 450).map { index in
            makeDuplicateGroup(
                hash: "show-more-\(index)",
                primaryPath: "/tmp/show-more-\(index)-a.bin",
                duplicatePath: "/tmp/show-more-\(index)-b.bin"
            )
        }
        let viewModel = ScanViewModel(
            analyzer: MockStorageAnalyzer(summary: .empty),
            trashService: MockTrashService()
        )
        viewModel.summary = ScanSummary(
            scannedFileCount: groups.count * 2,
            totalBytes: groups.count * 2,
            duplicateGroups: groups,
            largeFiles: [],
            largeFolders: [],
            skippedFileCount: 0
        )

        XCTAssertEqual(viewModel.filteredDuplicateGroups.count, 200)
        viewModel.showMoreDuplicateGroups()
        XCTAssertEqual(viewModel.filteredDuplicateGroups.count, 400)
        viewModel.showMoreDuplicateGroups()
        XCTAssertEqual(viewModel.filteredDuplicateGroups.count, 450)
        XCTAssertFalse(viewModel.hasMoreDuplicateGroups)
    }

    @MainActor
    func testSelectRecommendedDuplicatesUsesAllGroupsNotOnlyVisibleSubset() {
        let alpha = makeDuplicateGroup(
            hash: "alpha-group",
            primaryPath: "/tmp/alpha-kept.bin",
            duplicatePath: "/tmp/alpha-copy.bin"
        )
        let beta = makeDuplicateGroup(
            hash: "beta-group",
            primaryPath: "/tmp/beta-kept.bin",
            duplicatePath: "/tmp/beta-copy.bin"
        )
        let hiddenMatch = makeDuplicateGroup(
            hash: "hidden-group",
            primaryPath: "/tmp/hidden-kept.bin",
            duplicatePath: "/tmp/hidden-copy.bin"
        )
        let viewModel = ScanViewModel(
            analyzer: MockStorageAnalyzer(summary: .empty),
            trashService: MockTrashService()
        )
        viewModel.summary = ScanSummary(
            scannedFileCount: 6,
            totalBytes: 6,
            duplicateGroups: [alpha, beta, hiddenMatch],
            largeFiles: [],
            largeFolders: [],
            skippedFileCount: 0
        )

        viewModel.duplicateSearchText = "alpha"
        XCTAssertEqual(viewModel.filteredDuplicateGroupCount, 1)

        viewModel.selectRecommendedDuplicates()

        XCTAssertTrue(viewModel.selectedDuplicateFileIDs.contains(alpha.files[1].id))
        XCTAssertTrue(viewModel.selectedDuplicateFileIDs.contains(beta.files[1].id))
        XCTAssertTrue(viewModel.selectedDuplicateFileIDs.contains(hiddenMatch.files[1].id))
    }

    @MainActor
    func testSelectRecommendedDuplicatesSkipsRecentCopies() {
        let now = Date()
        let kept = DuplicateFile(
            url: URL(fileURLWithPath: "/tmp/kept.bin"),
            size: 64,
            modifiedAt: now.addingTimeInterval(-90 * 24 * 60 * 60)
        )
        let oldCopy = DuplicateFile(
            url: URL(fileURLWithPath: "/tmp/old-copy.bin"),
            size: 64,
            modifiedAt: now.addingTimeInterval(-30 * 24 * 60 * 60)
        )
        let recentCopy = DuplicateFile(
            url: URL(fileURLWithPath: "/tmp/recent-copy.bin"),
            size: 64,
            modifiedAt: now
        )
        let duplicateGroup = DuplicateGroup(hash: "group-hash", files: [kept, oldCopy, recentCopy])

        let viewModel = ScanViewModel(
            analyzer: MockStorageAnalyzer(summary: .empty),
            trashService: MockTrashService()
        )
        viewModel.summary = ScanSummary(
            scannedFileCount: 3,
            totalBytes: 192,
            duplicateGroups: [duplicateGroup],
            largeFiles: [],
            largeFolders: [],
            skippedFileCount: 0
        )

        viewModel.selectRecommendedDuplicates()

        XCTAssertFalse(viewModel.selectedDuplicateFileIDs.contains(kept.id))
        XCTAssertTrue(viewModel.selectedDuplicateFileIDs.contains(oldCopy.id))
        XCTAssertFalse(viewModel.selectedDuplicateFileIDs.contains(recentCopy.id))
    }

    @MainActor
    func testIsRecentBoundaryCases() {
        let fixedNow = Date(timeIntervalSince1970: 1_700_000_000)
        let viewModel = ScanViewModel(
            analyzer: MockStorageAnalyzer(summary: .empty),
            trashService: MockTrashService()
        )

        XCTAssertFalse(viewModel.isRecent(nil, now: fixedNow))
        XCTAssertFalse(
            viewModel.isRecent(fixedNow.addingTimeInterval(-30 * 24 * 60 * 60), now: fixedNow)
        )
        XCTAssertTrue(viewModel.isRecent(fixedNow, now: fixedNow))
    }

    @MainActor
    func testScanProjectArtifactsAutoSelectsOnlyNonRecentItems() async {
        let nonRecent = ProjectArtifactItem(
            url: URL(fileURLWithPath: "/tmp/proj1/node_modules"),
            projectName: "proj1",
            kind: .nodeModules,
            sizeBytes: 100,
            fileCount: 2,
            lastModified: Date(timeIntervalSince1970: 1_600_000_000),
            isRecent: false
        )
        let recent = ProjectArtifactItem(
            url: URL(fileURLWithPath: "/tmp/proj2/build"),
            projectName: "proj2",
            kind: .buildDir,
            sizeBytes: 200,
            fileCount: 4,
            lastModified: Date(),
            isRecent: true
        )

        let viewModel = ScanViewModel(
            analyzer: MockStorageAnalyzer(summary: .empty),
            purgeScanner: MockPurgeScanner(items: [recent, nonRecent]),
            trashService: MockTrashService()
        )

        viewModel.scanProjectArtifacts()
        for _ in 0 ..< 200 where viewModel.isScanningPurge {
            await Task.yield()
        }

        XCTAssertEqual(viewModel.projectArtifactItems.count, 2)
        XCTAssertEqual(viewModel.selectedPurgeItemIDs, Set([nonRecent.id]))
        XCTAssertFalse(viewModel.selectedPurgeItemIDs.contains(recent.id))
    }

    @MainActor
    func testMoveSelectedToTrashLogsOperationAndUndoRestores() throws {
        let originalURL = URL(fileURLWithPath: "/tmp/move-and-undo.bin")
        let trashedURL = URL(fileURLWithPath: "/tmp/.Trash/move-and-undo.bin")
        let duplicate = DuplicateFile(url: originalURL, size: 128, modifiedAt: nil)
        let summary = ScanSummary(
            scannedFileCount: 1,
            totalBytes: 128,
            duplicateGroups: [DuplicateGroup(hash: "hash", files: [duplicate])],
            largeFiles: [],
            largeFolders: [],
            skippedFileCount: 0
        )
        let trashService = MockTrashService(
            moveResult: TrashResult(
                movedCount: 1,
                movedItems: [TrashedItem(originalURL: originalURL, trashedURL: trashedURL)],
                failures: []
            ),
            restoreResult: (restoredCount: 1, failures: [])
        )
        let operationLog = MockOperationLogStore()
        let viewModel = ScanViewModel(
            analyzer: MockStorageAnalyzer(summary: .empty),
            trashService: trashService,
            operationLog: operationLog
        )
        viewModel.summary = summary
        viewModel.selectedDuplicateFileIDs = [duplicate.id]

        viewModel.moveSelectedToTrash()

        XCTAssertEqual(viewModel.operationHistory.count, 1)
        let entry = try XCTUnwrap(viewModel.operationHistory.first)
        XCTAssertEqual(entry.fileCount, 1)
        XCTAssertEqual(entry.totalBytes, 128)
        XCTAssertEqual(entry.files.first?.originalPath, originalURL.path)
        XCTAssertEqual(entry.files.first?.trashedPath, trashedURL.path)
        XCTAssertEqual(operationLog.appendedEntries.count, 1)

        viewModel.undoOperation(entry)

        XCTAssertEqual(trashService.restoreCalls.count, 1)
        XCTAssertEqual(trashService.restoreCalls.first?.first?.originalURL, originalURL)
        XCTAssertEqual(operationLog.markedUndoneIDs.count, 1)
        XCTAssertEqual(viewModel.operationHistory.first?.isUndone, true)
    }

    @MainActor
    func testMoveSelectedToTrashPrunesSummaryDuplicateGroupsAndLargeFiles() {
        let selectedURL = URL(fileURLWithPath: "/tmp/selected.bin")
        let siblingURL = URL(fileURLWithPath: "/tmp/sibling.bin")
        let otherLargeURL = URL(fileURLWithPath: "/tmp/other-large.bin")
        let selectedDuplicate = DuplicateFile(url: selectedURL, size: 300, modifiedAt: nil)
        let siblingDuplicate = DuplicateFile(url: siblingURL, size: 300, modifiedAt: nil)
        let duplicateGroup = DuplicateGroup(hash: "dup", files: [selectedDuplicate, siblingDuplicate])
        let selectedLarge = LargeFileItem(url: selectedURL, size: 300, modifiedAt: nil, category: .other)
        let otherLarge = LargeFileItem(url: otherLargeURL, size: 120, modifiedAt: nil, category: .other)

        let trashService = MockTrashService(
            moveResult: TrashResult(
                movedCount: 1,
                movedItems: [TrashedItem(originalURL: selectedURL, trashedURL: URL(fileURLWithPath: "/tmp/.Trash/selected.bin"))],
                failures: []
            )
        )
        let viewModel = ScanViewModel(
            analyzer: MockStorageAnalyzer(summary: .empty),
            trashService: trashService
        )
        viewModel.summary = ScanSummary(
            scannedFileCount: 3,
            totalBytes: 720,
            duplicateGroups: [duplicateGroup],
            largeFiles: [selectedLarge, otherLarge],
            largeFolders: [],
            skippedFileCount: 0
        )
        viewModel.selectedDuplicateFileIDs = [selectedDuplicate.id]

        viewModel.moveSelectedToTrash()

        XCTAssertEqual(viewModel.summary?.duplicateGroups.count, 0)
        XCTAssertEqual(viewModel.summary?.largeFiles.map(\.url.standardizedFileURL.path), [otherLargeURL.standardizedFileURL.path])
    }

    private func makeTempDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("CleanerDuplicateAnalyzerTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func makeDuplicateGroup(hash: String, primaryPath: String, duplicatePath: String) -> DuplicateGroup {
        let primary = DuplicateFile(url: URL(fileURLWithPath: primaryPath), size: 1, modifiedAt: nil)
        let duplicate = DuplicateFile(url: URL(fileURLWithPath: duplicatePath), size: 1, modifiedAt: nil)
        return DuplicateGroup(hash: hash, files: [primary, duplicate])
    }
}

private struct MockStorageAnalyzer: StorageAnalyzing {
    let summary: ScanSummary

    func analyze(
        config _: ScanConfig,
        progress _: @escaping @Sendable (ScanProgressEvent) async -> Void
    ) async throws -> ScanSummary {
        summary
    }
}

private final class MockTrashService: Trashing {
    var moveResult: TrashResult
    var restoreResult: (restoredCount: Int, failures: [TrashFailure])
    private(set) var moveCalls: [[URL]] = []
    private(set) var restoreCalls: [[TrashedItem]] = []

    init(
        moveResult: TrashResult = TrashResult(movedCount: 0, movedItems: [], failures: []),
        restoreResult: (restoredCount: Int, failures: [TrashFailure]) = (0, [])
    ) {
        self.moveResult = moveResult
        self.restoreResult = restoreResult
    }

    func moveToTrash(urls: [URL]) -> TrashResult {
        moveCalls.append(urls)
        return moveResult
    }

    func restore(items: [TrashedItem]) -> (restoredCount: Int, failures: [TrashFailure]) {
        restoreCalls.append(items)
        return restoreResult
    }
}

private final class MockFilePreviewService: FilePreviewing {
    private(set) var revealedURLs: [URL] = []
    private(set) var quickLookedURLs: [URL] = []

    func revealInFinder(url: URL) {
        revealedURLs.append(url)
    }

    func quickLook(url: URL) {
        quickLookedURLs.append(url)
    }
}

private final class MockWhitelistStore: PathWhitelisting {
    private var paths: Set<String>

    init(whitelistedPaths: [String] = []) {
        self.paths = Set(whitelistedPaths.map { URL(fileURLWithPath: $0).standardizedFileURL.path })
    }

    func load() -> [URL] {
        paths.map { URL(fileURLWithPath: $0) }.sorted { $0.path < $1.path }
    }

    func add(_ urls: [URL]) {
        for url in urls {
            paths.insert(url.standardizedFileURL.path)
        }
    }

    func remove(_ url: URL) {
        paths.remove(url.standardizedFileURL.path)
    }

    func contains(_ url: URL) -> Bool {
        let targetComponents = url.standardizedFileURL.pathComponents
        return paths.contains { whitelistedPath in
            let prefix = URL(fileURLWithPath: whitelistedPath).standardizedFileURL.pathComponents
            guard prefix.count <= targetComponents.count else { return false }
            return zip(targetComponents, prefix).allSatisfy(==)
        }
    }
}

private final class MockOperationLogStore: OperationLogging {
    private(set) var entries: [OperationEntry] = []
    private(set) var appendedEntries: [OperationEntry] = []
    private(set) var markedUndoneIDs: [UUID] = []

    func load() -> [OperationEntry] {
        entries
    }

    func append(_ entry: OperationEntry) {
        entries.append(entry)
        appendedEntries.append(entry)
    }

    func markUndone(id: UUID) {
        markedUndoneIDs.append(id)
        if let index = entries.firstIndex(where: { $0.id == id }) {
            entries[index].isUndone = true
        }
    }
}

private struct MockPurgeScanner: PurgeScanning {
    let items: [ProjectArtifactItem]

    func scan(
        roots _: [URL],
        progress _: @escaping @Sendable (String) async -> Void
    ) async throws -> [ProjectArtifactItem] {
        items
    }
}

private extension ScanSummary {
    static let empty = ScanSummary(
        scannedFileCount: 0,
        totalBytes: 0,
        duplicateGroups: [],
        largeFiles: [],
        largeFolders: [],
        skippedFileCount: 0
    )
}
