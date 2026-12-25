import PurrKeepCore
import SwiftUI

struct HomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL

    private var left: Int { model.batches.reduce(0) { $0 + $1.items.count } }
    private var similar: Int { model.batches.count { $0.kind == .similar } }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                CatFace(mood: model.hasScanned && left == 0 ? .asleep : .awake)
                    .frame(width: 140)
                    .padding(.top, 8)
                headline.padding(.bottom, 8)

                if left > 0 {
                    NavigationLink("Start sorting") { ReviewView() }
                        .buttonStyle(PrimaryButtonStyle())
                        .accessibilityIdentifier("start")
                }
                ConnectionCard()
                if model.photoAccess == .limited {
                    Button { openURL(URL(string: UIApplication.openSettingsURLString)!) } label: {
                        Label("PurrKeep can only see the photos you picked. Tap to give it full access.", systemImage: "eye.slash")
                            .font(.subheadline).multilineTextAlignment(.leading).card()
                    }
                    .buttonStyle(.plain)
                }
                NavigationLink { LitterBoxView() } label: { litterBox }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("litter-box")
                if model.review.removedCount > 0 {
                    Text("\(model.review.removedCount) removed so far, \(model.review.freedBytes.asFileSize) in total")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .padding(20)
        }
        .background(Theme.background)
        .navigationTitle("PurrKeep")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            NavigationLink { SettingsView() } label: { Image(systemName: "gearshape") }
                .accessibilityLabel("Settings")
        }
    }

    @ViewBuilder private var headline: some View {
        VStack(spacing: 4) {
            if !model.hasScanned {
                ProgressView()
                Text("Sniffing through your camera roll…").foregroundStyle(.secondary)
            } else if left == 0 {
                Text("All sorted").font(.largeTitle.bold())
                Text("New photos and videos will show up here.").foregroundStyle(.secondary)
            } else {
                Text("^[\(left) item](inflect: true) to sort").font(.largeTitle.bold())
                Text(similar > 0 ? "^[\(similar) group](inflect: true) of similar shots first, then the rest."
                                 : "No similar shots left, just the one-offs.")
                    .foregroundStyle(.secondary)
            }
        }
        .multilineTextAlignment(.center)
    }

    private var litterBox: some View {
        let count = model.review.discarded.count
        return HStack(spacing: 14) {
            Image(systemName: count == 0 ? "tray" : "tray.full.fill").font(.title2).foregroundStyle(.tint).frame(width: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text("Litter box").font(.headline)
                Text(count == 0 ? "Shots you don't keep wait here until you empty it."
                                : "^[\(count) item](inflect: true) ready to leave your iPhone")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").foregroundStyle(.tertiary)
        }
        .card()
    }
}

/// Shows whether the drive or computer is reachable, with a way to try again.
struct ConnectionCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let name = model.saved?.name ?? ""
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                icon.font(.title2).foregroundStyle(.tint).frame(width: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.headline)
                    Text(status).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            if case .lost = model.connection {
                HStack {
                    Button("Try again") { model.reconnect() }.buttonStyle(.borderedProminent)
                        .foregroundStyle(Theme.onAccent)
                    Button("Choose another") { model.forgetDestination() }.buttonStyle(.bordered)
                }
            }
        }
        .card()
    }

    private var status: String {
        switch model.connection {
        case .none, .connecting: "Connecting…"
        case .connected: model.freeBytes.map { "Connected, \($0.asFileSize) free" } ?? "Connected"
        case .lost(let why): why
        }
    }

    @ViewBuilder private var icon: some View {
        switch model.connection {
        case .none, .connecting: ProgressView()
        case .connected: Image(systemName: "checkmark.circle.fill")
        case .lost: Image(systemName: "cable.connector.slash")
        }
    }
}
