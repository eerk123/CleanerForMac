import Foundation

struct ScanConfig {
    let rootURL: URL
    let includeHiddenFiles: Bool
    /// Smaller files still count toward totals and folder sizes, but are not kept in memory
    /// for duplicate detection or the large-file list.
    let minIndexedFileSizeBytes: Int
    let maxLargeFiles: Int
    let maxLargeFolders: Int
    let excludedDirectoryNames: Set<String>

    static func `default`(rootURL: URL, minIndexedFileSizeBytes: Int = 64 * 1024) -> ScanConfig {
        ScanConfig(
            rootURL: rootURL,
            includeHiddenFiles: false,
            minIndexedFileSizeBytes: minIndexedFileSizeBytes,
            maxLargeFiles: 200,
            maxLargeFolders: 30,
            excludedDirectoryNames: [
                ".git",
                "node_modules",
                "DerivedData",
                "Caches"
            ]
        )
    }
}

enum RecentActivity {
    static let thresholdDays = ProjectArtifactScanDefaults.recentThresholdDays
    static let thresholdInterval: TimeInterval = Double(thresholdDays) * 24 * 60 * 60
}

struct FileRecord: Hashable {
    let url: URL
    let size: Int
    let modifiedAt: Date?
}

struct DuplicateFile: Identifiable, Hashable {
    let id = UUID()
    let url: URL
    let size: Int
    let modifiedAt: Date?
}

struct DuplicateGroup: Identifiable, Hashable {
    let hash: String
    let files: [DuplicateFile]

    var id: String { hash }
    var fileSize: Int { files.first?.size ?? 0 }
    var duplicateCount: Int { max(files.count - 1, 0) }
    var reclaimableBytes: Int { duplicateCount * fileSize }
}

/// Picks which copy in a duplicate group is most likely the original, so that copy is the one kept.
enum DuplicateKeeper {
    private static let copyLikeDirectoryNames: Set<String> = [
        "backup", "backups", "copies", "copy", "old", "archive", "archives", "downloads", ".trash"
    ]
    private static let copyLikeNamePattern = try? NSRegularExpression(
        pattern: "([ _-](copy|backup)( \\d+)?|\\(\\d+\\))$",
        options: [.caseInsensitive]
    )

    /// Order: paths that don't look like copies or backups, then oldest modification date,
    /// then shallowest path, then alphabetical.
    static func sortedKeeperFirst(_ files: [DuplicateFile]) -> [DuplicateFile] {
        files
            .map { (file: $0, copyLike: isCopyLike($0.url), depth: $0.url.pathComponents.count) }
            .sorted { lhs, rhs in
                if lhs.copyLike != rhs.copyLike {
                    return !lhs.copyLike
                }
                switch (lhs.file.modifiedAt, rhs.file.modifiedAt) {
                case let (lhsDate?, rhsDate?) where lhsDate != rhsDate:
                    return lhsDate < rhsDate
                case (.some, .none):
                    return true
                case (.none, .some):
                    return false
                default:
                    break
                }
                if lhs.depth != rhs.depth {
                    return lhs.depth < rhs.depth
                }
                return lhs.file.url.path < rhs.file.url.path
            }
            .map(\.file)
    }

    private static func isCopyLike(_ url: URL) -> Bool {
        let directoryNames = url.deletingLastPathComponent().pathComponents.map { $0.lowercased() }
        if directoryNames.contains(where: copyLikeDirectoryNames.contains) {
            return true
        }
        let stem = url.deletingPathExtension().lastPathComponent
        let range = NSRange(stem.startIndex..., in: stem)
        return copyLikeNamePattern?.firstMatch(in: stem, range: range) != nil
    }
}

enum FileCategory: String {
    case image = "Image"
    case video = "Video"
    case audio = "Audio"
    case archive = "Archive"
    case app = "App"
    case document = "Document"
    case other = "Other"
}

struct LargeFileItem: Identifiable, Hashable {
    var id: String { url.path }
    let url: URL
    let size: Int
    let modifiedAt: Date?
    let category: FileCategory
}

struct FolderUsageItem: Identifiable, Hashable {
    var id: String { url.path }
    let url: URL
    let totalBytes: Int
    let fileCount: Int
}

struct ScanSummary {
    let scannedFileCount: Int
    let totalBytes: Int
    let duplicateGroups: [DuplicateGroup]
    let largeFiles: [LargeFileItem]
    let largeFolders: [FolderUsageItem]
    let skippedFileCount: Int
}
