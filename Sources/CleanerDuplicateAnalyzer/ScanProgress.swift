import Foundation

enum ScanProgressEvent {
    case enumerating(scannedCount: Int)
    case hashing(processed: Int, total: Int)
    case buildingSummary
    case completed(duplicateGroups: Int, largeFiles: Int)

    var message: String {
        switch self {
        case let .enumerating(scannedCount):
            return "Scanning files... \(scannedCount) checked"
        case let .hashing(processed, total):
            return "Hashing files... \(processed)/\(total)"
        case .buildingSummary:
            return "Building summary..."
        case let .completed(duplicateGroups, largeFiles):
            return "Done. \(duplicateGroups) duplicate groups, \(largeFiles) large files."
        }
    }
}
