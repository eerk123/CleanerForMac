import AppKit
import Foundation
import SwiftUI

@MainActor
final class ScanViewModel: ObservableObject {
    static let duplicateVisiblePageSize = 200

    struct TrashPreview: Identifiable {
        struct Item: Identifiable {
            let path: String
            let size: Int

            var id: String { path }
        }

        let items: [Item]

        var id: String { items.first?.path ?? "empty-trash-preview" }
        var totalBytes: Int { items.reduce(0) { $0 + $1.size } }
        var count: Int { items.count }
    }

    enum ResultTab: String, CaseIterable, Identifiable {
        case duplicates = "Duplicates"
        case largeFiles = "Large Files"
        case largeFolders = "Large Folders"
        case systemJunk = "System Junk"
        case projectPurge = "Project Purge"
        case protected = "Protected"
        case history = "History"

        var id: String { rawValue }

        var systemImage: String {
            switch self {
            case .duplicates:
                return "doc.on.doc"
            case .largeFiles:
                return "doc"
            case .largeFolders:
                return "folder"
            case .systemJunk:
                return "internaldrive"
            case .projectPurge:
                return "hammer"
            case .protected:
                return "lock.shield"
            case .history:
                return "clock"
            }
        }
    }

    @Published var selectedFolder: URL
    @Published var isScanning = false
    @Published var statusText = "Ready to scan Home folder."
    @Published var lastError: String?
    @Published var lastActionText: String?
    @Published var summary: ScanSummary? {
        didSet {
            rebuildSummaryCaches()
        }
    }
    @Published var selectedTab: ResultTab = .duplicates
    @Published var duplicateSearchText = "" {
        didSet {
            resetDuplicateVisibleLimit()
            rebuildFilteredDuplicateGroupsCache()
        }
    }
    @Published var duplicateVisibleLimit = ScanViewModel.duplicateVisiblePageSize
    @Published var selectedDuplicateFileIDs: Set<UUID> = []
    @Published var selectedLargeFilePaths: Set<String> = []
    @Published var systemJunkItems: [JunkItem] = [] {
        didSet {
            rebuildJunkLookup()
        }
    }
    @Published var selectedJunkItemIDs: Set<String> = []
    @Published var isScanningJunk = false
    @Published var projectArtifactItems: [ProjectArtifactItem] = [] {
        didSet {
            guard !isCollapsingProjectArtifacts else { return }
            let unique = Self.uniqueProjectArtifacts(projectArtifactItems)
            if unique.count != projectArtifactItems.count {
                isCollapsingProjectArtifacts = true
                projectArtifactItems = unique
                isCollapsingProjectArtifacts = false
            }
            rebuildPurgeLookup(from: unique)
        }
    }
    @Published var selectedPurgeItemIDs: Set<String> = []
    @Published var isScanningPurge = false
    @Published var operationHistory: [OperationEntry] = []
    @Published var whitelistPaths: [URL] = []
    @Published var pendingTrashPreview: TrashPreview?
    @Published private(set) var isPerformingFileOperation = false

    private let analyzer: StorageAnalyzing
    private let junkScanner: JunkScanning
    private let purgeScanner: PurgeScanning
    private let trashService: Trashing
    private let filePreviewService: FilePreviewing
    private let operationLog: OperationLogging
    private let whitelist: PathWhitelisting
    private var currentTask: Task<Void, Never>?
    private var currentJunkTask: Task<Void, Never>?
    private var currentPurgeTask: Task<Void, Never>?
    /// Bumped when a scan starts and when the user cancels, so a finished task cannot
    /// overwrite a newer scan or turn a cancel into "Scan failed."
    private var scanGeneration = 0
    private var junkGeneration = 0
    private var purgeGeneration = 0
    private var isCollapsingProjectArtifacts = false
    private(set) var duplicateFileByID: [UUID: (path: String, size: Int)] = [:]
    private(set) var largeFileByID: [String: (path: String, size: Int)] = [:]
    private(set) var junkItemByID: [String: (path: String, size: Int)] = [:]
    private(set) var purgeItemByID: [String: (path: String, size: Int)] = [:]
    private(set) var cachedTotalDuplicateFiles = 0
    private(set) var cachedTotalDuplicateReclaimableBytes = 0
    private var cachedFilteredDuplicateGroups: [DuplicateGroup] = []

