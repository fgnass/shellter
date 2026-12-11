import AppKit

/// Checks GitHub for a new release of Shellter and installs it.
///
/// The check asks the GitHub API for the latest release, at most once a day (Settings →
/// Window → Updates turns it off). The update runs the install.sh from the app bundle:
/// it downloads and checks the new app, quits Shellter (SIGTERM, the tabs are saved),
/// replaces the app and opens it. The shells keep running in their zmx sessions.
final class Updater: ObservableObject {
    static let shared = Updater()

    struct Release: Equatable {
        let version: ReleaseVersion
        let zip: URL
        let page: URL
    }

    /// A release that is newer than this app, with a Shellter.zip.
    @Published private(set) var available: Release?
    /// The install script runs.
    @Published private(set) var installing = false
    @Published var automatic: Bool {
        didSet {
            UserDefaults.standard.set(automatic, forKey: Self.automaticKey)
            if automatic { checkIfDue() }
        }
    }

    private static let automaticKey = "UpdateCheckAutomatic"
    private static let lastCheckKey = "UpdateLastCheck"
    private static let interval: TimeInterval = 24 * 60 * 60
    private static let api = URL(string: "https://api.github.com/repos/fgnass/shellter/releases/latest")!
    private var timer: Timer?

    private init() {
        automatic = UserDefaults.standard.object(forKey: Self.automaticKey) as? Bool ?? true
    }

    /// The version of this app. `-ShellterVersion 0.1.0` pretends an older one (for tests).
    var current: ReleaseVersion? {
        let text = UserDefaults.standard.string(forKey: "ShellterVersion")
            ?? Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        return text.flatMap(ReleaseVersion.init)
    }

    /// A build from scripts/build.sh. It is not installed and not updated: only a manual
    /// check (menu) asks GitHub, so its version does not show an update all the time.
    static var isDevelopmentBuild: Bool { Bundle.main.bundleURL.path.contains("/DerivedData/") }

    func start() {
        // Not right at launch: the tabs come first.
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in self?.checkIfDue() }
        timer = Timer.scheduledTimer(withTimeInterval: 60 * 60, repeats: true) { [weak self] _ in
            self?.checkIfDue()
        }
    }

    private func checkIfDue() {
        guard automatic, !Self.isDevelopmentBuild else { return }
        let last = UserDefaults.standard.object(forKey: Self.lastCheckKey) as? Date ?? .distantPast
        if Date().timeIntervalSince(last) >= Self.interval { check(interactive: false) }
    }

    /// `interactive`: the user asked (menu). Then a result or an error shows in an alert.
    func check(interactive: Bool) {
        var request = URLRequest(url: Self.api)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 20
        URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let release = status == 200 ? data.flatMap(Self.parse) : nil
            DispatchQueue.main.async {
                guard let self else { return }
                guard error == nil, status == 200 else {
                    if interactive {
                        self.alert("Could not check for updates.",
                                   error?.localizedDescription ?? "GitHub answered with status \(status).")
                    }
                    return
                }
                UserDefaults.standard.set(Date(), forKey: Self.lastCheckKey)
                if let release, let current = self.current, release.version > current {
                    self.available = release
                    if interactive { self.offer(release) }
                } else {
                    self.available = nil
                    if interactive {
                        self.alert("Shellter is up to date.",
                                   "Version \(self.current?.description ?? "?") is the latest release.")
                    }
                }
            }
        }.resume()
    }

    /// The latest release from the GitHub API, if it has a Shellter.zip.
    static func parse(_ data: Data) -> Release? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = json["tag_name"] as? String, let version = ReleaseVersion(tag),
              let page = (json["html_url"] as? String).flatMap(URL.init(string:)),
              let assets = json["assets"] as? [[String: Any]],
              let zip = assets.first(where: { $0["name"] as? String == "Shellter.zip" })?["browser_download_url"]
                  as? String,
              let zipURL = URL(string: zip) else { return nil }
        return Release(version: version, zip: zipURL, page: page)
    }

    /// Asks the user, then installs the release.
    func offer(_ release: Release) {
        let a = NSAlert()
        a.messageText = "Shellter \(release.version) is available."
        a.informativeText = "You have version \(current?.description ?? "?"). Shellter quits, "
            + "installs the update and opens again. The programs in your tabs keep running."
        a.addButton(withTitle: "Install and Relaunch")
        a.addButton(withTitle: "Later")
        a.addButton(withTitle: "Release Notes")
        switch a.runModal() {
        case .alertFirstButtonReturn: install(release)
        case .alertThirdButtonReturn: NSWorkspace.shared.open(release.page)
        default: break
        }
    }

    private func install(_ release: Release) {
        let app = Bundle.main.bundleURL
        guard !Self.isDevelopmentBuild else {
            alert("This is a development build.", "Updates are installed only into an installed Shellter.")
            return
        }
        guard FileManager.default.isWritableFile(atPath: app.deletingLastPathComponent().path) else {
            alert("Shellter cannot replace itself.",
                  "The folder \(app.deletingLastPathComponent().path) is not writable. "
                  + "Install the update with the install command from the website.")
            return
        }
        guard let script = Bundle.main.url(forResource: "install", withExtension: "sh") else {
            alert("The update failed.", "The install script is missing in the app.")
            return
        }
        // Output to a file, not a pipe: the script must keep running when Shellter quits.
        let log = FileManager.default.temporaryDirectory.appendingPathComponent("shellter-update.log")
        FileManager.default.createFile(atPath: log.path, contents: nil)
        guard let out = try? FileHandle(forWritingTo: log) else { return }

        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = [script.path]
        var env = ProcessInfo.processInfo.environment
        env["SHELLTER_URL"] = release.zip.absoluteString
        env["SHELLTER_APP"] = app.path
        env["SHELLTER_QUIT_PID"] = String(getpid())
        p.environment = env
        p.standardOutput = out
        p.standardError = out
        p.standardInput = FileHandle.nullDevice
        p.terminationHandler = { [weak self] proc in
            // On success Shellter has quit before this. Still here: the update failed.
            DispatchQueue.main.async {
                self?.installing = false
                guard proc.terminationStatus != 0 else { return }
                let text = (try? String(contentsOf: log, encoding: .utf8)) ?? ""
                let lines = text.split(separator: "\n").suffix(4).joined(separator: "\n")
                self?.alert("The update failed.", lines.isEmpty ? "See \(log.path)." : lines)
            }
        }
        do {
            try p.run()
            installing = true
        } catch {
            alert("The update failed.", error.localizedDescription)
        }
    }

    private func alert(_ title: String, _ text: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.runModal()
    }
}
