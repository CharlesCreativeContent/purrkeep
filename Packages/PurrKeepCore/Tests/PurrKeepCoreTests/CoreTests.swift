import XCTest
@testable import PurrKeepCore

final class GrouperTests: XCTestCase {
    private func item(_ id: String, _ t: Double?) -> MediaItem {
        MediaItem(id: id, kind: .photo, createdAt: t.map { Date(timeIntervalSince1970: $0) })
    }
    private func ids(_ batches: [Batch]) -> [[String]] { batches.map { $0.items.map(\.id) } }

    func testGroupsShotsWithinWindowNewestGroupFirst() {
        let batches = Grouper.batches(from: [item("e", 200), item("a", 0), item("c", 100), item("b", 5), item("d", 103), item("f", nil)], window: 5)
        XCTAssertEqual(ids(batches), [["c", "d"], ["a", "b"], ["e", "f"]])
        XCTAssertEqual(batches.map(\.kind), [.similar, .similar, .singles])
    }

    func testJustOutsideWindowIsNotGrouped() {
        XCTAssertEqual(Grouper.batches(from: [item("a", 0), item("b", 5.01)], window: 5).map(\.kind), [.singles])
    }

    func testLongRunsSplitWithoutLosingItemsOrLeavingOneBehind() {
        let items = (0..<61).map { item(String(format: "%03d", $0), Double($0)) }
        let batches = Grouper.batches(from: items, window: 1, maxSimilar: 30)
        XCTAssertEqual(batches.map(\.items.count).reduce(0, +), 61)
        XCTAssertEqual(Set(batches.flatMap(\.items)), Set(items))
        XCTAssertTrue(batches.allSatisfy { (2...30).contains($0.items.count) })
    }

    func testEmpty() { XCTAssertEqual(Grouper.batches(from: [], window: 5), []) }
}

final class NamingTests: XCTestCase {
    private let utc = TimeZone(identifier: "UTC")!
    private func path(_ id: String = "A/L0/001", modified: Double = 1, original: String = "IMG_1.HEIC",
                      resource: String = "IMG_1.HEIC", part: BackupNaming.Part = .original) -> String {
        BackupNaming.path(for: MediaItem(id: id, kind: .photo, createdAt: Date(timeIntervalSince1970: 1_700_000_000),
                                         modifiedAt: Date(timeIntervalSince1970: modified)),
                          originalName: original, resourceName: resource, part: part, timeZone: utc)
    }

    func testShape() {
        XCTAssertNotNil(path().range(of: #"^2023/2023-11/20231114-221320_IMG_1_[0-9a-f]{8}\.HEIC$"#, options: .regularExpression), path())
    }
    func testStableAndDistinct() {
        XCTAssertEqual(path(), path())
        XCTAssertNotEqual(path(), path("B"))
        XCTAssertNotEqual(path(), path(modified: 2))
        XCTAssertNotEqual(path(), path(part: .edited))
    }
    func testLivePhotoPartsShareAStem() {
        XCTAssertEqual((path() as NSString).deletingPathExtension, (path(resource: "IMG_1.MOV") as NSString).deletingPathExtension)
    }
    func testEditRecipes() {
        for name in ["IMG_1.AAE", "IMG_1.aae", "Adjustments.plist", "2026/x_adjustments.plist"] {
            XCTAssertTrue(BackupNaming.isEditRecipe(fileName: name), name)
        }
        for name in ["IMG_1.HEIC", "IMG_1.MOV", "IMG_1.DNG", "FullSizeRender.jpg", "aae"] {
            XCTAssertFalse(BackupNaming.isEditRecipe(fileName: name), name)
        }
    }
    func testHostileNames() {
        let p = path(original: "../../e:vil*?.JPG", resource: "x.J/P")
        XCTAssertFalse(p.contains(".."))
        XCTAssertEqual(p.split(separator: "/").count, 3)
        XCTAssertNil(p.rangeOfCharacter(from: CharacterSet(charactersIn: ":*?\\")))
    }
}

final class FolderDestinationTests: XCTestCase {
    private var dir: URL!
    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    private func store(_ text: String, at path: String, in d: FolderDestination) throws -> BackedUpFile {
        let w = try d.makeWriter(path: path, createdAt: Date(timeIntervalSince1970: 1000))
        for c in text { try w.append(Data(String(c).utf8)) }
        return try w.finish()
    }
    private func partials(_ d: FolderDestination) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: d.root.appendingPathComponent(".purrkeep-partial").path)
    }

