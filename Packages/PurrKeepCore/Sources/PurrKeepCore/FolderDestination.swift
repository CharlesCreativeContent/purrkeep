import Foundation

/// Backs up into a `PurrKeep` folder on a drive (or any other mounted folder).
public final class FolderDestination: BackupDestination {
    public let id: String
    public let name: String
    let root: URL
    private var partials: URL { root.appendingPathComponent(Self.partialsName) }
    private static let partialsName = ".purrkeep-partial"

    /// Creates the folder if needed, which also proves that it can be written to.
    public init(folder: URL, name: String) throws {
        self.name = name
        root = folder.lastPathComponent == "PurrKeep" ? folder : folder.appendingPathComponent("PurrKeep")
        do {
            let fm = FileManager.default
            let partials = root.appendingPathComponent(Self.partialsName)
            try? fm.removeItem(at: partials) // left over from an interrupted backup
            try fm.createDirectory(at: partials, withIntermediateDirectories: true)
            let idFile = root.appendingPathComponent(".purrkeep-id")
            if fm.fileExists(atPath: idFile.path) {
                id = try String(contentsOf: idFile, encoding: .utf8)
            } else {
                id = UUID().uuidString
                try id.write(to: idFile, atomically: false, encoding: .utf8)
            }
        } catch {
            throw BackupError.unavailable("PurrKeep can't write to “\(name)”. Check that it's plugged in and formatted as exFAT or APFS. iPhone can't write to NTFS drives.")
        }
    }

    public func freeBytes() throws -> Int64? {
        try checkPresent()
        let values = try? root.resourceValues(forKeys: [.volumeAvailableCapacityKey])
        return values?.volumeAvailableCapacity.map(Int64.init)
    }

    public func size(ofFileAt path: String) throws -> Int64? {
        try checkPresent()
        return Self.size(of: root.appendingPathComponent(path))
    }

    public func makeWriter(path: String, createdAt: Date?) throws -> any BackupWriter {
        try checkPresent()
        return try FolderWriter(partial: partials.appendingPathComponent(UUID().uuidString),
                                root: root, path: path, createdAt: createdAt)
    }

    /// Tells an unplugged drive apart from a missing file.
    private func checkPresent() throws {
        guard FileManager.default.fileExists(atPath: partials.path) else {
            throw BackupError.unavailable("“\(name)” isn't connected. Plug it back in to carry on.")
        }
    }

    static func size(of url: URL) -> Int64? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))
            .flatMap { ($0[.size] as? NSNumber)?.int64Value }
    }
}

private final class FolderWriter: BackupWriter {
    private let partial: URL
    private let root: URL
    private let path: String
    private let createdAt: Date?
    private var fd: Int32
    private var hasher = SHA256Hasher()
    private var written: Int64 = 0
    private var finished = false

    init(partial: URL, root: URL, path: String, createdAt: Date?) throws {
        self.partial = partial
        self.root = root
        self.path = path
        self.createdAt = createdAt
        fd = open(partial.path, O_CREAT | O_EXCL | O_WRONLY, 0o644)
        if fd < 0 { throw Self.error() }
    }

    deinit { cancel() }

    func append(_ data: Data) throws {
        try data.withUnsafeBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let n = write(fd, buffer.baseAddress! + offset, buffer.count - offset)
                if n < 0 {
                    if errno == EINTR { continue }
                    throw Self.error()
                }
                offset += n
            }
        }
        hasher.update(data)
        written += Int64(data.count)
    }

    func finish() throws -> BackedUpFile {
        guard written > 0 else { throw BackupError.empty }
        try flush()
        let sha = hasher.hex()
        guard try Self.hash(partial) == sha else { throw BackupError.verificationFailed }

        let fm = FileManager.default
        for attempt in 1... {
            let candidate = Self.numbered(path, attempt)
            let target = root.appendingPathComponent(candidate)
            let result = BackedUpFile(path: candidate, size: written, sha256: sha)
            if fm.fileExists(atPath: target.path) {
                // Already backed up earlier: keep that copy. Anything else is never overwritten.
                if FolderDestination.size(of: target) == written, try Self.hash(target) == sha {
                    cancel()
                    return result
                }
                continue
            }
            do {
                try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fm.moveItem(at: partial, to: target)
            } catch {
                throw BackupError.unavailable("The drive stopped responding. Plug it back in to carry on.")
            }
            finished = true
            if let createdAt {
                try? fm.setAttributes([.modificationDate: createdAt], ofItemAtPath: target.path)
            }
            return result
        }
        fatalError("unreachable")
    }

    func cancel() {
        if fd >= 0 { close(fd); fd = -1 }
        if !finished { try? FileManager.default.removeItem(at: partial) }
        finished = true
    }

    private func flush() throws {
        #if canImport(Darwin)
        // Pushes past the drive's own cache too. Not every filesystem supports it.
        let synced = fcntl(fd, F_FULLFSYNC) == 0 || fsync(fd) == 0
        #else
        let synced = fsync(fd) == 0
        #endif
        guard synced else { throw Self.error() }
        let result = close(fd)
        fd = -1
        guard result == 0 else { throw Self.error() }
    }

    static func numbered(_ path: String, _ n: Int) -> String {
        guard n > 1 else { return path }
        let ns = path as NSString
        return "\(ns.deletingPathExtension)-\(n).\(ns.pathExtension)"
    }

    private static func hash(_ url: URL) throws -> String {
        let fd = open(url.path, O_RDONLY)
        guard fd >= 0 else { throw error() }
        defer { close(fd) }
        #if canImport(Darwin)
        _ = fcntl(fd, F_NOCACHE, 1) // read what's on the drive, not what's in memory
        #endif
        var hasher = SHA256Hasher()
        var buffer = [UInt8](repeating: 0, count: 1 << 20)
        while true {
            let n = read(fd, &buffer, buffer.count)
            if n < 0 {
                if errno == EINTR { continue }
                throw error()
            }
            if n == 0 { return hasher.hex() }
            hasher.update(Data(buffer[0..<n]))
        }
    }

    private static func error() -> BackupError {
        switch errno {
        case ENOSPC, EDQUOT: .outOfSpace
        case EFBIG: .fileTooLarge
        default: .unavailable("The drive stopped responding (\(String(cString: strerror(errno)))). Plug it back in to carry on.")
        }
    }
}
