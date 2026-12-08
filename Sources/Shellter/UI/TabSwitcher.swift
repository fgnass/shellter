import AppKit
import SwiftUI

/// ⌃Tab switches tabs like ⌘Tab switches apps: a short press goes back to the last tab;
/// with ⌃ held, each Tab goes one tab further back (⇧ goes forward) and a panel shows the
/// list. Releasing ⌃ selects the tab. Only that tab moves to the front of the list.
final class TabSwitcher {
    private let store: SessionStore
    private let model = SwitcherModel()
    private var panel: NSPanel?
    private weak var window: NSWindow?

    /// The panel shows only when ⌃ stays down this long, so a short press does not flash it.
    private static let panelDelay: TimeInterval = 0.18

    init(store: SessionStore) {
        self.store = store
    }

    var isActive: Bool { !model.items.isEmpty }

    /// Handles ⌃Tab, ⌃⇧Tab, the release of ⌃ and Escape. Returns true for events it used.
    func handle(_ event: NSEvent, in window: NSWindow) -> Bool {
        switch event.type {
        case .keyDown:
            let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if event.keyCode == 48, mods.contains(.control), mods.isDisjoint(with: [.command, .option]) {
                step(mods.contains(.shift) ? -1 : 1, in: window)
                return true
            }
            if isActive, event.keyCode == 53 { cancel(); return true }   // Escape
            if isActive { commit() }   // any other key: take the tab, then let the key through
            return false
        case .flagsChanged:
            if isActive, !event.modifierFlags.contains(.control) { commit() }
            return false
        default:
            return false
        }
    }

    func cancel() {
        model.items = []
        closePanel()
    }

    private func step(_ delta: Int, in window: NSWindow) {
        if !isActive {
            let list = store.recentSessions
            guard list.count > 1 else { return }
            self.window = window
            model.items = list.map { SwitcherModel.Item(session: $0, project: store.projectName(of: $0)) }
            model.index = 0
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.panelDelay) { [weak self] in
                guard let self, self.isActive, self.panel == nil else { return }
                self.showPanel()
            }
        }
        let n = model.items.count
        model.index = (model.index + delta + n) % n
    }

    private func commit() {
        let target = model.items.indices.contains(model.index) ? model.items[model.index].session : nil
        cancel()
        if let target, target.id != store.selectedID { store.select(target) }
    }

    private func showPanel() {
        guard let window else { return }
        let rows = CGFloat(min(model.items.count, SwitcherList.maxRows))
        let size = NSSize(width: 520, height: SwitcherList.headerHeight + rows * PanelTabRow.height + 12)
        let f = window.frame
        let origin = NSPoint(x: f.midX - size.width / 2, y: f.maxY - 90 - size.height)
        let p = NSPanel(contentRect: NSRect(origin: origin, size: size),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.appearance = window.effectiveAppearance   // dark with a dark theme, as the window
        p.ignoresMouseEvents = true
        let host = NSHostingView(rootView: SwitcherList(model: model))
        host.frame = NSRect(origin: .zero, size: size)
        host.autoresizingMask = [.width, .height]
        p.contentView = host
        window.addChildWindow(p, ordered: .above)
        p.orderFront(nil)
        panel = p
    }

    private func closePanel() {
        guard let p = panel else { return }
        panel = nil
        p.parent?.removeChildWindow(p)
        p.orderOut(nil)
    }
}

final class SwitcherModel: ObservableObject {
    struct Item: Identifiable {
        let session: Session
        let project: String
        var id: UUID { session.id }
    }

    @Published var items: [Item] = []
    @Published var index = 0
}

private struct SwitcherList: View {
    static let headerHeight: CGFloat = 30
    static let maxRows = 10

    @ObservedObject var model: SwitcherModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Recent Tabs")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 14)
                .frame(height: Self.headerHeight, alignment: .bottom)
                .padding(.bottom, 4)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(Array(model.items.enumerated()), id: \.element.id) { i, item in
                            PanelTabRow(session: item.session, project: item.project, highlighted: i == model.index)
                                .id(item.id)
                        }
                    }
                    .padding(.horizontal, 6)
                }
                .scrollIndicators(.never)
                .onChange(of: model.index) { _, i in
                    if model.items.indices.contains(i) { proxy.scrollTo(model.items[i].id) }
                }
            }
        }
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(PanelBackground())
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.12)))
    }
}
