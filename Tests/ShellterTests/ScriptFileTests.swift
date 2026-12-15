import XCTest

final class ScriptFileTests: XCTestCase {
    func testIsScript() {
        XCTAssertTrue(ScriptFile.isScript(URL(filePath: "/x/start.command")))
        XCTAssertTrue(ScriptFile.isScript(URL(filePath: "/x/a.SH")))
        XCTAssertFalse(ScriptFile.isScript(URL(filePath: "/x/a.txt")))
    }
}
