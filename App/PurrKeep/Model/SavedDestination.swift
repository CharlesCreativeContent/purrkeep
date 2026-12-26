import Foundation
import PurrKeepCore
import Security

/// The chosen drive or computer, remembered between launches.
enum SavedDestination: Codable, Sendable {
    case folder(bookmark: Data, name: String)
    case computer(Pairing)

    var name: String {
        switch self {
        case .folder(_, let name): name
        case .computer(let pairing): pairing.name
        }
    }

    init(pickedFolder url: URL) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard try !Self.isOnThisPhone(url) else {
            throw BackupError.unavailable("That folder is on this iPhone, so copying there wouldn't free up any space. Pick a folder on your drive, listed under Locations.")
        }
        let volume = try? url.resourceValues(forKeys: [.volumeNameKey]).volumeName
        self = .folder(bookmark: try url.bookmarkData(), name: volume ?? url.lastPathComponent)
    }

    /// Blocks while it looks for the drive or computer.
    func open() throws -> any BackupDestination {
        switch self {
        case .computer(let pairing):
            return try ComputerDestination(pairing: pairing)
        case .folder(let bookmark, let name):
            var stale = false
            guard let url = try? URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &stale) else {
                throw BackupError.unavailable("“\(name)” isn't connected. Plug it in and try again. If it's already plugged in, choose it again.")
            }
            FolderAccess.shared.switchTo(url)
            return try FolderDestination(folder: url, name: name)
        }
    }

    /// Covers both “On My iPhone” and iCloud Drive: either way the copy sits on the phone's own disk.
    private static func isOnThisPhone(_ url: URL) throws -> Bool {
        var folder = stat(), home = stat()
        guard stat(url.path, &folder) == 0, stat(NSHomeDirectory(), &home) == 0 else {
            throw BackupError.unavailable("PurrKeep can't open that folder. Try choosing it again.")
        }
        return folder.st_dev == home.st_dev
    }

    // Kept in the keychain because a pairing includes the computer's access token.
    private static let query: [CFString: Any] = [
        kSecClass: kSecClassGenericPassword, kSecAttrService: "PurrKeep", kSecAttrAccount: "destination",
    ]

    static func load() -> SavedDestination? {
        var out: CFTypeRef?
        let status = SecItemCopyMatching(query.merging([kSecReturnData: true]) { $1 } as CFDictionary, &out)
        guard status == errSecSuccess, let data = out as? Data else { return nil }
        return try? JSONDecoder().decode(SavedDestination.self, from: data)
    }

    func save() throws {
        Self.forget()
        let attributes: [CFString: Any] = [
            kSecValueData: try JSONEncoder().encode(self),
            kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        let status = SecItemAdd(Self.query.merging(attributes) { $1 } as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
    }

    static func forget() { SecItemDelete(query as CFDictionary) }
}

/// Holds iOS's permission to use the picked folder for as long as it's the current one.
private final class FolderAccess: @unchecked Sendable {
    static let shared = FolderAccess()
    private let lock = NSLock()
    private var current: URL?

    func switchTo(_ url: URL) {
        lock.withLock {
            current?.stopAccessingSecurityScopedResource()
            current = url.startAccessingSecurityScopedResource() ? url : nil
        }
    }
}
