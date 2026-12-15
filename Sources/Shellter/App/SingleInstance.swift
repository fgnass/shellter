import AppKit

/// Only one Shellter runs. A second start hands its launch arguments (`-ShellterCwd`, `-ShellterRun`) and
/// the files it was asked to open to the running instance, and quits before it touches tabs or zmx
/// sessions. So `open -n -a Shellter --args -ShellterRun "cd ~/x && make"` opens a tab in the running
/// Shellter, and `open -a Shellter <file>` works whichever copy of the app Launch Services picks.
enum SingleInstance {
    static let notification = Notification.Name("com.fgnass.shellter.open")

    struct Request {
        var cwd: String?
        var run: String?
        var files: [String] = []
    }

    /// Another running Shellter (any copy with the same bundle ID).
    static func other() -> NSRunningApplication? {
        guard let id = Bundle.main.bundleIdentifier else { return nil }
        let me = ProcessInfo.processInfo.processIdentifier
        return NSRunningApplication.runningApplications(withBundleIdentifier: id)
            .first { $0.processIdentifier != me && !$0.isTerminated }
    }

    /// The launch arguments of this process.
    static var launchRequest: Request {
        let d = UserDefaults.standard
        return Request(cwd: d.string(forKey: "ShellterCwd"), run: d.string(forKey: "ShellterRun"))
    }

    static func send(_ r: Request) {
        var info: [String: Any] = ["files": r.files]
        if let cwd = r.cwd { info["cwd"] = cwd }
        if let run = r.run { info["run"] = run }
        DistributedNotificationCenter.default().postNotificationName(notification, object: nil, userInfo: info,
                                                                    deliverImmediately: true)
    }

    /// Calls `handle` on the main queue for each request of a second start.
    static func receive(_ handle: @escaping (Request) -> Void) -> NSObjectProtocol {
        DistributedNotificationCenter.default().addObserver(forName: notification, object: nil, queue: .main) { n in
            let info = n.userInfo ?? [:]
            handle(Request(cwd: info["cwd"] as? String, run: info["run"] as? String,
                           files: info["files"] as? [String] ?? []))
        }
    }
}
