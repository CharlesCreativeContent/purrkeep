import AVKit
import Photos
import PurrKeepCore
import SwiftUI

/// Full-screen look at a batch: swipe to compare, pinch to check sharpness, play videos.
struct ViewerView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let items: [MediaItem]
    @Binding var keep: Set<String>
    @State private var current: String

    init(items: [MediaItem], start: MediaItem, keep: Binding<Set<String>>) {
        self.items = items
        _keep = keep
        _current = State(initialValue: start.id)
    }

    var body: some View {
        let isKept = keep.contains(current)
        TabView(selection: $current) {
            ForEach(items) { item in
                Group {
                    if let asset = model.asset(item.id) {
                        if item.kind == .video {
                            VideoPage(asset: asset, isCurrent: current == item.id)
                        } else {
                            PhotoPage(asset: asset)
                        }
                    }
                }
                .tag(item.id)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .background(.black)
        .safeAreaInset(edge: .top) {
            HStack {
                Text("\((items.firstIndex { $0.id == current } ?? 0) + 1) of \(items.count)").font(.headline)
                Spacer()
                Button("Done") { dismiss() }.font(.headline)
            }
            .padding(.horizontal, 20).padding(.vertical, 10)
        }
        .safeAreaInset(edge: .bottom) {
            Button {
                if keep.remove(current) == nil { keep.insert(current) }
            } label: {
                Label(isKept ? "Keeping" : "Keep this one", systemImage: isKept ? "pawprint.fill" : "pawprint")
            }
            .buttonStyle(PrimaryButtonStyle())
            .sensoryFeedback(.selection, trigger: isKept)
            .padding(16)
        }
        .background(.black)
        .environment(\.colorScheme, .dark)
        .fontDesign(.rounded)
    }
}

private struct PhotoPage: View {
    let asset: PHAsset
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image { ZoomableImage(image: image) } else { ProgressView().tint(.white) }
        }
        .task {
            let size = CGSize(width: 3000, height: 3000)
            for await next in AssetImages.stream(asset, size: size, mode: .aspectFit) { image = next }
        }
    }
}

private struct ZoomableImage: UIViewRepresentable {
    let image: UIImage

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIScrollView {
        let scroll = UIScrollView()
        scroll.maximumZoomScale = 6
        scroll.showsVerticalScrollIndicator = false
        scroll.showsHorizontalScrollIndicator = false
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.delegate = context.coordinator
        let view = context.coordinator.imageView
        view.contentMode = .scaleAspectFit
        view.frame = scroll.bounds
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        scroll.addSubview(view)
        return scroll
    }

    func updateUIView(_ scroll: UIScrollView, context: Context) { context.coordinator.imageView.image = image }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        let imageView = UIImageView()
        func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }
    }
}

private struct VideoPage: View {
    let asset: PHAsset
    let isCurrent: Bool
    @State private var player: AVPlayer?

    var body: some View {
        ZStack {
            if let player { VideoPlayer(player: player) } else { ProgressView().tint(.white) }
        }
        .task(id: isCurrent) {
            guard isCurrent else { player?.pause(); return }
            if player == nil {
                let options = PHVideoRequestOptions()
                options.isNetworkAccessAllowed = true
                let item = await withCheckedContinuation { continuation in
                    PHImageManager.default().requestPlayerItem(forVideo: asset, options: options) { item, _ in
                        continuation.resume(returning: item)
                    }
                }
                guard let item, !Task.isCancelled else { return }
                player = AVPlayer(playerItem: item)
            }
            player?.play()
        }
        .onDisappear { player?.pause() }
    }
}
