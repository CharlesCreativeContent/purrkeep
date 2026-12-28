import Observation
import Photos
import PurrKeepCore
import SwiftUI

@MainActor @Observable
final class AppModel {
    enum Connection {
        case none
        case connecting
        case connected(any BackupDestination)
        case lost(String)
    }

    enum ItemBackup: Equatable {
        case waiting, working, done
        case failed(String)
    }

    enum Emptying: Equatable {
        case idle
        case checking(done: Int, total: Int)
        case deleting
    }

    struct EmptyResult: Identifiable {
        let id = UUID()
        let removed: Int
        let bytes: Int64
        let leftBehind: Int
    }

    private(set) var photoAccess = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    private(set) var saved = SavedDestination.load()
    private(set) var connection = Connection.none
    private(set) var freeBytes: Int64?
    private(set) var batches: [Batch] = []
    private(set) var hasScanned = false
    private(set) var review: ReviewState
    private(set) var emptying = Emptying.idle
    var emptyResult: EmptyResult?
    var alert: String?
    /// A pairing link opened from outside the app, waiting for the user to agree.
    var offeredPairing: Pairing?

    /// Seconds allowed between two shots for them to count as similar.
    var window: Int {
        didSet {
            UserDefaults.standard.set(window, forKey: "window")
            Task { await scan() }
        }
    }

    private var entries: [String: PhotoLibrary.Entry] = [:]
    private var failures: [String: String] = [:]
    private var workingID: String?
    private var backupTask: Task<Void, Never>?
    private var ledgerRevision = 0
    @ObservationIgnored private let ledger: BackupLedger
    @ObservationIgnored private let reviewURL: URL
    @ObservationIgnored private var scanNumber = 0
    @ObservationIgnored private var connectNumber = 0
    /// Batches put off with “Later” go to the back until the app is next launched.
    @ObservationIgnored private var postponed: Set<String> = []

    /// How many batches to back up ahead of the user. Limited because fetching originals from
    /// iCloud takes up room on the phone, which is what we're short of.
    private static let lookahead = 8

    init() {
        let folder = URL.applicationSupportDirectory.appending(path: "PurrKeep")
        reviewURL = folder.appending(path: "review.json")
        do {
            ledger = try BackupLedger(url: folder.appending(path: "backups.jsonl"))
        } catch {
            fatalError("Can't open PurrKeep's own storage: \(error)")
        }
        review = .load(from: reviewURL)
        window = UserDefaults.standard.object(forKey: "window") as? Int ?? 10
        #if DEBUG
        if let link = ProcessInfo.processInfo.environment["PURRKEEP_PAIR"].flatMap(URL.init(string:)),
           let pairing = Pairing(url: link) {
            use(.computer(pairing))
        }
        #endif
    }

    // MARK: Lifecycle

    func becameActive() {
        photoAccess = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        switch connection {
        case .none, .lost: reconnect()
        // iOS may have cut the connection while the app was away.
        case .connected: Task { await refreshFreeSpace() }
        case .connecting: break
        }
        Task { await scan() }
    }

    func requestPhotoAccess() async {
        photoAccess = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        await scan()
    }

    var canReadPhotos: Bool { photoAccess == .authorized || photoAccess == .limited }

    // MARK: Destination

    var destination: (any BackupDestination)? {
        if case .connected(let destination) = connection { destination } else { nil }
    }

    func useFolder(_ url: URL) {
        do { use(try SavedDestination(pickedFolder: url)) } catch { alert = error.localizedDescription }
    }

    func offerPairing(_ url: URL) {
        if let pairing = Pairing(url: url) {
            offeredPairing = pairing
        } else {
            alert = "That isn't a PurrKeep pairing code."
        }
    }

    func use(_ destination: SavedDestination) {
        do { try destination.save() } catch { alert = "Couldn't remember this backup place: \(error.localizedDescription)" }
        saved = destination
        failures = [:]
        connection = .none
        reconnect()
    }

