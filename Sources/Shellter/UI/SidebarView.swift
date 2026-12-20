import Combine
import SwiftUI
import UniformTypeIdentifiers

struct SidebarView: View {
    @ObservedObject var store: SessionStore
    @ObservedObject private var layout = SidebarSettings.shared
    @ObservedObject private var projectColors = ProjectColors.shared
    @ObservedObject private var editors = EditorSettings.shared
    @ObservedObject private var updater = Updater.shared
    @ObservedObject private var diskAccess = DiskAccess.shared
    @Environment(\.colorScheme) private var colorScheme
    @State private var dropTargeted = false
    /// The item that the user drags inside the sidebar.
    @State private var dragging: SidebarDragItem?
    /// The drop zones under a dragged sidebar item, with the project of each zone.
    /// Nested zones (a tab row in a project) can both be targeted, so this is not one value.
    @State private var dropZones: [String: String] = [:]
    /// The drag over a drop zone comes from another app (e.g. a folder from the Finder).
    @State private var externalDrag = false
    /// The title bar over the sidebar and the New Tab button below it.
    @State private var insets = EdgeInsets()
    /// Tabs that need input but are scrolled out of view. Not observed here: it changes
    /// while the user scrolls, and only the hints must update then.
    @State private var hiddenWaiting = HiddenWaitingTabs()

    var body: some View {
        // Cards or colored lines show which tabs belong to a project (Settings → Window).
        ScrollViewReader { proxy in scrollArea(proxy) }
        .background(SidebarBackground())
        .focusable(false)
        .safeAreaInset(edge: .bottom) {
            HStack {
                Button { store.newTab() } label: {
                    Label("New Tab", systemImage: "plus")
                }
                .buttonStyle(.borderless)
                .help("New Tab (⌘T)")
                .focusable(false)
                Spacer()
                diskAccessButton
                updateButton
                recentMenu
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .overlay {
            // A folder from the Finder over the sidebar, or over a project or tab in it.
            if dropTargeted || (externalDrag && !dropZones.isEmpty) {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(Color.accentColor, lineWidth: 2)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.08)))
                    .padding(4)
                    .allowsHitTesting(false)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted, perform: openDropped)
    }

    /// Shows when a new release is available. A click offers to install it.
    @ViewBuilder
    private var updateButton: some View {
        if updater.installing {
            ProgressView().controlSize(.small).help("Installing the update…")
        } else if let release = updater.available {
            Button { updater.offer(release) } label: {
                Image(systemName: "arrow.down.circle.fill").foregroundStyle(Color.accentColor)
            }
            .buttonStyle(.borderless)
            .help("Shellter \(release.version.description) is available")
            .focusable(false)
        }
    }

    /// Shows while Shellter has no Full Disk Access. A click explains why it needs it.
    @ViewBuilder
    private var diskAccessButton: some View {
        if !diskAccess.granted && !diskAccess.dismissed {
            Button { diskAccess.offer() } label: {
                Image(systemName: "lock.shield").foregroundStyle(.orange)
            }
            .buttonStyle(.borderless)
            .help("Shellter has no Full Disk Access")
            .focusable(false)
        }
    }

