@testable import Shellter
import Darwin
import XCTest

final class TypeTextTests: XCTestCase {
    func testEscapesBackslashesAndControlCharacters() {
        XCTAssertEqual(ShellReady.escapeForTextAction(#"echo "a\b" 'Grüße'"# + "\n"),
                       #"echo "a\\b" 'Grüße'\x0a"#)
        XCTAssertEqual(ShellReady.escapeForTextAction("\t\u{7f}"), #"\x09\x7f"#)
    }

    func testReadsLineFollowsCanonicalMode() throws {
        var master: Int32 = 0, slave: Int32 = 0
        var name = [CChar](repeating: 0, count: 128)
        guard openpty(&master, &slave, &name, nil, nil) == 0 else { throw XCTSkip("no pty") }
        defer { close(master); close(slave) }
        let path = String(cString: name)
        XCTAssertFalse(ShellReady.readsLine(path))
        var t = termios()
        tcgetattr(slave, &t)
        t.c_lflag &= ~tcflag_t(ICANON | ECHO)
        tcsetattr(slave, TCSANOW, &t)
        XCTAssertTrue(ShellReady.readsLine(path))
    }
}