    func forgetDestination() {
        SavedDestination.forget()
        saved = nil
        connection = .none
        freeBytes = nil
    }

    func reconnect() {
        guard let saved else { return }
        connection = .connecting
        connectNumber += 1
        let number = connectNumber
        Task {
            let result = await Self.offMain { Result { try saved.open() } }
            // The user may have picked something else in the meantime.
            guard case .connecting = connection, number == connectNumber else { return }
            switch result {
            case .success(let destination):
                connection = .connected(destination)
                await refreshFreeSpace()
                startBackups()
            case .failure(let error):
                connection = .lost(error.localizedDescription)
            }
        }
    }

    private func refreshFreeSpace() async {
        guard let destination else { return }
        do {
            freeBytes = try await Self.offMain { Result { try destination.freeBytes() } }.get()
        } catch {
            lose(destination, error)
        }
    }

    private func lose(_ destination: any BackupDestination, _ error: Error) {
        guard self.destination?.id == destination.id else { return }
        connection = .lost(error.localizedDescription)
    }

    // MARK: Camera roll

    func scan() async {
        guard canReadPhotos, emptying == .idle else { return }
        scanNumber += 1
        let number = scanNumber
        let review = review, window = TimeInterval(window)
        let (all, found) = await Self.offMain {
            let all = PhotoLibrary.fetchAll()
            return (all, Grouper.batches(from: review.unreviewed(all.map(\.item)), window: window))
        }
        // Something changed while we were looking: that change either rescans or makes this out of date.
        guard number == scanNumber else { return }
        guard review == self.review else { return await scan() }
        entries = Dictionary(all.map { ($0.item.id, $0) }) { $1 }
        batches = found.filter { !postponed.contains($0.id) } + found.filter { postponed.contains($0.id) }
        hasScanned = true
        if photoAccess == .authorized {
            var pruned = self.review
            pruned.prune(existing: Set(entries.keys))
            if pruned != self.review { updateReview { $0 = pruned } }
        }
        startBackups()
    }

    func asset(_ id: String) -> PHAsset? { entries[id]?.asset }
    func item(_ id: String) -> MediaItem? { entries[id]?.item }

    // MARK: Reviewing

    /// Files a batch: kept items stay, the rest go in the litter box. Only backed-up items can go.
    func decide(_ batch: Batch, keeping keep: Set<String>) {
        guard destination != nil else {
            alert = "The backup isn't connected, so nothing was changed."
            return
        }
        let unsafe = batch.items.filter { backup(of: $0) != .done }.map(\.id)
        updateReview { $0.decide(batch, keeping: keep.union(unsafe)) }
        batches.removeAll { $0.id == batch.id }
        startBackups()
    }

    func postpone(_ batch: Batch) {
        postponed.insert(batch.id)
        batches.removeAll { $0.id == batch.id }
        batches.append(batch)
        startBackups()
    }

    func rescue(_ id: String) { updateReview { $0.rescue(id) } }

    func reviewKeptAgain() {
        updateReview { $0.reviewKeptAgain() }
        Task { await scan() }
    }

    private func updateReview(_ change: (inout ReviewState) -> Void) {
        change(&review)
        do { try review.save(to: reviewURL) } catch {
            alert = "Couldn't save your choices: \(error.localizedDescription)"
        }
    }

    // MARK: Backing up

    func backup(of item: MediaItem) -> ItemBackup {
        _ = ledgerRevision // the ledger itself isn't observable
        if let destination, ledger.entry(for: item, destinationID: destination.id) != nil { return .done }
        if workingID == item.id { return .working }
        if let reason = failures[item.id] { return .failed(reason) }
        return .waiting
    }

    func retryFailed(in batch: Batch) {
        for item in batch.items { failures[item.id] = nil }
        startBackups()
    }

