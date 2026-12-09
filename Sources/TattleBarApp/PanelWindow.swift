import AppKit
import SwiftUI
import TattleCore

/// The panel as an ordinary window.
///
/// The menu-bar icon is one way in, but it is small, it is easy to miss among other icons, and
/// macOS hides it when the menu bar is full (next to a notch that happens quickly). So opening
/// TattleBar by hand, from Finder, Spotlight, Siri or `tattle show`, shows this window: the same
/// panel, fed by the same model. Closing it leaves the app running in the menu bar.
@MainActor
final class PanelWindow {
    static let shared = PanelWindow()

    private var window: NSWindow?

    private init() {}

    func show() {
        let window = self.window ?? make()
        self.window = window
        if !window.isVisible { place(window) }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        // The app may not be allowed to take the focus (it is the user's to give). Show the
        // window anyway.
        window.orderFrontRegardless()
    }

    private func make() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: Theme.panelWidth, height: 480),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "TattleBar"
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.tabbingMode = .disallowed
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(Theme.background)
        window.titlebarAppearsTransparent = true
        // Opened again from another Space: come to the user instead of pulling them away.
        window.collectionBehavior = [.moveToActiveSpace]
        // The panel has one width. Only the height is the user's to change.
        window.contentMinSize = NSSize(width: Theme.panelWidth, height: 260)
        window.contentMaxSize = NSSize(width: Theme.panelWidth, height: 4000)

        let host = NSHostingView(rootView: WindowContent(model: AppModel.shared))
        host.sizingOptions = []
        window.contentView = host
        return window
    }

    /// As tall as the panel's content, within the screen the pointer is on, near its top.
    private func place(_ window: NSWindow) {
        let pointer = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }) ?? NSScreen.main else { return }
        let visible = screen.visibleFrame

        let model = AppModel.shared
        let natural = NSHostingView(rootView: MenuPanel(snapshot: model.snapshot, known: model.known)).fittingSize.height
        let height = min(max(natural, 320), visible.height - 120, 860)
        window.setContentSize(NSSize(width: Theme.panelWidth, height: height))

        let frame = window.frame
        window.setFrameOrigin(NSPoint(
            x: (visible.midX - frame.width / 2).rounded(),
            y: (visible.maxY - 60 - frame.height).rounded()
        ))
    }
}

private struct WindowContent: View {
    @ObservedObject var model: AppModel

    var body: some View {
        MenuPanel(snapshot: model.snapshot, known: model.known, actions: model.actions, scrolls: true, fillsHeight: true)
    }
}
