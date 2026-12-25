import PurrKeepCore
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Group {
            if model.saved == nil {
                NavigationStack { ConnectView() }
            } else if !model.canReadPhotos {
                PhotoAccessView()
            } else {
                NavigationStack { HomeView() }
            }
        }
        .alert("Hiss!", isPresented: Binding { model.alert != nil } set: { if !$0 { model.alert = nil } }) {
        } message: {
            Text(model.alert ?? "")
        }
        .confirmationDialog("Back up to “\(model.offeredPairing?.name ?? "")”?",
                            isPresented: Binding { model.offeredPairing != nil } set: { if !$0 { model.offeredPairing = nil } },
                            titleVisibility: .visible, presenting: model.offeredPairing) { pairing in
            Button("Back up there") { model.use(.computer(pairing)) }
        } message: { _ in
            Text("Your photos and videos will be copied to this computer. Only continue if you just scanned your own computer's code.")
        }
    }
}

struct PhotoAccessView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(spacing: 16) {
            Spacer()
            CatFace(mood: .curious).frame(width: 150)
            Text("Let me see the camera roll").font(.title.bold())
            Text("PurrKeep needs full access to find similar shots, back them up, and remove the ones you don't keep. They only ever go to your own drive or computer.")
                .foregroundStyle(.secondary)
            Spacer()
            if model.photoAccess == .notDetermined {
                Button("Allow photo access") { Task { await model.requestPhotoAccess() } }
                    .buttonStyle(PrimaryButtonStyle())
            } else {
                Text("Photo access is off. Turn on Full Access under Photos in Settings.")
                    .font(.callout)
                Button("Open Settings") { openURL(URL(string: UIApplication.openSettingsURLString)!) }
                    .buttonStyle(PrimaryButtonStyle())
            }
        }
        .multilineTextAlignment(.center)
        .padding(24)
        .frame(maxWidth: .infinity)
        .background(Theme.background)
    }
}
