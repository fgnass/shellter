import XCTest

final class ScriptFileTests: XCTestCase {
    func testCdTarget() {
        XCTAssertEqual(ScriptFile.cdTarget(in: "#!/bin/zsh\ncd -- '/Users/me/My Project'\nclaude"), "/Users/me/My Project")
        XCTAssertEqual(ScriptFile.cdTarget(in: "cd /tmp/x && make"), "/tmp/x")
        XCTAssertEqual(ScriptFile.cdTarget(in: "cd \"/a b\"; ls"), "/a b")
        XCTAssertEqual(ScriptFile.cdTarget(in: "cd 'it'\\''s'"), "it's")
        XCTAssertEqual(ScriptFile.cdTarget(in: "cd ~/Projects"), ("~/Projects" as NSString).expandingTildeInPath)
        XCTAssertNil(ScriptFile.cdTarget(in: "cd \"$HOME/x\""))
        XCTAssertNil(ScriptFile.cdTarget(in: "cd $(dirname $0)"))
        XCTAssertNil(ScriptFile.cdTarget(in: "echo hi"))
        XCTAssertEqual(ScriptFile.cdTarget(in: "cd -- /a/heddle || exit 1"), "/a/heddle")
        XCTAssertEqual(ScriptFile.cdTarget(in: "cd -- '/a b/c' || exit 1"), "/a b/c")
        XCTAssertEqual(ScriptFile.cdTarget(in: "cd /a|tee"), "/a")
    }

    func testIsScript() {
        XCTAssertTrue(ScriptFile.isScript(URL(filePath: "/x/start.command")))
        XCTAssertTrue(ScriptFile.isScript(URL(filePath: "/x/a.SH")))
        XCTAssertFalse(ScriptFile.isScript(URL(filePath: "/x/a.txt")))
    }
}
