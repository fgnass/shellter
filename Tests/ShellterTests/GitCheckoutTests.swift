import XCTest

final class GitCheckoutTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("GitCheckoutTests-\(UUID().uuidString)").resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private func write(_ text: String, to path: String) throws {
        let url = dir.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    private func path(_ p: String) -> String { dir.appendingPathComponent(p).path }

    func testMainWorktreeOnABranch() throws {
        try write("ref: refs/heads/main\n", to: "repo/.git/HEAD")
        let c = try XCTUnwrap(GitCheckout.read(path("repo")))
        XCTAssertEqual(c.repository, path("repo"))
        XCTAssertEqual(c.branch, "main")
        XCTAssertNil(c.commit)
        XCTAssertTrue(c.isMain)
    }

    func testLinkedWorktreeBelongsToItsRepository() throws {
        try write("ref: refs/heads/main\n", to: "repo/.git/HEAD")
        try write("ref: refs/heads/feature/x\n", to: "repo/.git/worktrees/wt/HEAD")
        try write("../..\n", to: "repo/.git/worktrees/wt/commondir")
        try write("gitdir: \(path("repo/.git/worktrees/wt"))\n", to: "elsewhere/wt/.git")
        let c = try XCTUnwrap(GitCheckout.read(path("elsewhere/wt")))
        XCTAssertEqual(c.repository, path("repo"))
        XCTAssertEqual(c.branch, "feature/x")
        XCTAssertFalse(c.isMain)
    }

    func testDetachedHead() throws {
        try write("3f9c2e1a7b0d\n", to: "repo/.git/HEAD")
        let c = try XCTUnwrap(GitCheckout.read(path("repo")))
        XCTAssertNil(c.branch)
        XCTAssertEqual(c.commit, "3f9c2e1")
    }

    func testSubmoduleIsARepositoryOfItsOwn() throws {
        try write("ref: refs/heads/main\n", to: "super/.git/modules/sub/HEAD")
        try write("gitdir: ../.git/modules/sub\n", to: "super/sub/.git")
        let c = try XCTUnwrap(GitCheckout.read(path("super/sub")))
        XCTAssertEqual(c.repository, path("super/sub"))
        XCTAssertEqual(c.branch, "main")
    }

    func testNoGit() {
        XCTAssertNil(GitCheckout.read(path("nothing")))
    }

    func testDisplayName() {
        XCTAssertEqual(GitCheckout.displayName(of: "/p/juice-shop.git"), "juice-shop")
        XCTAssertEqual(GitCheckout.displayName(of: "/p/juice-shop"), "juice-shop")
        XCTAssertEqual(GitCheckout.displayName(of: "/p/.git"), ".git")
    }

    func testLabelsUseTheBranchOnlyWhenItIsUnique() {
        let main = GitCheckout(worktree: "/p/shop", repository: "/p/shop", branch: "main")
        let a = GitCheckout(worktree: "/p/shop-a", repository: "/p/shop", branch: "fix")
        let b = GitCheckout(worktree: "/p/shop-b", repository: "/p/shop", branch: "fix")
        let d = GitCheckout(worktree: "/p/shop-d", repository: "/p/shop", commit: "3f9c2e1")
        let labels = WorktreeLabel.labels(for: [main, a, b, d])
        XCTAssertEqual(labels.map(\.kind), [.branch, .folder, .folder, .folder])
        XCTAssertEqual(labels.map(\.text), ["main", "shop-a", "shop-b", "shop-d"])
        XCTAssertEqual(labels[3].commit, "3f9c2e1")
        XCTAssertNil(labels[1].commit)
    }
}
