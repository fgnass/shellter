import XCTest

final class GitStatusTests: XCTestCase {
    func testChangedFilesAndAhead() {
        let out = "## main...origin/main [ahead 2, behind 1]\0 M src/app.swift\0?? notes/todo.md\0A  lib/new.swift\0"
        let s = GitStatus.parse(out)
        XCTAssertEqual(s.changed, ["src/app.swift", "notes/todo.md", "lib/new.swift"])
        XCTAssertEqual(s.ahead, 2)
        XCTAssertFalse(s.isClean)
    }

    func testRenameCountsOnce() {
        let s = GitStatus.parse("## feature...origin/feature\0R  docs/new name.md\0docs/old.md\0")
        XCTAssertEqual(s.changed, ["docs/new name.md"])
        XCTAssertEqual(s.ahead, 0)
    }

    func testCleanAndNoUpstream() {
        XCTAssertTrue(GitStatus.parse("## main...origin/main\0").isClean)
        let local = GitStatus.parse("## spike\0")
        XCTAssertNil(local.ahead)
        XCTAssertTrue(local.isClean)
    }
}