    /// Projects whose last tab closed. A click opens their tabs again with their agents;
    /// with ⌥ only shells.
    private var recentMenu: some View {
        let projects = store.recentProjects
        return Menu {
            if projects.isEmpty {
                Text("No Closed Projects")
            } else {
                Section("Recently Closed") {
                    ForEach(projects) { p in
                        Button { store.reopen(p, shellsOnly: NSEvent.modifierFlags.contains(.option)) } label: {
                            Label {
                                Text(p.name)
                            } icon: {
                                Image(nsImage: RecentProjectIcon.image(store.recentIcons[p.root],
                                                                       name: p.name, key: p.root))
                            }
                        }
                        .help(p.root)
                    }
                }
                Divider()
                Button("Clear Menu", systemImage: "trash") { store.clearRecentProjects() }
            }
        } label: {
            Image(systemName: "clock.arrow.circlepath")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Recently Closed Projects (⌥-click: shells only)")
        .focusable(false)
    }

    private func scrollArea(_ proxy: ScrollViewProxy) -> some View {
        ScrollView { groupList }
        .scrollIndicators(.never)
        // While the pointer is over the sidebar, no project moves to "Today" or away from it.
        .onHover { store.sidebarHovered = $0 }
        // Rows that scroll under the title bar or the New Tab button fade out, so they
        // do not collide with the traffic lights or the button (as in Apple Mail).
        .mask { EdgeFade(insets: insets) }
        .onGeometryChange(for: EdgeInsets.self) { $0.safeAreaInsets } action: {
            insets = $0
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { hiddenWaiting.setViewport($0) }
        // Tabs that need input above or below the visible area show a hint at that edge.
        .overlay(alignment: .top) {
            WaitingHint(tracker: hiddenWaiting, edge: .top) { store.selectedID = $0 }.offset(y: -4)
        }
        .overlay(alignment: .bottom) {
            WaitingHint(tracker: hiddenWaiting, edge: .bottom) { store.selectedID = $0 }.offset(y: 4)
        }
        .onAppear { hiddenWaiting.attach(store) }
        // The selected tab scrolls into view, e.g. after ⌘J or a click on a hint.
        .onChange(of: store.selectedID) { _, id in
            guard let id else { return }
            withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(id) }
        }
    }

    /// With the order "Today first", the projects the user worked on today come first, under
    /// the heading "Today". The other projects follow under "Other", which collapses as a whole.
    /// The headings show only when both parts have projects.
    private var groupList: some View {
        let parts = store.projectParts
        let headed = !parts.today.isEmpty && !parts.other.isEmpty
        let hideOther = store.hidesOther
        return VStack(spacing: 8) {
            if headed { PartHeader(title: "Today") }
            ForEach(parts.today) { groupView($0) }
            if headed {
                PartHeader(title: "Other", collapsible: true, collapsed: hideOther, groups: parts.other)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        withAnimation(.easeOut(duration: 0.15)) { store.setOtherCollapsed(!hideOther) }
                    }
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                        hiddenWaiting.setHeaderFrame($0, for: SessionStore.otherAnchor)
                    }
            }
            ForEach(hideOther ? [] : parts.other) { groupView($0) }
        }
        .animation(.easeOut(duration: 0.2), value: store.todayRoots)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
    }

    private func groupView(_ group: SessionGroup) -> some View {
        Group {
            switch layout.groupStyle {
            case .cards:
                VStack(alignment: .leading, spacing: 1) {
                    header(of: group)
                    if !store.isCollapsed(group.id) { rows(of: group) }
                }
                .padding(.horizontal, 3)
                .padding(.bottom, 3)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))
            case .lines:
                lineGroup(group)
            }
        }
        .contentShape(Rectangle())
        .dropDestination(for: SidebarDragItem.self) { items, _ in
            drop(items, on: group.id)
        } isTargeted: { setZone("group:\(group.id)", root: group.id, $0) }
        .overlay(alignment: insertEdge(at: group.id) ?? .top) {
            if insertEdge(at: group.id) != nil {
                Capsule()
                    .fill(Color.accentColor)
                    .frame(height: 3)
                    .padding(.horizontal, 2)
                    .offset(y: insertEdge(at: group.id) == .top ? -5.5 : 5.5)
                    .allowsHitTesting(false)
            }
        }
    }

    /// The line in the project color runs below the project icon. Each tab sits on it with a
    /// marker: the agent icon or, for a shell, a dot. With more than one working tree, each
    /// worktree is a station on the line, followed by its tabs. The header is the station
    /// of the main working tree.
    private func lineGroup(_ group: SessionGroup) -> some View {
        let color = Color(nsColor: group.color(dark: colorScheme == .dark))
        let collapsed = store.isCollapsed(group.id)
        let windows = collapsed ? [] : store.windows(of: group)
        return VStack(alignment: .leading, spacing: 0) {
            header(of: group, onLine: true)
            ForEach(collapsed ? [] : group.sections) { section in
                let station = group.hasStation(section)
                if station, let label = section.label {
                    HStack(spacing: 2) {
                        StationMarker(kind: label.kind, color: color)
                        WorktreeLabelView(label: label, symbol: false)
                            .padding(.leading, 6)
                            .padding(.vertical, 5)
                        GitBadge(trees: [section.id])
                            .padding(.leading, 5)
                        Spacer(minLength: 0)
                    }
                    .padding(.leading, 6)
                    .contentShape(Rectangle())
                    .help(label.help)
                    .contextMenu { worktreeMenu(section) }
                }
                ForEach(section.sessions) { s in
                    HStack(spacing: 2) {
                        LineMarker(session: s, color: color)
                        row(for: s, icon: false)
                    }
                    .padding(.leading, 6)
                }
            }
            ForEach(windows) { w in
                HStack(spacing: 2) {
                    WindowMarker(link: w.link, color: color)
                    windowRow(w, icon: false)
                }
                .padding(.leading, 6)
            }
        }
        .overlayPreferenceValue(LineStopsKey.self) { stops in
            ProjectLine(stops: stops, color: color)
        }
    }

    /// Opens a tab for each folder that the user dropped (for example from the Finder).
    private func openDropped(_ providers: [NSItemProvider]) -> Bool {
        let providers = providers.filter { $0.canLoadObject(ofClass: URL.self) }
        guard !providers.isEmpty else { return false }
        var urls = [URL?](repeating: nil, count: providers.count)
        let group = DispatchGroup()
        for (i, provider) in providers.enumerated() {
            group.enter()
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                DispatchQueue.main.async {
                    urls[i] = url
                    group.leave()
                }
            }
        }
        group.notify(queue: .main) {
            store.openDirectories(urls.compactMap { $0 })
            // The drag starts in another app: bring Shellter to the front for typing.
            NSApp.activate(ignoringOtherApps: true)
        }
        return true
    }

    /// Starts a drag inside the sidebar. SwiftUI calls this when the drag starts.
    private func startDrag(_ item: SidebarDragItem) -> SidebarDragItem {
        dragging = item
        dropZones = [:]
        return item
    }

    private func setZone(_ key: String, root: String, _ over: Bool) {
        if over {
            dropZones[key] = root
            // A drag inside the sidebar carries the sidebar item type, a folder only a file URL.
            let types = NSPasteboard(name: .drag).types ?? []
            externalDrag = !types.contains(.shellterSidebarItem)
        } else {
            dropZones[key] = nil
        }
    }

    /// A dragged project moves to the place of the project `target`. A dragged tab moves
    /// to the place of the tab `tab`, but only inside its own project.
    private func drop(_ items: [SidebarDragItem], on target: String, tab: UUID? = nil) -> Bool {
        defer { dragging = nil; dropZones = [:]; externalDrag = false }
        let files = items.compactMap(\.file)
        if !files.isEmpty {
            store.openDirectories(files)
            NSApp.activate(ignoringOtherApps: true)
            return true
        }
        guard let item = items.first else { return false }
        if let root = item.group {
            // Sorted projects keep their place.
            guard layout.projectOrder == .manual else { return false }
            store.move(group: root, to: target)
            return true
        }
        if let id = item.tab, let tab {
            store.move(tab: id, to: tab)
            return true
        }
        return false
    }

    /// Where the line shows that a dragged project lands: below the project `root` when
    /// the project moves down, above it when it moves up. Nil when `root` is not the target.
    private func insertEdge(at root: String) -> Alignment? {
        guard layout.projectOrder == .manual, let moving = dragging?.group, moving != root,
              Set(dropZones.values) == [root] else { return nil }
        let ids = store.groups.map(\.id)
        guard let from = ids.firstIndex(of: moving), let to = ids.firstIndex(of: root) else { return nil }
        return from < to ? .bottom : .top
    }

    @ViewBuilder
    private func rows(of group: SessionGroup) -> some View {
        ForEach(group.sections) { section in
            if group.hasStation(section), let label = section.label {
                HStack(spacing: 7) {
                    WorktreeLabelView(label: label)
                    GitBadge(trees: [section.id])
                    Spacer(minLength: 0)
                }
                    .padding(.horizontal, 9)
                    .padding(.top, 6)
                    .padding(.bottom, 2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .help(label.help)
                    .contextMenu { worktreeMenu(section) }
            }
            ForEach(section.sessions) { s in row(for: s, icon: true) }
        }
        ForEach(store.windows(of: group)) { w in windowRow(w, icon: true) }
    }

    private func windowRow(_ w: ProjectWindow, icon: Bool) -> some View {
        SidebarRow(selected: false) {
            WindowRow(window: w, condensed: layout.condensedTitles, showIcon: icon)
        }
        .onTapGesture { LinkedWindows.show(w.link) }
        .contextMenu {
            Button("Show \(w.link.label)", systemImage: "macwindow") { LinkedWindows.show(w.link) }
            if let doc = w.link.document {
                Button("Reveal in Finder", systemImage: "folder") { NSWorkspace.shared.selectFile(doc, inFileViewerRootedAtPath: "") }
            }
            Button("Go to Tab", systemImage: "terminal") { store.select(w.session) }
        }
    }

    private func row(for s: Session, icon: Bool) -> some View {
        SidebarRow(selected: s.id == store.selectedID,
                   targeted: dragging?.tab != nil && dropZones["tab:\(s.id)"] != nil) {
            TabRow(session: s, condensed: layout.condensedTitles, showIcon: icon)
        }
        .id(s.id)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
            hiddenWaiting.setFrame($0, for: s.id)
        }
        .onDisappear { hiddenWaiting.removeFrame(for: s.id) }
        .onTapGesture { store.select(s) }
        .contextMenu { menu(for: s) }
        // Drag a tab onto another tab of the same project to reorder.
        // A project dropped on a tab moves to the place of the tab's project.
        .draggable(startDrag(SidebarDragItem(tab: s.id)))
        .dropDestination(for: SidebarDragItem.self) { items, _ in
            drop(items, on: s.groupRoot, tab: s.id)
        } isTargeted: { setZone("tab:\(s.id)", root: s.groupRoot, $0) }
    }

    /// A click on a project header collapses or expands the project.
    /// Drag a project header onto another project to reorder the projects.
    private func header(of group: SessionGroup, onLine: Bool = false) -> some View {
        let collapsed = store.isCollapsed(group.id)
        let selected = collapsed && group.sessions.contains { $0.id == store.selectedID }
        return GroupHeader(group: group, onLine: onLine, collapsed: collapsed, selected: selected)
            .contextMenu { colorMenu(for: group) }
            .contentShape(Rectangle())
            .onTapGesture { toggle(group) }
            // The tabs of a collapsed project are at the place of its header (for the hints).
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                hiddenWaiting.setHeaderFrame($0, for: group.id)
            }
            .draggable(startDrag(SidebarDragItem(group: group.id)))
    }

    private func toggle(_ group: SessionGroup) {
        withAnimation(.easeOut(duration: 0.15)) {
            store.setCollapsed(group.id, !store.isCollapsed(group.id))
        }
    }

    @ViewBuilder
    private func colorMenu(for group: SessionGroup) -> some View {
        let current = projectColors.hex(for: group.id)
        if store.isCollapsed(group.id) {
            Button("Expand Project", systemImage: "chevron.down") { toggle(group) }
        } else {
            Button("Collapse Project", systemImage: "chevron.right") { toggle(group) }
        }
        if store.groups.count > 1 {
            Button("Collapse Other Projects", systemImage: "rectangle.compress.vertical") {
                withAnimation(.easeOut(duration: 0.15)) { store.collapseOthers(than: group.id) }
            }
        }
        Divider()
        Menu("Project Color", systemImage: "paintpalette") {
            Toggle("Automatic", isOn: Binding(
                get: { current == nil },
                set: { if $0 { projectColors.set(nil, for: group.id) } }
            ))
            Divider()
            ForEach(ProjectColors.palette) { swatch in
                Toggle(isOn: Binding(
                    get: { current == swatch.hex },
                    set: { if $0 { projectColors.set(swatch.color, for: group.id) } }
                )) {
                    Label { Text(swatch.name) } icon: { Image(nsImage: ProjectColors.swatchImage(swatch.color)) }
                }
            }
            Divider()
            Button("Custom…", systemImage: "eyedropper") { projectColors.showColorPanel(for: group.id) }
        }
        Button("New Tab Here", systemImage: "plus.square") { store.newTab(cwd: group.id) }
        // A fresh session of each agent that already runs in the project, in its root.
        let agents = Agent.all.filter { a in group.sessions.contains { $0.agent == a } }
        if let last = group.sessions.last {
            ForEach(agents, id: \.self) { agent in
                Button { store.newAgentSession(next: last, agent: agent, cwd: group.id) } label: {
                    MenuLabel("New \(agent.name) Session", image: agent.icon, template: true)
                }
            }
        }
        openInEditor(group.id)
        Button("Reveal in Finder", systemImage: "folder") {
            NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: group.id)
        }
        Divider()
        Button("Close Project", systemImage: "xmark.square") { store.close(project: group.id) }
    }

    /// The menu of a worktree station.
    @ViewBuilder
    private func worktreeMenu(_ section: WorktreeSection) -> some View {
        Button("New Tab Here", systemImage: "plus.square") { store.newTab(cwd: section.id) }
        openInEditor(section.id)
        Button("Reveal in Finder", systemImage: "folder") {
            NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: section.id)
        }
        Button("Copy Path", systemImage: "doc.on.doc") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(section.id, forType: .string)
        }
        Divider()
        Button("Close Worktree", systemImage: "xmark.square") { store.close(worktree: section.id) }
    }

    /// Opens the project folder in the editor from the settings.
    @ViewBuilder
    private func openInEditor(_ folder: String) -> some View {
        if let editor = editors.editor {
            Button("Open in \(editor.name)", systemImage: "chevron.left.forwardslash.chevron.right") {
                editors.open(folder)
            }
        }
    }

    private func rename(_ s: Session) {
        let alert = NSAlert()
        alert.messageText = "Rename Tab"
        alert.informativeText = "Leave the name empty to use the title from the shell again."
        let field = NSTextField(string: s.customTitle ?? s.title)
        field.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        store.rename(s, to: field.stringValue)
    }

    @ViewBuilder
    private func menu(for s: Session) -> some View {
        Button("New Tab Here", systemImage: "plus.square") { store.newTab(cwd: s.cwd) }
        Button("Rename Tab…", systemImage: "pencil") { rename(s) }
        Button(s.readLater ? "Remove from Read Later" : "Read Later",
               systemImage: s.readLater ? "bookmark.slash" : "bookmark") { store.toggleReadLater(s) }
        if let agent = s.agent {
            Button { store.newAgentSession(next: s) } label: {
                MenuLabel("New \(agent.name) Session", image: agent.icon, template: true)
            }
        }
        if let agent = s.agent, AgentSession.forkCommand(agent, session: s.agentSession) != nil {
            Button("Branch \(agent.name) Session", systemImage: "arrow.triangle.branch") { store.branch(s) }
        }
        if let port = s.serverPort ?? s.ports.first {
            Button("Open localhost:\(port)", systemImage: "globe") {
                NSWorkspace.shared.open(URL(string: "http://localhost:\(port)/")!)
            }
        }
        openInEditor(s.projectRoot)
        Button("Reveal in Finder", systemImage: "folder") {
            NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: s.cwd)
        }
        Button("Copy Path", systemImage: "doc.on.doc") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(s.cwd, forType: .string)
        }
        Divider()
        Button("Close Tab", systemImage: "xmark") { store.close(s) }
    }
}

