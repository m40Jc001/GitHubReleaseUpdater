import GitHubReleaseUpdater
import GitHubReleaseUpdaterUI
import SwiftUI

@MainActor
final class UpdateModel: ObservableObject {
    let controller: UpdateController
    @Published private(set) var state: UpdateController.State

    init(controller: UpdateController) {
        self.controller = controller
        state = controller.state
        controller.onStateChange = { [weak self] in self?.state = $0 }
    }

    var currentVersion: String {
        (try? controller.updater.installedVersion().description) ?? "?"
    }

    var canCheck: Bool {
        switch state {
        case .idle, .available: return true
        case .checking, .confirming, .downloading, .installing: return false
        }
    }

    var automaticallyChecks: Bool {
        get { controller.automaticallyChecksForUpdates }
        set {
            objectWillChange.send()
            controller.automaticallyChecksForUpdates = newValue
        }
    }

    func checkForUpdates() {
        controller.checkForUpdates()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let updates: UpdateModel = {
        let repository = ProcessInfo.processInfo.environment["DEMO_REPOSITORY"] ?? "m40Jc001/GitHubReleaseUpdater"
        let configuration = UpdaterConfiguration(repository: repository, assetName: "SwiftUIDemo.zip", tagPrefix: "swiftui-demo-v")
        return UpdateModel(controller: UpdateController(configuration: configuration))
    }()

    func applicationDidFinishLaunching(_ notification: Notification) {
        updates.controller.start()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct SwiftUIDemoApp: App {
    @NSApplicationDelegateAdaptor private var appDelegate: AppDelegate

    var body: some Scene {
        WindowGroup {
            ContentView(updates: appDelegate.updates)
        }
        .commands {
            CommandGroup(after: .appInfo) {
                CheckForUpdatesButton(updates: appDelegate.updates)
            }
        }
    }
}

struct CheckForUpdatesButton: View {
    @ObservedObject var updates: UpdateModel

    var body: some View {
        Button("Check for Updates…", action: updates.checkForUpdates)
            .disabled(!updates.canCheck)
    }
}

struct ContentView: View {
    @ObservedObject var updates: UpdateModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("SwiftUIDemo \(updates.currentVersion)").font(.title2)
            Text(statusText).foregroundColor(.secondary)
            if case .downloading(let fraction) = updates.state {
                ProgressView(value: fraction)
            }
            Toggle("Automatically check for updates", isOn: $updates.automaticallyChecks)
            CheckForUpdatesButton(updates: updates)
        }
        .padding(24)
        .frame(minWidth: 360, alignment: .leading)
    }

    private var statusText: String {
        switch updates.state {
        case .idle: return "No update waiting."
        case .checking: return "Checking…"
        case .available(let update): return "Version \(update.version) is available."
        case .confirming(let update): return "Waiting for confirmation to install \(update.version)…"
        case .downloading(let fraction): return "Downloading… \(Int(fraction * 100))%"
        case .installing: return "Installing…"
        }
    }
}
