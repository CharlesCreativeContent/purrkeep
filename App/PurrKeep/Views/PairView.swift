import AVFoundation
import PurrKeepCore
import SwiftUI
import VisionKit

struct PairView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var cameraAllowed = false

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Label("Open PurrKeep Helper on your computer. It shows a QR code.", systemImage: "1.circle.fill")
                ShareLink(item: Links.help) { Label("Send yourself the download link", systemImage: "square.and.arrow.up") }
                    .font(.subheadline.bold()).padding(.leading, 28)
                Label("Put your iPhone and computer on the same Wi-Fi.", systemImage: "2.circle.fill")
                Label(cameraAllowed ? "Point the camera at the code." : "Open the Camera app and scan the code.",
                      systemImage: "3.circle.fill")
                if cameraAllowed {
                    Scanner { text in
                        guard let pairing = URL(string: text).flatMap(Pairing.init(url:)) else { return false }
                        model.use(.computer(pairing))
                        dismiss()
                        return true
                    }
                    .clipShape(.rect(cornerRadius: 20))
                } else {
                    Spacer()
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.background)
            .navigationTitle("Pair a computer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .task {
                guard DataScannerViewController.isSupported else { return }
                cameraAllowed = await AVCaptureDevice.requestAccess(for: .video)
            }
        }
        .fontDesign(.rounded)
    }
}

private struct Scanner: UIViewControllerRepresentable {
    /// Returns true once it has what it needs.
    let onCode: (String) -> Bool

    func makeCoordinator() -> Coordinator { Coordinator(onCode: onCode) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])], isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        if !scanner.isScanning { try? scanner.startScanning() }
    }

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
        scanner.stopScanning()
    }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        private let onCode: (String) -> Bool
        private var done = false
        init(onCode: @escaping (String) -> Bool) { self.onCode = onCode }

        func dataScanner(_ scanner: DataScannerViewController, didAdd added: [RecognizedItem], allItems: [RecognizedItem]) {
            for case .barcode(let code) in added where !done {
                if let text = code.payloadStringValue { done = onCode(text) }
            }
        }
    }
}
