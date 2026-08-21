import Foundation

protocol StorageAnalyzing {
    func analyze(
        config: ScanConfig,
        progress: @escaping @Sendable (ScanProgressEvent) async -> Void
    ) async throws -> ScanSummary
}

protocol JunkScanning {
    func scan(progress: @escaping @Sendable (String) async -> Void) async throws -> [JunkItem]
}

protocol PurgeScanning {
    func scan(
        roots: [URL],
        progress: @escaping @Sendable (String) async -> Void
    ) async throws -> [ProjectArtifactItem]
}

protocol Trashing {
    func moveToTrash(urls: [URL]) -> TrashResult
    func restore(items: [TrashedItem]) -> (restoredCount: Int, failures: [TrashFailure])
}

protocol FilePreviewing {
    func revealInFinder(url: URL)
    func quickLook(url: URL)
}