/// A menu item with an image (an agent logo) in the size of a menu symbol.
private struct MenuLabel: View {
    let title: String
    let image: NSImage?
    /// Draw the image in the menu's text color (for agent logos).
    var template = false

    init(_ title: String, image: NSImage?, template: Bool = false) {
        self.title = title
        self.image = image
        self.template = template
    }

    var body: some View {
        if let image {
            Label { Text(title) } icon: { Image(nsImage: Self.sized(image, template: template)) }
        } else {
            Text(title)
        }
    }

    /// Menus draw an NSImage in its own size: scale it to 16 pt. A template image takes
    /// the menu's text color.
    private static func sized(_ image: NSImage, template: Bool) -> NSImage {
        let size = NSSize(width: 16, height: 16)
        let copy = NSImage(size: size, flipped: false) { rect in
            image.draw(in: rect)
            return true
        }
        copy.isTemplate = template || image.isTemplate
        return copy
    }
}

/// A 16 pt icon of a recent project for menus: its project icon, else its initial
/// on the project color (as ProjectIcon).
enum RecentProjectIcon {
    static func image(_ icon: NSImage?, name: String, key: String) -> NSImage {
        let size = NSSize(width: 16, height: 16)
        let image = NSImage(size: size, flipped: false) { rect in
            if let icon {
                icon.draw(in: rect)
                return true
            }
            let color = ProjectColors.shared.color(for: key) ?? IconResolver.color(for: key)
            color.setFill()
            NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4).fill()
            let letter = String(name.prefix(1)).uppercased() as NSString
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 10, weight: .semibold),
                .foregroundColor: NSColor.white,
            ]
            let s = letter.size(withAttributes: attrs)
            letter.draw(at: NSPoint(x: rect.midX - s.width / 2, y: rect.midY - s.height / 2), withAttributes: attrs)
            return true
        }
        return image
    }
}

