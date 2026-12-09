import Foundation

/// What is not yet committed or pushed in one working tree.
struct GitStatus: Equatable {
    /// Changed, added, deleted and untracked files.
    var changed: [String] = []
    /// Commits that are not on the upstream branch yet. Nil without an upstream branch.
    var ahead: Int?

    var isClean: Bool { changed.isEmpty && (ahead ?? 0) == 0 }

    /// Reads the output of `git status --porcelain=v1 --branch -z`: the branch line
    /// ("## main...origin/main [ahead 2, behind 1]"), then one entry per file
    /// ("XY path"; a rename has its old path as the next entry).
    static func parse(_ output: String) -> GitStatus {
        var status = GitStatus()
        var entries = output.split(separator: "\0", omittingEmptySubsequences: true).makeIterator()
        while let entry = entries.next() {
            if entry.hasPrefix("## ") {
                let line = entry.dropFirst(3)
                guard line.contains("...") else { continue }   // no upstream branch
                status.ahead = 0
                if let r = line.range(of: "[ahead ") {
                    status.ahead = Int(line[r.upperBound...].prefix { $0.isNumber }) ?? 0
                }
                continue
            }
            guard entry.count > 3 else { continue }
            let code = entry.prefix(2)
            status.changed.append(String(entry.dropFirst(3)))
            if code.contains("R") || code.contains("C") { _ = entries.next() }   // the old path
        }
        return status
    }
}

/// The Git status of the working trees that have tabs. `git status` runs in the background
/// when something may have changed (a command or an agent turn ended, a tab was selected)
/// and every 30 seconds for changes from other apps.
final class GitStatusStore: ObservableObject {
    static let shared = GitStatusStore()

    /// Per working tree root.
    @Published private(set) var statuses: [String: GitStatus] = [:]

    private let queue = DispatchQueue(label: "shellter.git-status", qos: .utility)
    private var running: Set<String> = []
    private var again: Set<String> = []
    private var timer: Timer?
    private var roots: () -> [String] = { [] }

    /// `roots`: the working trees to watch, read on each timer tick.
    func start(roots: @escaping () -> [String]) {
        self.roots = roots
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            self?.refreshAll()
        }
        refreshAll()
    }

    func refreshAll() {
        let roots = Set(roots())
        for root in statuses.keys where !roots.contains(root) { statuses[root] = nil }
        roots.forEach(refresh)
    }

    /// Runs `git status` for `root`, at most once at a time per working tree.
    func refresh(_ root: String) {
        guard !running.contains(root) else { again.insert(root); return }
        running.insert(root)
        queue.async { [weak self] in
            let status = Self.read(root)
            DispatchQueue.main.async {
                guard let self else { return }
                self.running.remove(root)
                if let status, self.statuses[root] != status { self.statuses[root] = status }
                if self.again.remove(root) != nil { self.refresh(root) }
            }
        }
    }

    /// Changes from more than one working tree added up, for a collapsed project.
    func total(_ roots: [String]) -> GitStatus? {
        let all = roots.compactMap { statuses[$0] }
        guard !all.isEmpty else { return nil }
        let ahead = all.compactMap(\.ahead)
        return GitStatus(changed: all.flatMap(\.changed), ahead: ahead.isEmpty ? nil : ahead.reduce(0, +))
    }

    private static let git: String? = {
        ["/opt/homebrew/bin/git", "/usr/local/bin/git", "/usr/bin/git"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }()

    private static func read(_ root: String) -> GitStatus? {
        guard let git else { return nil }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: git)
        p.arguments = ["-C", root, "status", "--porcelain=v1", "--branch", "-z"]
        // Read only: no index.lock, which would get in the way of an agent's git commands.
        var env = ProcessInfo.processInfo.environment
        env["GIT_OPTIONAL_LOCKS"] = "0"
        p.environment = env
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { return nil }
        return GitStatus.parse(String(decoding: data, as: UTF8.self))
    }
}
