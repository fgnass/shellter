import AppKit

/// Full Disk Access for Shellter.
///
/// macOS treats Shellter as the responsible app of all programs in its tabs. When one of
/// them reads the data of another app (`~/Library/Containers`, `~/Library/Group Containers`),
/// macOS asks "Shellter would like to access data from other apps". It does not keep the
/// answer, so the question comes again and again. With Full Disk Access it does not come.
final class DiskAccess: ObservableObject {
    static let shared = DiskAccess()

    @Published private(set) var granted = DiskAccess.check()
    /// The user does not want the button in the sidebar.
    @Published var dismissed: Bool {
        didSet { UserDefaults.standard.set(dismissed, forKey: Self.dismissedKey) }
    }

    private static let dismissedKey = "DiskAccessHintDismissed"
    private static let settingsURL =
        URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!

    private init() {
        dismissed = UserDefaults.standard.bool(forKey: Self.dismissedKey)
        // The user gives the access in System Settings and then comes back to Shellter.
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            self?.refresh()
        }
    }

    func refresh() {
        let now = Self.check()
        if now != granted { granted = now }
    }

    /// The TCC database can only be read with Full Disk Access. Reading it does not show
    /// a prompt (a file of another app would show the prompt this class is about).
    private static func check() -> Bool {
        let db = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/com.apple.TCC/TCC.db").path
        let fd = open(db, O_RDONLY)
        guard fd >= 0 else { return false }
        close(fd)
        return true
    }

    /// Opens Full Disk Access in System Settings and shows Shellter in the Finder,
    /// so the user can drag it into the list.
    func openSettings() {
        NSWorkspace.shared.open(Self.settingsURL)
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
    }

    /// Explains the access and offers to open System Settings.
    func offer() {
        let a = NSAlert()
        a.messageText = "Give Shellter Full Disk Access"
        a.informativeText = "When a program in a tab reads the data of another app, macOS asks "
            + "if Shellter may access data from other apps. macOS does not keep your answer, "
            + "so it asks again and again.\n\nWith Full Disk Access, macOS does not ask. In "
            + "System Settings, drag Shellter from the Finder into the list, or click + and "
            + "select Shellter. Then quit and open Shellter again."
        a.addButton(withTitle: "Open System Settings")
        a.addButton(withTitle: "Later")
        a.addButton(withTitle: "Don’t Show Again")
        switch a.runModal() {
        case .alertFirstButtonReturn: openSettings()
        case .alertThirdButtonReturn: dismissed = true
        default: break
        }
    }
}