    func testWritesVerifiesAndDates() throws {
        let d = try FolderDestination(folder: dir, name: "Drive")
        let f = try store("abc", at: "2023/a.jpg", in: d)
        XCTAssertEqual(f, BackedUpFile(path: "2023/a.jpg", size: 3, sha256: "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"))
        let url = d.root.appendingPathComponent(f.path)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "abc")
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date, Date(timeIntervalSince1970: 1000))
        XCTAssertEqual(try d.size(ofFileAt: f.path), 3)
        XCTAssertNil(try d.size(ofFileAt: "nope"))
        XCTAssertEqual(try partials(d), [])
    }

    func testSameContentIsReusedAndDifferentContentIsNeverOverwritten() throws {
        let d = try FolderDestination(folder: dir, name: "Drive")
        _ = try store("abc", at: "a.jpg", in: d)
        XCTAssertEqual(try store("abc", at: "a.jpg", in: d).path, "a.jpg")
        XCTAssertEqual(try store("xyz", at: "a.jpg", in: d).path, "a-2.jpg")
        XCTAssertEqual(try store("xyz", at: "a.jpg", in: d).path, "a-2.jpg")
        XCTAssertEqual(try String(contentsOf: d.root.appendingPathComponent("a.jpg"), encoding: .utf8), "abc")
        XCTAssertEqual(try partials(d), [])
    }

    func testCorruptCopyIsRejected() throws {
        let d = try FolderDestination(folder: dir, name: "Drive")
        let w = try d.makeWriter(path: "a.jpg", createdAt: nil)
        try w.append(Data("abcdef".utf8))
        let partial = d.root.appendingPathComponent(".purrkeep-partial").appendingPathComponent(try partials(d)[0])
        let h = try FileHandle(forWritingTo: partial)
        try h.write(contentsOf: Data("X".utf8))
        try h.close()
        XCTAssertThrowsError(try w.finish()) { XCTAssertEqual($0 as? BackupError, .verificationFailed) }
        w.cancel()
        XCTAssertNil(try d.size(ofFileAt: "a.jpg"))
    }

    func testEmptyFileIsRejected() throws {
        let d = try FolderDestination(folder: dir, name: "Drive")
        XCTAssertThrowsError(try d.makeWriter(path: "a.jpg", createdAt: nil).finish()) { XCTAssertEqual($0 as? BackupError, .empty) }
    }

    func testUnpluggedDriveIsAnErrorNotAMissingFile() throws {
        let d = try FolderDestination(folder: dir, name: "Drive")
        try FileManager.default.removeItem(at: dir)
        XCTAssertThrowsError(try d.size(ofFileAt: "a.jpg")) { XCTAssertEqual(($0 as? BackupError)?.stopsEverything, true) }
    }

    func testIdentitySurvivesReconnectAndPickingTheInnerFolder() throws {
        let d = try FolderDestination(folder: dir, name: "Drive")
        XCTAssertEqual(try FolderDestination(folder: dir, name: "Drive").id, d.id)
        XCTAssertEqual(try FolderDestination(folder: dir.appendingPathComponent("PurrKeep"), name: "x").id, d.id)
    }

    func testLedger() throws {
        let d = try FolderDestination(folder: dir, name: "Drive")
        let url = dir.appendingPathComponent("ledger.jsonl")
        let file = try store("abc", at: "a.jpg", in: d)
        let item = MediaItem(id: "1", kind: .photo, createdAt: nil, modifiedAt: Date(timeIntervalSince1970: 1234.56789))
        try BackupLedger(url: url).record(item, files: [file], destinationID: d.id)

        // A crash mid-write must not lose what came before or after it.
        let h = try FileHandle(forWritingTo: url)
        try h.seekToEnd(); try h.write(contentsOf: Data("{\"itemID\":\"2".utf8)); try h.close()
        let other = MediaItem(id: "3", kind: .photo, createdAt: nil)
        try BackupLedger(url: url).record(other, files: [file], destinationID: d.id)

        let ledger = try BackupLedger(url: url)
        XCTAssertNotNil(ledger.entry(for: other, destinationID: d.id))
        let entry = try XCTUnwrap(ledger.entry(for: item, destinationID: d.id))
        XCTAssertNil(ledger.entry(for: item, destinationID: "another drive"))
        XCTAssertNil(ledger.entry(for: MediaItem(id: "1", kind: .photo, createdAt: nil, modifiedAt: Date()), destinationID: d.id), "edited since")

        XCTAssertTrue(try BackupLedger.isIntact(entry, on: d))
        // Deleting an old edit recipe is fine, but a recipe alone isn't a backup.
        let recipe = BackedUpFile(path: "a.AAE", size: 9, sha256: "")
        func made(_ files: [BackedUpFile]) -> BackupLedger.Entry {
            .init(itemID: "1", destinationID: d.id, modifiedAt: nil, files: files)
        }
        XCTAssertTrue(try BackupLedger.isIntact(made([file, recipe]), on: d))
        XCTAssertFalse(try BackupLedger.isIntact(made([recipe]), on: d))
        try Data("ab".utf8).write(to: d.root.appendingPathComponent("a.jpg"))
        XCTAssertFalse(try BackupLedger.isIntact(entry, on: d))
        try FileManager.default.removeItem(at: d.root.appendingPathComponent("a.jpg"))
        XCTAssertFalse(try BackupLedger.isIntact(entry, on: d))
    }
}