extension SessionGroup {
    var icon: NSImage? { sessions.first?.dirIcon }
    func color(dark: Bool) -> NSColor { ProjectColor.of(image: icon, key: id, dark: dark) }
}

private struct GroupHeader: View {
    let group: SessionGroup
    /// The project line starts below the icon.
    var onLine = false
    /// Only the header shows, with the chevron. It shows the most urgent status of the tabs,
    /// a bookmark and the Git status, but no tab count: a number that looks important and is not.
    var collapsed = false
    /// The selected tab is in this collapsed project.
    var selected = false
    @State private var hovered = false

    private var tabs: String { group.sessions.count == 1 ? "1 tab" : "\(group.sessions.count) tabs" }

    var body: some View {
        HStack(spacing: 7) {
            ProjectIcon(image: group.icon, name: group.name, key: group.id, size: 20)
                .lineStop(onLine && !collapsed)
            Text(group.name)
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.middle)
                .layoutPriority(1)
            if let label = group.headerLabel, !collapsed {
                WorktreeLabelView(label: label, small: true)
                    .help(label.help)
            }
            // Collapsed: the Git status of all its worktrees, as no station shows it.
            GitBadge(trees: collapsed ? group.sections.map(\.id) : group.sections.prefix(1).map(\.id))
            Spacer(minLength: 0)
            if collapsed {
                if let hog = group.sessions.compactMap(\.cpuHog).max(by: { $0.percent < $1.percent }) {
                    CPUHogMark(hog: hog)
                }
                if group.sessions.contains(where: \.readLater) { ReadLaterMark() }
                StatusBadge(state: group.sessions.map(\.activity).max { $0.urgency < $1.urgency } ?? .idle)
            }
            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .bold))
                .rotationEffect(.degrees(collapsed ? 0 : 90))
                .opacity(collapsed || hovered ? 1 : 0)   // collapsed: shows that tabs are hidden
                .frame(width: 10)
        }
        .padding(.horizontal, 6)
        .padding(.top, 8)
        .padding(.bottom, collapsed ? 8 : 4)
        .foregroundStyle(.secondary)
        .background(
            RoundedRectangle(cornerRadius: 7)
                .fill(Color.primary.opacity(selected ? 0.11 : 0))
                .padding(.top, 4)
                .padding(.bottom, collapsed ? 4 : 0)
        )
        .onHover { hovered = $0 }
        .help(collapsed ? "\(group.id)\n\(tabs)\nClick to show them" : group.id)
    }
}

