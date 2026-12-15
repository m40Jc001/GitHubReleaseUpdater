import AppKit
import GitHubReleaseUpdater
import UserNotifications

/// Ready-made update flow for menu bar and regular apps.
///
/// - Checks once a day (`checkInterval`) in the background without stealing focus: a newer release only puts a dot on the
///   status item, changes the menu item to "Update to x…", and posts one notification per version.
/// - The confirmation dialog appears only after the user clicks that menu item or the notification.
/// - Shows download progress in the menu, installs, relaunches, and says "Updated to x" afterwards.
///
/// ```swift
/// let updates = UpdateController(configuration: .init(repository: "you/YourApp"))
/// updates.statusItem = statusItem          // optional: dot badge on your menu bar icon
/// updates.makeMenuItems().forEach(menu.addItem)
/// updates.start()
/// ```
@MainActor
public final class UpdateController: NSObject {
    public enum State: Equatable {
        case idle
        case checking
        case available(AvailableUpdate)
        case confirming(AvailableUpdate)
        case downloading(Double)
        case installing
    }

    public let updater: GitHubUpdater
    public let strings: UpdaterStrings
    public let relaunchStrategy: RelaunchStrategy
    public let checkInterval: TimeInterval

    /// Gets a dot badge while an update is waiting.
    public weak var statusItem: NSStatusItem? {
        didSet { badge.removeFromSuperview(); refresh() }
    }
    /// Icon for the dialogs. Defaults to the app icon.
    public var alertIcon: NSImage?
    /// Receives diagnostic messages. Defaults to `NSLog`.
    public var log: (String) -> Void = { NSLog("[GitHubReleaseUpdater] %@", $0) }
    /// Called after the app relaunched into a new version.
    public var onUpdated: ((SemanticVersion) -> Void)?
    public var onStateChange: ((State) -> Void)?

    public private(set) var state: State = .idle {
        didSet { refresh(); onStateChange?(state) }
    }

