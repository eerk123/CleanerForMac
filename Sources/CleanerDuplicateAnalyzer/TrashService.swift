import Foundation

struct TrashFailure: Sendable {
    let url: URL
    let message: String
}

struct TrashResult: Sendable {
    let movedCount: Int
    let movedItems: [TrashedItem]
    let failures: [TrashFailure]
}

struct TrashedItem: Hashable, Sendable {
    let originalURL: URL
    let trashedURL: URL
}

final class TrashService: Trashing {
    private let fileManager = FileManager.default
    private let whitelist: PathWhitelisting
    private lazy var prefixProtectedPaths: [URL] = {
        let systemPaths = [
            "/System",
            "/Library",
            "/private",
            "/usr",
            "/bin",
            "/sbin",
            "/Applications"
        ]

        let homeDirectory = fileManager.homeDirectoryForCurrentUser.standardizedFileURL
        let userSensitivePaths = [
            homeDirectory.appendingPathComponent("Library", isDirectory: true),
            homeDirectory.appendingPathComponent(".ssh", isDirectory: true),
            homeDirectory.appendingPathComponent(".config", isDirectory: true),
            homeDirectory.appendingPathComponent(".gnupg", isDirectory: true),
            homeDirectory.appendingPathComponent(".Trash", isDirectory: true)
        ]

        let systemURLs = systemPaths.map { URL(fileURLWithPath: $0, isDirectory: true).standardizedFileURL }
        return systemURLs + userSensitivePaths.map(\.standardizedFileURL)
    }()
    private lazy var exactProtectedPaths: [URL] = {
        [fileManager.homeDirectoryForCurrentUser.standardizedFileURL]
    }()
    private lazy var junkAllowlistRoots: [URL] = {
        let homeDirectory = fileManager.homeDirectoryForCurrentUser.standardizedFileURL
        return JunkRules.allowlistRoots(homeDirectory: homeDirectory)
    }()

    init(whitelist: PathWhitelisting = WhitelistStore()) {
        self.whitelist = whitelist
    }

    func moveToTrash(urls: [URL]) -> TrashResult {
        var movedCount = 0
        var movedItems: [TrashedItem] = []
        var failures: [TrashFailure] = []

        let uniqueURLs = Array(Set(urls.map(\.standardizedFileURL)))

        let whitelistedURLs: [URL]
        do {
            whitelistedURLs = try whitelist.load()
        } catch {
            let message = TrashError.whitelistUnavailable(underlying: error).errorDescription ?? "Unknown error"
            let failures = uniqueURLs.map { TrashFailure(url: $0, message: message) }
            return TrashResult(movedCount: 0, movedItems: [], failures: failures)
        }

        for url in uniqueURLs {
            do {
                try validateCanTrash(url: url, whitelistedURLs: whitelistedURLs)
                var resultingURL: NSURL?
                try fileManager.trashItem(at: url, resultingItemURL: &resultingURL)
                guard let trashedURL = resultingURL as URL? else {
                    throw CocoaError(.fileNoSuchFile)
                }
                movedCount += 1
                movedItems.append(TrashedItem(originalURL: url, trashedURL: trashedURL))
            } catch let error as LocalizedError {
                failures.append(
                    TrashFailure(
                        url: url,
                        message: error.errorDescription ?? "Unknown error"
                    )
                )
            } catch {
                failures.append(
                    TrashFailure(
                        url: url,
                        message: error.localizedDescription
                    )
                )
            }
        }

        return TrashResult(movedCount: movedCount, movedItems: movedItems, failures: failures)
    }

    func restore(items: [TrashedItem]) -> (restoredCount: Int, failures: [TrashFailure]) {
        var restoredCount = 0
        var failures: [TrashFailure] = []

        for item in items {
            do {
                let originalParentURL = item.originalURL.deletingLastPathComponent()
                try fileManager.createDirectory(
                    at: originalParentURL,
                    withIntermediateDirectories: true
                )
                try fileManager.moveItem(at: item.trashedURL, to: item.originalURL)
                restoredCount += 1
            } catch let error as LocalizedError {
                failures.append(
                    TrashFailure(
                        url: item.originalURL,
                        message: error.errorDescription ?? "Unknown error"
                    )
                )
            } catch {
                failures.append(
                    TrashFailure(
                        url: item.originalURL,
                        message: error.localizedDescription
                    )
                )
            }
        }

        return (restoredCount, failures)
    }

    private func validateCanTrash(url: URL, whitelistedURLs: [URL]) throws {
        let standardizedURL = url.standardizedFileURL
        let resolvedURL = standardizedURL.resolvingSymlinksInPath().standardizedFileURL

        let isWhitelisted = whitelistedURLs.contains { protectedURL in
            PathPrefix.isSameOrDescendant(standardizedURL, of: protectedURL)
                || PathPrefix.isSameOrDescendant(resolvedURL, of: protectedURL)
        }
        if isWhitelisted {
            throw TrashError.whitelistedPath(url)
        }

        if isProtected(url: standardizedURL) || isProtected(url: resolvedURL) {
            throw TrashError.protectedPath(url)
        }
    }

    private func isProtected(url: URL) -> Bool {
        let targetComponents = url.standardizedFileURL.pathComponents

        let isExactProtected = exactProtectedPaths.contains { protectedURL in
            targetComponents == protectedURL.pathComponents
        }
        if isExactProtected { return true }

        let isAllowlistedJunkPath = junkAllowlistRoots.contains { allowlistURL in
            hasPrefixPathComponents(targetComponents, prefix: allowlistURL.pathComponents)
        }
        if isAllowlistedJunkPath { return false }

        let isPrefixProtected = prefixProtectedPaths.contains { protectedURL in
            hasPrefixPathComponents(targetComponents, prefix: protectedURL.pathComponents)
        }
        if isPrefixProtected { return true }
        return false
    }

    private func hasPrefixPathComponents(_ pathComponents: [String], prefix: [String]) -> Bool {
        guard prefix.count <= pathComponents.count else { return false }
        return zip(pathComponents, prefix).allSatisfy(==)
    }
}

#if DEBUG
extension TrashService {
    func _validateCanTrashForTesting(url: URL) throws {
        try validateCanTrash(url: url, whitelistedURLs: try whitelist.load())
    }
}
#endif
