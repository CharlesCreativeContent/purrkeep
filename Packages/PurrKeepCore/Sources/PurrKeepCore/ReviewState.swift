import Foundation

/// What the user has decided so far.
public struct ReviewState: Codable, Equatable, Sendable {
    public private(set) var kept: Set<String> = []
    /// In the litter box: chosen for removal, still on the phone.
    public private(set) var discarded: [String] = []
    public private(set) var removedCount = 0
    public private(set) var freedBytes: Int64 = 0

    public init() {}

    public func unreviewed(_ items: [MediaItem]) -> [MediaItem] {
        let done = kept.union(discarded)
        return items.filter { !done.contains($0.id) }
    }

    public mutating func decide(_ batch: Batch, keeping keep: Set<String>) {
        for item in batch.items {
            if keep.contains(item.id) {
                kept.insert(item.id)
            } else if !kept.contains(item.id), !discarded.contains(item.id) {
                discarded.append(item.id)
            }
        }
    }

    public mutating func rescue(_ id: String) {
        guard discarded.contains(id) else { return }
        discarded.removeAll { $0 == id }
        kept.insert(id)
    }

    public mutating func didRemove(_ ids: Set<String>, bytes: Int64) {
        discarded.removeAll { ids.contains($0) }
        removedCount += ids.count
        freedBytes += bytes
    }

    /// Forgets items that left the phone some other way.
    public mutating func prune(existing: Set<String>) {
        kept.formIntersection(existing)
        discarded.removeAll { !existing.contains($0) }
    }

    /// Review kept items again from scratch.
    public mutating func reviewKeptAgain() { kept = [] }

    public static func load(from url: URL) -> ReviewState {
        (try? JSONDecoder().decode(ReviewState.self, from: Data(contentsOf: url))) ?? ReviewState()
    }

    public func save(to url: URL) throws {
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
    }
}
