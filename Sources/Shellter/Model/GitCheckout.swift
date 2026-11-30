import Foundation

/// What Git says about a working tree: the repository it belongs to and what is checked out.
/// Read from the files in `.git`, without starting `git`, so it is cheap enough to poll.
struct GitCheckout: Equatable {
    /// The working tree (the folder with `.git`).
    var worktree: String
    /// The repository: the folder of its main working tree, or the bare repository.
    /// All linked worktrees (`git worktree add`) of a repository share it.
    var repository: String
    /// The checked-out branch, nil when HEAD is detached.
    var branch: String?
    /// The short commit hash when HEAD is detached.
    var commit: String?

    /// True for the main working tree, false for a linked worktree.
    var isMain: Bool { worktree == repository }

    /// Reads the checkout of the working tree `root`. Nil when `root` has no `.git`.
    static func read(_ root: String) -> GitCheckout? {
        let fm = FileManager.default
        let dotGit = root + "/.git"
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: dotGit, isDirectory: &isDir) else { return nil }

        var gitDir = dotGit
        var repository = root
        if !isDir.boolValue {
            // A linked worktree or a submodule: `.git` is a file with "gitdir: <path>".
            guard let text = try? String(contentsOfFile: dotGit, encoding: .utf8),
                  let line = text.split(separator: "\n").first(where: { $0.hasPrefix("gitdir:") })
            else { return nil }
            gitDir = absolute(line.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespaces), in: root)
            // Only a linked worktree has `commondir`: it points to the repository's Git folder.
            // A submodule has none and is a repository of its own.
            if let common = try? String(contentsOfFile: gitDir + "/commondir", encoding: .utf8) {
                let commonDir = absolute(common.trimmingCharacters(in: .whitespacesAndNewlines), in: gitDir)
                let url = URL(fileURLWithPath: commonDir)
                repository = url.lastPathComponent == ".git" ? url.deletingLastPathComponent().path : url.path
            }
        }

        var checkout = GitCheckout(worktree: root, repository: repository)
        let head = (try? String(contentsOfFile: gitDir + "/HEAD", encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if head.hasPrefix("ref:") {
            let ref = head.dropFirst("ref:".count).trimmingCharacters(in: .whitespaces)
            checkout.branch = ref.hasPrefix("refs/heads/") ? String(ref.dropFirst("refs/heads/".count)) : ref
        } else if !head.isEmpty {
            checkout.commit = String(head.prefix(7))
        }
        return checkout
    }

    private static func absolute(_ path: String, in dir: String) -> String {
        let url = path.hasPrefix("/") ? URL(fileURLWithPath: path)
            : URL(fileURLWithPath: dir).appendingPathComponent(path)
        return url.standardizedFileURL.path
    }

    /// The name of a repository folder for display: "sample-app.git" becomes "sample-app".
    static func displayName(of repository: String) -> String {
        let name = (repository as NSString).lastPathComponent
        return name.hasSuffix(".git") && name.count > 4 ? String(name.dropLast(4)) : name
    }
}

/// How the sidebar names a working tree: by its branch, or by its folder when the branch
/// does not tell it apart (detached HEAD, or another worktree has the same branch).
/// The symbol shows which of the two the name is.
struct WorktreeLabel: Equatable {
    enum Kind { case branch, folder }
    var kind: Kind
    var text: String
    /// The short commit of a detached HEAD.
    var commit: String?
    /// The full path and what is checked out, for the tooltip.
    var help: String

    /// Labels for the working trees of one repository, in the same order.
    static func labels(for checkouts: [GitCheckout]) -> [WorktreeLabel] {
        var count: [String: Int] = [:]
        for c in checkouts { if let b = c.branch { count[b, default: 0] += 1 } }
        return checkouts.map { c in
            let help = c.worktree + "\n" + (c.branch.map { "Branch: \($0)" }
                ?? c.commit.map { "Detached HEAD at \($0)" } ?? "")
            if let b = c.branch, count[b] == 1 {
                return WorktreeLabel(kind: .branch, text: b, help: help)
            }
            return WorktreeLabel(kind: .folder, text: (c.worktree as NSString).lastPathComponent,
                                 commit: c.commit, help: help)
        }
    }
}
