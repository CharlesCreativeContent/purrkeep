import Photos
import PurrKeepCore

/// Everything PurrKeep does with the camera roll.
enum PhotoLibrary {
    struct Entry: Sendable {
        let item: MediaItem
        let asset: PHAsset
    }

    static func fetchAll() -> [Entry] {
        let options = baseOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        return entries(PHAsset.fetchAssets(with: options))
    }

    static func fetch(ids: [String]) -> [Entry] {
        entries(PHAsset.fetchAssets(withLocalIdentifiers: ids, options: baseOptions()))
    }

    private static func baseOptions() -> PHFetchOptions {
        let options = PHFetchOptions()
        // Without this a burst shows up as one photo, and removing it would silently take the rest along.
        options.includeAllBurstAssets = true
        // Leaves out shared albums and media synced from a computer, which can't be deleted here.
        options.includeAssetSourceTypes = .typeUserLibrary
        return options
    }

    private static func entries(_ result: PHFetchResult<PHAsset>) -> [Entry] {
        var entries: [Entry] = []
        entries.reserveCapacity(result.count)
        result.enumerateObjects { asset, _, _ in
            let kind: MediaItem.Kind
            switch asset.mediaType {
            case .image: kind = .photo
            case .video: kind = .video
            default: return
            }
            guard asset.canPerform(.delete) else { return }
            entries.append(Entry(item: MediaItem(
                id: asset.localIdentifier, kind: kind, createdAt: asset.creationDate,
                modifiedAt: asset.modificationDate, duration: asset.duration, isFavorite: asset.isFavorite
            ), asset: asset))
        }
        return entries
    }

    /// Copies the pictures and videos in an item: the original, the edited version if there is one,
    /// and the video half of a Live Photo. Leaves out iPhone's own editing data.
    /// Blocks until the copies have been verified, so call it off the main thread.
    static func backUp(_ entry: Entry, to destination: any BackupDestination) throws -> [BackedUpFile] {
        let resources = PHAssetResource.assetResources(for: entry.asset).filter { !isEditingData($0) }
        guard let original = resources.first(where: { $0.type == .photo || $0.type == .video }) ?? resources.first else {
            throw BackupError.empty
        }
        return try resources.map { resource in
            let path = BackupNaming.path(for: entry.item, originalName: original.originalFilename,
                                         resourceName: resource.originalFilename, part: part(resource.type))
            let writer = try destination.makeWriter(path: path, createdAt: entry.item.createdAt)
            do {
                try stream(resource, into: writer)
                return try writer.finish()
            } catch {
                writer.cancel()
                throw error
            }
        }
    }

    /// Streams straight from the library to the destination, because a full phone has no room for a
    /// temporary copy of a long video.
    private static func stream(_ resource: PHAssetResource, into writer: any BackupWriter) throws {
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true // originals may only be in iCloud

        let done = DispatchSemaphore(value: 0)
        let lock = NSLock()
        var result: Result<Void, Error>?
        func finish(_ value: Result<Void, Error>) {
            let first = lock.withLock {
                defer { if result == nil { result = value } }
                return result == nil
            }
            if first { done.signal() }
        }

        let manager = PHAssetResourceManager.default()
        let request = manager.requestData(for: resource, options: options) { data in
            guard lock.withLock({ result == nil }) else { return }
            do { try writer.append(data) } catch { finish(.failure(error)) }
        } completionHandler: { error in
            finish(error.map { .failure($0) } ?? .success(()))
        }
        done.wait()
        do {
            try lock.withLock { result! }.get()
        } catch {
            manager.cancelDataRequest(request)
            throw error
        }
    }

    /// The edit recipe and in-between versions, which only matter to the Photos app. Types this doesn't
    /// know are backed up, so nothing is lost if Apple adds a new kind of picture. The name is checked
    /// too, because Photos also hands out `.aae` recipes under a type that isn't in the public list.
    private static func isEditingData(_ resource: PHAssetResource) -> Bool {
        if BackupNaming.isEditRecipe(fileName: resource.originalFilename) { return true }
        switch resource.type {
        case .adjustmentData, .adjustmentBasePhoto, .adjustmentBaseVideo, .adjustmentBasePairedVideo, .photoProxy: return true
        default: return false
        }
    }

    private static func part(_ type: PHAssetResourceType) -> BackupNaming.Part {
        switch type {
        case .photo, .video, .audio, .pairedVideo, .alternatePhoto: .original
        case .fullSizePhoto, .fullSizeVideo, .fullSizePairedVideo: .edited
        default: .other
        }
    }

    /// Moves items to Recently Deleted. iOS asks the user first; returns false if they say no.
    static func delete(_ assets: [PHAsset]) async throws -> Bool {
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.deleteAssets(assets as NSArray)
            }
            return true
        } catch let error as PHPhotosError where error.code == .userCancelled {
            return false
        }
    }
}
