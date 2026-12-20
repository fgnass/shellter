import AppKit
import Combine

/// The tabs of one working tree in a project.
struct WorktreeSection: Identifiable {
    let id: String          // working tree root
    let isMain: Bool
    /// Branch or folder of the working tree, nil outside of Git.
    let label: WorktreeLabel?
    let sessions: [Session]
}

/// A project in the sidebar: a Git repository with the tabs of all its working trees,
/// or a folder outside of Git.
struct SessionGroup: Identifiable {
    let id: String          // repository root, or the folder
    let name: String
    /// The main working tree first, then the linked worktrees in the order of their tabs.
    let sections: [WorktreeSection]

    var sessions: [Session] { sections.flatMap(\.sessions) }

    /// More than one working tree has tabs: the worktrees get their own stations.
    var nested: Bool { sections.count > 1 }

    /// The label next to the project name: the working tree whose tabs follow the header
    /// directly. A single main working tree needs none, as a project without worktrees.
    var headerLabel: WorktreeLabel? {
        guard let first = sections.first else { return nil }
        if nested { return first.isMain ? first.label : nil }
        return first.isMain ? nil : first.label
    }

    /// True when the tabs of `section` start with a station on the project line.
    func hasStation(_ section: WorktreeSection) -> Bool {
        nested && !(section.isMain && section.id == sections.first?.id)
    }
}

/// A window of another app in a project, with the tab it belongs to.
struct ProjectWindow: Identifiable {
    let link: LinkedWindow
    let session: Session
    var id: String { link.id }
}

/// Owns all tabs, their order, the selection and persistence.
final class SessionStore: ObservableObject, TerminalEventHandler {
    @Published private(set) var sessions: [Session] = []
    /// Per tab: apps that its processes started, and windows that show a file of its project.
    @Published private(set) var appWindows: [UUID: [LinkedWindow]] = [:]
    @Published private(set) var documentWindows: [UUID: [LinkedWindow]] = [:]
    /// Projects whose last tab closed, the latest first.
    @Published private(set) var recent = RecentProjects()
    /// Project icons of the recent projects, for the menu.
    @Published private(set) var recentIcons: [String: NSImage] = [:]
    @Published var selectedID: UUID? {
        didSet { if oldValue != selectedID { selectionDidChange() } }
    }
    /// Projects (group roots) whose tabs the sidebar hides. Only the header shows.
    @Published private(set) var collapsed: Set<String> = []
    /// Tab IDs, the last selected first (for ⌃Tab).
    private var recency: [UUID] = []
    /// Per project (group root): when the user last worked in it, for the order "Today first".
    private var lastWorked: [String: Date] = [:]
    /// The projects that the sidebar shows under "Today". They follow `lastWorked`, but not
    /// while the pointer is over the sidebar, so a project never moves away under the pointer.
    @Published private(set) var todayRoots: Set<String> = []
    /// The user collapsed the projects that are not under "Today".
    @Published private(set) var otherCollapsed = false
    /// The pointer is over the sidebar.
    var sidebarHovered = false {
        didSet { if !sidebarHovered { updateToday() } }
    }
    private var restoring = false

    /// Called when the selected terminal must be shown.
    var onShow: ((Session) -> Void)?
    /// Called for each new tab, so the window can create its terminal right away.
    var onAdd: ((Session) -> Void)?
    /// Called when the last tab closed.
    var onEmpty: (() -> Void)?

    private var bag = Set<AnyCancellable>()
    private var pollTimer: Timer?
    private var saveWork: DispatchWorkItem?
    private let pollQueue = DispatchQueue(label: "shellter.poll", qos: .utility)

    var selected: Session? { sessions.first { $0.id == selectedID } }

    /// The projects in the order the sidebar shows them (Settings → Window → Project order).
    var groups: [SessionGroup] {
        let p = projectParts
        return p.today + p.other
    }

    /// The projects under "Today" and the other projects. Only the order "Today first" has
    /// projects under "Today".
    var projectParts: (today: [SessionGroup], other: [SessionGroup]) {
        SidebarSettings.shared.projectOrder.arrange(groupsInTabOrder, name: \.name, id: \.id, today: todayRoots)
    }

    /// Tabs grouped by repository, and in it by working tree. Group order follows the first
    /// tab of each group.
    private var groupsInTabOrder: [SessionGroup] {
        var order: [String] = []
        var map: [String: [Session]] = [:]
        for s in sessions {
            if map[s.groupRoot] == nil { order.append(s.groupRoot) }
            map[s.groupRoot, default: []].append(s)
        }
        return order.map { root in
            let tabs = map[root]!
            var trees: [String] = []
            var byTree: [String: [Session]] = [:]
            for s in tabs {
                if byTree[s.projectRoot] == nil { trees.append(s.projectRoot) }
                byTree[s.projectRoot, default: []].append(s)
            }
            if let i = trees.firstIndex(of: root), i > 0 { trees.insert(trees.remove(at: i), at: 0) }
            let checkouts = trees.compactMap { byTree[$0]![0].git }
            let labels = checkouts.count == trees.count ? WorktreeLabel.labels(for: checkouts) : nil
            let sections = trees.enumerated().map { i, tree in
                WorktreeSection(id: tree, isMain: tree == root, label: labels?[i], sessions: byTree[tree]!)
            }
            return SessionGroup(id: root, name: tabs[0].projectName, sections: sections)
        }
    }

