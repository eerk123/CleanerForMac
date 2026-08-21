import Foundation

struct ScanConfig {
    let rootURL: URL
    let includeHiddenFiles: Bool
    let minFileSizeBytes: Int
    let maxLargeFiles: Int
    let maxLargeFolders: Int
    let excludedDirectoryNames: Set<String>

    static func `default`(rootURL: URL) -> ScanConfig {
        ScanConfig(
            rootURL: rootURL,
            includeHiddenFiles: false,
            minFileSizeBytes: 1,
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