    init(
        analyzer: StorageAnalyzing = StorageAnalyzer(),
        junkScanner: JunkScanning = JunkScanner(),
        purgeScanner: PurgeScanning = ProjectArtifactScanner(),
        trashService: Trashing = TrashService(),
        previewService: FilePreviewing = FilePreviewService(),
        operationLog: OperationLogging = OperationLogStore(),
        whitelist: PathWhitelisting = WhitelistStore()
    ) {
        self.analyzer = analyzer
        self.junkScanner = junkScanner
        self.purgeScanner = purgeScanner
        self.trashService = trashService
        filePreviewService = previewService
        self.operationLog = operationLog
        self.whitelist = whitelist
        selectedFolder = FileManager.default.homeDirectoryForCurrentUser

        var loadErrors: [String] = []
        do {
            operationHistory = try operationLog.load().sorted { $0.date > $1.date }
        } catch {
            loadErrors.append("History unavailable: \(error.localizedDescription)")
        }
        do {
            whitelistPaths = try whitelist.load().sorted { $0.path < $1.path }
        } catch {
            loadErrors.append("Protected paths unavailable, moving to Trash is blocked: \(error.localizedDescription)")
        }
        if !loadErrors.isEmpty {
            lastError = loadErrors.joined(separator: " ")
        }
    }

    var duplicateGroups: [DuplicateGroup] { summary?.duplicateGroups ?? [] }
    var largeFiles: [LargeFileItem] { summary?.largeFiles ?? [] }
    var largeFolders: [FolderUsageItem] { summary?.largeFolders ?? [] }
    var scannedFileCount: Int { summary?.scannedFileCount ?? 0 }
    var totalScannedBytes: Int { summary?.totalBytes ?? 0 }
    var skippedFileCount: Int { summary?.skippedFileCount ?? 0 }

    var totalDuplicateFiles: Int {
        cachedTotalDuplicateFiles
    }

    var totalDuplicateReclaimableBytes: Int {
        cachedTotalDuplicateReclaimableBytes
    }

    var filteredDuplicateGroups: [DuplicateGroup] {
        Array(cachedFilteredDuplicateGroups.prefix(duplicateVisibleLimit))
    }

    var filteredDuplicateGroupCount: Int {
        cachedFilteredDuplicateGroups.count
    }

    var hasMoreDuplicateGroups: Bool {
        filteredDuplicateGroupCount > duplicateVisibleLimit
    }

    var junkReclaimableBytes: Int {
        selectedJunkItemIDs.reduce(0) { partialResult, id in
            partialResult + (junkItemByID[id]?.size ?? 0)
        }
    }

    var purgeReclaimableBytes: Int {
        selectedPurgeItemIDs.reduce(0) { partialResult, id in
            partialResult + (purgeItemByID[id]?.size ?? 0)
        }
    }

    var hasSelectionToTrash: Bool {
        !selectedDuplicateFileIDs.isEmpty
            || !selectedLargeFilePaths.isEmpty
            || !selectedJunkItemIDs.isEmpty
            || !selectedPurgeItemIDs.isEmpty
    }

    var selectedURLsToTrash: [URL] {
        selectedURLSizeMap().keys.map { URL(fileURLWithPath: $0).standardizedFileURL }
    }

    var selectedReclaimableBytes: Int {
        selectedURLSizeMap().values.reduce(0, +)
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.title = "Choose folder to analyze"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false

        if panel.runModal() == .OK, let url = panel.url {
            selectedFolder = url
            resetResults()
            statusText = "Ready to scan: \(url.path)"
        }
    }

    func quickScanHome() {
        selectedFolder = FileManager.default.homeDirectoryForCurrentUser
        startScan()
    }