    /// Tabs in the order the sidebar shows them.
    var orderedSessions: [Session] { groups.flatMap(\.sessions) }

    // MARK: Collapsed projects

    func isCollapsed(_ root: String) -> Bool { collapsed.contains(root) }

    /// The projects that are not under "Today" are hidden. This needs projects in both parts:
    /// in the morning, before the first work, no project is hidden.
    var hidesOther: Bool {
        guard otherCollapsed, SidebarSettings.shared.projectOrder == .todayFirst else { return false }
        let p = projectParts
        return !p.today.isEmpty && !p.other.isEmpty
    }

    func setOtherCollapsed(_ on: Bool) {
        guard on != otherCollapsed else { return }
        otherCollapsed = on
        scheduleSave()
    }

    static let otherAnchor = "shellter:other-projects"

    /// A function that tells, for a project root, if the tabs of the project are hidden:
    /// the project, or the part "Other", is collapsed. It returns where the sidebar shows the
    /// place of the tabs: the project root, or `otherAnchor` for the header of the part
    /// "Other". Nil when the tabs are visible.
    func hiddenAnchors() -> (String) -> String? {
        let hideOther = hidesOther
        let today = todayRoots
        let collapsed = collapsed
        return { root in
            if hideOther && !today.contains(root) { return Self.otherAnchor }
            return collapsed.contains(root) ? root : nil
        }
    }

    /// Notes that the user works in the project of the tab now.
    private func markWorked(_ s: Session) {
        guard !restoring else { return }
        let root = s.groupRoot
        let wasToday = (lastWorked[root] ?? .distantPast) >= ProjectOrder.dayStart(of: Date())
        lastWorked[root] = Date()
        guard !wasToday else { return }
        updateToday()
        scheduleSave()
    }

    /// Updates the projects under "Today". `force`: also while the pointer is over the sidebar.
    func updateToday(force: Bool = false) {
        guard force || !sidebarHovered else { return }
        let today = ProjectOrder.workedToday(lastWorked)
        if today != todayRoots { todayRoots = today }
    }

    func setCollapsed(_ root: String, _ on: Bool) {
        guard on != collapsed.contains(root) else { return }
        if on { collapsed.insert(root) } else { collapsed.remove(root) }
        scheduleSave()
    }

    /// Collapses all projects except `root`, and expands `root`.
    func collapseOthers(than root: String) {
        collapsed = Set(groups.map(\.id)).subtracting([root])
        scheduleSave()
    }

    // MARK: Lifecycle

