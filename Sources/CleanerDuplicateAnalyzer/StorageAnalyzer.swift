import CryptoKit
import Foundation

final class StorageAnalyzer: StorageAnalyzing {
    private let fileManager = FileManager.default
    private static let quickHashByteCount = 4 * 1024
    private static let fullHashChunkByteCount = 64 * 1024

    /// A folder is hidden from Large Folders when one child folder holds at least this share of
    /// its bytes, because the child row already explains that size.
    private static let dominantChildShare = 0.9

    private struct QuickHashKey: Hashable {
        let size: Int
        let quickHash: String
    }

    private struct FolderTally {
        var bytes = 0
        var files = 0

        mutating func add(_ other: FolderTally) {
            bytes += other.bytes
            files += other.files
        }
    }

    private struct EnumerationResult {
        var indexedRecords: [FileRecord] = []
        var fileCount = 0
        var totalBytes = 0
        var skippedCount = 0
        var directUsageByDirectoryPath: [String: FolderTally] = [:]
    }

    private final class ErrorCounter {
        var count = 0
    }

    private actor HashingProgressCounter {
        private var processed = 0
        private let total: Int

        init(total: Int) {
            self.total = total
        }

        func markProcessed() -> (processed: Int, shouldEmit: Bool) {
            processed += 1
            let shouldEmit = processed % 100 == 0 || processed == total
            return (processed, shouldEmit)
        }
    }

    func analyze(
        config: ScanConfig,
        progress: @escaping @Sendable (ScanProgressEvent) async -> Void
    ) async throws -> ScanSummary {
        do {
            let enumeration = try await enumerateFiles(config: config, progress: progress)
            if enumeration.fileCount == 0 {
                throw ScanError.noReadableFiles
            }

            let records = enumeration.indexedRecords
            let duplicateResult = try await buildDuplicateGroups(from: records, progress: progress)

            await progress(.buildingSummary)
            let largeFiles = buildLargeFiles(records: records, maxItems: config.maxLargeFiles)
            let largeFolders = buildLargeFolders(
                directUsageByDirectoryPath: enumeration.directUsageByDirectoryPath,
                rootURL: config.rootURL,
                maxItems: config.maxLargeFolders
            )

            await progress(
                .completed(
                    duplicateGroups: duplicateResult.groups.count,
                    largeFiles: largeFiles.count
                )
            )

            return ScanSummary(
                scannedFileCount: enumeration.fileCount,
                totalBytes: enumeration.totalBytes,
                duplicateGroups: duplicateResult.groups,
                largeFiles: largeFiles,
                largeFolders: largeFolders,
                skippedFileCount: enumeration.skippedCount + duplicateResult.skippedCount
            )
        } catch is CancellationError {
            throw ScanError.cancelled
        }
    }

    private func enumerateFiles(
        config: ScanConfig,
        progress: @escaping @Sendable (ScanProgressEvent) async -> Void
    ) async throws -> EnumerationResult {
        let keys: [URLResourceKey] = [
            .isDirectoryKey,
            .isRegularFileKey,
            .isReadableKey,
            .fileSizeKey,
            .contentModificationDateKey
        ]
        let keySet = Set(keys)
        let minIndexedSize = max(1, config.minIndexedFileSizeBytes)
        let enumerationErrors = ErrorCounter()

        guard let enumerator = fileManager.enumerator(
            at: config.rootURL,
            includingPropertiesForKeys: keys,
            options: [.skipsPackageDescendants],
            errorHandler: { _, _ in
                enumerationErrors.count += 1
                return true
            }
        ) else {
            throw ScanError.permissionDenied(config.rootURL)
        }

        var result = EnumerationResult()

        while let item = enumerator.nextObject() as? URL {
            try Task.checkCancellation()

            let values: URLResourceValues
            do {
                values = try item.resourceValues(forKeys: keySet)
            } catch {
                result.skippedCount += 1
                continue
            }

            if shouldSkip(url: item, values: values, config: config) {
                if values.isDirectory == true {
                    enumerator.skipDescendants()
                }
                continue
            }

            guard values.isRegularFile == true else {
                continue
            }

            guard values.isReadable == true else {
                result.skippedCount += 1
                continue
            }

            let size = values.fileSize ?? 0
            result.fileCount += 1
            result.totalBytes += size

            let directoryPath = item.deletingLastPathComponent().standardizedFileURL.path
            result.directUsageByDirectoryPath[directoryPath, default: FolderTally()]
                .add(FolderTally(bytes: size, files: 1))

            if size >= minIndexedSize {
                result.indexedRecords.append(
                    FileRecord(
                        url: item,
                        size: size,
                        modifiedAt: values.contentModificationDate
                    )
                )
            }

            if result.fileCount % 500 == 0 {
                await progress(.enumerating(scannedCount: result.fileCount))
            }
        }

        result.skippedCount += enumerationErrors.count
        return result
    }

