import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var confirmingReview = false

    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                Picker("Taken within", selection: $model.window) {
                    ForEach([2, 5, 10, 30, 60], id: \.self) { Text("\($0) seconds").tag($0) }
                }
            } header: {
                Text("Similar shots")
            } footer: {
                Text("Photos and videos taken this close together are shown as one group.")
            }
            Section("Backup") {
                LabeledContent("Saving to", value: model.saved?.name ?? "")
                Button("Choose another drive or computer") { model.forgetDestination() }
            }
            Section {
                Button("Go through kept items again") { confirmingReview = true }
                    .disabled(model.review.kept.isEmpty)
            } footer: {
                Text("\(model.review.kept.count) kept so far.")
            }
            Section {
                Link("Help", destination: Links.help)
                Link("Privacy policy", destination: Links.privacy)
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Go through everything you kept again?", isPresented: $confirmingReview, titleVisibility: .visible) {
            Button("Start again") { model.reviewKeptAgain() }
        } message: {
            Text("Nothing is removed, and your backups stay as they are.")
        }
    }
}
