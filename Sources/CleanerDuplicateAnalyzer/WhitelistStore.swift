import Foundation

protocol PathWhitelisting {
    func load() -> [URL]
    func add(_ urls: [URL])
    func remove(_ url: URL)
    func contains(_ url: URL) -> Bool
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

    func load() -> [URL] {
        do {
            guard fileManager.fileExists(atPath: fileURL.path) else { return [] }
            let data = try Data(contentsOf: fileURL)
            let paths = try decoder.decode([String].self, from: data)
            return paths.map { URL(fileURLWithPath: $0).standardizedFileURL }
        } catch {
            return []
        }
    }

    func add(_ urls: [URL]) {
        var uniquePaths = Set(load().map(\.path))
        for url in urls {
            uniquePaths.insert(url.standardizedFileURL.path)
        }
        write(Array(uniquePaths).sorted())
    }

    func remove(_ url: URL) {
        let removedPath = url.standardizedFileURL.path
        let filtered = load().map(\.path).filter { $0 != removedPath }
        write(Array(Set(filtered)).sorted())
    }

    func contains(_ url: URL) -> Bool {
        let targetComponents = url.standardizedFileURL.pathComponents
        return load().contains { protectedURL in
            let protectedComponents = protectedURL.standardizedFileURL.pathComponents
            return hasPrefixPathComponents(targetComponents, prefix: protectedComponents)
        }
    }

    private func write(_ paths: [String]) {
        do {
            try fileManager.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let data = try encoder.encode(paths)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            // Swallow I/O errors; whitelist persistence must not crash the app.
        }
    }

    private func hasPrefixPathComponents(_ pathComponents: [String], prefix: [String]) -> Bool {
        guard prefix.count <= pathComponents.count else { return false }
        return zip(pathComponents, prefix).allSatisfy(==)
    }

    private static func defaultFileURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return appSupport
            .appendingPathComponent("CleanerDuplicateAnalyzer", isDirectory: true)
            .appendingPathComponent("whitelist.json")
    }
}
