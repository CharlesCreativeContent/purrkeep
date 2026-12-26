import Foundation

/// One photo or video in the camera roll, reduced to what grouping and bookkeeping need.
public struct MediaItem: Identifiable, Hashable, Sendable {
    public enum Kind: String, Sendable { case photo, video }

    public let id: String
    public let kind: Kind
    public let createdAt: Date?
    public let modifiedAt: Date?
    public let duration: TimeInterval
    public let isFavorite: Bool

    public init(id: String, kind: Kind, createdAt: Date?, modifiedAt: Date? = nil,
                duration: TimeInterval = 0, isFavorite: Bool = false) {
        self.id = id
        self.kind = kind
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
        self.duration = duration
        self.isFavorite = isFavorite
    }
}

/// A handful of items shown to the user together.
public struct Batch: Identifiable, Hashable, Sendable {
    public enum Kind: Sendable {
        /// Taken within a few seconds of each other, so probably near-duplicates.
        case similar
        /// Unrelated one-off shots, reviewed together after the similar ones.
        case singles
    }

    public let kind: Kind
    public let items: [MediaItem]
    public var id: String { items.first?.id ?? "" }

    public init(kind: Kind, items: [MediaItem]) {
        self.kind = kind
        self.items = items
    }
}
