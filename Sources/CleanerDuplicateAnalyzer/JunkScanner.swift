import Foundation

final class JunkScanner: JunkScanning {
    private struct DirectoryUsage {
        let sizeBytes: Int
        let fileCount: Int
    }

    private let fileManager: FileManager
    private let homeDirectory: URL
    private let rules: [JunkRule]

    init(
        fileManager: FileManager = .default,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        rules: [JunkRule] = JunkRules.curated
    ) {
        self.fileManager = fileManager
        self.homeDirectory = homeDirectory.standardizedFileURL
        self.rules = rules
    }

    func scan(progress: @escaping @Sendable (String) async -> Void) async throws -> [JunkItem] {
        var items: [JunkItem] = []

        for rule in rules {
            try Task.checkCancellation()
            await progress("Scanning \(rule.displayName)...")

            let targetURL = rule.resolvedURL(homeDirectory: homeDirectory)
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: targetURL.path, isDirectory: &isDirectory) else {
                continue
            }

            let usage: DirectoryUsage
            if isDirectory.boolValue {
                usage = try measureDirectory(at: targetURL)
            } else {
                usage = measureFile(at: targetURL)
            }

            guard usage.sizeBytes > 0 else { continue }

            items.append(
                JunkItem(
                    url: targetURL,
                    sizeBytes: usage.sizeBytes,
                    fileCount: usage.fileCount,
                    category: rule.category,
                    displayName: rule.displayName,
                    detail: rule.detail
                )
            )
        }

        return items.sorted { $0.sizeBytes > $1.sizeBytes }
    }

    private func measureFile(at url: URL) -> DirectoryUsage {
        let attributes = (try? fileManager.attributesOfItem(atPath: url.path)) ?? [:]
        let byteCount = (attributes[.size] as? NSNumber)?.intValue ?? 0
        let fileCount = byteCount > 0 ? 1 : 0
        return DirectoryUsage(sizeBytes: byteCount, fileCount: fileCount)
    }

    private func measureDirectory(at rootURL: URL) throws -> DirectoryUsage {
        let keys: [URLResourceKey] = [
            .isRegularFileKey,
            .fileSizeKey
        ]
        guard let enumerator = fileManager.enumerator(
            at: rootURL,
            includingPropertiesForKeys: keys,
            options: [.skipsPackageDescendants]
        ) else {
            return DirectoryUsage(sizeBytes: 0, fileCount: 0)
        }

        var totalBytes = 0
        var totalFiles = 0
        var visited = 0

        while let item = enumerator.nextObject() as? URL {
            visited += 1
            if visited % 256 == 0 {
                try Task.checkCancellation()
            }

            let values: URLResourceValues
            do {
                values = try item.resourceValues(forKeys: Set(keys))
            } catch {
                continue
            }

            guard values.isRegularFile == true else { continue }
            guard let size = values.fileSize, size > 0 else { continue }
            totalBytes += size
            totalFiles += 1
        }

        try Task.checkCancellation()
        return DirectoryUsage(sizeBytes: totalBytes, fileCount: totalFiles)
    }
}
