import Photos
import SwiftUI

/// A camera roll image that fills its frame. Shows a quick preview first, then sharpens.
struct AssetThumbnail: View {
    let asset: PHAsset?
    @State private var image: UIImage?
    @Environment(\.displayScale) private var scale

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color.secondary.opacity(0.15)
                if let image {
                    // Clipping only hides what sticks out. Without this, the hidden sides of a wide
                    // photo would catch taps meant for the photo next to it.
                    Image(uiImage: image).resizable().scaledToFill().allowsHitTesting(false)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipped()
            .contentShape(.rect)
            .task(id: asset?.localIdentifier) {
                guard let asset else { return }
                let size = CGSize(width: geometry.size.width * scale, height: geometry.size.height * scale)
                for await next in AssetImages.stream(asset, size: size, mode: .aspectFill) { image = next }
            }
        }
    }
}

enum AssetImages {
    static func stream(_ asset: PHAsset, size: CGSize, mode: PHImageContentMode) -> AsyncStream<UIImage> {
        AsyncStream { continuation in
            let options = PHImageRequestOptions()
            options.deliveryMode = .opportunistic
            options.isNetworkAccessAllowed = true
            let request = PHImageManager.default().requestImage(for: asset, targetSize: size, contentMode: mode, options: options) { image, info in
                if let image { continuation.yield(image) }
                if info?[PHImageResultIsDegradedKey] as? Bool != true { continuation.finish() }
            }
            continuation.onTermination = { reason in
                if case .cancelled = reason { PHImageManager.default().cancelImageRequest(request) }
            }
        }
    }
}
