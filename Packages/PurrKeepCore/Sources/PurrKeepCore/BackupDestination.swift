import Foundation

/// A file that has been written to the destination and read back successfully.
public struct BackedUpFile: Codable, Hashable, Sendable {
    public let path: String
    public let size: Int64
    public let sha256: String

    public init(path: String, size: Int64, sha256: String) {
        self.path = path
        self.size = size
        self.sha256 = sha256
    }
}

/// Somewhere media can be copied to: a drive, or a computer running the helper.
///
/// Calls block, because PhotoKit hands over media on its own queue and blocking there is what
/// stops a long video from piling up in memory. Never call these on the main thread.
public protocol BackupDestination: Sendable {
    /// Stays the same for the same drive or computer across launches.
    var id: String { get }
    var name: String { get }
    func freeBytes() throws -> Int64?
    /// Size of a stored file, or nil if it isn't there.
    func size(ofFileAt path: String) throws -> Int64?
    func makeWriter(path: String, createdAt: Date?) throws -> any BackupWriter
}

public protocol BackupWriter: AnyObject {
    func append(_ data: Data) throws
    /// Flushes, reads the copy back, and compares it with what was sent. Only returns if they match.
    func finish() throws -> BackedUpFile
    /// Throws the partial copy away. Does nothing after `finish`.
    func cancel()
}

public enum BackupError: LocalizedError, Equatable {
    case unavailable(String)
    case outOfSpace
    case fileTooLarge
    case verificationFailed
    case empty

    public var errorDescription: String? {
        switch self {
        case .unavailable(let why): why
        case .outOfSpace: "The backup drive is full."
        case .fileTooLarge: "This file is over 4 GB, which this drive's format (FAT32) can't hold. Reformat the drive as exFAT, or use another one."
        case .verificationFailed: "The copy didn't match the original, so it was thrown away."
        case .empty: "iPhone returned an empty file for this item."
        }
    }

    /// True if every other item would fail the same way, so the backup should pause.
    public var stopsEverything: Bool {
        switch self {
        case .unavailable, .outOfSpace: true
        case .fileTooLarge, .verificationFailed, .empty: false
        }
    }
}
