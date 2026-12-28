import PurrKeepCore
import SwiftUI

/// Everything chosen for removal. Nothing leaves the phone until this is emptied.
struct LitterBoxView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        let ids = model.review.discarded
        Group {
            if ids.isEmpty {
                VStack(spacing: 12) {
                    CatFace(mood: .asleep).frame(width: 130)
                    Text("Clean as a whisker").font(.title2.bold())
                    Text("Shots you choose not to keep will wait here.").foregroundStyle(.secondary)
                }
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Changed your mind? Tap a shot to keep it.").foregroundStyle(.secondary)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 6)], spacing: 6) {
                            ForEach(ids, id: \.self) { id in
                                Button { withAnimation { model.rescue(id) } } label: {
                                    AssetThumbnail(asset: model.asset(id))
                                        .aspectRatio(1, contentMode: .fit)
                                        .clipShape(.rect(cornerRadius: 12))
                                        .overlay(alignment: .bottomTrailing) {
                                            if model.item(id)?.kind == .video {
                                                Image(systemName: "video.fill").font(.caption).foregroundStyle(.white)
                                                    .shadow(radius: 3).padding(8)
                                            }
                                        }
                                        .contentShape(.rect)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(model.item(id)?.kind == .video ? "Video" : "Photo")
                                .accessibilityHint("Keeps it on your iPhone")
                            }
                        }
                        .disabled(model.emptying != .idle)
                    }
                    .padding(16)
                }
                .safeAreaInset(edge: .bottom) { footer(ids) }
            }
        }
        .background(Theme.background)
        .navigationTitle("Litter box")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $model.emptyResult, onDismiss: { Task { await model.scan() } }) { ResultView(result: $0) }
    }

    private func footer(_ ids: [String]) -> some View {
        VStack(spacing: 10) {
            Group {
                switch model.emptying {
                case .checking(let done, let total): Text("Checking the backup, \(done) of \(total)…")
                case .deleting: Text("Waiting for you to confirm…")
                case .idle:
                    if case .lost(let why) = model.connection {
                        VStack(spacing: 6) {
                            Text(why)
                            Button("Try again") { model.reconnect() }.font(.footnote.bold())
                        }
                    } else {
                        Text("With iCloud Photos on, they also leave iCloud and your other devices. Your backup stays.")
                    }
                }
            }
            .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button { Task { await model.emptyLitterBox() } } label: {
                let bytes = model.backedUpBytes(ids)
                Text("Remove \(ids.count) from iPhone" + (bytes > 0 ? " (\(bytes.asFileSize))" : ""))
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(model.destination == nil || model.emptying != .idle)
            .accessibilityIdentifier("empty")
        }
        .padding(16)
        .background(.bar)
    }
}

private struct ResultView: View {
    @Environment(\.dismiss) private var dismiss
    let result: AppModel.EmptyResult

    var body: some View {
        VStack(spacing: 16) {
            CatFace(mood: .asleep).frame(width: 120).padding(.top, 32)
            Text("^[\(result.removed) item](inflect: true) removed").font(.title.bold())
                .accessibilityIdentifier("removed")
            if result.leftBehind > 0 {
                Text("^[\(result.leftBehind) item](inflect: true) couldn't be backed up again, so nothing happened to them.")
            }
            VStack(alignment: .leading, spacing: 12) {
                Text("One more step to get \(result.bytes.asFileSize) back").font(.headline)
                Text("iPhone holds removed items for up to 30 days, and they take up space until then. To clear them now:")
                Label("Open Photos and find Recently Deleted.", systemImage: "1.circle.fill")
                Label("Tap Select, then the ••• button.", systemImage: "2.circle.fill")
                Label("Choose Delete from All Items.", systemImage: "3.circle.fill")
            }
            .card()
            Spacer(minLength: 0)
            Button("Done") { dismiss() }.buttonStyle(PrimaryButtonStyle())
        }
        .padding(20)
        .background(Theme.background)
        .fontDesign(.rounded)
    }
}
