import AppKit
import GitHubReleaseUpdater
import GitHubReleaseUpdaterUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var updates: UpdateController!

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "arrow.down.circle", accessibilityDescription: "MenuBarDemo")

        let repository = ProcessInfo.processInfo.environment["DEMO_REPOSITORY"] ?? "m40Jc001/GitHubReleaseUpdater"
        updates = UpdateController(configuration: UpdaterConfiguration(repository: repository, assetName: "MenuBarDemo.zip", tagPrefix: "demo-v"))
        updates.statusItem = statusItem

        let menu = NSMenu()
        updates.makeMenuItems().forEach(menu.addItem)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem.menu = menu

        updates.start()
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
