import SwiftUI
import UniformTypeIdentifiers

/// Asks for the drive or computer that backups should go to.
struct ConnectView: View {
    @Environment(AppModel.self) private var model
    @State private var pickingFolder = false
    @State private var pairing = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                CatFace(mood: .curious).frame(width: 120).frame(maxWidth: .infinity).padding(.vertical, 12)
                Text("Where should your memories nap?").font(.largeTitle.bold())
                Text("Every photo and video is copied there and checked before anything leaves your iPhone.")
                    .foregroundStyle(.secondary)

                choice("USB drive", icon: "externaldrive.fill",
                       detail: "Plug the drive into your iPhone, then pick it under Locations.") { pickingFolder = true }
                    .accessibilityIdentifier("choose-drive")
                choice("Computer", icon: "laptopcomputer",
                       detail: "Copy over Wi-Fi to a Mac or PC running the PurrKeep helper.") { pairing = true }
                    .accessibilityIdentifier("choose-computer")
            }
            .padding(20)
        }
        .background(Theme.background)
        .fileImporter(isPresented: $pickingFolder, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let url): model.useFolder(url)
            case .failure(let error): model.alert = error.localizedDescription
            }
        }
        .sheet(isPresented: $pairing) { PairView() }
    }

    private func choice(_ title: String, icon: String, detail: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 16) {
                Image(systemName: icon).font(.title).foregroundStyle(.tint).frame(width: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    Text(detail).font(.subheadline).foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
            }
            .card()
        }
        .buttonStyle(.plain)
    }
}