final class ReviewStateTests: XCTestCase {
    func testDecideRescueRemove() throws {
        let items = ["a", "b", "c", "d"].map { MediaItem(id: $0, kind: .photo, createdAt: nil) }
        var s = ReviewState()
        s.decide(Batch(kind: .similar, items: Array(items[0..<3])), keeping: ["a"])
        XCTAssertEqual(s.discarded, ["b", "c"])
        XCTAssertEqual(s.unreviewed(items).map(\.id), ["d"])
        s.rescue("b")
        XCTAssertEqual(s.kept, ["a", "b"])
        s.didRemove(["c"], bytes: 10)
        XCTAssertEqual(s.discarded, [])
        XCTAssertEqual(s.freedBytes, 10)
        XCTAssertEqual(try JSONDecoder().decode(ReviewState.self, from: JSONEncoder().encode(s)), s)
        s.prune(existing: ["a"])
        XCTAssertEqual(s.kept, ["a"])
    }
}

final class PairingTests: XCTestCase {
    private let f = String(repeating: "ab", count: 32)
    func testParse() throws {
        let p = try XCTUnwrap(Pairing(url: URL(string: "purrkeep://pair?n=Shawn%27s%20Mac&h=mac.local,192.168.1.2&p=7877&t=tok&f=\(f)")!))
        XCTAssertEqual(p.name, "Shawn's Mac")
        XCTAssertEqual(p.hosts, ["mac.local", "192.168.1.2"])
        XCTAssertEqual(p.port, 7877)
    }
    func testRejectsIncomplete() {
        for q in ["h=a&p=1&t=x", "h=a&p=1&t=x&f=zz", "p=1&t=x&f=\(f)", "h=a&p=0&t=x&f=\(f)", "h=a&p=1&f=\(f)"] {
            XCTAssertNil(Pairing(url: URL(string: "purrkeep://pair?\(q)")!), q)
        }
        XCTAssertNil(Pairing(url: URL(string: "https://pair?h=a&p=1&t=x&f=\(f)")!))
    }
}

#if canImport(Security)
/// Runs against a real helper. CI starts one and passes its pairing link in PURRKEEP_PAIR.
final class ComputerDestinationTests: XCTestCase {
    private func pairing() throws -> URL {
        guard let s = ProcessInfo.processInfo.environment["PURRKEEP_PAIR"] else { throw XCTSkip("no helper running") }
        return try XCTUnwrap(URL(string: s))
    }

    func testRoundTrip() throws {
        let d = try ComputerDestination(pairing: XCTUnwrap(Pairing(url: pairing())))
        XCTAssertGreaterThan(try XCTUnwrap(d.freeBytes()), 0)
        let path = "test/\(UUID().uuidString)+x.bin"
        let w = try d.makeWriter(path: path, createdAt: Date(timeIntervalSince1970: 1000))
        let chunk = Data((0..<(1 << 20)).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        for _ in 0..<10 { try w.append(chunk) }
        let file = try w.finish()
        XCTAssertEqual(file.path, path)
        XCTAssertEqual(try d.size(ofFileAt: path), 10 << 20)
        XCTAssertNil(try d.size(ofFileAt: "test/missing.bin"))
    }

    func testWrongCertificateOrTokenIsRefused() throws {
        let link = try pairing().absoluteString
        let badCert = link.replacingOccurrences(of: #"f=[0-9a-f]{64}"#, with: "f=" + String(repeating: "0", count: 64), options: .regularExpression)
        XCTAssertNotEqual(badCert, link)
        XCTAssertThrowsError(try ComputerDestination(pairing: XCTUnwrap(Pairing(url: URL(string: badCert)!))))
        let badToken = link.replacingOccurrences(of: #"([?&])t=[^&]*"#, with: "$1t=wrong", options: .regularExpression)
        XCTAssertNotEqual(badToken, link)
        XCTAssertThrowsError(try ComputerDestination(pairing: XCTUnwrap(Pairing(url: URL(string: badToken)!))))
    }
}
#endif
