import Foundation

struct OperationFileEntry: Codable, Hashable {
    let originalPath: String
    let trashedPath: String
    let sizeBytes: Int
}

struct OperationEntry: Codable, Identifiable, Hashable {
    let id: UUID
    let date: Date
    var isUndone: Bool
    let files: [OperationFileEntry]

    var totalBytes: Int {
        files.reduce(0) { $0 + $1.sizeBytes }
    }

    var fileCount: Int {
        files.count
    }
}

protocol OperationLogging {
    func load() -> [OperationEntry]
    func append(_ entry: OperationEntry)
    func markUndone(id: UUID)
}

final class OperationLogStore: OperationLogging {
    private let fileURL: URL
    private let fileManager: FileManager
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    init(fileURL: URL = OperationLogStore.defaultFileURL(), fileManager: FileManager = .default) {
        self.fileURL = fileURL
        self.fileManager = fileManager
        self.encoder = JSONEncoder()
        self.decoder = JSONDecoder()
        encoder.dateEncodingStrategy = .iso8601
        decoder.dateDecodingStrategy = .iso8601
    }

    func load() -> [OperationEntry] {
        do {
            guard fileManager.fileExists(atPath: fileURL.path) else { return [] }
            let data = try Data(contentsOf: fileURL)
            return try decoder.decode([OperationEntry].self, from: data)
        } catch {
            return []
        }
    }

    func append(_ entry: OperationEntry) {
        var entries = load()
        entries.append(entry)
        write(entries)
    }

    func markUndone(id: UUID) {
        var entries = load()
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[index].isUndone = true
        write(entries)
    }

    private func write(_ entries: [OperationEntry]) {
        do {
            try fileManager.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let data = try encoder.encode(entries)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            // Swallow I/O errors; operation logging must not crash the app.
        }
    }

    private static func defaultFileURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return appSupport
            .appendingPathComponent("CleanerDuplicateAnalyzer", isDirectory: true)
            .appendingPathComponent("operations.json")
    }
}