/// The heading of a part of the projects: "Today" or "Other". A click on "Other" collapses
/// all its projects; collapsed, it shows the most urgent status of their tabs.
private struct PartHeader: View {
    let title: String
    var collapsible = false
    var collapsed = false
    var groups: [SessionGroup] = []
    @State private var hovered = false

    private var count: String { groups.count == 1 ? "1 project" : "\(groups.count) projects" }

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
            if collapsed {
                Text(count)
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }
            Spacer(minLength: 0)
            if collapsed {
                let tabs = groups.flatMap(\.sessions)
                if tabs.contains(where: \.readLater) { ReadLaterMark() }
                StatusBadge(state: tabs.map(\.activity).max { $0.urgency < $1.urgency } ?? .idle)
            }
            if collapsible {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .bold))
                    .rotationEffect(.degrees(collapsed ? 0 : 90))
                    .opacity(collapsed || hovered ? 1 : 0)
                    .frame(width: 10)
            }
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 9)
        .padding(.top, 6)
        .onHover { hovered = $0 }
        .help(collapsible ? (collapsed ? "Click to show the projects" : "Click to hide the projects") : "")
    }
}

/// What is not committed (±files) or not pushed (↑commits) in the working trees `trees`.
/// Red for changes, green for commits to push, small. The tooltip lists the files.
private struct GitBadge: View {
    let trees: [String]
    @ObservedObject private var git = GitStatusStore.shared

    var body: some View {
        if let status = git.total(trees), !status.isClean {
            HStack(spacing: 4) {
                if !status.changed.isEmpty {
                    Text("±\(status.changed.count)").foregroundStyle(Color.red.opacity(0.85))
                }
                if let ahead = status.ahead, ahead > 0 {
                    Text("↑\(ahead)").foregroundStyle(Color.green.opacity(0.85))
                }
            }
            .font(.system(size: 10, weight: .medium))
            .monospacedDigit()
            .lineLimit(1)
            .fixedSize()
            .help(help(status))
        }
    }

    private func help(_ s: GitStatus) -> String {
        var lines: [String] = []
        if let ahead = s.ahead, ahead > 0 {
            lines.append(ahead == 1 ? "1 commit not pushed" : "\(ahead) commits not pushed")
        }
        if !s.changed.isEmpty {
            lines.append(s.changed.count == 1 ? "1 uncommitted change:" : "\(s.changed.count) uncommitted changes:")
            lines += s.changed.prefix(15)
            if s.changed.count > 15 { lines.append("…and \(s.changed.count - 15) more") }
        }
        return lines.joined(separator: "\n")
    }
}

/// A tab or a project, dragged inside the sidebar to reorder it, or a folder dropped from
/// the Finder. The drop zones of projects and tabs cover the sidebar: they must take
/// folders too, else a folder can only be dropped in the gaps between the projects.
struct SidebarDragItem: Codable, Transferable {
    var tab: UUID?
    var group: String?
    var file: URL?

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .shellterSidebarItem)
        ProxyRepresentation(importing: { (url: URL) in SidebarDragItem(file: url) })
    }
}

extension UTType {
    static let shellterSidebarItem = UTType(exportedAs: "com.fgnass.shellter.sidebar-item")
}

extension NSPasteboard.PasteboardType {
    static let shellterSidebarItem = NSPasteboard.PasteboardType(UTType.shellterSidebarItem.identifier)
}

/// A row with hover, selection and drop-target highlight.
private struct SidebarRow<Content: View>: View {
    let selected: Bool
    var targeted = false
    @ViewBuilder let content: () -> Content
    @State private var hovered = false

    var body: some View {
        content()
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 7)
                    .fill(targeted ? Color.accentColor.opacity(0.2)
                          : Color.primary.opacity(selected ? 0.11 : (hovered ? 0.05 : 0)))
            )
            .contentShape(Rectangle())
            .onHover { hovered = $0 }
    }
}

private struct TabRow: View {
    @ObservedObject var session: Session
    var condensed = false
    var showIcon = true

    private var width: Font.Width { condensed ? .condensed : .standard }

    var body: some View {
        HStack(spacing: 8) {
            if showIcon { TabIcon(session: session, size: 16) }
            VStack(alignment: .leading, spacing: 1) {
                Text(session.title)
                    .font(.system(size: 13).width(width))
                    .lineLimit(1)
                    .truncationMode(.tail)
                if let subtitle {
                    subtitle
                        .font(.system(size: 10).width(width))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            Spacer(minLength: 4)
            if let hog = session.cpuHog { CPUHogMark(hog: hog) }
            if session.readLater { ReadLaterMark() }
            StatusBadge(state: session.activity, message: session.programStatus.summary?.message)
        }
        .padding(.vertical, 2)
        .help(session.cwd)
    }

    /// Path below the project root and server port, e.g. "src/app  :3000".
    private var subtitle: Text? {
        var parts: [String] = []
        let rel = relativePath
        if !rel.isEmpty { parts.append(rel) }
        if let port = session.serverPort ?? session.ports.first { parts.append(":\(port)") }
        return parts.isEmpty ? nil : Text(parts.joined(separator: "  "))
    }

    /// The cwd relative to the project root, if it differs.
    private var relativePath: String {
        let root = session.projectRoot, cwd = session.cwd
        guard cwd != root, cwd.hasPrefix(root + "/") else { return "" }
        return String(cwd.dropFirst(root.count + 1))
    }
}

/// A window of another app in the project: an app that a tab started (e.g. the browser
/// of a coding agent) or a file of the project that another app shows. One line, like a tab.
private struct WindowRow: View {
    let window: ProjectWindow
    var condensed = false
    var showIcon = true

    var body: some View {
        HStack(spacing: 8) {
            if showIcon { WindowIcon(link: window.link, size: 16) }
            Text(title)
                .font(.system(size: 13).width(condensed ? .condensed : .standard))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 4)
        }
        .padding(.vertical, 2)
        .help(help)
    }

    private var title: String {
        window.link.document.map { ($0 as NSString).lastPathComponent } ?? window.link.appName
    }

    private var help: String {
        window.link.document.map { "\($0) in \(window.link.appName)" }
            ?? "\(window.link.appName), started by \(window.session.title)"
    }
}

struct WindowIcon: View {
    let link: LinkedWindow
    let size: CGFloat
    /// nil: the app icon in its own colors. Else gray tones of the icon in this color.
    var tint: Color? = nil

