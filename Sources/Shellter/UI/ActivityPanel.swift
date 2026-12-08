import AppKit
import Combine
import SwiftUI

/// The activity list (⇧⌘J): all tabs that wait for you, failed or work, the most urgent
/// first, with the message of their program. A panel over the top of the main window.
final class ActivityPanel: NSObject, NSWindowDelegate {
    private let store: SessionStore
    private var panel: KeyPanel?
    private var model: ActivityModel?

    init(store: SessionStore) {
        self.store = store
    }

    var isShown: Bool { panel != nil }

    func toggle(over window: NSWindow?) {
        if isShown { close() } else { show(over: window) }
    }

    func show(over window: NSWindow?) {
        guard let window, panel == nil else { return }
        let model = ActivityModel(store: store)
        let view = ActivityList(model: model,
                                open: { [weak self] s in self?.open(s) },
                                close: { [weak self] in self?.close() })
        let rows = CGFloat(max(1, min(model.items.count, ActivityList.maxRows)))
        let size = NSSize(width: 520, height: ActivityList.headerHeight + rows * ActivityList.rowHeight + 12)
        let frame = window.frame
        let origin = NSPoint(x: frame.midX - size.width / 2, y: frame.maxY - 90 - size.height)

        let p = KeyPanel(contentRect: NSRect(origin: origin, size: size),
                         styleMask: [.borderless, .fullSizeContentView], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false   // the window shadow is square; the glass draws its own edge
        p.appearance = window.effectiveAppearance   // dark with a dark theme, as the window
        p.level = .floating
        p.delegate = self
        let host = NSHostingView(rootView: view)
        host.frame = NSRect(origin: .zero, size: size)
        host.autoresizingMask = [.width, .height]
        p.contentView = host
        window.addChildWindow(p, ordered: .above)
        p.makeKeyAndOrderFront(nil)
        panel = p
        self.model = model
    }

    func close() {
        guard let p = panel else { return }
        panel = nil
        model = nil
        p.delegate = nil
        p.parent?.removeChildWindow(p)
        p.orderOut(nil)
    }

    private func open(_ s: Session) {
        let main = panel?.parent
        close()
        store.select(s)
        main?.makeKeyAndOrderFront(nil)
    }

    func windowDidResignKey(_ notification: Notification) {
        close()
    }
}

/// A borderless panel that can take the keyboard.
private final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// The tabs in the list. Refreshes once a second, as the states change without an event.
final class ActivityModel: ObservableObject {
    struct Item: Identifiable {
        let session: Session
        let project: String
        var id: UUID { session.id }
    }

    @Published private(set) var items: [Item] = []
    private let store: SessionStore
    private var timer: AnyCancellable?

    init(store: SessionStore) {
        self.store = store
        refresh()
        timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
            .sink { [weak self] _ in self?.refresh() }
    }

    func refresh() {
        var list: [Item] = []
        for g in store.groups {
            for s in g.sessions where s.activity != .idle {
                list.append(Item(session: s, project: g.name))
            }
        }
        // Most urgent first; the sidebar order within the same state (the sort is stable).
        let next = list.enumerated().sorted { a, b in
            let ua = a.element.session.activity.urgency, ub = b.element.session.activity.urgency
            return ua != ub ? ua > ub : a.offset < b.offset
        }.map(\.element)
        if next.map(\.id) != items.map(\.id) { items = next }
    }
}

struct ActivityList: View {
    static var rowHeight: CGFloat { PanelTabRow.height }
    static let headerHeight: CGFloat = 30
    static let maxRows = 8

    @ObservedObject var model: ActivityModel
    let open: (Session) -> Void
    let close: () -> Void
    @State private var highlighted: UUID?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Activity")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 14)
                .frame(height: Self.headerHeight, alignment: .bottom)
                .padding(.bottom, 4)
            if model.items.isEmpty {
                Text("No tab waits for you, and no program works.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(model.items) { item in
                                PanelTabRow(session: item.session, project: item.project,
                                            highlighted: item.id == current)
                                    .id(item.id)
                                    .contentShape(Rectangle())
                                    .onTapGesture { open(item.session) }
                                    .onHover { if $0 { highlighted = item.id } }
                            }
                        }
                        .padding(.horizontal, 6)
                    }
                    .onChange(of: highlighted) { _, id in
                        if let id { proxy.scrollTo(id) }
                    }
                }
            }
        }
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .modifier(PanelBackground())
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onAppear { focused = true }
        .onKeyPress(.upArrow) { move(-1); return .handled }
        .onKeyPress(.downArrow) { move(1); return .handled }
        .onKeyPress(.return) {
            if let id = current, let item = model.items.first(where: { $0.id == id }) { open(item.session) }
            return .handled
        }
        .onKeyPress(.escape) { close(); return .handled }
    }

    /// The highlighted row: the first one until the user moves.
    private var current: UUID? {
        if let highlighted, model.items.contains(where: { $0.id == highlighted }) { return highlighted }
        return model.items.first?.id
    }

    private func move(_ delta: Int) {
        let ids = model.items.map(\.id)
        guard !ids.isEmpty else { return }
        let i = current.flatMap { ids.firstIndex(of: $0) } ?? 0
        highlighted = ids[min(max(i + delta, 0), ids.count - 1)]
    }
}

/// A tab in a panel list: project icon, title, project and message, status symbol.
struct PanelTabRow: View {
    @ObservedObject var session: Session
    let project: String
    let highlighted: Bool
    static let height: CGFloat = 44

    var body: some View {
        let message = session.programStatus.summary?.message
        HStack(spacing: 10) {
            ProjectIcon(image: session.dirIcon, name: project, key: session.groupRoot, size: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(session.title)
                    .font(.system(size: 13))
                    .lineLimit(1)
                Text([project, message].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            StatusBadge(state: session.activity, message: message)
        }
        .padding(.horizontal, 8)
        .frame(height: PanelTabRow.height)
        .background(RoundedRectangle(cornerRadius: 7)
            .fill(highlighted ? Color.primary.opacity(0.1) : .clear))
    }
}

/// The background of the panels: Liquid Glass on macOS 26, like the app switcher of macOS;
/// before, the background color of the terminal theme, as the sidebar has it.
struct PanelBackground: ViewModifier {
    @ObservedObject private var chrome = WindowChrome.shared
    static let radius: CGFloat = 18

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Self.radius)
        if #available(macOS 26, *) {
            content.glassEffect(.regular, in: shape)
        } else {
            content
                .background(shape.fill(Color(nsColor: chrome.background)))
                .overlay(shape.strokeBorder(.primary.opacity(0.12)))
        }
    }
}
