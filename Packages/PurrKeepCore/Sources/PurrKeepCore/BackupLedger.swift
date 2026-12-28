import Foundation

/// Remembers what has been backed up where. Nothing is deleted from the phone without an entry here.
///
/// Stored as one JSON object per line and only ever appended to, so recording an item stays cheap
/// with a huge library and a crash can damage at most the last line.
public final class BackupLedger {
    public struct Entry: Codable, Equatable, Sendable {
        public let itemID: String
        public let destinationID: String
        public let modifiedAt: Date?
        public let files: [BackedUpFile]
    }

    private let url: URL
    private var entries: [String: Entry] = [:]

    public init(url: URL) throws {
        self.url = url
        if !FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: url)
        }
        let decoder = JSONDecoder()
        for line in try Data(contentsOf: url).split(separator: UInt8(ascii: "\n")) {
            guard let entry = try? decoder.decode(Entry.self, from: Data(line)) else { continue }
            entries[key(entry.itemID, entry.destinationID)] = entry
        }
    }

    public func record(_ item: MediaItem, files: [BackedUpFile], destinationID: String) throws {
        let entry = Entry(itemID: item.id, destinationID: destinationID, modifiedAt: item.modifiedAt, files: files)
        // The leading newline seals off a half-written line from a crash.
        let line = Data("\n".utf8) + (try JSONEncoder().encode(entry)) + Data("\n".utf8)
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: line)
        try handle.synchronize()
        entries[key(item.id, destinationID)] = entry
    }

    /// The backup of this exact version of the item, or nil if it's missing or edited since.
    public func entry(for item: MediaItem, destinationID: String) -> Entry? {
        guard let entry = entries[key(item.id, destinationID)], !entry.files.isEmpty else { return nil }
        switch (entry.modifiedAt, item.modifiedAt) {
        case (nil, nil): return entry
        case let (a?, b?) where abs(a.timeIntervalSince(b)) < 0.001: return entry
        default: return nil
        }
    }

    /// Asks the destination whether the backup is still all there. Edit recipes saved by early versions
    /// don't count, so they can be deleted from the backup.
    public static func isIntact(_ entry: Entry, on destination: any BackupDestination) throws -> Bool {
        let files = entry.files.filter { !BackupNaming.isEditRecipe(fileName: $0.path) }
        guard !files.isEmpty, entry.destinationID == destination.id else { return false }
        return try files.allSatisfy { try destination.size(ofFileAt: $0.path) == $0.size }
    }

    private func key(_ item: String, _ destination: String) -> String { "\(destination)|\(item)" }
}
