import XCTest

final class LinkedWindowsTests: XCTestCase {
    func testAppBundle() {
        XCTAssertEqual(ProcessInspector.appBundle(of: "/Applications/Habitab.app/Contents/MacOS/Habitab"),
                       "/Applications/Habitab.app")
        XCTAssertEqual(ProcessInspector.appBundle(
            of: "/Applications/X.app/Contents/Frameworks/X Helper.app/Contents/MacOS/X Helper"), "/Applications/X.app")
        XCTAssertNil(ProcessInspector.appBundle(of: "/opt/homebrew/bin/node"))
    }

    func testToolInsideAppBundleIsNoApp() {
        XCTAssertNil(ProcessInspector.appBundle(of: "/Applications/Builder.app/Contents/Developer/usr/bin/vcs"))
        XCTAssertEqual(ProcessInspector.appBundle(
            of: "/Applications/Builder.app/Contents/Developer/Lang.framework/Resources/Lang.app/Contents/MacOS/Lang"),
            "/Applications/Builder.app/Contents/Developer/Lang.framework/Resources/Lang.app")
        XCTAssertEqual(ProcessInspector.appBundle(
            of: "/Applications/Y.app/Contents/Frameworks/Y.framework/Versions/A/Helpers/Y Helper.app/Contents/MacOS/Y Helper"),
            "/Applications/Y.app")
    }

    func testDeepestFolderWins() {
        let root = UUID(), sub = UUID()
        let w = LinkedWindows.DocumentWindow(pid: 1, appName: "Deck", path: "/p/slides/a.pptx")
        let found = LinkedWindows.assign([w], to: [(root, "/p", true), (sub, "/p/slides", false)])
        XCTAssertNil(found[root])
        XCTAssertEqual(found[sub]?.first?.document, "/p/slides/a.pptx")
    }

    func testAgentTabWinsATie() {
        let shell = UUID(), agent = UUID()
        let w = LinkedWindows.DocumentWindow(pid: 1, appName: "Deck", path: "/p/a.pptx")
        let found = LinkedWindows.assign([w], to: [(shell, "/p", false), (agent, "/p", true)])
        XCTAssertNil(found[shell])
        XCTAssertEqual(found[agent]?.count, 1)
    }

    func testOtherFoldersDoNotMatch() {
        let a = UUID()
        let w = LinkedWindows.DocumentWindow(pid: 1, appName: "Deck", path: "/pages/a.pptx")
        XCTAssertTrue(LinkedWindows.assign([w], to: [(a, "/p", true)]).isEmpty)
    }

    func testEditorTitle() {
        XCTAssertEqual(LinkedWindows.folderName(fromTitle: "a.md — webshop"), "webshop")
        XCTAssertEqual(LinkedWindows.folderName(fromTitle: "Draft • Untitled-1 — webshop"), "webshop")
        XCTAssertEqual(LinkedWindows.folderName(fromTitle: "webshop"), "webshop")
    }

    func testEditorWindowBelongsToProjectFolder() {
        let a = UUID(), b = UUID(), other = UUID()
        let w = LinkedWindows.DocumentWindow(pid: 1, appName: "Code", path: nil, folderName: "webshop")
        let found = LinkedWindows.assign([w], to: [(a, "/p/webshop", true), (b, "/p/webshop", false),
                                                   (other, "/p/other", true)])
        XCTAssertEqual(found[a]?.first?.document, "/p/webshop")
        XCTAssertEqual(found[b]?.first?.document, "/p/webshop")
        XCTAssertNil(found[other])
    }

    func testEditorFileDecidesBetweenFoldersWithSameName() {
        let a = UUID(), b = UUID()
        let w = LinkedWindows.DocumentWindow(pid: 1, appName: "Code", path: "/b/app/x.swift", folderName: "app")
        let found = LinkedWindows.assign([w], to: [(a, "/a/app", true), (b, "/b/app", true)])
        XCTAssertNil(found[a])
        XCTAssertEqual(found[b]?.first?.document, "/b/app")
    }
}
