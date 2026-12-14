import Foundation

protocol PathWhitelisting {
    func load() throws -> [URL]
    func add(_ urls: [URL]) throws
    func remove(_ url: URL) throws
}

enum PathPrefix {
    static func isSameOrDescendant(_ url: URL, of ancestor: URL) -> Bool {
        let pathComponents = url.standardizedFileURL.pathComponents
        let prefix = ancestor.standardizedFileURL.pathComponents
        guard prefix.count <= pathComponents.count else { return false }
        return zip(pathComponents, prefix).allSatisfy(==)
    }
}

struct WhitelistStore: PathWhitelisting {
    private let fileURL: URL
    private let fileManager: FileManager
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init(fileURL: URL = WhitelistStore.defaultFileURL(), fileManager: FileManager = .default) {
        self.fileURL = fileURL
        self.fileManager = fileManager
    }

    /// Throws instead of returning an empty list when the file exists but is unreadable,
    /// so callers can never mistake a corrupted whitelist for "nothing is protected".
    func load() throws -> [URL] {
        guard fileManager.fileExists(atPath: fileURL.path) else { return [] }
        do {
            let data = try Data(contentsOf: fileURL)
            let paths = try decoder.decode([String].self, from: data)
            return paths.map { URL(fileURLWithPath: $0).standardizedFileURL }
        } catch {
            throw PersistenceError.readFailed(fileURL, underlying: error)
        }
    }

    func add(_ urls: [URL]) throws {
        var uniquePaths = Set(try load().map(\.path))
        for url in urls {
            uniquePaths.insert(url.standardizedFileURL.path)
        }
        try write(Array(uniquePaths).sorted())
    }

    func remove(_ url: URL) throws {
        let removedPath = url.standardizedFileURL.path
        let filtered = try load().map(\.path).filter { $0 != removedPath }
        try write(Array(Set(filtered)).sorted())
    }

    func contains(_ url: URL) throws -> Bool {
        try load().contains { PathPrefix.isSameOrDescendant(url, of: $0) }
    }

    private func write(_ paths: [String]) throws {
        do {
            try fileManager.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let data = try encoder.encode(paths)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            throw PersistenceError.writeFailed(fileURL, underlying: error)
        }
    }

    private static func defaultFileURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return appSupport
            .appendingPathComponent("CleanerDuplicateAnalyzer", isDirectory: true)
            .appendingPathComponent("whitelist.json")
    }
}
