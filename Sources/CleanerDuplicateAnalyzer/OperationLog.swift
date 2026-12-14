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
    func load() throws -> [OperationEntry]
    func append(_ entry: OperationEntry) throws
    func markUndone(id: UUID) throws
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

    /// Throws when the file exists but is unreadable, so a corrupted log is never overwritten
    /// by `append` with a fresh list that silently drops the existing history.
    func load() throws -> [OperationEntry] {
        guard fileManager.fileExists(atPath: fileURL.path) else { return [] }
        do {
            let data = try Data(contentsOf: fileURL)
            return try decoder.decode([OperationEntry].self, from: data)
        } catch {
            throw PersistenceError.readFailed(fileURL, underlying: error)
        }
    }

    func append(_ entry: OperationEntry) throws {
        var entries = try load()
        entries.append(entry)
        try write(entries)
    }

    func markUndone(id: UUID) throws {
        var entries = try load()
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[index].isUndone = true
        try write(entries)
    }

    private func write(_ entries: [OperationEntry]) throws {
        do {
            try fileManager.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let data = try encoder.encode(entries)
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
            .appendingPathComponent("operations.json")
    }
}
