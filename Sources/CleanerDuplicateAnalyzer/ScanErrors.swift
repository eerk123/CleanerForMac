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

enum PersistenceError: LocalizedError {
    case readFailed(URL, underlying: Error)
    case writeFailed(URL, underlying: Error)

    var errorDescription: String? {
        switch self {
        case let .readFailed(url, underlying):
            return "Could not read \(url.lastPathComponent): \(underlying.localizedDescription)"
        case let .writeFailed(url, underlying):
            return "Could not save \(url.lastPathComponent): \(underlying.localizedDescription)"
        }
    }
}

enum TrashError: LocalizedError {
    case protectedPath(URL)
    case whitelistedPath(URL)
    case whitelistUnavailable(underlying: Error)

    var errorDescription: String? {
        switch self {
        case let .protectedPath(url):
            return "Protected path cannot be moved to Trash: \(url.path)"
        case let .whitelistedPath(url):
            return "Whitelisted path cannot be moved to Trash: \(url.path)"
        case let .whitelistUnavailable(underlying):
            return "Protected paths list is unreadable, so nothing was moved: \(underlying.localizedDescription)"
        }
    }
}