    var body: some View {
        Group {
            if let icon = link.icon {
                if let tint {
                    Image(nsImage: icon).resizable().interpolation(.high)
                        .saturation(0).brightness(0.15).colorMultiply(tint)
                } else {
                    Image(nsImage: icon).resizable().interpolation(.high)
                }
            } else {
                Image(systemName: "macwindow").resizable().scaledToFit().foregroundStyle(tint ?? .secondary)
            }
        }
        .frame(width: size, height: size)
    }
}

/// In the lines layout, a window sits on the project line with its app icon.
private struct WindowMarker: View {
    let link: LinkedWindow
    let color: Color

    var body: some View {
        WindowIcon(link: link, size: 16, tint: color)
            .lineStop()
            .frame(width: 20)
    }
}

/// A tab that the user marked to read later (⌘D). Blue, so it does not look like a
/// status: it is the user's own note, not a request of the program.
struct ReadLaterMark: View {
    var body: some View {
        Image(systemName: "bookmark.fill")
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(Color.accentColor)
            .frame(width: 14, height: 14)
            .help("Read later. Return in the tab or ⌘D removes the mark.")
    }
}

/// A tab whose processes use much CPU for some time. Red, as it costs battery and speed
/// until the user stops the process.
struct CPUHogMark: View {
    let hog: CPUHog

    var body: some View {
        Image(systemName: "flame.fill")
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.red)
            .frame(width: 14, height: 14)
            .help(hog.name.isEmpty ? "The tab uses \(hog.percent) % CPU."
                  : "The tab uses \(hog.percent) % CPU, mostly \(hog.name).")
    }
}

/// Three dots that light up one after the other, from left to right. It replaces the system
/// spinner, which draws blurred when scaled and pale when the window is not key.
/// The dots are static SwiftUI shapes; Core Animation runs the glow in the render server.
/// A SwiftUI animation (e.g. TimelineView) updates the view graph in every frame, and the
/// sidebar then measures its whole layout again: that took a full CPU core.
struct WorkingDots: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        // The sidebar blends Color.primary with its background, so a dot at full opacity
        // is still dim. The glow uses a fixed color on top, which the blending keeps bright.
        HStack(spacing: WorkingDotsGlow.spacing) {
            ForEach(0..<3, id: \.self) { _ in
                Circle()
                    .fill(Color.primary.opacity(0.5))
                    .frame(width: WorkingDotsGlow.size, height: WorkingDotsGlow.size)
            }
        }
        .overlay(WorkingDotsGlow(dark: colorScheme == .dark))
    }
}

/// The glow of the working dots: three layers whose opacity Core Animation animates.
private struct WorkingDotsGlow: NSViewRepresentable {
    static let size: CGFloat = 3
    static let spacing: CGFloat = 2
    static let period = 1.2      // seconds for one pass
    static let delay = 0.18      // seconds between two dots
    let dark: Bool

    func makeNSView(context: Context) -> GlowView { GlowView() }

    func updateNSView(_ view: GlowView, context: Context) {
        view.color = (dark ? NSColor.white : NSColor.black).cgColor
    }

    final class GlowView: NSView {
        private var dots: [CALayer] = []
        var color: CGColor = NSColor.white.cgColor {
            didSet { dots.forEach { $0.backgroundColor = color } }
        }

        init() {
            super.init(frame: .zero)
            wantsLayer = true
            for _ in 0..<3 {
                let dot = CALayer()
                dot.cornerRadius = WorkingDotsGlow.size / 2
                dot.opacity = 0
                layer?.addSublayer(dot)
                dots.append(dot)
            }
        }

        required init?(coder: NSCoder) { fatalError() }

        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let size = WorkingDotsGlow.size
            for (i, dot) in dots.enumerated() {
                dot.frame = CGRect(x: CGFloat(i) * (size + WorkingDotsGlow.spacing),
                                   y: (bounds.height - size) / 2, width: size, height: size)
            }
            CATransaction.commit()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { startAnimation() }
        }

        /// All working dots in the window flash in step: the phase comes from the media clock.
        private func startAnimation() {
            let period = WorkingDotsGlow.period
            let pulse = 0.45   // part of the period in which the dot glows
            let steps = 24
            var values: [Double] = []
            var times: [NSNumber] = []
            for k in 0...steps {
                let p = pulse * Double(k) / Double(steps)
                let s = sin(.pi * p / pulse)
                values.append(s * s)
                times.append(NSNumber(value: p))
            }
            values.append(0)
            times.append(1)
            let now = CACurrentMediaTime()
            for (i, dot) in dots.enumerated() {
                let anim = CAKeyframeAnimation(keyPath: "opacity")
                anim.values = values
                anim.keyTimes = times
                anim.duration = period
                anim.repeatCount = .infinity
                anim.isRemovedOnCompletion = false
                let start = now - now.truncatingRemainder(dividingBy: period) + Double(i) * WorkingDotsGlow.delay
                anim.beginTime = dot.convertTime(start, from: nil)
                anim.fillMode = .backwards
                dot.add(anim, forKey: "glow")
            }
        }
    }
}

