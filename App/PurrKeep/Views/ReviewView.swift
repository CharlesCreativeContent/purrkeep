import PurrKeepCore
import SwiftUI

/// Walks through the camera roll one batch at a time.
struct ReviewView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if let batch = model.batches.first {
            BatchView(batch: batch).id(batch)
        } else {
            VStack(spacing: 16) {
                CatFace(mood: .asleep).frame(width: 150)
                Text("All sorted").font(.largeTitle.bold())
                Text(model.review.discarded.isEmpty ? "Nothing left to look at."
                     : "Empty the litter box to take what you didn't keep off your iPhone.")
                    .foregroundStyle(.secondary).multilineTextAlignment(.center)
                if model.review.discarded.isEmpty {
                    Button("Done") { dismiss() }.buttonStyle(PrimaryButtonStyle())
                } else {
                    NavigationLink("Open litter box") { LitterBoxView() }.buttonStyle(PrimaryButtonStyle())
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.background)
        }
    }
}

private struct BatchView: View {
    @Environment(AppModel.self) private var model
    let batch: Batch
    @State private var keep: Set<String>
    @State private var viewing: MediaItem?
    @State private var confirmingRemoveAll = false

    init(batch: Batch) {
        self.batch = batch
        _keep = State(initialValue: Set(batch.items.filter(\.isFavorite).map(\.id)))
    }

    private var states: [AppModel.ItemBackup] { batch.items.map { model.backup(of: $0) } }
    private var failed: Set<String> {
        Set(batch.items.filter { if case .failed = model.backup(of: $0) { true } else { false } }.map(\.id))
    }
    /// Items that couldn't be backed up always stay.
    private var staying: Set<String> { keep.union(failed) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(subtitle).foregroundStyle(.secondary)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
                    ForEach(Array(batch.items.enumerated()), id: \.element.id) { index, item in
                        tile(item, index: index)
                    }
                }
            }
            .padding(16)
        }
        .background(Theme.background)
        .navigationTitle("Tap the ones to keep")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("Later") { model.postpone(batch) }.disabled(model.batches.count < 2) }
        .safeAreaInset(edge: .bottom) { footer }
        .fullScreenCover(item: $viewing) { ViewerView(items: batch.items, start: $0, keep: $keep) }
        .confirmationDialog("Keep none of these on your iPhone?", isPresented: $confirmingRemoveAll, titleVisibility: .visible) {
            Button("Remove all \(batch.items.count)", role: .destructive) { model.decide(batch, keeping: []) }
        } message: {
            Text("They're backed up, and they'll wait in the litter box until you empty it.")
        }
    }

    private var subtitle: String {
        let day = batch.items.first?.createdAt?.formatted(date: .abbreviated, time: .shortened)
        switch batch.kind {
        case .similar: return "\(batch.items.count) taken seconds apart" + (day.map { ", \($0)" } ?? "")
        case .singles: return "One-off shots"
        }
    }

    private func tile(_ item: MediaItem, index: Int) -> some View {
        let isKept = staying.contains(item.id)
        return Button {
            if keep.remove(item.id) == nil { keep.insert(item.id) }
        } label: {
            AssetThumbnail(asset: model.asset(item.id))
                .aspectRatio(3 / 4, contentMode: .fit)
                .clipShape(.rect(cornerRadius: 16))
                .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(Color.accentColor, lineWidth: isKept ? 4 : 0) }
                .overlay(alignment: .topTrailing) {
                    Image(systemName: isKept ? "pawprint.circle.fill" : "circle")
                        .font(.title)
                        .foregroundStyle(isKept ? Theme.onAccent : .white, isKept ? Color.accentColor : .white)
                        .shadow(radius: isKept ? 0 : 3)
                        .padding(10)
                }
                .overlay(alignment: .bottomLeading) { badge(item).padding(10) }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: isKept)
        .accessibilityLabel("\(item.kind == .video ? "Video" : "Photo") \(index + 1) of \(batch.items.count)")
        .accessibilityValue(isKept ? "Keeping" : "Not keeping")
        .accessibilityIdentifier("tile-\(index)")
        .overlay(alignment: .bottomTrailing) {
            Button { viewing = item } label: {
                Image(systemName: item.kind == .video ? "play.fill" : "arrow.up.left.and.arrow.down.right")
                    .font(.subheadline.bold()).foregroundStyle(.white)
                    .frame(width: 34, height: 34).background(.black.opacity(0.55), in: .circle)
                    .padding(5).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(item.kind == .video ? "Play video \(index + 1)" : "View photo \(index + 1)")
        }
    }

    @ViewBuilder private func badge(_ item: MediaItem) -> some View {
        HStack(spacing: 5) {
            switch model.backup(of: item) {
            case .waiting: Image(systemName: "clock")
            case .working: ProgressView().controlSize(.mini).tint(.white)
            case .done: Image(systemName: "checkmark.shield.fill")
            case .failed: Image(systemName: "exclamationmark.triangle.fill")
            }
            if item.kind == .video {
                Text(Duration.seconds(item.duration).formatted(.time(pattern: .minuteSecond)))
            }
        }
        .font(.caption.bold()).foregroundStyle(.white)
        .padding(.horizontal, 8).frame(height: 26)
        .background(.black.opacity(0.55), in: .capsule)
    }

    private var footer: some View {
        let total = batch.items.count, staying = staying.count
        return VStack(spacing: 10) {
            status.font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity)
            Button {
                if staying == 0 { confirmingRemoveAll = true } else { model.decide(batch, keeping: self.staying) }
            } label: {
                Text(staying == total ? "Keep all \(total)" : staying == 0 ? "Remove all \(total)" : "Keep \(staying), remove \(total - staying)")
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(!isReady)
            .accessibilityIdentifier("decide")
            if staying < total {
                Button("Keep all") { model.decide(batch, keeping: Set(batch.items.map(\.id))) }
                    .font(.headline).frame(minHeight: 36)
                    .disabled(!isReady)
            }
        }
        .padding(16)
        .background(.bar)
    }

    private var isReady: Bool {
        model.destination != nil && !states.contains(.waiting) && !states.contains(.working)
    }

    @ViewBuilder private var status: some View {
        let done = states.count { $0 == .done }
        if case .lost(let why) = model.connection {
            VStack(spacing: 6) {
                Text(why).multilineTextAlignment(.center)
                Button("Try again") { model.reconnect() }.font(.footnote.bold())
            }
        } else if model.destination == nil {
            Text("Connecting to \(model.saved?.name ?? "")…")
        } else if !isReady {
            Text("Backing up \(done + 1) of \(batch.items.count)…")
        } else if let first = batch.items.first(where: { failed.contains($0.id) }), case .failed(let why) = model.backup(of: first) {
            VStack(spacing: 6) {
                Text("\(failed.count) couldn't be backed up, so \(failed.count == 1 ? "it stays" : "they stay") on your iPhone. \(why)")
                    .multilineTextAlignment(.center)
                Button("Try again") { model.retryFailed(in: batch) }.font(.footnote.bold())
            }
        } else {
            Label("All backed up to \(model.saved?.name ?? "")", systemImage: "checkmark.shield.fill")
        }
    }
}