    private func shouldSkip(url: URL, values: URLResourceValues, config: ScanConfig) -> Bool {
        let name = url.lastPathComponent

        if !config.includeHiddenFiles, name.hasPrefix(".") {
            return true
        }

        if values.isDirectory == true, config.excludedDirectoryNames.contains(name) {
            return true
        }

        return false
    }

    private func buildDuplicateGroups(
        from records: [FileRecord],
        progress: @escaping @Sendable (ScanProgressEvent) async -> Void
    ) async throws -> (groups: [DuplicateGroup], skippedCount: Int) {
        var skippedCount = 0
        let sizeGroups = Dictionary(grouping: records, by: \.size)
        let sizeCandidates = sizeGroups.values.filter { $0.count > 1 }
        if sizeCandidates.isEmpty {
            return ([], 0)
        }

        var quickHashGroups: [QuickHashKey: [FileRecord]] = [:]
        for group in sizeCandidates {
            for record in group {
                try Task.checkCancellation()
                guard let quickHash = try? Self.quickHashPrefix(at: record.url) else {
                    skippedCount += 1
                    continue
                }
                let key = QuickHashKey(size: record.size, quickHash: quickHash)
                quickHashGroups[key, default: []].append(record)
            }
        }

        let fullHashCandidates = quickHashGroups.values
            .filter { $0.count > 1 }
            .flatMap { $0 }

        let total = fullHashCandidates.count
        if total == 0 {
            return ([], skippedCount)
        }

        let progressCounter = HashingProgressCounter(total: total)
        let maxConcurrentTasks = max(1, ProcessInfo.processInfo.activeProcessorCount)
        var candidateIterator = fullHashCandidates.makeIterator()
        var hashedGroups: [String: [DuplicateFile]] = [:]

        try await withThrowingTaskGroup(of: (String, DuplicateFile)?.self) { group in
            for _ in 0 ..< min(maxConcurrentTasks, total) {
                guard let nextRecord = candidateIterator.next() else {
                    break
                }
                group.addTask {
                    try Task.checkCancellation()
                    guard let hash = try? Self.hashFile(at: nextRecord.url) else {
                        return nil
                    }
                    let file = DuplicateFile(
                        url: nextRecord.url,
                        size: nextRecord.size,
                        modifiedAt: nextRecord.modifiedAt
                    )
                    return (hash, file)
                }
            }

            while let result = try await group.next() {
                try Task.checkCancellation()
                if let (hash, file) = result {
                    hashedGroups[hash, default: []].append(file)
                } else {
                    skippedCount += 1
                }

                let update = await progressCounter.markProcessed()
                if update.shouldEmit {
                    await progress(.hashing(processed: update.processed, total: total))
                }

                if let nextRecord = candidateIterator.next() {
                    group.addTask {
                        try Task.checkCancellation()
                        guard let nextHash = try? Self.hashFile(at: nextRecord.url) else {
                            return nil
                        }
                        let nextFile = DuplicateFile(
                            url: nextRecord.url,
                            size: nextRecord.size,
                            modifiedAt: nextRecord.modifiedAt
                        )
                        return (nextHash, nextFile)
                    }
                }
            }
        }

        let groups = hashedGroups
            .filter { $0.value.count > 1 }
            .map { hash, files in
                DuplicateGroup(
                    hash: hash,
                    files: DuplicateKeeper.sortedKeeperFirst(files)
                )
            }
            .sorted { $0.reclaimableBytes > $1.reclaimableBytes }

        return (groups, skippedCount)
    }

