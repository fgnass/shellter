import AppKit
import Combine

enum ActivityState: Equatable {
    case idle
    case working
    case needsInput
    /// The program waits for the user (OSC 7501 `blocked`), until it reports otherwise.
    case blocked(ProgramStatus.Kind?)
    /// The program failed (OSC 7501 `error`), until it reports otherwise or ends.
    case failed

    /// The tab wants the user: ⌘J, the Dock badge and the hints count it.
    var wantsUser: Bool {
        switch self {
        case .needsInput, .blocked, .failed: return true
        case .idle, .working: return false
        }
    }

    /// For a summary of several tabs: the most urgent state wins.
    var urgency: Int {
        switch self {
        case .idle: return 0
        case .working: return 1
        case .needsInput: return 2
        case .failed: return 3
        case .blocked: return 4
        }
    }
}

/// One terminal tab.
final class Session: ObservableObject, Identifiable {
    let id: UUID
    @Published var rawTitle: String = ""
    @Published var cwd: String
    /// The working tree of the tab: its Git root, or its folder.
    @Published private(set) var projectRoot: String
    /// Repository and branch of the working tree, nil outside of Git.
    @Published private(set) var git: GitCheckout?
    @Published var activity: ActivityState = .idle
    /// What the programs in the tab report about themselves (OSC 7501).
    @Published private(set) var programStatus = ProgramStatusRecords()
    /// When the agent or the user last did something in this tab (in memory only).
    /// When more tabs share a window, the window belongs to the tab with the latest activity.
    var lastActivity = Date.distantPast
    /// Listening ports that the sidebar shows (see PortClassifier).
    @Published var ports: [UInt16] = []
    /// All listening ports of the tab's processes, with their owners.
    var listeningPorts: [UInt16: pid_t] = [:]
    @Published var serverIcon: NSImage?
    @Published var serverPort: UInt16?
    @Published var dirIcon: NSImage?
    @Published var processNames: [String] = []
    /// Set while the tab's processes use much CPU for some time.
    @Published var cpuHog: CPUHog?
    var cpuLoad = CPULoad()
    /// The coding agent that runs in this tab, if any.
    @Published var agent: Agent? {
        didSet { if let agent { lastAgent = agent } }
    }
    /// The agent that ran in this tab last, also after it ended.
    var lastAgent: Agent?
    /// The agent's session (ID or file path), to resume or fork it.
    var agentSession: String?

    /// Created on first display, so restored tabs start their shell only when needed.
    private(set) var view: TerminalView?

    // Activity detection
    private var progressActive = false
    private var lastSpinnerTick: Date?
    private var attention = false

    init(id: UUID = UUID(), cwd: String, title: String = "") {
        self.id = id
        self.cwd = cwd
        self.rawTitle = title
        self.projectRoot = IconResolver.projectRoot(for: cwd)
        self.git = GitCheckout.read(projectRoot)
    }

    /// The project in the sidebar: the repository, so that all its worktrees are one project.
    var groupRoot: String { git?.repository ?? projectRoot }

    /// Reads the Git state again, e.g. after `git switch`.
    func refreshGit() {
        let g = GitCheckout.read(projectRoot)
        if g != git { git = g }
    }

    /// Text typed into the shell once it starts (used by `-ShellterRun`).
    var initialInput: String?

    /// The zmx session that keeps this tab's shell alive (see Zmx).
    var zmxSession: String? { Zmx.isAvailable ? Zmx.sessionName(for: id) : nil }

    /// The terminal devices that must read a line before Shellter types into the tab: the
    /// terminal of the view, and with zmx also the terminal of the shell in the zmx session.
    private func shellTTYs(of v: TerminalView) -> () -> [String]? {
        guard let name = zmxSession else { return { [weak v] in v?.ttyName.map { [$0] } } }
        var inner: String?
        return { [weak v] in
            guard let outer = v?.ttyName else { return nil }
            if inner == nil { inner = Zmx.list()[name].flatMap(ShellReady.ttyPath) }
            return inner.map { [outer, $0] }
        }
    }

    /// Creates the terminal when the tab is first shown, in its final size (`frame`).
    func ensureView(frame: NSRect) -> TerminalView {
        if let view { return view }
        let v: TerminalView
        if let name = zmxSession, let command = Zmx.attachCommand(session: name) {
            v = TerminalView(frame: frame, workingDirectory: cwd, command: command, env: Zmx.environment)
        } else {
            v = TerminalView(frame: frame, workingDirectory: cwd)
        }
        if let input = initialInput {
            initialInput = nil
            v.typeWhenShellReady(input, ttys: shellTTYs(of: v))
        }
        v.cleansCopiedText = { [weak self] in self?.agent != nil }
        view = v
        return v
    }

    func destroyView() {
        view?.removeFromSuperview()
        view?.destroy()
        view = nil
    }

    /// Name of the foreground process (e.g. "zsh", "claude", "vim").
    @Published var foregroundName: String = ""

    /// A title the user gave the tab. It wins over the title from the shell.
    @Published var customTitle: String?