    func startScan() {
        guard !isScanning else { return }
        resetResults()
        isScanning = true
        statusText = "Starting scan..."
        lastError = nil
        lastActionText = nil

        let config = ScanConfig.default(rootURL: selectedFolder)
        scanGeneration += 1
        let generation = scanGeneration
        currentTask = Task {
            defer {
                guard generation == self.scanGeneration else { return }
                self.isScanning = false
                self.currentTask = nil
            }
            do {
                let result = try await analyzer.analyze(config: config) { event in
                    await MainActor.run {
                        guard generation == self.scanGeneration else { return }
                        self.statusText = event.message
                    }
                }
                guard generation == self.scanGeneration else { return }
                summary = result
            } catch {
                guard generation == self.scanGeneration else { return }
                self.recordScanFailure(error, failedStatus: "Scan failed.")
            }
        }
    }

    func cancelScan() {
        scanGeneration += 1
        junkGeneration += 1
        purgeGeneration += 1
        currentTask?.cancel()
        currentJunkTask?.cancel()
        currentPurgeTask?.cancel()
        currentTask = nil
        currentJunkTask = nil
        currentPurgeTask = nil
        isScanning = false
        isScanningJunk = false
        isScanningPurge = false
        lastError = nil
        statusText = "Scan cancelled."
    }

    func scanSystemJunk() {
        guard !isScanningJunk else { return }
        isScanningJunk = true
        statusText = "Starting system junk scan..."
        lastError = nil
        lastActionText = nil

        junkGeneration += 1
        let generation = junkGeneration
        currentJunkTask = Task {
            defer {
                guard generation == self.junkGeneration else { return }
                self.isScanningJunk = false
                self.currentJunkTask = nil
            }
            do {
                let items = try await junkScanner.scan { message in
                    await MainActor.run {
                        guard generation == self.junkGeneration else { return }
                        self.statusText = message
                    }
                }
                guard generation == self.junkGeneration else { return }
                systemJunkItems = items
                statusText = items.isEmpty
                    ? "No system junk found."
                    : "System junk scan done. Found \(items.count) junk location(s)."
            } catch {
                guard generation == self.junkGeneration else { return }
                self.recordScanFailure(error, failedStatus: "System junk scan failed.")
            }
        }
    }

    func scanProjectArtifacts() {
        guard !isScanningPurge else { return }
        isScanningPurge = true
        statusText = "Starting project artifact scan..."
        lastError = nil
        lastActionText = nil

        let roots = ProjectArtifactScanDefaults.defaultRoots()
        purgeGeneration += 1
        let generation = purgeGeneration
        currentPurgeTask = Task {
            defer {
                guard generation == self.purgeGeneration else { return }
                self.isScanningPurge = false
                self.currentPurgeTask = nil
            }
            do {
                let items = try await purgeScanner.scan(roots: roots) { message in
                    await MainActor.run {
                        guard generation == self.purgeGeneration else { return }
                        self.statusText = message
                    }
                }
                guard generation == self.purgeGeneration else { return }
                let uniqueItems = Self.uniqueProjectArtifacts(items)
                projectArtifactItems = uniqueItems
                selectedPurgeItemIDs = []
                statusText = uniqueItems.isEmpty
                    ? "No project artifacts found."
                    : "Project purge scan done. Found \(uniqueItems.count) artifact folder(s)."
            } catch {
                guard generation == self.purgeGeneration else { return }
                self.recordScanFailure(error, failedStatus: "Project purge scan failed.")
            }
        }
    }

    func toggleDuplicateSelection(_ file: DuplicateFile) {
        if selectedDuplicateFileIDs.contains(file.id) {
            selectedDuplicateFileIDs.remove(file.id)
        } else {
            selectedDuplicateFileIDs.insert(file.id)
        }
    }

    func toggleLargeFileSelection(_ file: LargeFileItem) {
        if selectedLargeFilePaths.contains(file.id) {
            selectedLargeFilePaths.remove(file.id)
        } else {
            selectedLargeFilePaths.insert(file.id)
        }
    }