struct StatusBadge: View {
    let state: ActivityState
    /// What the program reports (OSC 7501): the tooltip, instead of the generic text.
    var message: String? = nil

    var body: some View {
        switch state {
        case .idle:
            EmptyView()
        case .working:
            WorkingDots()
                .frame(width: 14, height: 14)
                .help("Working")
        case .needsInput:
            Image(systemName: "bell.fill")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.orange)
                .frame(width: 14, height: 14)
                .help(message ?? "Needs your input")
        case .blocked(let kind):
            Image(systemName: Self.symbol(kind))
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.orange)
                .frame(width: 14, height: 14)
                .help(message ?? Self.help(kind))
        case .failed:
            Image(systemName: "exclamationmark.octagon.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.red)
                .frame(width: 14, height: 14)
                .help(message ?? "Failed")
        }
    }

    /// What a blocked program needs (OSC 7501 `kind`).
    private static func symbol(_ kind: ProgramStatus.Kind?) -> String {
        switch kind {
        case .permission: return "hand.raised.fill"
        case .question: return "questionmark.bubble.fill"
        case .auth: return "key.fill"
        case nil: return "bell.fill"
        }
    }

    private static func help(_ kind: ProgramStatus.Kind?) -> String {
        switch kind {
        case .permission: return "Waits for your approval"
        case .question: return "Has a question for you"
        case .auth: return "Waits for a login"
        case nil: return "Waits for you"
        }
    }
}

struct ProjectIcon: View {
    @ObservedObject private var colors = ProjectColors.shared
    let image: NSImage?
    let name: String
    let key: String
    let size: CGFloat

    var body: some View {
        Group {
            if let image {
                ContrastIcon(image: image, size: size)
            } else {
                RoundedRectangle(cornerRadius: size * 0.25)
                    .fill(Color(nsColor: colors.color(for: key) ?? IconResolver.color(for: key)))
                    .overlay(
                        Text(String(name.prefix(1)).uppercased())
                            .font(.system(size: size * 0.6, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white)
                    )
            }
        }
        .frame(width: size, height: size)
    }
}

/// An icon image. A dark icon on a transparent background gets a light plate in dark mode,
/// a light one a dark plate in light mode; else it would hardly show on the sidebar.
struct ContrastIcon: View {
    @Environment(\.colorScheme) private var colorScheme
    let image: NSImage
    let size: CGFloat

    var body: some View {
        let tone = IconResolver.tone(of: image)
        let plate = (tone == .dark && colorScheme == .dark) ? Color.white.opacity(0.85)
            : (tone == .light && colorScheme == .light) ? Color.black.opacity(0.75) : nil
        Image(nsImage: image)
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: .fit)
            .padding(plate == nil ? 0 : size * 0.12)
            .frame(width: size, height: size)
            .background {
                if let plate { RoundedRectangle(cornerRadius: size * 0.25).fill(plate) }
            }
    }
}

/// What runs in a tab: the agent's logo, else the favicon of a dev server, else a prompt symbol.
private struct TabIcon: View {
    @ObservedObject var session: Session
    let size: CGFloat

    var body: some View {
        Group {
            if let agent = session.agent {
                AgentIcon(agent: agent, size: size)
            } else if let favicon = session.serverIcon {
                ContrastIcon(image: favicon, size: size)
            } else {
                Image(systemName: "terminal")
                    .font(.system(size: size * 0.8))
                    .foregroundStyle(.secondary)
                    .frame(width: size, height: size)
                    .help("Shell")
            }
        }
        .frame(width: 20)
    }
}

/// A tab's place on the project line: the agent icon in the project color, or a dot for a
/// shell. The line has a gap around the marker, so no background has to cover it.
private struct LineMarker: View {
    @ObservedObject var session: Session
    let color: Color

    var body: some View {
        Group {
            if let agent = session.agent {
                AgentIcon(agent: agent, size: 14, tint: color)
            } else {
                Circle().fill(color).frame(width: 6, height: 6)
            }
        }
        .lineStop()
        .frame(width: 20)
    }
}

/// A working tree on the project line: the branch symbol, or a folder when the label is
/// the folder's name.
private struct StationMarker: View {
    let kind: WorktreeLabel.Kind
    let color: Color

    var body: some View {
        Image(systemName: kind == .branch ? "arrow.triangle.branch" : "folder.fill")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(color)
            .lineStop()
            .frame(width: 20)
    }
}

/// The branch of a working tree, or its folder (and commit) when the branch does not tell
/// it apart. The symbol shows which of the two the name is.
struct WorktreeLabelView: View {
    let label: WorktreeLabel
    var small = false
    /// False when the symbol sits on the project line instead.
    var symbol = true

