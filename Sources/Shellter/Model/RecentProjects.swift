import Foundation

/// The saved state of a tab.
struct SavedTab: Codable {
    var id: UUID
    var cwd: String
    var title: String
    var customTitle: String?
    /// The coding agent that ran in the tab and its session, to resume it after a reboot.
    var agent: String?
    var agentSession: String?
    /// The agent that ran in the tab last, also after it ended.
    var lastAgent: String?
    /// Marked to read later (see Session.readLater).
    var readLater: Bool?
}

/// A project whose last tab closed, with the tabs to open again.
struct RecentProject: Codable, Identifiable {
    var root: String
    var closed: Date
    var tabs: [SavedTab]
    var id: String { root }

    var name: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return root == home ? "~" : (root as NSString).lastPathComponent
    }
}

/// What a tab starts when its project opens again.
enum ReopenStart: Equatable {
    case shell
    /// The agent (ID) still ran when the tab closed: resume its session.
    case resume(agent: String, session: String?)
    /// The agent (ID) had ended: start a new session.
    case new(agent: String)
}

extension RecentProject {
    /// What each tab starts, in the order of `tabs`. A tab comes back with its agent: it
    /// resumes the session if the agent still ran, else it starts a new one. If no tab
    /// had an agent, the first tab starts `fallbackAgent` (the agent the user used last).
    func starts(fallbackAgent: String?) -> [ReopenStart] {
        var result = tabs.map { tab -> ReopenStart in
            if let agent = tab.agent { return .resume(agent: agent, session: tab.agentSession) }
            if let agent = tab.lastAgent { return .new(agent: agent) }
            return .shell
        }
        if !result.isEmpty, !result.contains(where: { $0 != .shell }), let fallbackAgent {
            result[0] = .new(agent: fallbackAgent)
        }
        return result
    }
}

/// Remembers closed tabs per project. When the last tab of a project closes, the project
/// becomes a recent project with the tabs that closed shortly before it, so a project that
/// the user closes tab by tab comes back complete.
struct RecentProjects {
    static let limit = 15
    /// Tabs that closed longer ago than this before the project closed do not come back.
    static let window: TimeInterval = 10 * 60

    private(set) var projects: [RecentProject] = []
    private var closedTabs: [String: [(date: Date, tab: SavedTab)]] = [:]

    init(projects: [RecentProject] = []) { self.projects = projects }

    /// Records a closed tab. `projectOpen`: other tabs of the project are still open.
    mutating func tabClosed(_ tab: SavedTab, root: String, projectOpen: Bool, at date: Date = Date()) {
        var recent = (closedTabs[root] ?? []).filter { date.timeIntervalSince($0.date) <= Self.window }
        recent.append((date, tab))
        guard !projectOpen else { closedTabs[root] = recent; return }
        closedTabs[root] = nil
        let tabs = recent.map(\.tab)
        projects.removeAll { $0.root == root }
        projects.insert(RecentProject(root: root, closed: date, tabs: tabs), at: 0)
        if projects.count > Self.limit { projects.removeLast(projects.count - Self.limit) }
    }

    /// Removes a project, for example when it opens again.
    mutating func remove(_ root: String) {
        projects.removeAll { $0.root == root }
        closedTabs[root] = nil
    }

    mutating func removeAll() {
        projects = []
        closedTabs = [:]
    }
}