    /// The user marked the tab to read it later (⌘D). Unlike the bell, the mark stays when
    /// the user looks at the tab. It goes when the user presses Return in the tab, or ⌘D.
    @Published var readLater = false

    var title: String {
        if let customTitle, !customTitle.isEmpty { return customTitle }
        let t = Self.stripSpinner(rawTitle).trimmingCharacters(in: .whitespaces)
        if !t.isEmpty && !Self.looksLikePath(t) { return t }
        // Shells often set the title to the cwd: the sidebar already shows that.
        if let agent { return agent.name }
        return foregroundName.isEmpty ? "shell" : foregroundName
    }

    static func looksLikePath(_ s: String) -> Bool {
        if s == "~" { return true }
        guard !s.contains(" ") else { return false }
        return s.hasPrefix("/") || s.hasPrefix("~/") || s.hasPrefix("…") || s.hasPrefix("...")
    }

    /// The name of the project (the repository) in the sidebar.
    var projectName: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if groupRoot == home { return "~" }
        return GitCheckout.displayName(of: groupRoot)
    }

    var icon: NSImage? { serverIcon ?? dirIcon }

    // MARK: Updates from the terminal

    func setCwd(_ path: String) {
        guard path != cwd, !path.isEmpty else { return }
        cwd = path
        let root = IconResolver.projectRoot(for: path)
        if root != projectRoot {
            projectRoot = root
            refreshGit()
            dirIcon = nil
            loadDirectoryIcon()
        }
    }

    func setTitle(_ new: String) {
        let old = rawTitle
        rawTitle = new
        // A title that changes only in its first glyph is an animated spinner.
        if !old.isEmpty, !new.isEmpty, old.first != new.first,
           old.dropFirst() == new.dropFirst(), Self.isSpinnerGlyph(new.first!) {
            lastSpinnerTick = Date()
        }
        recompute()
    }

    /// A report from OSC 7501. `nil` clears the record `id` and its children.
    func setProgramStatus(id: String, _ status: ProgramStatus?) {
        programStatus.apply(id: id, status)
        statusOutlivedProgram = false
        recompute()
    }

    /// The records of a program that ended: done and error stay until the user looks.
    private var statusOutlivedProgram = false

    /// The program stopped working: records that say `working` go, the others stay.
    func endProgramWork() {
        removeProgramStatus([.working])
    }

    /// The program ended (the shell shows its prompt again). As the protocol says, working
    /// and blocked records go; done and error stay, so the user still sees that the build
    /// failed, until they select the tab or type in it.
    func programDidEnd() {
        removeProgramStatus([.working, .blocked, .idle])
        statusOutlivedProgram = !programStatus.isEmpty
    }

    /// The user looked at the tab: records that outlived their program go.
    func dismissEndedProgramStatus() {
        guard statusOutlivedProgram else { return }
        statusOutlivedProgram = false
        removeProgramStatus([.done, .failed])
    }

    private func removeProgramStatus(_ states: Set<ProgramStatus.State>) {
        let before = programStatus
        programStatus.remove(states)
        if programStatus != before { recompute() }
    }

    func setProgress(_ active: Bool) {
        progressActive = active
        recompute()
    }

    /// The tab wants the user (bell, notification, or work finished while unseen).
    func requestAttention() {
        attention = true
        recompute()
    }

    func clearAttention() {
        guard attention else { return }
        attention = false
        recompute()
    }

    var isWorking: Bool {
        if progressActive { return true }
        if let t = lastSpinnerTick, Date().timeIntervalSince(t) < 2.5 { return true }
        return false
    }

    /// Returns true when the tab went from working to idle.
    @discardableResult
    func recompute() -> Bool {
        let wasWorking = activity == .working
        let reported = programStatus.summary
        let next: ActivityState
        switch reported?.state {
        case .blocked: next = .blocked(reported?.kind)
        case .failed: next = .failed
        case .working: next = .working
        default: next = isWorking ? .working : (attention ? .needsInput : .idle)
        }
        if next != activity { activity = next }
        return wasWorking && next != .working
    }

    func loadDirectoryIcon() {
        let root = projectRoot
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        guard root != home, root != "/" else { dirIcon = nil; return }
        IconResolver.shared.directoryIcon(for: root) { [weak self] img in
            guard let self, self.projectRoot == root, self.dirIcon !== img else { return }
            self.dirIcon = img
        }
    }

    // MARK: Helpers

    static func isSpinnerGlyph(_ c: Character) -> Bool {
        guard let s = c.unicodeScalars.first else { return false }
        if (0x2800...0x28FF).contains(s.value) { return true }     // braille spinners
        return "✢✳✶✻✽·*◐◓◑◒⠁|/-\\".contains(c)
    }

    static func stripSpinner(_ title: String) -> String {
        guard let first = title.first, isSpinnerGlyph(first) else { return title }
        return String(title.dropFirst())
    }

    // MARK: Persistence

    typealias Saved = SavedTab

    var saved: Saved {
        Saved(id: id, cwd: cwd, title: rawTitle, customTitle: customTitle,
              agent: agent?.id, agentSession: agentSession, lastAgent: lastAgent?.id,
              readLater: readLater ? true : nil)
    }
}