    /// Size of the backed-up copies, which is what the item takes up on the phone.
    func backedUpBytes(_ ids: [String]) -> Int64 {
        _ = ledgerRevision
        guard let destination else { return 0 }
        return ids.compactMap { entries[$0] }
            .compactMap { ledger.entry(for: $0.item, destinationID: destination.id) }
            .flatMap(\.files).reduce(0) { $0 + $1.size }
    }

    private func startBackups() {
        guard backupTask == nil else { return }
        backupTask = Task {
            while let destination, let next = nextToBackUp() {
                workingID = next.item.id
                do {
                    try await backUp(next, to: destination)
                } catch let error as BackupError where error.stopsEverything {
                    lose(destination, error)
                } catch {
                    failures[next.item.id] = error.localizedDescription
                }
                workingID = nil
                updateIdleTimer()
            }
            backupTask = nil
            updateIdleTimer()
        }
        updateIdleTimer()
    }

    private func nextToBackUp() -> PhotoLibrary.Entry? {
        batches.prefix(Self.lookahead).lazy.flatMap(\.items)
            .first { self.backup(of: $0) == .waiting }
            .flatMap { entries[$0.id] }
    }

    private func backUp(_ entry: PhotoLibrary.Entry, to destination: any BackupDestination) async throws {
        let files = try await Self.offMain { Result { try PhotoLibrary.backUp(entry, to: destination) } }.get()
        try ledger.record(entry.item, files: files, destinationID: destination.id)
        ledgerRevision += 1
    }

    // MARK: Litter box

    /// Deletes everything in the litter box that is provably still on the backup.
    func emptyLitterBox() async {
        guard emptying == .idle, let destination else { return }
        emptying = .checking(done: 0, total: review.discarded.count)
        updateIdleTimer()
        defer {
            emptying = .idle
            updateIdleTimer()
        }

        // Look everything up afresh, so an edit made since the backup is noticed.
        let ids = review.discarded
        let current = await Self.offMain { PhotoLibrary.fetch(ids: ids) }
        var safe: [PHAsset] = []
        var bytes: Int64 = 0
        for (index, entry) in current.enumerated() {
            do {
                var intact = false
                if let backup = ledger.entry(for: entry.item, destinationID: destination.id) {
                    intact = try await Self.offMain { Result { try BackupLedger.isIntact(backup, on: destination) } }.get()
                }
                if !intact { try await backUp(entry, to: destination) }
                safe.append(entry.asset)
                bytes += ledger.entry(for: entry.item, destinationID: destination.id)?.files.reduce(0) { $0 + $1.size } ?? 0
            } catch let error as BackupError where error.stopsEverything {
                lose(destination, error)
                alert = "Nothing was removed. \(error.localizedDescription)"
                return
            } catch {
                continue // stays in the litter box and is reported below
            }
            emptying = .checking(done: index + 1, total: current.count)
        }
        guard !safe.isEmpty else {
            if !current.isEmpty { alert = "Nothing was removed, because these items couldn't be backed up again." }
            return
        }

        emptying = .deleting
        do {
            guard try await PhotoLibrary.delete(safe) else { return }
        } catch {
            alert = "iPhone couldn't remove them: \(error.localizedDescription)"
            return
        }
        updateReview { $0.didRemove(Set(safe.map(\.localIdentifier)), bytes: bytes) }
        emptyResult = EmptyResult(removed: safe.count, bytes: bytes, leftBehind: current.count - safe.count)
    }

    // MARK: Helpers

    /// iOS pauses backups when the screen locks, so keep it on while they run.
    private func updateIdleTimer() {
        UIApplication.shared.isIdleTimerDisabled = backupTask != nil || emptying != .idle
    }

    /// Runs blocking work on a dispatch thread, keeping it off Swift's small shared pool.
    private static func offMain<T>(_ work: @escaping () -> T) async -> T {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async { continuation.resume(returning: work()) }
        }
    }
}