    public var automaticallyChecksForUpdates: Bool {
        get { defaults.object(forKey: Keys.automatic) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Keys.automatic); refresh() }
    }

    private let defaults: UserDefaults
    private let notifications = UpdateNotifications()
    private var timer: Timer?
    private let badge = BadgeDot()
    private var menuItemSets: [MenuItemSet] = []

    private struct MenuItemSet {
        weak var version: NSMenuItem?
        weak var check: NSMenuItem?
        weak var automatic: NSMenuItem?
    }

    private enum Keys {
        static let automatic = "GitHubReleaseUpdater.automaticallyChecks"
        static let lastCheck = "GitHubReleaseUpdater.lastCheck"
        static let notifiedVersion = "GitHubReleaseUpdater.notifiedVersion"
        static let pendingVersion = "GitHubReleaseUpdater.pendingVersion"
    }

    public init(configuration: UpdaterConfiguration,
                strings: UpdaterStrings = .automatic,
                relaunch: RelaunchStrategy = .reopenApp,
                checkInterval: TimeInterval = 24 * 3600,
                defaults: UserDefaults = .standard) {
        self.updater = GitHubUpdater(configuration: configuration, defaults: defaults)
        self.strings = strings
        self.relaunchStrategy = relaunch
        self.checkInterval = checkInterval
        self.defaults = defaults
        super.init()
        let owner = WeakController(self)
        notifications.log = { message in Task { @MainActor in owner.value?.log(message) } }
        notifications.onOpenUpdate = { Task { @MainActor in owner.value?.checkForUpdates() } }
        refresh()
    }

    /// Version line, "Check for Updates…", and the automatic-check toggle. Each call returns new items,
    /// so they can go into more than one menu.
    public func makeMenuItems() -> [NSMenuItem] {
        let version = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        version.isEnabled = false
        let check = NSMenuItem(title: "", action: #selector(checkForUpdates), keyEquivalent: "")
        let automatic = NSMenuItem(title: "", action: #selector(toggleAutomaticChecks), keyEquivalent: "")
        check.target = self
        automatic.target = self
        menuItemSets.removeAll { $0.check == nil }
        menuItemSets.append(MenuItemSet(version: version, check: check, automatic: automatic))
        refresh()
        return [version, check, automatic]
    }

    /// - Parameter handleNotificationClicks: Pass false if your app already has a
    ///   `UNUserNotificationCenterDelegate`; forward responses to `handleNotificationResponse(_:)` instead.
    public func start(handleNotificationClicks: Bool = true) {
        if handleNotificationClicks { notifications.becomeDelegate() }
        announceFinishedUpdate()
        for url in updater.removeLeftoverWorkDirectories() { log("removed leftover \(url.lastPathComponent)") }
        timer?.invalidate()
        let t = Timer(timeInterval: 3600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkAutomaticallyIfDue() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in self?.checkAutomaticallyIfDue() }
    }

    /// Returns true when the notification belonged to the updater.
    @discardableResult
    public func handleNotificationResponse(_ response: UNNotificationResponse) -> Bool {
        notifications.handle(response)
    }

    /// The action behind the menu item: opens a waiting update, or checks now and reports the result.
    @objc public func checkForUpdates() {
        if case .available(let update) = state {
            Task { await confirmAndInstall(update, fromBackgroundCheck: true) }
        } else {
            check(userInitiated: true)
        }
    }

    @objc private func toggleAutomaticChecks() {
        automaticallyChecksForUpdates.toggle()
        if automaticallyChecksForUpdates { checkAutomaticallyIfDue() }
    }

    private func checkAutomaticallyIfDue() {
        guard automaticallyChecksForUpdates, state == .idle else { return }
        if let last = defaults.object(forKey: Keys.lastCheck) as? Date, Date().timeIntervalSince(last) < checkInterval { return }
        check(userInitiated: false)
    }

    private func check(userInitiated: Bool) {
        switch state {
        case .idle, .available: break
        case .checking, .confirming, .downloading, .installing: return
        }
        state = .checking
        Task {
            let update: AvailableUpdate?
            do {
                update = try await updater.checkForUpdate()
            } catch {
                state = .idle
                log("check failed: \(error.localizedDescription)")
                if userInitiated { showAlert(strings.checkFailedTitle, error.localizedDescription) }
                return
            }
            defaults.set(Date(), forKey: Keys.lastCheck)
            guard let update else {
                state = .idle
                if userInitiated { showAlert(strings.upToDateTitle, strings.upToDateMessage(currentVersionText)) }
                return
            }
            log("update available: \(update.tag)")
            if userInitiated {
                state = .idle
                await confirmAndInstall(update, fromBackgroundCheck: false)
            } else {
                state = .available(update)
                notifyOnce(about: update)
            }
        }
    }

    private func notifyOnce(about update: AvailableUpdate) {
        let version = update.version.description
        guard defaults.string(forKey: Keys.notifiedVersion) != version else { return }
        notifications.postIfAuthorized(id: UpdateNotifications.availableID,
                                       title: strings.updateAvailableTitle(appName, version),
                                       body: strings.availableNotificationBody(version)) {
            Task { @MainActor in self.defaults.set(version, forKey: Keys.notifiedVersion) }
        }
    }

    private func confirmAndInstall(_ update: AvailableUpdate, fromBackgroundCheck: Bool) async {
        notifications.remove(UpdateNotifications.availableID)
        state = .confirming(update)
        guard askToUpdate(update, offerDontRemind: fromBackgroundCheck) else {
            state = .idle
            return
        }
        notifications.requestPermission()
        state = .downloading(0)
        do {
            try await updater.install(update) { [weak self] fraction in
                Task { @MainActor in self?.showProgress(fraction) }
            }
        } catch {
            state = .idle
            log("update failed: \(error.localizedDescription)")
            showAlert(strings.updateFailedTitle, "\(error.localizedDescription)\n\n\(strings.updateFailedFooter)")
            return
        }
        state = .installing
        defaults.set(update.version.description, forKey: Keys.pendingVersion)
        log("installed \(update.tag), relaunching")
        do {
            try updater.relaunch(relaunchStrategy)
        } catch {
            state = .idle
            defaults.removeObject(forKey: Keys.pendingVersion)
            log("installed \(update.tag) but relaunch failed: \(error.localizedDescription)")
            showAlert(strings.restartNeededTitle, strings.restartNeededMessage(update.version.description))
            return
        }
        guard relaunchStrategy == .reopenApp else { return }
        NSApp.terminate(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in self?.terminationWasCancelled(update) }
    }

    private func terminationWasCancelled(_ update: AvailableUpdate) {
        guard state == .installing else { return }
        state = .idle
        log("still running 10 s after asking to quit; the new version starts on the next launch")
        showAlert(strings.restartNeededTitle, strings.restartNeededMessage(update.version.description))
    }

    private func showProgress(_ fraction: Double) {
        guard case .downloading(let shown) = state else { return }
        if fraction >= 1 {
            state = .installing
        } else if Int(fraction * 100) != Int(shown * 100) {
            state = .downloading(fraction)
        }
    }

    private func askToUpdate(_ update: AvailableUpdate, offerDontRemind: Bool) -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.icon = alertIcon ?? NSApp.applicationIconImage
        alert.messageText = strings.updateAvailableTitle(appName, update.version.description)
        let size = ByteCountFormatter.string(fromByteCount: Int64(update.size), countStyle: .file)
        alert.informativeText = strings.updateAvailableMessage(currentVersionText, size)
        alert.addButton(withTitle: strings.updateButton)
        alert.addButton(withTitle: strings.laterButton)
        if offerDontRemind {
            alert.showsSuppressionButton = true
            alert.suppressionButton?.title = strings.dontRemindButton
        }
        let accepted = alert.runModal() == .alertFirstButtonReturn
        if alert.suppressionButton?.state == .on { automaticallyChecksForUpdates = false }
        return accepted
    }

    private func announceFinishedUpdate() {
        guard let pending = defaults.string(forKey: Keys.pendingVersion) else { return }
        defaults.removeObject(forKey: Keys.pendingVersion)
        guard let target = SemanticVersion(pending), let installed = try? updater.installedVersion(),
              installed == target else {
            log("expected to be running \(pending) after the update, found \(currentVersionText)")
            return
        }
        log("updated to \(pending)")
        notifications.postIfAuthorized(id: UpdateNotifications.updatedID,
                                       title: strings.updatedNotificationTitle(appName, pending),
                                       body: strings.updatedNotificationBody)
        onUpdated?(target)
    }

    private func showAlert(_ title: String, _ text: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.icon = alertIcon ?? NSApp.applicationIconImage
        alert.messageText = title
        alert.informativeText = text
        alert.addButton(withTitle: strings.okButton)
        alert.runModal()
    }

    private func refresh() {
        let checkTitle: String
        switch state {
        case .idle: checkTitle = strings.checkForUpdates
        case .checking: checkTitle = strings.checking
        case .available(let update), .confirming(let update): checkTitle = strings.updateTo(update.version.description)
        case .downloading(let fraction): checkTitle = strings.downloading(Int(fraction * 100))
        case .installing: checkTitle = strings.installing
        }
        let checkEnabled: Bool
        switch state {
        case .idle, .available: checkEnabled = true
        case .checking, .confirming, .downloading, .installing: checkEnabled = false
        }
        for set in menuItemSets {
            set.version?.title = strings.versionLine(currentVersionText)
            set.automatic?.title = strings.automaticallyCheck
            set.automatic?.state = automaticallyChecksForUpdates ? .on : .off
            set.check?.title = checkTitle
            set.check?.isEnabled = checkEnabled
        }
        updateBadge()
    }

    private func updateBadge() {
        guard let button = statusItem?.button else { return }
        if badge.superview !== button {
            badge.removeFromSuperview()
            button.addSubview(badge)
        }
        let d = min(button.bounds.height * 0.32, 7)
        badge.frame = NSRect(x: button.bounds.maxX - d - 2, y: button.isFlipped ? 2 : button.bounds.maxY - d - 2, width: d, height: d)
        badge.autoresizingMask = button.isFlipped ? [.minXMargin, .maxYMargin] : [.minXMargin, .minYMargin]
        if case .available = state { badge.isHidden = false } else { badge.isHidden = true }
    }

    private var appName: String {
        let info = Bundle.main.infoDictionary
        return info?["CFBundleDisplayName"] as? String ?? info?["CFBundleName"] as? String
            ?? updater.appURL.deletingPathExtension().lastPathComponent
    }

    private var currentVersionText: String {
        (try? updater.installedVersion().description) ?? "?"
    }

}

private final class WeakController: @unchecked Sendable {
    weak var value: UpdateController?
    init(_ value: UpdateController) { self.value = value }
}

private final class BadgeDot: NSView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor.systemRed.setFill()
        NSBezierPath(ovalIn: bounds).fill()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
