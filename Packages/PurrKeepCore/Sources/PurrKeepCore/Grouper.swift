import Foundation

public enum Grouper {
    /// Sorts the camera roll into batches: runs of shots taken within `window` seconds of the
    /// previous one come first, then everything else. Newest first throughout; items inside a
    /// similar batch stay in the order they were taken.
    public static func batches(from items: [MediaItem], window: TimeInterval,
                               maxSimilar: Int = 30, singlesPerBatch: Int = 12) -> [Batch] {
        let dated = items.compactMap { item in item.createdAt.map { (date: $0, item: item) } }
            .sorted { ($0.date, $0.item.id) < ($1.date, $1.item.id) }

        var runs: [[MediaItem]] = []
        var previous: Date?
        for (date, item) in dated {
            if let previous, date.timeIntervalSince(previous) <= window {
                runs[runs.count - 1].append(item)
            } else {
                runs.append([item])
            }
            previous = date
        }

        let similar = runs.reversed()
            .filter { $0.count > 1 }
            .flatMap { split($0, max: maxSimilar) }
            .map { Batch(kind: .similar, items: $0) }

        let singles = runs.reversed().filter { $0.count == 1 }.flatMap { $0 }
            + items.filter { $0.createdAt == nil }
        let singleBatches = stride(from: 0, to: singles.count, by: singlesPerBatch).map {
            Batch(kind: .singles, items: Array(singles[$0..<min($0 + singlesPerBatch, singles.count)]))
        }
        return similar + singleBatches
    }

    /// Cuts a long run into near-equal pieces, so no piece is left with a single shot.
    private static func split(_ run: [MediaItem], max: Int) -> [[MediaItem]] {
        let pieces = (run.count + max - 1) / max
        return (0..<pieces).map { Array(run[($0 * run.count / pieces)..<(($0 + 1) * run.count / pieces)]) }
    }
}
