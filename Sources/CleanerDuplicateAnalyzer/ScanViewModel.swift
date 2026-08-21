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
            rebuildPurgeLookup()
        }
    }
    @Published var selectedPurgeItemIDs: Set<String> = []
    @Published var isScanningPurge = false
    @Published var operationHistory: [OperationEntry] = []
    @Published var whitelistPaths: [URL] = []
    @Published var pendingTrashPreview: TrashPreview?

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
        operationHistory = operationLog.load().sorted { $0.date > $1.date }
        whitelistPaths = whitelist.load().sorted { $0.path < $1.path }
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
        var uniqueURLsByPath: [String: URL] = [:]
        appendSelectedURLs(from: selectedDuplicateFileIDs, lookup: duplicateFileByID, into: &uniqueURLsByPath)
        appendSelectedURLs(from: selectedLargeFilePaths, lookup: largeFileByID, into: &uniqueURLsByPath)
        appendSelectedURLs(from: selectedJunkItemIDs, lookup: junkItemByID, into: &uniqueURLsByPath)
        appendSelectedURLs(from: selectedPurgeItemIDs, lookup: purgeItemByID, into: &uniqueURLsByPath)
        return Array(uniqueURLsByPath.values)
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
        currentTask = Task {
            do {
                let result = try await analyzer.analyze(config: config) { event in
                    await MainActor.run {
                        self.statusText = event.message
                    }
                }
                summary = result
            } catch {
                if let scanError = error as? ScanError {
                    lastError = scanError.localizedDescription
                } else {
                    lastError = error.localizedDescription
                }
                statusText = "Scan failed."
            }
            isScanning = false
            currentTask = nil
        }
    }

    func cancelScan() {
        currentTask?.cancel()
        currentTask = nil
        currentJunkTask?.cancel()
        currentJunkTask = nil
        currentPurgeTask?.cancel()
        currentPurgeTask = nil
        isScanning = false
        isScanningJunk = false
        isScanningPurge = false
        statusText = "Scan cancelled."
    }

    func scanSystemJunk() {
        guard !isScanningJunk else { return }
        isScanningJunk = true
        statusText = "Starting system junk scan..."
        lastError = nil
        lastActionText = nil

        currentJunkTask = Task {
            do {
                let items = try await junkScanner.scan { message in
                    await MainActor.run {
                        self.statusText = message
                    }
                }
                systemJunkItems = items
                statusText = items.isEmpty
                    ? "No system junk found."
                    : "System junk scan done. Found \(items.count) junk location(s)."
            } catch {
                if let scanError = error as? ScanError {
                    lastError = scanError.localizedDescription
                } else if error is CancellationError {
                    lastError = ScanError.cancelled.localizedDescription
                } else {
                    lastError = error.localizedDescription
                }
                statusText = "System junk scan failed."
            }
            isScanningJunk = false
            currentJunkTask = nil
        }
    }

    func scanProjectArtifacts() {
        guard !isScanningPurge else { return }
        isScanningPurge = true
        statusText = "Starting project artifact scan..."
        lastError = nil
        lastActionText = nil

        let roots = ProjectArtifactScanDefaults.defaultRoots()
        currentPurgeTask = Task {
            do {
                let items = try await purgeScanner.scan(roots: roots) { message in
                    await MainActor.run {
                        self.statusText = message
                    }
                }
                projectArtifactItems = items
                selectedPurgeItemIDs = Set(items.filter { !$0.isRecent }.map(\.id))
                statusText = items.isEmpty
                    ? "No project artifacts found."
                    : "Project purge scan done. Found \(items.count) artifact folder(s)."
            } catch {
                if let scanError = error as? ScanError {
                    lastError = scanError.localizedDescription
                } else if error is CancellationError {
                    lastError = ScanError.cancelled.localizedDescription
                } else {
                    lastError = error.localizedDescription
                }
                statusText = "Project purge scan failed."
            }
            isScanningPurge = false
            currentPurgeTask = nil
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
            for file in group.files.dropFirst() {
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

    func moveSelectedToTrash() {
        let urls = selectedURLsToTrash
        guard !urls.isEmpty else { return }
        pendingTrashPreview = nil
        let sizeByURL = selectedURLSizeMap()

        let result = trashService.moveToTrash(urls: urls)
        lastActionText = "Moved \(result.movedCount) file(s) to Trash."

        if let firstFailure = result.failures.first {
            lastError = "\(firstFailure.message) (\(result.failures.count) failed)"
        } else {
            lastError = nil
        }

        selectedDuplicateFileIDs.removeAll()
        selectedLargeFilePaths.removeAll()
        selectedJunkItemIDs.removeAll()
        selectedPurgeItemIDs.removeAll()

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
            operationLog.append(operation)
            operationHistory.insert(operation, at: 0)
        }

        let movedPaths = Set(result.movedItems.map { $0.originalURL.standardizedFileURL.path })
        if !movedPaths.isEmpty {
            systemJunkItems.removeAll { movedPaths.contains($0.url.standardizedFileURL.path) }
            projectArtifactItems.removeAll { movedPaths.contains($0.url.standardizedFileURL.path) }
            pruneSummaryAfterTrash(movedPaths: movedPaths)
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

        whitelist.add(urls)
        whitelistPaths = whitelist.load().sorted { $0.path < $1.path }
        lastActionText = "Protected \(urls.count) selected path(s)."
        lastError = nil
    }

    func unprotectPath(_ url: URL) {
        whitelist.remove(url)
        whitelistPaths = whitelist.load().sorted { $0.path < $1.path }
        lastActionText = "Removed protected path: \(url.path)"
        lastError = nil
    }

    func revealInFinder(_ url: URL) {
        filePreviewService.revealInFinder(url: url.standardizedFileURL)
    }

    func quickLook(_ url: URL) {
        filePreviewService.quickLook(url: url.standardizedFileURL)
    }

    func undoOperation(_ entry: OperationEntry) {
        guard !entry.isUndone else { return }

        let items = entry.files.map {
            TrashedItem(
                originalURL: URL(fileURLWithPath: $0.originalPath),
                trashedURL: URL(fileURLWithPath: $0.trashedPath)
            )
        }
        let result = trashService.restore(items: items)

        if result.restoredCount > 0 {
            operationLog.markUndone(id: entry.id)
            if let index = operationHistory.firstIndex(where: { $0.id == entry.id }) {
                operationHistory[index].isUndone = true
            }
            lastActionText = "Restored \(result.restoredCount) file(s)."
        }

        if let firstFailure = result.failures.first {
            lastError = "\(firstFailure.message) (\(result.failures.count) failed)"
        } else {
            lastError = nil
        }
    }

    private func selectedURLSizeMap() -> [String: Int] {
        var uniqueSizesByPath: [String: Int] = [:]
        appendSelectedSizes(from: selectedDuplicateFileIDs, lookup: duplicateFileByID, into: &uniqueSizesByPath)
        appendSelectedSizes(from: selectedLargeFilePaths, lookup: largeFileByID, into: &uniqueSizesByPath)
        appendSelectedSizes(from: selectedJunkItemIDs, lookup: junkItemByID, into: &uniqueSizesByPath)
        appendSelectedSizes(from: selectedPurgeItemIDs, lookup: purgeItemByID, into: &uniqueSizesByPath)
        return uniqueSizesByPath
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

    private func rebuildPurgeLookup() {
        purgeItemByID = Dictionary(
            uniqueKeysWithValues: projectArtifactItems.map { item in
                let standardizedPath = item.url.standardizedFileURL.path
                return (item.id, (standardizedPath, item.sizeBytes))
            }
        )
    }

    private func pruneSummaryAfterTrash(movedPaths: Set<String>) {
        guard let summary else { return }

        let updatedDuplicateGroups = summary.duplicateGroups
            .compactMap { group -> DuplicateGroup? in
                let remainingFiles = group.files.filter { file in
                    !movedPaths.contains(file.url.standardizedFileURL.path)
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
            !movedPaths.contains(file.url.standardizedFileURL.path)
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

    private func appendSelectedURLs<Identifier: Hashable>(
        from selectedIDs: Set<Identifier>,
        lookup: [Identifier: (path: String, size: Int)],
        into uniqueURLsByPath: inout [String: URL]
    ) {
        for id in selectedIDs {
            guard let entry = lookup[id], uniqueURLsByPath[entry.path] == nil else { continue }
            uniqueURLsByPath[entry.path] = URL(fileURLWithPath: entry.path).standardizedFileURL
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
