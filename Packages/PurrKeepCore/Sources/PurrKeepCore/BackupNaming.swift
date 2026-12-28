import Foundation

public enum BackupNaming {
    /// Which part of a photo a file holds. A Live Photo or an edited shot has several.
    public enum Part: Sendable {
        case original, edited, other

        var suffix: String {
            switch self {
            case .original: ""
            case .edited: "_edited"
            case .other: "_extra"
            }
        }
    }

    /// True for iPhone's edit recipes, which hold no picture or video and are no use in a backup.
    public static func isEditRecipe(fileName: String) -> Bool {
        ["aae", "plist"].contains((fileName as NSString).pathExtension.lowercased())
    }

    /// e.g. `2026/2026-12/20261225-140322_IMG_1234_9f86d081.HEIC`.
    ///
    /// The same version of the same item always gets the same path, so an interrupted backup or a
    /// reinstalled app doesn't fill the drive with second copies.
    public static func path(for item: MediaItem, originalName: String, resourceName: String,
                            part: Part, timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let folder: String, stamp: String
        if let date = item.createdAt {
            let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
            let year = pad(c.year!, 4), month = pad(c.month!, 2)
            folder = "\(year)/\(year)-\(month)"
            stamp = "\(year)\(month)\(pad(c.day!, 2))-\(pad(c.hour!, 2))\(pad(c.minute!, 2))\(pad(c.second!, 2))"
        } else {
            folder = "Undated"
            stamp = "undated"
        }
        let version = item.modifiedAt.map { String($0.timeIntervalSince1970) } ?? ""
        let key = SHA256Hasher.hash(Data("\(item.id)|\(version)".utf8)).prefix(8)
        let stem = clean((originalName as NSString).deletingPathExtension, limit: 60, fallback: "item")
        let ext = clean((resourceName as NSString).pathExtension, limit: 10, fallback: "bin")
        return "\(folder)/\(stamp)_\(stem)_\(key)\(part.suffix).\(ext)"
    }

    private static func pad(_ value: Int, _ width: Int) -> String {
        let s = String(value)
        return String(repeating: "0", count: max(0, width - s.count)) + s
    }

    /// Keeps names valid on every filesystem a drive might use (exFAT, FAT32, NTFS, APFS).
    private static func clean(_ s: String, limit: Int, fallback: String) -> String {
        let kept = s.unicodeScalars.map { c -> Character in
            c.isASCII && (CharacterSet.alphanumerics.contains(c) || c == "-" || c == "_") ? Character(c) : "-"
        }
        let result = String(kept.prefix(limit))
        return result.contains { $0 != "-" } ? result : fallback
    }
}
