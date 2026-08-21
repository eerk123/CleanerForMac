import Foundation

enum ScanError: LocalizedError {
    case noReadableFiles
    case permissionDenied(URL)
    case ioFailure(URL)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .noReadableFiles:
            return "Selected folder had no readable files."
        case let .permissionDenied(url):
            return "Permission denied while reading \(url.path)."
        case let .ioFailure(url):
            return "Failed to read file \(url.lastPathComponent)."
        case .cancelled:
            return "Scan cancelled."
        }
    }
}

enum TrashError: LocalizedError {
    case protectedPath(URL)
    case whitelistedPath(URL)

    var errorDescription: String? {
        switch self {
        case let .protectedPath(url):
            return "Protected path cannot be moved to Trash: \(url.path)"
        case let .whitelistedPath(url):
            return "Whitelisted path cannot be moved to Trash: \(url.path)"
        }
    }
}