    func toggleJunkSelection(_ item: JunkItem) {
        if selectedJunkItemIDs.contains(item.id) {
            selectedJunkItemIDs.remove(item.id)
        } else {
            selectedJunkItemIDs.insert(item.id)
        }
    }

    func togglePurgeSelection(_ item: ProjectArtifactItem) {
        if selectedPurgeItemIDs.contains(item.id) {
            selectedPurgeItemIDs.remove(item.id)
        } else {
            selectedPurgeItemIDs.insert(item.id)
        }
    }

    func selectRecommendedDuplicates() {
        var newSelection: Set<UUID> = selectedDuplicateFileIDs
        for group in duplicateGroups {
            let ordered = DuplicateKeeper.sortedKeeperFirst(group.files)
            guard let keeper = ordered.first else { continue }
            newSelection.remove(keeper.id)
            for file in ordered.dropFirst() {
                guard !isRecent(file.modifiedAt) else { continue }
                newSelection.insert(file.id)
            }
        }
        selectedDuplicateFileIDs = newSelection
    }

    func showMoreDuplicateGroups() {
        guard hasMoreDuplicateGroups else { return }
        duplicateVisibleLimit = min(
            duplicateVisibleLimit + ScanViewModel.duplicateVisiblePageSize,
            filteredDuplicateGroupCount
        )
    }

    func isRecent(_ date: Date?, now: Date = Date()) -> Bool {
        guard let date else { return false }
        return now.timeIntervalSince(date) < RecentActivity.thresholdInterval
    }

    func selectRecommendedJunk() {
        selectedJunkItemIDs = Set(systemJunkItems.map(\.id))
    }

    func selectAllPurgeExceptRecent() {
        selectedPurgeItemIDs = Set(projectArtifactItems.filter { !$0.isRecent }.map(\.id))
    }

    func moveSelectedToTrash() async {
        guard !isPerformingFileOperation else { return }
        let urls = selectedURLsToTrash
        guard !urls.isEmpty else { return }
        pendingTrashPreview = nil
        let sizeByURL = selectedURLSizeMap()

        isPerformingFileOperation = true
        statusText = "Moving \(urls.count) item(s) to Trash..."
        let trashService = self.trashService
        let result = await Task.detached(priority: .userInitiated) {
            trashService.moveToTrash(urls: urls)
        }.value
        isPerformingFileOperation = false
        statusText = "Move to Trash finished."
        lastActionText = "Moved \(result.movedCount) item(s) to Trash."

        var errors: [String] = []
        if let firstFailure = result.failures.first {
            errors.append("\(firstFailure.message) (\(result.failures.count) failed)")
        }

        if !result.movedItems.isEmpty {
            let files = result.movedItems.map { moved in
                let standardizedOriginalURL = moved.originalURL.standardizedFileURL
                return OperationFileEntry(
                    originalPath: standardizedOriginalURL.path,
                    trashedPath: moved.trashedURL.path,
                    sizeBytes: sizeByURL[standardizedOriginalURL.path] ?? 0
                )
            }
            let operation = OperationEntry(
                id: UUID(),
                date: Date(),
                isUndone: false,
                files: files
            )
            do {
                try operationLog.append(operation)
            } catch {
                errors.append(
                    "History was not saved, so Undo will be lost after restart: \(error.localizedDescription)"
                )
            }
            operationHistory.insert(operation, at: 0)
        }

        lastError = errors.isEmpty ? nil : errors.joined(separator: " ")

        let movedPaths = Set(result.movedItems.map { $0.originalURL.standardizedFileURL.path })
        if !movedPaths.isEmpty {
            deselectMovedItems(movedPaths: movedPaths)
            systemJunkItems.removeAll { Self.isSameOrInside($0.url, anyOf: movedPaths) }
            projectArtifactItems.removeAll { Self.isSameOrInside($0.url, anyOf: movedPaths) }
            pruneSummaryAfterTrash(movedPaths: movedPaths)
            dropSelectionMissingFromLookups()
        }
    }

