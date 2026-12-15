import AppKit

@main
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let store = SessionStore()
    private var windowController: MainWindowController?
    private lazy var activityPanel = ActivityPanel(store: store)
    private lazy var switcher = TabSwitcher(store: store)
    private var keyMonitor: Any?
    private var termSource: DispatchSourceSignal?
    private var inlineImageServer: InlineImageServer?
    /// Files to open that came before the tabs were restored.
    private var pendingOpen: [URL]? = []
    /// Another Shellter runs: this process only hands its request over (see `SingleInstance`).
    private var forwardTo: NSRunningApplication?
    private var requestObserver: NSObjectProtocol?

    static func main() {
        // `Shellter --mcp`: the MCP server for inline images (see InlineImageMCP), no app.
        if CommandLine.arguments.dropFirst().first == "--mcp" { InlineImageMCP.run() }
        LaunchEnvironment.clean()
        let app = NSApplication.shared
        let delegate = AppDelegate()
        delegate.forwardTo = SingleInstance.other()
        app.delegate = delegate
        // A second start shows no Dock icon or window. It can still become active, so that it can hand the
        // activation over to the running Shellter.
        app.setActivationPolicy(delegate.forwardTo == nil ? .regular : .accessory)
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let other = forwardTo {
            // Files to open come before this; a late one goes over in `application(_:open:)`.
            var request = SingleInstance.launchRequest
            request.files = (pendingOpen ?? []).map(\.path)
            pendingOpen = nil
            SingleInstance.send(request)
            NSApp.yieldActivation(to: other)
            other.activate()
            // Not `terminate`: that would save the (empty) tabs of this process over the real ones.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { exit(0) }
            return
        }
        _ = AppearanceSettings.shared   // writes appearance.config before libghostty reads it
        _ = GhosttyApp.shared
        AppearanceSettings.shared.observeSystemAppearance()
        AppearanceSettings.shared.start()
        NSApp.mainMenu = buildMenu()

        let wc = MainWindowController(store: store)
        windowController = wc
        store.onEmpty = { NSApp.terminate(nil) }
        Notifier.shared.onOpen = { [weak self] id in
            guard let self, let s = self.store.sessions.first(where: { $0.id == id }) else { return }
            self.store.select(s)
            self.windowController?.window?.makeKeyAndOrderFront(nil)
        }
        Notifier.shared.start()
        // ⌃Tab goes to the switcher before the menu and Ghostty's own ctrl+tab binding see it.
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            guard let self, let window = self.windowController?.window, event.window === window else {
                return event
            }
            return self.switcher.handle(event, in: window) ? nil : event
        }
        store.start()
        if let urls = pendingOpen, !urls.isEmpty { store.open(urls) }
        pendingOpen = nil
        requestObserver = SingleInstance.receive { [weak self] request in self?.handle(request) }
        let server = InlineImageServer(store: store)
        server.start()
        inlineImageServer = server
        InlineImages.startSync(store: store)
        handleTerminationSignal()
        Updater.shared.start()
        wc.showWindow(nil)
        wc.showSelected()
        NSApp.activate(ignoringOtherApps: true)
        if UserDefaults.standard.bool(forKey: "ShellterShowSettings") {
            // Test hook. Opened a bit later, so it can be profiled apart from the launch.
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { SettingsWindowController.open() }
        }
        if UserDefaults.standard.bool(forKey: "ShellterShowActivity") {
            // Test hook, as above.
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                self?.activityPanel.show(over: self?.windowController?.window)
            }
        }
    }

    /// SIGTERM (e.g. from `scripts/restart.sh`) quits without a dialog, but saves the tabs first.
    private func handleTerminationSignal() {
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler { [weak self] in
            self?.store.save()
            exit(0)
        }
        source.resume()
        termSource = source
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // A click on the Dock icon brings the window back, also from Compact Mode.
        if windowController?.isCompact == true { windowController?.exitCompact() }
        else { windowController?.showWindow(nil) }
        return true
    }

    /// Folders and scripts from Finder or `open -a Shellter <file>`. At launch they come before
    /// `applicationDidFinishLaunching` and wait for the restored tabs.
    func application(_ application: NSApplication, open urls: [URL]) {
        if pendingOpen != nil { pendingOpen!.append(contentsOf: urls); return }
        if forwardTo != nil { SingleInstance.send(.init(files: urls.map(\.path))); return }
        guard store.open(urls) else { NSSound.beep(); return }
        showNewTab()
    }

    /// A request of a second start of Shellter.
    private func handle(_ r: SingleInstance.Request) {
        var opened = store.open(r.files.map { URL(filePath: $0) })
        if store.openTab(cwd: r.cwd, run: r.run) { opened = true }
        if opened { showNewTab() }
    }

    private func showNewTab() {
        if windowController?.isCompact == true { windowController?.exitCompact() }
        windowController?.showWindow(nil)
        windowController?.showSelected()
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if forwardTo != nil { return .terminateNow }
        store.save()
        // With zmx the processes keep running after quitting: nothing to confirm.
        if Zmx.isAvailable { return .terminateNow }
        let busy = store.sessions.filter { $0.view?.needsConfirmQuit ?? false }
        guard !busy.isEmpty else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "Quit Shellter?"
        alert.informativeText = busy.count == 1
            ? "A process is still running in “\(busy[0].title)”."
            : "Processes are still running in \(busy.count) tabs."
        alert.addButton(withTitle: "Quit")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn ? .terminateNow : .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        guard forwardTo == nil else { return }
        store.save()
    }

    func applicationDidResignActive(_ notification: Notification) {
        switcher.cancel()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        store.selected?.clearAttention()
        GitStatusStore.shared.refreshAll()   // files may have changed in other apps
    }

    // MARK: Actions

    @objc func newTab(_ sender: Any?) { store.newTab() }
    @objc func newAgentSession(_ sender: Any?) {
        guard let s = store.selected, store.newAgentSession(next: s) else { NSSound.beep(); return }
    }
    @objc func branchSession(_ sender: Any?) {
        guard let s = store.selected, store.branch(s) else { NSSound.beep(); return }
    }
    @objc func toggleReadLater(_ sender: Any?) {
        guard let s = store.selected else { NSSound.beep(); return }
        store.toggleReadLater(s)
    }
    @objc func find(_ sender: Any?) { store.selected?.view?.startSearch() }
    @objc func findNext(_ sender: Any?) { store.selected?.view?.searchNext() }
    @objc func findPrevious(_ sender: Any?) { store.selected?.view?.searchPrevious() }
    @objc func closeTab(_ sender: Any?) { if let s = store.selected { store.close(s) } }
    @objc func closeProject(_ sender: Any?) { if let s = store.selected { store.close(project: s.groupRoot) } }
    @objc func reopenProject(_ sender: Any?) { if !store.reopenLastProject() { NSSound.beep() } }
    @objc func nextTab(_ sender: Any?) { store.selectRelative(1) }
    @objc func previousTab(_ sender: Any?) { store.selectRelative(-1) }
    @objc func recentTab(_ sender: Any?) {
        let list = store.recentSessions
        if list.count > 1 { store.select(list[1]) }
    }
    @objc func nextAgentTab(_ sender: Any?) { store.selectRelative(1, agentsOnly: true) }
    @objc func previousAgentTab(_ sender: Any?) { store.selectRelative(-1, agentsOnly: true) }
    @objc func nextNeedingInput(_ sender: Any?) { store.selectNextNeedingInput() }
    @objc func showActivity(_ sender: Any?) { activityPanel.toggle(over: windowController?.window) }
    @objc func previousPrompt(_ sender: Any?) { store.selected?.view?.performBinding("jump_to_prompt:-1") }
    @objc func nextPrompt(_ sender: Any?) { store.selected?.view?.performBinding("jump_to_prompt:1") }
    @objc func selectTabByTag(_ sender: NSMenuItem) { store.selectIndex(sender.tag) }
    @objc func toggleSidebar(_ sender: Any?) { windowController?.toggleSidebar(sender) }
    @objc func toggleCompact(_ sender: Any?) { windowController?.toggleCompact(sender) }
    @objc func showSettings(_ sender: Any?) { SettingsWindowController.open() }
    @objc func checkForUpdates(_ sender: Any?) { Updater.shared.check(interactive: true) }

    // MARK: Menu

    private func buildMenu() -> NSMenu {
        let main = NSMenu()

        func submenu(_ title: String, _ items: [NSMenuItem]) {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let menu = NSMenu(title: title)
            items.forEach(menu.addItem)
            item.submenu = menu
            main.addItem(item)
        }
        func item(_ title: String, _ action: Selector?, _ key: String,
                  _ mods: NSEvent.ModifierFlags = .command, target: AnyObject? = nil) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
            i.keyEquivalentModifierMask = mods
            i.target = target
            return i
        }

        submenu("Shellter", [
            item("About Shellter", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), ""),
            item("Check for Updates…", #selector(checkForUpdates(_:)), "", target: self),
            .separator(),
            item("Settings…", #selector(showSettings(_:)), ",", target: self),
            .separator(),
            item("Hide Shellter", #selector(NSApplication.hide(_:)), "h"),
            item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
            item("Show All", #selector(NSApplication.unhideAllApplications(_:)), ""),
            .separator(),
            item("Quit Shellter", #selector(NSApplication.terminate(_:)), "q"),
        ])

        submenu("Shell", [
            item("New Tab", #selector(newTab(_:)), "t", target: self),
            item("Close Tab", #selector(closeTab(_:)), "w", target: self),
            item("Close Project", #selector(closeProject(_:)), "w", [.command, .option], target: self),
            item("Reopen Closed Project", #selector(reopenProject(_:)), "t", [.command, .shift], target: self),
            .separator(),
            item("New Agent Session", #selector(newAgentSession(_:)), "t", [.command, .option], target: self),
            item("Branch Session", #selector(branchSession(_:)), "d", [.command, .shift], target: self),
            .separator(),
            item("Read Later", #selector(toggleReadLater(_:)), "d", target: self),
        ])

        submenu("Edit", [
            item("Copy", #selector(TerminalView.copy(_:)), "c"),
            item("Copy Raw Text", #selector(TerminalView.copyRawText(_:)), "c", [.command, .option]),
            item("Paste", #selector(TerminalView.paste(_:)), "v"),
            item("Select All", #selector(NSResponder.selectAll(_:)), "a"),
            .separator(),
            item("Find…", #selector(find(_:)), "f", target: self),
            item("Find Next", #selector(findNext(_:)), "g", target: self),
            item("Find Previous", #selector(findPrevious(_:)), "g", [.command, .shift], target: self),
        ])

        submenu("View", [
            item("Toggle Sidebar", #selector(toggleSidebar(_:)), "s", [.command, .control], target: self),
            item("Compact Mode", #selector(toggleCompact(_:)), "k", [.command, .shift], target: self),
            .separator(),
            item("Jump to Previous Prompt", #selector(previousPrompt(_:)),
                 String(UnicodeScalar(NSUpArrowFunctionKey)!), target: self),
            item("Jump to Next Prompt", #selector(nextPrompt(_:)),
                 String(UnicodeScalar(NSDownArrowFunctionKey)!), target: self),
        ])

        var windowItems: [NSMenuItem] = [
            item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
            .separator(),
            item("Last Used Tab", #selector(recentTab(_:)), "\t", [.control], target: self),
            item("Next Tab", #selector(nextTab(_:)), String(UnicodeScalar(NSDownArrowFunctionKey)!),
                 [.command, .option], target: self),
            item("Previous Tab", #selector(previousTab(_:)), String(UnicodeScalar(NSUpArrowFunctionKey)!),
                 [.command, .option], target: self),
            item("Next Agent Tab", #selector(nextAgentTab(_:)), String(UnicodeScalar(NSDownArrowFunctionKey)!),
                 [.command, .shift], target: self),
            item("Previous Agent Tab", #selector(previousAgentTab(_:)), String(UnicodeScalar(NSUpArrowFunctionKey)!),
                 [.command, .shift], target: self),
            item("Next Tab Needing Input", #selector(nextNeedingInput(_:)), "j", target: self),
            item("Show Activity", #selector(showActivity(_:)), "j", [.command, .shift], target: self),
            .separator(),
        ]
        for n in 1...9 {
            let i = item("Select Tab \(n)", #selector(selectTabByTag(_:)), "\(n)", target: self)
            i.tag = n == 9 ? Int.max / 2 : n - 1   // ⌘9 selects the last tab
            windowItems.append(i)
        }
        submenu("Window", windowItems)
        NSApp.windowsMenu = main.items.last?.submenu
        return main
    }
}

extension AppDelegate: NSMenuItemValidation {
    /// "Read Later" shows a check mark when the selected tab has the mark.
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(toggleReadLater(_:)) {
            item.state = store.selected?.readLater == true ? .on : .off
            // Not in a panel over the window (activity list, tab switcher): there ⌫ removes a mark.
            return store.selected != nil && NSApp.keyWindow?.parent == nil
        }
        return true
    }
}