    func start() {
        restore()
        // Launch arguments: -ShellterCwd <dir> -ShellterRun <command> open an extra tab.
        let launch = SingleInstance.launchRequest
        openTab(cwd: launch.cwd, run: launch.run)
        if sessions.isEmpty { newTab(cwd: FileManager.default.homeDirectoryForCurrentUser.path) }
        if Zmx.isAvailable { Zmx.killOrphans(keeping: Set(sessions.compactMap(\.zmxSession))) }
        pollTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.poll() }
        poll()
        GitStatusStore.shared.start { [weak self] in self?.sessions.compactMap { $0.git?.worktree } ?? [] }
    }

    // MARK: Tabs

    @discardableResult
    func newTab(cwd: String? = nil, input: String? = nil, select: Bool = true) -> Session {
        let dir = cwd ?? selected?.cwd ?? FileManager.default.homeDirectoryForCurrentUser.path
        let s = Session(cwd: dir)
        s.initialInput = input
        add(s)
        // Insert the new tab after the selected one if they share a project, else after
        // the last tab of its project. A new project goes to the end of the sidebar.
        sessions.removeLast()
        let sameProject = { (other: Session) in other.projectRoot == s.projectRoot }
        if let sel = selected, sameProject(sel), let i = sessions.firstIndex(where: { $0.id == sel.id }) {
            sessions.insert(s, at: i + 1)
        } else if let i = sessions.lastIndex(where: sameProject)
                    ?? sessions.lastIndex(where: { $0.groupRoot == s.groupRoot }) {
            sessions.insert(s, at: i + 1)
        } else {
            sessions.append(s)
        }
        if select { selectedID = s.id }
        scheduleSave()
        return s
    }

    /// Opens one tab for each directory, for example for folders dropped on the sidebar.
    /// A file opens its parent directory. The last new tab becomes the selected tab.
    func openDirectories(_ urls: [URL]) {
        var seen = Set<String>()
        var last: Session?
        for url in urls where url.isFileURL {
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            let dir = (isDir.boolValue ? url : url.deletingLastPathComponent()).standardizedFileURL.path
            guard seen.insert(dir).inserted else { continue }
            last = newTab(cwd: dir, select: false)
        }
        if let last { selectedID = last.id }
    }

    /// Opens a tab in `cwd` (default: the folder of the selected tab) that runs `run` in its shell. A `cd`
    /// in the command moves the tab to that project at once (the shell integration reports it). Returns false
    /// when both are nil.
    @discardableResult
    func openTab(cwd: String?, run: String?) -> Bool {
        guard cwd != nil || run != nil else { return false }
        newTab(cwd: cwd.map { ($0 as NSString).expandingTildeInPath }, input: run.map { $0 + "\n" })
        return true
    }

    /// Opens files from Finder or `open -a Shellter`: a script runs in a new tab that starts in the script's
    /// folder (see `ScriptFile`), a folder or another file opens a tab in its folder. Returns false when nothing opened.
    @discardableResult
    func open(_ urls: [URL]) -> Bool {
        var folders: [URL] = []
        var opened = false
        for url in urls where url.isFileURL {
            if ScriptFile.isScript(url) {
                guard !ScriptFile.isQuarantined(url), FileManager.default.isExecutableFile(atPath: url.path) else { continue }
                newTab(cwd: url.deletingLastPathComponent().path, input: Shell.quote(url.path) + "\n")
                opened = true
            } else {
                folders.append(url)
            }
        }
        if !folders.isEmpty {
            let before = sessions.count
            openDirectories(folders)
            opened = opened || sessions.count > before
        }
        return opened
    }

    private func add(_ s: Session) {
        sessions.append(s)
        // The window creates the terminal now (hidden, in its final size), so hidden tabs
        // report bells, titles and progress too.
        onAdd?(s)
        s.loadDirectoryIcon()
        // A tab that starts to want attention bounces the Dock icon while Shellter is in
        // the background (once, like Terminal.app; it stops when Shellter becomes active).
        s.$activity
            .removeDuplicates()
            .filter { $0.wantsUser }
            .receive(on: DispatchQueue.main)
            .sink { _ in
                if !NSApp.isActive { NSApp.requestUserAttention(.informationalRequest) }
            }
            .store(in: &bag)
        // The Dock icon shows how many tabs want attention.
        s.$activity
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.updateDockBadge() }
            .store(in: &bag)
        // The agent starts or stops to work: the tab was active just now.
        s.$activity
            .removeDuplicates()
            .dropFirst()
            .sink { [weak s] _ in s?.lastActivity = Date() }
            .store(in: &bag)
        // An agent that finishes a task worked in the project today.
        s.$activity
            .removeDuplicates()
            .scan((ActivityState.idle, ActivityState.idle)) { ($0.1, $1) }
            .filter { $0.0 == .working && $0.1 != .working }
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak s] _ in if let s { self?.markWorked(s) } }
            .store(in: &bag)
        // Forward the session changes that the sidebar itself uses (groups, project icon,
        // menus, window owner). The rows observe their sessions. Titles and spinner ticks of
        // a working agent must not refresh the sidebar: that rebuilds an open context menu.
        Publishers.MergeMany(
            s.$projectRoot.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            s.$git.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            s.$dirIcon.removeDuplicates(by: ===).map { _ in () }.eraseToAnyPublisher(),
            s.$agent.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            s.$activity.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            s.$ports.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            s.$serverPort.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            s.$readLater.removeDuplicates().map { _ in () }.eraseToAnyPublisher()
        )
        .dropFirst(8)
        .receive(on: DispatchQueue.main)
        .sink { [weak self] in self?.objectWillChange.send() }
        .store(in: &bag)
    }

    /// Recent projects that have no open tab now.
    var recentProjects: [RecentProject] {
        let open = Set(sessions.map(\.groupRoot))
        return recent.projects.filter { !open.contains($0.root) }
    }

    /// The agent that the user started last in any tab (saved across launches), else the
    /// agent of an open tab.
    private var lastUsedAgent: Agent? {
        get {
            UserDefaults.standard.string(forKey: "LastAgent").flatMap { Agent(id: $0) }
                ?? sessions.lazy.compactMap(\.lastAgent).first
        }
        set { UserDefaults.standard.set(newValue?.id, forKey: "LastAgent") }
    }

    /// Opens the tabs of a recent project again, each with its agent: a running agent
    /// resumes its session, an agent that had ended starts a new one. A project without
    /// agents gets the agent the user used last. `shellsOnly`: only shells, no agents.
    func reopen(_ project: RecentProject, shellsOnly: Bool = false) {
        recent.remove(project.root)
        let fallback = lastUsedAgent?.id
        var tabs = project.tabs
        var starts = project.starts(fallbackAgent: fallback)
        if tabs.isEmpty {
            tabs = [SavedTab(id: UUID(), cwd: project.root, title: "")]
            starts = [fallback.map { .new(agent: $0) } ?? .shell]
        }
        var first: Session?
        for (saved, start) in zip(tabs, starts) {
            let s = newTab(cwd: saved.cwd, select: false)
            s.rawTitle = saved.title
            s.customTitle = saved.customTitle
            s.readLater = saved.readLater ?? false
            if !shellsOnly {
                switch start {
                case .shell:
                    break
                case .resume(let id, let session):
                    if let agent = Agent(id: id) {
                        s.agent = agent
                        s.agentSession = session
                        s.initialInput = AgentSession.resumeCommand(agent, session: session) + "\n"
                    }
                case .new(let id):
                    if let agent = Agent(id: id) {
                        s.lastAgent = agent
                        s.initialInput = agent.command + "\n"
                    }
                }
            }
            first = first ?? s
        }
        if let first { selectedID = first.id }
        scheduleSave()
    }

    /// Opens the project that closed last. Returns false if there is none.
    @discardableResult
    func reopenLastProject() -> Bool {
        guard let p = recentProjects.first else { return false }
        reopen(p)
        return true
    }

    func clearRecentProjects() {
        recent.removeAll()
        scheduleSave()
    }

    /// Closes all tabs of a project (a repository with all its worktrees).
    func close(project root: String) {
        closeAll(where: { $0.groupRoot == root }, kind: "project")
        if !sessions.contains(where: { $0.groupRoot == root }) { collapsed.remove(root) }
    }

    /// Closes all tabs of one working tree of a project.
    func close(worktree root: String) {
        closeAll(where: { $0.projectRoot == root }, kind: "worktree")
    }

    /// Closes the tabs that match. One question if processes still run in them.
    private func closeAll(where match: (Session) -> Bool, kind: String) {
        let tabs = orderedSessions.filter(match)
        guard let first = tabs.first else { return }
        let running = tabs.filter { runningProcess(in: $0) != nil }
        if !running.isEmpty {
            let alert = NSAlert()
            let name = kind == "worktree" ? (first.projectRoot as NSString).lastPathComponent : first.projectName
            alert.messageText = "Close “\(name)”?"
            alert.informativeText = running.count == 1
                ? "\(runningProcess(in: running[0])!) is still running in “\(running[0].title)”. Closing the \(kind) ends it."
                : "Processes are still running in \(running.count) tabs. Closing the \(kind) ends them."
            alert.addButton(withTitle: "Close")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        // Select another tab first, so the tabs to close are not shown one by one.
        if let sel = selected, match(sel),
           let other = CloseFocus.next(after: sel.id, closing: Set(tabs.map(\.id)),
                                       groups: groups.map { $0.sessions.map(\.id) }) {
            selectedID = other
        }
        for s in tabs { close(s, force: true) }
    }

    func close(_ s: Session, force: Bool = false) {
        if !force, let running = runningProcess(in: s) {
            let alert = NSAlert()
            alert.messageText = "Close “\(s.title)”?"
            alert.informativeText = "\(running) is still running in this tab. Closing the tab ends it."
            alert.addButton(withTitle: "Close")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        guard sessions.contains(where: { $0.id == s.id }) else { return }
        let focus = CloseFocus.next(after: s.id, closing: [s.id], groups: groups.map { $0.sessions.map(\.id) })
        s.destroyView()
        // Closing a tab ends its shell. (Quitting Shellter only detaches.)
        if let name = s.zmxSession { Zmx.kill(name) }
        sessions.removeAll { $0.id == s.id }
        recent.tabClosed(s.saved, root: s.groupRoot,
                         projectOpen: sessions.contains { $0.groupRoot == s.groupRoot })
        if let icon = s.dirIcon { recentIcons[s.groupRoot] = icon }
        appWindows[s.id] = nil
        updateDockBadge()
        if selectedID == s.id { selectedID = focus }
        scheduleSave()
        if sessions.isEmpty { onEmpty?() }
    }

    /// The name of the program that runs in the tab besides its shell, or nil.
    /// With zmx the shell outlives the terminal view (and a restored tab has no view
    /// until it is shown), so ask the process table, not the view.
    func runningProcess(in s: Session) -> String? {
        if let name = s.zmxSession {
            guard let shell = Zmx.list()[name],
                  let term = ProcessInspector.terminal(of: shell),
                  term.foreground > 0, term.foreground != shell else { return nil }
            return s.agent?.name ?? ProcessInspector.name(of: term.foreground)
        }
        guard let v = s.view, v.needsConfirmQuit else { return nil }
        return s.agent?.name ?? "A process"
    }

    func select(_ s: Session) { selectedID = s.id }

    /// Opens a new tab next to `s` (in `cwd`, default: the directory of `s`) with a fresh
    /// session of `agent` (default: the agent of `s`).
    @discardableResult
    func newAgentSession(next s: Session, agent: Agent? = nil, cwd: String? = nil) -> Bool {
        guard let agent = agent ?? s.agent else { return false }
        selectedID = s.id
        newTab(cwd: cwd ?? s.cwd, input: agent.command + "\n")
        return true
    }

    /// Opens a new tab next to `s` with a fork of its agent session, to try something
    /// else from the same point. Returns false if the tab has no agent that can fork.
    @discardableResult
    func branch(_ s: Session) -> Bool {
        guard let agent = s.agent,
              let command = AgentSession.forkCommand(agent, session: s.agentSession,
                                                      name: AgentSession.branchName(title: s.title))
        else { return false }
        selectedID = s.id
        newTab(cwd: s.cwd, input: command + "\n")
        return true
    }

    // MARK: Organize

    /// Moves a tab within its working tree, to the place of `target`.
    /// Dragged down it lands after the target, dragged up before it.
    func move(tab id: UUID, to target: UUID) {
        guard let a = sessions.first(where: { $0.id == id }),
              let b = sessions.first(where: { $0.id == target }), a.projectRoot == b.projectRoot,
              let moved = Reorder.move(sessions, id: \.id, item: id, to: target) else { return }
        sessions = moved
        scheduleSave()
    }

    /// Moves all tabs of a project to the place of the project `target`.
    func move(group root: String, to target: String) {
        guard let newOrder = Reorder.move(groups.map(\.id), id: { $0 }, item: root, to: target) else { return }
        let byRoot = Dictionary(grouping: sessions, by: \.groupRoot)
        sessions = newOrder.flatMap { byRoot[$0] ?? [] }
        scheduleSave()
    }

    /// Marks the tab to read later, or removes the mark.
    func toggleReadLater(_ s: Session) {
        s.readLater.toggle()
        scheduleSave()
    }

    func rename(_ s: Session, to title: String) {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        s.customTitle = t.isEmpty ? nil : t
        scheduleSave()
    }

    /// Next or previous tab. Tabs of collapsed projects are skipped (unless all are collapsed).
    /// The next or previous tab in the sidebar; with `agentsOnly`, the next tab with a
    /// coding agent. Tabs of collapsed projects do not count, unless all are collapsed.
    func selectRelative(_ delta: Int, agentsOnly: Bool = false) {
        let ordered = orderedSessions.filter { !agentsOnly || $0.agent != nil }
        let hidden = hiddenAnchors()
        let visible = ordered.filter { hidden($0.groupRoot) == nil }
        let list = visible.isEmpty ? ordered : visible
        guard !list.isEmpty else { return }
        if let i = list.firstIndex(where: { $0.id == selectedID }) {
            selectedID = list[(i + delta + list.count) % list.count].id
            return
        }
        // The selected tab is in a collapsed project or has no agent: continue from its place.
        let place = Dictionary(uniqueKeysWithValues: orderedSessions.enumerated().map { ($1.id, $0) })
        let pos = selectedID.flatMap { place[$0] } ?? -1
        let next = delta > 0 ? list.first { place[$0.id]! > pos } ?? list.first
                             : list.last { place[$0.id]! < pos } ?? list.last
        selectedID = next?.id
    }

    /// All tabs, the last selected first; tabs never selected follow in sidebar order.
    var recentSessions: [Session] {
        let byID = Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, $0) })
        let recent = recency.compactMap { byID[$0] }
        let seen = Set(recent.map(\.id))
        return recent + orderedSessions.filter { !seen.contains($0.id) }
    }

    /// The project name of a tab, as the sidebar shows it.
    func projectName(of s: Session) -> String {
        groups.first { g in g.sessions.contains { $0 === s } }?.name ?? ""
    }

    /// Tab n as the sidebar shows it: tabs of collapsed projects do not count.
    func selectIndex(_ i: Int) {
        let ordered = orderedSessions
        let hidden = hiddenAnchors()
        let visible = ordered.filter { hidden($0.groupRoot) == nil }
        let list = visible.isEmpty ? ordered : visible
        guard !list.isEmpty else { return }
        selectedID = list[min(max(i, 0), list.count - 1)].id
    }

    /// Jumps to the next tab that wants attention.
    func selectNextNeedingInput() {
        let list = orderedSessions
        let start = list.firstIndex { $0.id == selectedID } ?? -1
        for k in 1...max(list.count, 1) {
            let s = list[(start + k + list.count) % list.count]
            if s.activity.wantsUser { selectedID = s.id; return }
        }
    }

    private func selectionDidChange() {
        guard let s = selected else { return }
        // A tab that is selected (⌘J, a new tab, a click on a hint) shows in the sidebar.
        if collapsed.contains(s.groupRoot) { collapsed.remove(s.groupRoot) }
        s.lastActivity = Date()
        markWorked(s)
        // A tab in the hidden part "Other" moves to "Today" at once, so it shows.
        if hidesOther && !todayRoots.contains(s.groupRoot) { updateToday(force: true) }
        recency.removeAll { $0 == s.id }
        recency.insert(s.id, at: 0)
        s.clearAttention()
        s.dismissEndedProgramStatus()
        Notifier.shared.remove(tab: s.id)
        refreshGit(s)
        onShow?(s)
        scheduleSave()
    }

    /// Reads the Git status of the working tree of `s` again: its files may have changed.
    private func refreshGit(_ s: Session) {
        if let tree = s.git?.worktree { GitStatusStore.shared.refresh(tree) }
    }

    /// A macOS notification for `s` (only while Shellter is in the background).
    private func notify(_ s: Session, title: String, body: String) {
        let project = groups.first { g in g.sessions.contains { $0 === s } }?.name ?? ""
        Notifier.shared.post(tab: s.id, title: title, subtitle: project, body: body)
    }

    /// The text of a notification for an OSC 7501 report, or nil for states that do not need you.
    static func notificationText(_ status: ProgramStatus) -> String? {
        if let m = status.message, !m.isEmpty, status.state != .working, status.state != .idle { return m }
        switch status.state {
        case .blocked:
            switch status.kind {
            case .permission: return "Waits for your approval"
            case .question: return "Has a question for you"
            case .auth: return "Waits for you to log in"
            case nil: return "Waits for you"
            }
        case .failed: return "Failed"
        case .done: return "Done"
        case .working, .idle: return nil
        }
    }

    /// True when the user can see this tab right now.
    func isVisible(_ s: Session) -> Bool {
        s.id == selectedID && NSApp.isActive && (s.view?.window?.isKeyWindow ?? false)
    }

    // MARK: TerminalEventHandler

    private func session(for view: TerminalView) -> Session? {
        sessions.first { $0.view === view }
    }

    func terminal(_ view: TerminalView, urlForLink link: String) -> URL? {
        let cwd = session(for: view)?.cwd ?? FileManager.default.homeDirectoryForCurrentUser.path
        return LinkTarget.resolve(link, word: view.wordUnderMouse(), cwd: cwd, lines: view.visibleLines())
    }

    func terminal(_ view: TerminalView, spacedPathAround word: String) -> URL? {
        let cwd = session(for: view)?.cwd ?? FileManager.default.homeDirectoryForCurrentUser.path
        return LinkTarget.spacedPath(around: word, in: view.visibleLines(), cwd: cwd)
    }

    func terminal(_ view: TerminalView, didEmit event: TerminalEvent) {
        guard let s = session(for: view) else { return }
        switch event {
        case .title(let t):
            s.setTitle(t)
            scheduleSave()
        case .pwd(let p):
            let path = p.hasPrefix("file://") ? (URL(string: p)?.path ?? p) : p
            s.setCwd(path)
            scheduleSave()
        case .bell:
            if !isVisible(s) { s.requestAttention() }
        case .notification(let title, let body):
            if !isVisible(s) { s.requestAttention() }
            notify(s, title: title.isEmpty ? s.title : title, body: body)
        case .progress(let active):
            s.setProgress(active)
            // A program that ends its progress report works no more, even when it did not
            // also send OSC 7501 done (e.g. Claude Code after an interrupt).
            if !active { s.endProgramWork(); refreshGit(s) }
            if !active && !isVisible(s) { s.requestAttention() }
        case .programStatus(let id, let status):
            s.setProgramStatus(id: id, status)
            // Finished while the user looked elsewhere: the bell, as for OSC 9;4.
            if status?.state == .done && !isVisible(s) { s.requestAttention() }
            if status?.state == .done || status?.state == .failed { refreshGit(s) }
            if let status, let body = Self.notificationText(status) {
                notify(s, title: s.title, body: body)
            }
        case .childExited:
            // The zmx session ended (e.g. `exit` in the shell): close the tab, as without zmx.
            if s.zmxSession != nil { close(s, force: true) }
        case .commandFinished:
            s.programDidEnd()
            refreshGit(s)
        case .openURL(let link):
            // Ghostty sends this while it holds the lock of the terminal: reading the screen
            // now (for a path broken onto the next line) would wait for that lock forever.
            DispatchQueue.main.async { [weak self] in
                guard let url = self?.terminal(view, urlForLink: link) else { return }
                // A file shows in Quick Look, as with the space bar in the Finder. Web links
                // and folders open in their app.
                if TerminalView.canQuickLook(url) { view.quickLook(url) } else { NSWorkspace.shared.open(url) }
            }
        case .newTab:
            newTab(cwd: s.cwd)
        case .closeTab:
            close(s)
        case .gotoTab(let n):
            switch n {
            case -1: selectRelative(-1)
            case -2: selectRelative(1)
            case -3: selectIndex(orderedSessions.count - 1)
            default: if n >= 1 { selectIndex(n - 1) }
            }
        case .quit:
            NSApp.terminate(nil)
        }
    }

    func terminalDidRequestClose(_ view: TerminalView, processAlive: Bool) {
        guard let s = session(for: view) else { return }
        close(s, force: !processAlive)
    }

    func terminalDidReceiveInput(_ view: TerminalView) {
        guard let s = session(for: view) else { return }
        markWorked(s)
        s.clearAttention()
        s.dismissEndedProgramStatus()
    }

    /// The user answered in the tab: what they marked to read later is done.
    func terminalDidSubmitInput(_ view: TerminalView) {
        guard let s = session(for: view), s.readLater else { return }
        s.readLater = false
        scheduleSave()
    }

    func terminal(_ view: TerminalView, pathForSidebarItem data: Data) -> URL? {
        guard let item = try? JSONDecoder().decode(SidebarDragItem.self, from: data) else { return nil }
        if let root = item.group { return URL(fileURLWithPath: root, isDirectory: true) }
        guard let s = sessions.first(where: { $0.id == item.tab }) else { return nil }
        // A shell tab inserts its folder.
        guard let agent = s.agent else { return URL(fileURLWithPath: s.cwd, isDirectory: true) }
        return AgentSession.transcript(agent, session: s.agentSession)
    }

    // MARK: Polling (processes, ports, favicons, spinner decay)

    private func poll() {
        // At 4:00 a new work day starts and "Today" is empty again.
        updateToday()
        // Pick up changed project icons. The resolver only looks at the disk every few seconds.
        // Branches change with `git switch` in any tab, also outside of Shellter.
        for s in sessions { s.loadDirectoryIcon(); s.refreshGit() }
        // With zmx the shell runs on the daemon's PTY, not on the terminal's. Find it via
        // the shell's PID. Without zmx use the terminal's TTY and foreground process.
        if Zmx.isAvailable {
            let list = sessions.map { ($0, $0.zmxSession) }
            pollQueue.async { [weak self] in
                let pids = Zmx.list()
                DispatchQueue.main.async {
                    for (s, name) in list {
                        guard let name, let pid = pids[name] else { continue }
                        self?.inspect(s, shellPID: pid)
                    }
                }
            }
        }
        pollDocumentWindows()
        for s in sessions {
            // Spinner ticks stop without an event; re-evaluate the state.
            if s.recompute() && !isVisible(s) { s.requestAttention() }
            if isVisible(s) { s.clearAttention() }

            guard s.zmxSession == nil, let tty = s.view?.ttyName else { continue }
            let fgPID = s.view?.foregroundPID
            pollQueue.async { [weak self, weak s] in
                var snap = ProcessInspector.snapshot(tty: tty)
                snap.agentSession = Self.agentSession(in: snap)
                let fgCwd = fgPID.flatMap { ProcessInspector.cwd(of: $0) }
                let fgName = fgPID.map { ProcessInspector.name(of: $0) } ?? ""
                DispatchQueue.main.async {
                    guard let self, let s else { return }
                    if s.foregroundName != fgName { s.foregroundName = fgName }
                    self.apply(snap, fallbackCwd: fgCwd, to: s)
                }
            }
        }
    }

    /// Windows of other apps that show a file in a tab's folder (needs Accessibility).
    private func pollDocumentWindows() {
        guard LinkedWindows.hasAccess else { return }
        let apps = LinkedWindows.regularApps()
        // A file anywhere in the project belongs to it, but the home folder is no project.
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let tabs = sessions.filter { $0.projectRoot != home }
            .map { (id: $0.id, cwd: $0.projectRoot, hasAgent: $0.agent != nil) }
        pollQueue.async { [weak self] in
            let found = LinkedWindows.assign(LinkedWindows.documentWindows(apps: apps), to: tabs)
            DispatchQueue.main.async {
                guard let self, found != self.documentWindows else { return }
                self.documentWindows = found
            }
        }
    }

    /// The number of tabs with the bell on the Dock icon, or no badge.
    private func updateDockBadge() {
        let n = sessions.filter { $0.activity.wantsUser }.count
        let label = n > 0 ? String(n) : nil
        if NSApp.dockTile.badgeLabel != label { NSApp.dockTile.badgeLabel = label }
    }

    /// The windows of other apps in a project: apps first, then files, each once.
    /// When more tabs share a window (e.g. two agents use the same browser), the window
    /// belongs to the tab with the latest activity, so a click shows that tab's session.
    func windows(of group: SessionGroup) -> [ProjectWindow] {
        var index: [String: Int] = [:]
        var result: [ProjectWindow] = []
        for kind in [appWindows, documentWindows] {
            for s in group.sessions {
                for link in kind[s.id] ?? [] {
                    let w = ProjectWindow(link: link, session: s)
                    if let i = index[link.id] {
                        if s.lastActivity > result[i].session.lastActivity { result[i] = w }
                    } else {
                        index[link.id] = result.count
                        result.append(w)
                    }
                }
            }
        }
        return result
    }

    private func inspect(_ s: Session, shellPID: pid_t) {
        pollQueue.async { [weak self, weak s] in
            guard let term = ProcessInspector.terminal(of: shellPID) else { return }
            var snap = ProcessInspector.snapshot(dev: term.dev)
            snap.agentSession = Self.agentSession(in: snap)
            let fg = term.foreground > 0 ? term.foreground : shellPID
            let fgCwd = ProcessInspector.cwd(of: fg)
            let fgName = ProcessInspector.name(of: fg)
            DispatchQueue.main.async {
                guard let self, let s else { return }
                if s.foregroundName != fgName { s.foregroundName = fgName }
                self.apply(snap, fallbackCwd: fgCwd, to: s)
            }
        }
    }

    /// Runs on the poll queue: reads session files of the agent.
    private static func agentSession(in snap: ProcessInspector.Snapshot) -> String? {
        guard let agent = snap.agent, let pid = snap.agentPIDs.first else { return nil }
        let cwd = ProcessInspector.cwd(of: pid) ?? FileManager.default.homeDirectoryForCurrentUser.path
        return AgentSession.current(agent, pids: snap.agentPIDs, cwd: cwd)
    }

    private func apply(_ snap: ProcessInspector.Snapshot, fallbackCwd: String?, to s: Session) {
        let names = snap.pids.compactMap { snap.names[$0] }.filter { !$0.isEmpty }
        if names != s.processNames { s.processNames = names }
        let hog = s.cpuLoad.update(times: snap.cpuTimes, names: snap.names, at: snap.time)
        if hog != s.cpuHog { s.cpuHog = hog }
        let apps = LinkedWindows.apps(from: snap.apps)
        if apps != (appWindows[s.id] ?? []) { appWindows[s.id] = apps.isEmpty ? nil : apps }
        if snap.agent != s.agent {
            if let agent = snap.agent { lastUsedAgent = agent }
            s.agent = snap.agent
            s.agentSession = snap.agentSession
            scheduleSave()
        } else if let id = snap.agentSession, id != s.agentSession {
            s.agentSession = id   // e.g. /clear or /resume inside the agent
            scheduleSave()
        }
        // Without shell integration there is no OSC 7; use the process cwd instead.
        if let fallbackCwd, s.rawTitle.isEmpty || s.cwd == FileManager.default.homeDirectoryForCurrentUser.path {
            s.setCwd(fallbackCwd)
        }
        guard snap.portOwners != s.listeningPorts else { return }
        s.listeningPorts = snap.portOwners
        PortClassifier.shared.relevantPorts(snap.portOwners) { [weak s] ports in
            guard let s, s.listeningPorts == snap.portOwners else { return }
            self.show(ports, on: s)
        }
    }

    private func show(_ ports: [UInt16], on s: Session) {
        guard ports != s.ports else { return }
        s.ports = ports
        if ports.isEmpty {
            s.serverIcon = nil
            s.serverPort = nil
            return
        }
        IconResolver.shared.serverIcon(ports: ports) { [weak s] img, port in
            guard let s, s.ports == ports else { return }
            s.serverIcon = img
            s.serverPort = port ?? ports.first
        }
    }

    // MARK: Persistence

    private struct State: Codable {
        var sessions: [Session.Saved]
        var selected: UUID?
        var recent: [RecentProject]?
        var collapsed: [String]?
        var recency: [UUID]?
        var lastWorked: [String: Date]?
        var otherCollapsed: Bool?
    }

    private static var stateURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Shellter", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("state.json")
    }

    func scheduleSave() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.save() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    func save() {
        let state = State(sessions: sessions.map(\.saved), selected: selectedID,
                          recent: recentProjects, collapsed: collapsed.sorted(),
                          recency: Array(recency.prefix(100)),
                          // Only today counts; older days are not needed.
                          lastWorked: lastWorked.filter { $0.value >= ProjectOrder.dayStart(of: Date()) },
                          otherCollapsed: otherCollapsed)
        if let data = try? JSONEncoder().encode(state) {
            try? data.write(to: Self.stateURL, options: .atomic)
        }
    }

    private func restore() {
        guard let data = try? Data(contentsOf: Self.stateURL),
              let state = try? JSONDecoder().decode(State.self, from: data) else { return }
        // Tabs that come back are no work today.
        restoring = true
        defer { restoring = false }
        lastWorked = state.lastWorked ?? [:]
        otherCollapsed = state.otherCollapsed ?? false
        updateToday(force: true)
        recent = RecentProjects(projects: state.recent ?? [])
        for p in recent.projects {
            IconResolver.shared.directoryIcon(for: p.root) { [weak self] img in
                if let img { self?.recentIcons[p.root] = img }
            }
        }
        // Shells that still run in zmx come back as they were. Where the shell is gone
        // (after a reboot, or without zmx), start the agent of the tab again where it was.
        let alive = Zmx.isAvailable ? Set(Zmx.list().keys) : []
        for saved in state.sessions {
            let s = Session(id: saved.id, cwd: saved.cwd, title: saved.title)
            s.customTitle = saved.customTitle
            s.readLater = saved.readLater ?? false
            s.lastAgent = saved.lastAgent.flatMap { Agent(id: $0) }
            if let agent = saved.agent.flatMap { Agent(id: $0) } {
                s.agent = agent
                s.agentSession = saved.agentSession
                if s.zmxSession.map({ !alive.contains($0) }) ?? true {
                    s.initialInput = AgentSession.resumeCommand(agent, session: saved.agentSession) + "\n"
                }
            }
            add(s)
        }
        selectedID = sessions.contains { $0.id == state.selected } ? state.selected : sessions.first?.id
        // After the selection: selecting a tab expands its project.
        collapsed = Set(state.collapsed ?? [])
        recency = state.recency ?? []
    }
}