    func prepareTrashPreview() {
        let sortedItems = selectedURLSizeMap()
            .map { TrashPreview.Item(path: $0.key, size: $0.value) }
            .sorted { lhs, rhs in
                if lhs.size == rhs.size {
                    return lhs.path < rhs.path
                }
                return lhs.size > rhs.size
            }
        guard !sortedItems.isEmpty else {
            pendingTrashPreview = nil
            return
        }
        pendingTrashPreview = TrashPreview(items: sortedItems)
    }

    func clearTrashPreview() {
        pendingTrashPreview = nil
    }

    func protectSelectedPaths() {
        let urls = selectedURLsToTrash
        guard !urls.isEmpty else { return }

        do {
            try whitelist.add(urls)
            whitelistPaths = try whitelist.load().sorted { $0.path < $1.path }
            lastActionText = "Protected \(urls.count) selected path(s)."
            lastError = nil
        } catch {
            lastActionText = nil
            lastError = "Paths were NOT protected: \(error.localizedDescription)"
        }
    }

    func unprotectPath(_ url: URL) {
        do {
            try whitelist.remove(url)
            whitelistPaths = try whitelist.load().sorted { $0.path < $1.path }
            lastActionText = "Removed protected path: \(url.path)"
            lastError = nil
        } catch {
            lastActionText = nil
            lastError = "Protected path was not removed: \(error.localizedDescription)"
        }
    }

    func revealInFinder(_ url: URL) {
        filePreviewService.revealInFinder(url: url.standardizedFileURL)
    }

    func quickLook(_ url: URL) {
        filePreviewService.quickLook(url: url.standardizedFileURL)
    }

    func undoOperation(_ entry: OperationEntry) async {
        guard !entry.isUndone, !isPerformingFileOperation else { return }

        let items = entry.files.map {
            TrashedItem(
                originalURL: URL(fileURLWithPath: $0.originalPath),
                trashedURL: URL(fileURLWithPath: $0.trashedPath)
            )
        }

        isPerformingFileOperation = true
        statusText = "Restoring \(items.count) item(s)..."
        let trashService = self.trashService
        let result = await Task.detached(priority: .userInitiated) {
            trashService.restore(items: items)
        }.value
        isPerformingFileOperation = false
        statusText = "Restore finished."

        var errors: [String] = []
        if let firstFailure = result.failures.first {
            errors.append("\(firstFailure.message) (\(result.failures.count) failed)")
        }

        if result.restoredCount > 0 {
            do {
                try operationLog.markUndone(id: entry.id)
            } catch {
                errors.append("Undo state was not saved: \(error.localizedDescription)")
            }
            if let index = operationHistory.firstIndex(where: { $0.id == entry.id }) {
                operationHistory[index].isUndone = true
            }
            lastActionText = "Restored \(result.restoredCount) item(s)."
        }

        lastError = errors.isEmpty ? nil : errors.joined(separator: " ")
    }

    private func selectedURLSizeMap() -> [String: Int] {
        var uniqueSizesByPath: [String: Int] = [:]
        appendSelectedSizes(from: selectedDuplicateFileIDs, lookup: duplicateFileByID, into: &uniqueSizesByPath)
        appendSelectedSizes(from: selectedLargeFilePaths, lookup: largeFileByID, into: &uniqueSizesByPath)
        appendSelectedSizes(from: selectedJunkItemIDs, lookup: junkItemByID, into: &uniqueSizesByPath)
        appendSelectedSizes(from: selectedPurgeItemIDs, lookup: purgeItemByID, into: &uniqueSizesByPath)
        return Self.droppingPathsInsideOtherPaths(uniqueSizesByPath)
    }

    /// When both a folder and something inside it are selected (e.g. `~/Library/Caches` and
    /// `~/Library/Caches/CocoaPods`), only the folder is trashed and its bytes are counted once.
    private static func droppingPathsInsideOtherPaths(_ sizesByPath: [String: Int]) -> [String: Int] {
        guard sizesByPath.count > 1 else { return sizesByPath }
        let selectedPaths = Set(sizesByPath.keys)
        return sizesByPath.filter { path, _ in
            !hasSelectedAncestor(path, in: selectedPaths)
        }
    }