    private static func quickHashPrefix(at url: URL) throws -> String {
        let fileHandle: FileHandle
        do {
            fileHandle = try FileHandle(forReadingFrom: url)
        } catch {
            throw ScanError.ioFailure(url)
        }
        defer {
            try? fileHandle.close()
        }

        guard let data = try fileHandle.read(upToCount: quickHashByteCount) else {
            throw ScanError.ioFailure(url)
        }

        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func hashFile(at url: URL) throws -> String {
        let fileHandle: FileHandle
        do {
            fileHandle = try FileHandle(forReadingFrom: url)
        } catch {
            throw ScanError.ioFailure(url)
        }
        defer {
            try? fileHandle.close()
        }

        var hasher = SHA256()
        while autoreleasepool(invoking: {
            let data = try? fileHandle.read(upToCount: fullHashChunkByteCount)
            guard let data, !data.isEmpty else { return false }
            hasher.update(data: data)
            return true
        }) {}

        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private func buildLargeFiles(records: [FileRecord], maxItems: Int) -> [LargeFileItem] {
        records
            .sorted { $0.size > $1.size }
            .prefix(maxItems)
            .map {
                LargeFileItem(
                    url: $0.url,
                    size: $0.size,
                    modifiedAt: $0.modifiedAt,
                    category: detectCategory(for: $0.url)
                )
            }
    }

    private func buildLargeFolders(
        directUsageByDirectoryPath: [String: FolderTally],
        rootURL: URL,
        maxItems: Int
    ) -> [FolderUsageItem] {
        let rootPath = rootURL.standardizedFileURL.path
        var totals: [String: FolderTally] = [:]

        for (directoryPath, tally) in directUsageByDirectoryPath {
            var current = directoryPath
            while true {
                totals[current, default: FolderTally()].add(tally)
                if current == rootPath { break }
                let parent = (current as NSString).deletingLastPathComponent
                guard parent != current, parent.hasPrefix(rootPath) else { break }
                current = parent
            }
        }

        var largestChildBytes: [String: Int] = [:]
        for (path, tally) in totals where path != rootPath {
            let parent = (path as NSString).deletingLastPathComponent
            largestChildBytes[parent] = max(largestChildBytes[parent] ?? 0, tally.bytes)
        }

        return totals
            .filter { path, tally in
                guard path != rootPath else { return false }
                let largestChild = Double(largestChildBytes[path] ?? 0)
                return largestChild < Double(tally.bytes) * Self.dominantChildShare
            }
            .map { path, tally in
                FolderUsageItem(
                    url: URL(fileURLWithPath: path, isDirectory: true),
                    totalBytes: tally.bytes,
                    fileCount: tally.files
                )
            }
            .sorted { lhs, rhs in
                if lhs.totalBytes == rhs.totalBytes {
                    return lhs.url.path < rhs.url.path
                }
                return lhs.totalBytes > rhs.totalBytes
            }
            .prefix(maxItems)
            .map { $0 }
    }

    private func detectCategory(for url: URL) -> FileCategory {
        switch url.pathExtension.lowercased() {
        case "jpg", "jpeg", "png", "gif", "heic", "webp":
            return .image
        case "mp4", "mov", "mkv", "avi":
            return .video
        case "mp3", "m4a", "wav", "flac":
            return .audio
        case "zip", "rar", "7z", "tar", "gz", "dmg":
            return .archive
        case "app":
            return .app
        case "pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "txt":
            return .document
        default:
            return .other
        }
    }
}
