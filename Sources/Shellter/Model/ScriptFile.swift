import Foundation

/// A shell script that Shellter runs in a new tab, like Terminal.app runs a `.command` file.
enum ScriptFile {
    static let extensions: Set<String> = ["command", "sh", "tool"]

    static func isScript(_ url: URL) -> Bool { extensions.contains(url.pathExtension.lowercased()) }

    /// A file from the internet (it has a quarantine mark) does not run.
    static func isQuarantined(_ url: URL) -> Bool {
        getxattr(url.path, "com.apple.quarantine", nil, 0, 0, 0) >= 0
    }
}
