import Foundation

final class ProjectArtifactScanner: PurgeScanning {
    private struct DirectoryUsage {
        let sizeBytes: Int
        let fileCount: Int
    }

    private let fileManager: FileManager
    private let recentThresholdDays: Int
    private let now: @Sendable () -> Date
    private let artifactKindsByDirectoryName: [String: ProjectArtifactKind]

    init(
        fileManager: FileManager = .default,
        recentThresholdDays: Int = ProjectArtifactScanDefaults.recentThresholdDays,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.fileManager = fileManager
        self.recentThresholdDays = recentThresholdDays
        self.now = now
        artifactKindsByDirectoryName = Dictionary(
            uniqueKeysWithValues: ProjectArtifactKind.allCases.map { ($0.matchDirectoryName, $0) }
        )
    }

    func scan(
        roots: [URL],
        progress: @escaping @Sendable (String) async -> Void
    ) async throws -> [ProjectArtifactItem] {
        var items: [ProjectArtifactItem] = []
        let resourceKeys: Set<URLResourceKey> = [
            .isDirectoryKey,
            .nameKey,
            .contentModificationDateKey
        ]

        for root in roots {
            try Task.checkCancellation()

            let standardizedRoot = root.standardizedFileURL
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: standardizedRoot.path, isDirectory: &isDirectory),
                  isDirectory.boolValue
            else {
                continue
            }

            await progress("Scanning root: \(standardizedRoot.path)")

            guard let enumerator = fileManager.enumerator(
                at: standardizedRoot,
                includingPropertiesForKeys: Array(resourceKeys),
                options: [.skipsPackageDescendants],
                errorHandler: { _, _ in true }
            ) else {
                continue
            }

            var visited = 0
            while let item = enumerator.nextObject() as? URL {
                visited += 1
                if visited % 256 == 0 {
                    try Task.checkCancellation()
                }

                let values: URLResourceValues
                do {
                    values = try item.resourceValues(forKeys: resourceKeys)
                } catch {
                    continue
                }

                guard values.isDirectory == true else { continue }

                let directoryName = values.name ?? item.lastPathComponent
                if directoryName == ".git" {
                    enumerator.skipDescendants()
                    continue
                }

                guard let kind = artifactKindsByDirectoryName[directoryName],
                      hasArtifactEvidence(kind: kind, at: item)
                else { continue }

                await progress("Measuring \(item.deletingLastPathComponent().lastPathComponent)/\(directoryName)")

                let usage = try measureDirectory(at: item)
                let lastModified = values.contentModificationDate
                let artifactURL = item.standardizedFileURL
                let artifactItem = ProjectArtifactItem(
                    url: artifactURL,
                    projectName: artifactURL.deletingLastPathComponent().lastPathComponent,
                    kind: kind,
                    sizeBytes: usage.sizeBytes,
                    fileCount: usage.fileCount,
                    lastModified: lastModified,
                    isRecent: isRecent(modifiedAt: lastModified)
                )

                if artifactItem.sizeBytes > 0 {
                    items.append(artifactItem)
                }

                enumerator.skipDescendants()
            }
        }

        try Task.checkCancellation()
        return uniqueByStandardizedPath(items.sorted { $0.sizeBytes > $1.sizeBytes })
    }

    /// Overlapping roots (or two paths that standardize to one folder) must not yield two rows
    /// with the same id. The larger measurement is kept because the input is already size-sorted.
    private func uniqueByStandardizedPath(_ items: [ProjectArtifactItem]) -> [ProjectArtifactItem] {
        var seen = Set<String>()
        var unique: [ProjectArtifactItem] = []
        for item in items {
            if seen.insert(item.url.standardizedFileURL.path).inserted {
                unique.append(item)
            }
        }
        return unique
    }

    private func hasArtifactEvidence(kind: ProjectArtifactKind, at url: URL) -> Bool {
        switch kind.evidence {
        case .nameOnly:
            return true
        case let .parentContainsAny(markers):
            return directory(url.deletingLastPathComponent(), containsAnyOf: markers)
        case let .selfContainsAny(markers):
            return directory(url, containsAnyOf: markers)
        }
    }

    private func directory(_ url: URL, containsAnyOf markers: [String]) -> Bool {
        guard let names = try? fileManager.contentsOfDirectory(atPath: url.path) else { return false }
        return names.contains { name in
            markers.contains { marker in
                marker.hasPrefix("*") ? name.hasSuffix(String(marker.dropFirst())) : name == marker
            }
        }
    }

    private func isRecent(modifiedAt: Date?) -> Bool {
        guard let modifiedAt else { return false }
        let threshold = now().addingTimeInterval(-Double(recentThresholdDays) * 24 * 60 * 60)
        return modifiedAt >= threshold
    }

    private func measureDirectory(at rootURL: URL) throws -> DirectoryUsage {
        let keys: Set<URLResourceKey> = [
            .isRegularFileKey,
            .fileSizeKey
        ]
        guard let enumerator = fileManager.enumerator(
            at: rootURL,
            includingPropertiesForKeys: Array(keys),
            options: [.skipsPackageDescendants],
            errorHandler: { _, _ in true }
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
                values = try item.resourceValues(forKeys: keys)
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