    private static func hasSelectedAncestor(_ path: String, in paths: Set<String>) -> Bool {
        var current = path
        while true {
            let parent = (current as NSString).deletingLastPathComponent
            guard !parent.isEmpty, parent != current else { return false }
            if paths.contains(parent) { return true }
            current = parent
        }
    }

    private static func isSameOrInside(_ url: URL, anyOf paths: Set<String>) -> Bool {
        let path = url.standardizedFileURL.path
        return paths.contains(path) || hasSelectedAncestor(path, in: paths)
    }

    /// Keeps the first item for each standardized path. `Dictionary(uniqueKeysWithValues:)`
    /// traps when overlapping scan roots report the same folder twice.
    static func uniqueProjectArtifacts(_ items: [ProjectArtifactItem]) -> [ProjectArtifactItem] {
        var seen = Set<String>()
        var unique: [ProjectArtifactItem] = []
        for item in items {
            if seen.insert(item.url.standardizedFileURL.path).inserted {
                unique.append(item)
            }
        }
        return unique
    }

    private func recordScanFailure(_ error: Error, failedStatus: String) {
        if isCancellation(error) {
            statusText = "Scan cancelled."
            lastError = nil
            return
        }
        if let scanError = error as? ScanError {
            lastError = scanError.localizedDescription
        } else {
            lastError = error.localizedDescription
        }
        statusText = failedStatus
    }

