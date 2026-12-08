import Foundation

public enum RelaunchStrategy: Sendable, Equatable {
    /// A helper waits for this process to exit, then opens the app again. Quit the app right after.
    case reopenApp
    /// For apps kept alive by a LaunchAgent: `launchctl kickstart -k` restarts the job with the new binary.
    case launchAgent(label: String)
}

enum Relauncher {
    static func relaunch(appURL: URL, strategy: RelaunchStrategy) throws {
        switch strategy {
        case .reopenApp:
            let helper = Process()
            helper.executableURL = URL(fileURLWithPath: "/bin/sh")
            helper.arguments = waitThenOpenArguments(pid: ProcessInfo.processInfo.processIdentifier, appPath: appURL.path)
            try helper.run()
        case .launchAgent(let label):
            try Shell.run("/bin/launchctl", ["kickstart", "-k", "gui/\(getuid())/\(label)"])
        }
    }

    /// The pid and path are passed as positional parameters, never spliced into the script text.
    static func waitThenOpenArguments(pid: Int32, appPath: String) -> [String] {
        ["-c", "while /bin/kill -0 \"$1\" 2>/dev/null; do /bin/sleep 0.2; done; /usr/bin/open \"$2\"",
         "relaunch", String(pid), appPath]
    }
}