    var body: some View {
        HStack(spacing: 3) {
            if symbol {
                Image(systemName: label.kind == .branch ? "arrow.triangle.branch" : "folder")
                    .font(.system(size: small ? 9 : 10, weight: .medium))
            }
            Text(label.text)
                .font(.system(size: small ? 11 : 12, weight: small ? .medium : .semibold))
                .lineLimit(1)
                .truncationMode(.middle)
            if let commit = label.commit {
                Text(commit)
                    .font(.system(size: small ? 10 : 11, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
        .foregroundStyle(.secondary)
    }
}

/// A marker on the project line.
struct LineStop {
    let bounds: Anchor<CGRect>
}

struct LineStopsKey: PreferenceKey {
    static let defaultValue: [LineStop] = []
    static func reduce(value: inout [LineStop], nextValue: () -> [LineStop]) {
        value.append(contentsOf: nextValue())
    }
}

extension View {
    /// Puts the view on the project line.
    @ViewBuilder
    func lineStop(_ on: Bool = true) -> some View {
        if on {
            anchorPreference(key: LineStopsKey.self, value: .bounds) { [LineStop(bounds: $0)] }
        } else {
            self
        }
    }
}

/// The project line: it connects the markers from top to bottom, with a gap around each,
/// so no background has to cover it.
private struct ProjectLine: View {
    let stops: [LineStop]
    let color: Color

    private let gap: CGFloat = 3

    var body: some View {
        GeometryReader { proxy in
            Path { p in
                let rects = stops.map { proxy[$0.bounds] }
                for i in rects.indices.dropFirst() {
                    let a = rects[i - 1], b = rects[i]
                    let top = a.maxY + gap, bottom = b.minY - gap
                    guard bottom > top else { continue }
                    p.move(to: CGPoint(x: a.midX, y: top))
                    p.addLine(to: CGPoint(x: a.midX, y: bottom))
                }
            }
            .stroke(color, lineWidth: 2)
        }
        .allowsHitTesting(false)
    }
}

/// The agent's logo, tinted in the agent's color.
struct AgentIcon: View {
    let agent: Agent
    let size: CGFloat
    /// nil: the agent's own color.
    var tint: Color? = nil

    var body: some View {
        Group {
            if let icon = agent.icon {
                Image(nsImage: icon)
                    .renderingMode(.template)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
            } else {
                Circle()
            }
        }
        .foregroundStyle(tint ?? Color(nsColor: agent.color))
        .frame(width: size, height: size)
        .help(agent.name)
    }
}

/// Finds the tabs that need input but are scrolled out of the sidebar's visible area
/// (above the title bar inset or below the New Tab bar).
final class HiddenWaitingTabs: ObservableObject {
    struct Hidden: Equatable {
        /// The nearest hidden tab in each direction, and how many tabs are hidden there.
        var above: UUID?
        var aboveCount = 0
        var below: UUID?
        var belowCount = 0
    }

    @Published private(set) var hidden = Hidden()
    private var frames: [UUID: CGRect] = [:]
    /// Project headers by group root: the place of the tabs of a collapsed project. The
    /// header of the part "Other" has the key `SessionStore.otherAnchor`.
    private var headers: [String: CGRect] = [:]
    private var viewport = CGRect.infinite
    private weak var store: SessionStore?
    private var subscription: AnyCancellable?

    func attach(_ store: SessionStore) {
        guard self.store !== store else { return }
        self.store = store
        // The store changes when a tab starts or stops to need input.
        subscription = store.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.update() }
        update()
    }

    func setFrame(_ frame: CGRect, for id: UUID) { frames[id] = frame; update() }
    func removeFrame(for id: UUID) { frames[id] = nil; update() }
    func setHeaderFrame(_ frame: CGRect, for root: String) { headers[root] = frame; update() }
    func setViewport(_ frame: CGRect) { viewport = frame; update() }

    private func update() {
        guard let store else { return }
        // Row and viewport frames are global: they stay correct while the list scrolls.
        // The scroll view's frame already excludes the title bar and the New Tab bar
        // (its safe area insets lie outside of it).
        let top = viewport.minY, bottom = viewport.maxY
        var h = Hidden()
        var place = frames
        let anchor = store.hiddenAnchors()
        for s in store.sessions { if let anchor = anchor(s.groupRoot) { place[s.id] = headers[anchor] } }
        for s in store.sessions where s.activity.wantsUser {
            guard let f = place[s.id] else { continue }
            if f.midY < top {
                h.aboveCount += 1
                if h.above.flatMap({ place[$0] }).map({ f.midY > $0.midY }) ?? true { h.above = s.id }
            } else if f.midY > bottom {
                h.belowCount += 1
                if h.below.flatMap({ place[$0] }).map({ f.midY < $0.midY }) ?? true { h.below = s.id }
            }
        }
        if h != hidden { hidden = h }
    }
}

/// A small capsule at the top or bottom edge of the sidebar: tabs that need input are
/// scrolled out of view there. A click selects the nearest of them.
private struct WaitingHint: View {
    @ObservedObject var tracker: HiddenWaitingTabs
    let edge: VerticalEdge
    let select: (UUID) -> Void

    var body: some View {
        let id = edge == .top ? tracker.hidden.above : tracker.hidden.below
        let count = edge == .top ? tracker.hidden.aboveCount : tracker.hidden.belowCount
        ZStack {
            if let id {
                Button { select(id) } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "bell.fill").foregroundStyle(.orange)
                        Text("\(count)").monospacedDigit()
                        Image(systemName: edge == .top ? "chevron.up" : "chevron.down")
                            .font(.system(size: 9, weight: .bold))
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(.regularMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.orange.opacity(0.6), lineWidth: 1))
                    .shadow(color: .black.opacity(0.15), radius: 3, y: 1)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .focusable(false)
                .help(count == 1 ? "A tab \(edge == .top ? "above" : "below") needs your input"
                                 : "\(count) tabs \(edge == .top ? "above" : "below") need your input")
                .transition(.opacity.combined(with: .scale(scale: 0.8)))
            }
        }
        .animation(.easeOut(duration: 0.15), value: id)
    }
}

/// A mask that hides content under the title bar and the bottom bar, with a short fade.
private struct EdgeFade: View {
    let insets: EdgeInsets

    var body: some View {
        VStack(spacing: 0) {
            fade(insets.top, from: .top)
            Color.black
            fade(insets.bottom, from: .bottom)
        }
        .ignoresSafeArea()
    }

    @ViewBuilder
    private func fade(_ inset: CGFloat, from edge: UnitPoint) -> some View {
        if inset > 0 {
            let gradient = LinearGradient(colors: [.clear, .black], startPoint: edge,
                                          endPoint: edge == .top ? .bottom : .top)
            VStack(spacing: 0) {
                // Fully opaque again at the first row (6 pt below the inset).
                if edge == .top { Color.clear.frame(height: max(0, inset - 6)) }
                gradient.frame(height: 12)
                if edge == .bottom { Color.clear.frame(height: max(0, inset - 6)) }
            }
        }
    }
}
