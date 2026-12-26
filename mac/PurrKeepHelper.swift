import AppKit
import CoreImage.CIFilterBuiltins
import SwiftUI

@main
struct PurrKeepHelperApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        Window("PurrKeep Helper", id: "main") {
            HelperView(helper: delegate.helper).fontDesign(.rounded)
        }
        .windowResizability(.contentSize)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor let helper = Helper()

    func applicationDidFinishLaunching(_ notification: Notification) { helper.start() }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

/// Runs the bundled command-line helper and follows what it reports.
@MainActor @Observable
final class Helper {
    enum State: Equatable {
        case starting
        case running(link: String)
        case failed(String)
    }

    private struct Event: Decodable {
        let event: String
        let link: String?
        let path: String?
        let size: Int64?
    }

    private(set) var state = State.starting
    private(set) var phoneSeen = false
    private(set) var savedCount = 0
    private(set) var savedBytes: Int64 = 0
    private(set) var lastSaved: String?
    private(set) var folder: URL

    @ObservationIgnored private var process: Process?
    @ObservationIgnored private var input: Pipe?
    /// Keeps the Mac from dozing off halfway through a backup. The screen can still sleep.
    @ObservationIgnored private var activity: NSObjectProtocol?

    init() {
        folder = UserDefaults.standard.string(forKey: "folder").map { URL(fileURLWithPath: $0) }
            ?? URL.picturesDirectory.appending(path: "PurrKeep")
    }

    func start() {
        guard process == nil else { return }
        state = .starting
        let process = Process(), input = Pipe(), output = Pipe(), errors = Pipe()
        process.executableURL = Bundle.main.url(forAuxiliaryExecutable: "purrkeep-helper")
        process.arguments = ["-app", "-dir", folder.path]
        process.standardInput = input // closing this, or this app going away, stops the helper
        process.standardOutput = output
        process.standardError = errors
        do { try process.run() } catch {
            state = .failed(error.localizedDescription)
            return
        }
        self.process = process
        self.input = input
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled],
                                                         reason: "Receiving backups from iPhone")
        Task {
            do {
                for try await line in output.fileHandleForReading.bytes.lines {
                    guard self.process === process else { return }
                    if let event = try? JSONDecoder().decode(Event.self, from: Data(line.utf8)) { handle(event) }
                }
            } catch {} // the pipe closing is handled below either way
            let message = await Task.detached {
                String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            }.value
            guard self.process === process else { return } // stopped on purpose
            stop()
            state = .failed(message.replacingOccurrences(of: "PurrKeep helper stopped:", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    func stop() {
        process = nil
        try? input?.fileHandleForWriting.close()
        input = nil
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Back Up Here"
        panel.message = "PurrKeep makes its own folder inside the one you choose."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        folder = url.lastPathComponent == "PurrKeep" ? url : url.appending(path: "PurrKeep")
        UserDefaults.standard.set(folder.path, forKey: "folder")
        let old = process
        stop()
        state = .starting
        phoneSeen = false
        Task {
            // The old helper has to let go of its network port first.
            await Task.detached { old?.waitUntilExit() }.value
            start()
        }
    }

    private func handle(_ event: Event) {
        switch event.event {
        case "ready":
            if let link = event.link { state = .running(link: link) }
        case "connected":
            phoneSeen = true
        case "saved":
            phoneSeen = true
            savedCount += 1
            savedBytes += event.size ?? 0
            lastSaved = event.path.map { ($0 as NSString).lastPathComponent }
        default:
            break
        }
    }
}

/// The same colours as the iPhone app.
enum Theme {
    static let fur = Color(red: 0.14, green: 0.17, blue: 0.15)
    static let eyes = Color(red: 0.70, green: 0.92, blue: 0.45)
    static let nose = Color(red: 0.93, green: 0.62, blue: 0.62)
    static let leaf = Color(red: 0.70, green: 0.88, blue: 0.54)
}

struct HelperView: View {
    let helper: Helper
    @State private var showingCode = false

    var body: some View {
        VStack(spacing: 20) {
            switch helper.state {
            case .starting:
                ProgressView().frame(height: 300)
            case .running(let link):
                if helper.phoneSeen && !showingCode { connected } else { pairing(link) }
            case .failed(let why):
                failed(why)
            }
            Divider()
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Backups are saved in").font(.caption).foregroundStyle(.secondary)
                    Text((helper.folder.path as NSString).abbreviatingWithTildeInPath)
                        .lineLimit(1).truncationMode(.middle).help(helper.folder.path)
                }
                Spacer()
                Button("Show") { NSWorkspace.shared.open(helper.folder) }
                Button("Change…") { helper.chooseFolder() }
            }
        }
        .padding(24)
        .frame(width: 420)
    }

    private func pairing(_ link: String) -> some View {
        VStack(spacing: 14) {
            Text("Pair your iPhone").font(.title.bold())
            Text("In PurrKeep, choose **Computer** and scan this code. Your iPhone and this Mac need to be on the same Wi-Fi.")
                .foregroundStyle(.secondary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if let code = Self.qrCode(link) {
                Image(nsImage: code).interpolation(.none).resizable()
                    .frame(width: 250, height: 250).padding(14)
                    .background(.white, in: .rect(cornerRadius: 20))
                    .accessibilityLabel("Pairing QR code")
            }
            Text("Anyone who scans this can add files here, so don't share it.")
                .font(.caption).foregroundStyle(.secondary)
            if helper.phoneSeen { Button("Done") { showingCode = false }.keyboardShortcut(.defaultAction) }
        }
    }

    private var connected: some View {
        VStack(spacing: 12) {
            CatFace().frame(width: 110).padding(24).background(Theme.leaf, in: .circle)
            Text(helper.savedCount == 0 ? "iPhone connected" : "^[\(helper.savedCount) file](inflect: true) saved")
                .font(.title.bold()).monospacedDigit()
            Text(helper.lastSaved.map { "\(helper.savedBytes.formatted(.byteCount(style: .file))), latest \($0)" }
                 ?? "Files will show up here as they arrive.")
                .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            Text("Keep this window open while backing up.").font(.caption).foregroundStyle(.secondary)
            Button("Pair another iPhone") { showingCode = true }
        }
    }

    private func failed(_ why: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill").font(.largeTitle).foregroundStyle(.orange)
            Text("PurrKeep can't receive backups").font(.title2.bold())
            Text(why.isEmpty ? "The helper stopped unexpectedly." : why)
                .foregroundStyle(.secondary).multilineTextAlignment(.center).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Button("Try again") { helper.start() }.keyboardShortcut(.defaultAction)
        }
    }

    private static func qrCode(_ text: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage,
              let image = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return NSImage(cgImage: image, size: output.extent.size)
    }
}