    private func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let scanError = error as? ScanError, case .cancelled = scanError { return true }
        return false
    }

    /// Drops selection only for paths that actually moved. A failed trash leaves those rows selected.
    private func deselectMovedItems(movedPaths: Set<String>) {
        selectedDuplicateFileIDs = Set(selectedDuplicateFileIDs.filter { id in
            guard let path = duplicateFileByID[id]?.path else { return false }
            return !Self.isSameOrInside(URL(fileURLWithPath: path), anyOf: movedPaths)
        })
        selectedLargeFilePaths = Set(selectedLargeFilePaths.filter { id in
            guard let path = largeFileByID[id]?.path else { return false }
            return !Self.isSameOrInside(URL(fileURLWithPath: path), anyOf: movedPaths)
        })
        selectedJunkItemIDs = Set(selectedJunkItemIDs.filter { id in
            guard let path = junkItemByID[id]?.path else { return false }
            return !Self.isSameOrInside(URL(fileURLWithPath: path), anyOf: movedPaths)
        })
        selectedPurgeItemIDs = Set(selectedPurgeItemIDs.filter { id in
            guard let path = purgeItemByID[id]?.path else { return false }
            return !Self.isSameOrInside(URL(fileURLWithPath: path), anyOf: movedPaths)
        })
    }

    /// Removes selections whose rows disappeared with a moved parent, such as a duplicate
    /// group that no longer has two files. Rows that failed to move stay selected.
    private func dropSelectionMissingFromLookups() {
        selectedDuplicateFileIDs = Set(selectedDuplicateFileIDs.filter { duplicateFileByID[$0] != nil })
        selectedLargeFilePaths = Set(selectedLargeFilePaths.filter { largeFileByID[$0] != nil })
        selectedJunkItemIDs = Set(selectedJunkItemIDs.filter { junkItemByID[$0] != nil })
        selectedPurgeItemIDs = Set(selectedPurgeItemIDs.filter { purgeItemByID[$0] != nil })
    }

    private func rebuildSummaryCaches() {
        guard let summary else {
            duplicateFileByID = [:]
            largeFileByID = [:]
            cachedTotalDuplicateFiles = 0
            cachedTotalDuplicateReclaimableBytes = 0
            cachedFilteredDuplicateGroups = []
            resetDuplicateVisibleLimit()
            return
        }

        duplicateFileByID = Dictionary(
            uniqueKeysWithValues: summary.duplicateGroups
                .flatMap(\.files)
                .map { file in
                    let standardizedPath = file.url.standardizedFileURL.path
                    return (file.id, (standardizedPath, file.size))
                }
        )
        largeFileByID = Dictionary(
            uniqueKeysWithValues: summary.largeFiles.map { item in
                let standardizedPath = item.url.standardizedFileURL.path
                return (item.id, (standardizedPath, item.size))
            }
        )
        cachedTotalDuplicateFiles = summary.duplicateGroups.reduce(0) { $0 + $1.duplicateCount }
        cachedTotalDuplicateReclaimableBytes = summary.duplicateGroups.reduce(0) { $0 + $1.reclaimableBytes }
        resetDuplicateVisibleLimit()
        rebuildFilteredDuplicateGroupsCache()
    }

    private func rebuildJunkLookup() {
        junkItemByID = Dictionary(
            uniqueKeysWithValues: systemJunkItems.map { item in
                let standardizedPath = item.url.standardizedFileURL.path
                return (item.id, (standardizedPath, item.sizeBytes))
            }
        )
    }

    private func rebuildPurgeLookup(from items: [ProjectArtifactItem]) {
        var lookup: [String: (path: String, size: Int)] = [:]
        for item in items {
            let standardizedPath = item.url.standardizedFileURL.path
            if lookup[item.id] == nil {
                lookup[item.id] = (standardizedPath, item.sizeBytes)
            }
        }
        purgeItemByID = lookup
    }

    private func pruneSummaryAfterTrash(movedPaths: Set<String>) {
        guard let summary else { return }

        let updatedDuplicateGroups = summary.duplicateGroups
            .compactMap { group -> DuplicateGroup? in
                let remainingFiles = group.files.filter { file in
                    !Self.isSameOrInside(file.url, anyOf: movedPaths)
                }
                guard remainingFiles.count > 1 else { return nil }
                return DuplicateGroup(hash: group.hash, files: remainingFiles)
            }
            .sorted { lhs, rhs in
                if lhs.reclaimableBytes == rhs.reclaimableBytes {
                    return lhs.hash < rhs.hash
                }
                return lhs.reclaimableBytes > rhs.reclaimableBytes
            }

        let updatedLargeFiles = summary.largeFiles.filter { file in
            !Self.isSameOrInside(file.url, anyOf: movedPaths)
        }

        self.summary = ScanSummary(
            scannedFileCount: summary.scannedFileCount,
            totalBytes: summary.totalBytes,
            duplicateGroups: updatedDuplicateGroups,
            largeFiles: updatedLargeFiles,
            largeFolders: summary.largeFolders,
            skippedFileCount: summary.skippedFileCount
        )
    }

    private func appendSelectedSizes<Identifier: Hashable>(
        from selectedIDs: Set<Identifier>,
        lookup: [Identifier: (path: String, size: Int)],
        into uniqueSizesByPath: inout [String: Int]
    ) {
        for id in selectedIDs {
            guard let entry = lookup[id], uniqueSizesByPath[entry.path] == nil else { continue }
            uniqueSizesByPath[entry.path] = entry.size
        }
    }
    private func resetResults() {
        duplicateSearchText = ""
        resetDuplicateVisibleLimit()
        summary = nil
        selectedDuplicateFileIDs.removeAll()
        selectedLargeFilePaths.removeAll()
        selectedJunkItemIDs.removeAll()
        selectedPurgeItemIDs.removeAll()
    }

    private func resetDuplicateVisibleLimit() {
        duplicateVisibleLimit = ScanViewModel.duplicateVisiblePageSize
    }

    private func rebuildFilteredDuplicateGroupsCache() {
        guard let summary else {
            cachedFilteredDuplicateGroups = []
            return
        }

        let trimmedQuery = duplicateSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedQuery.isEmpty else {
            cachedFilteredDuplicateGroups = summary.duplicateGroups
            return
        }

        cachedFilteredDuplicateGroups = summary.duplicateGroups.filter { group in
            group.files.contains { file in
                file.url.lastPathComponent.range(of: trimmedQuery, options: .caseInsensitive) != nil
                    || file.url.path.range(of: trimmedQuery, options: .caseInsensitive) != nil
            }
        }
    }
}
