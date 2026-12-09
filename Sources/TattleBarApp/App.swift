import AppKit
import SwiftUI
import TattleCore

@main
enum Entry {
    @MainActor
    static func main() {
        let arguments = CommandLine.arguments
        if arguments.contains("--version") {
            print("TattleBar \(Tattle.version)")
            exit(0)
        }
        if arguments.contains(where: { $0.hasPrefix("--render-") }) {
            RenderCLI.run(arguments)
        }
        TattleBarApp.main()
    }
}

struct TattleBarApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel.shared

    var body: some Scene {
        MenuBarExtra {
            DropdownPanel(snapshot: model.snapshot, known: model.known, actions: model.actions)
        } label: {
            // Shows how many connections are open right now, when there are any.
            HStack(spacing: 3) {
                Image(systemName: "dot.radiowaves.left.and.right")
                if model.activeConnections > 0 {
                    Text("\(model.activeConnections)")
                }
            }
        }
        .menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var signalSources: [DispatchSourceSignal] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        // `kill` should shut down as cleanly as Quit does: open tunnels reach the log.
        for number in [SIGTERM, SIGINT] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { NSApp.terminate(nil) }
            source.resume()
            signalSources.append(source)
        }
        // Started by hand (Finder, Spotlight, Siri, `tattle show`): show the window, so that
        // opening the app visibly does something. `tattle run` starts it with --background.
        if !CommandLine.arguments.contains("--background") {
            MainActor.assumeIsolated { PanelWindow.shared.show() }
        }
    }

    /// Opened again while already running. Without this nothing would appear at all: the app
    /// has no Dock icon and no other window, and its menu-bar icon is easy to miss.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        MainActor.assumeIsolated { PanelWindow.shared.show() }
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { AppModel.shared.shutdown() }
    }
}

/// Owns the proxy and feeds the panel. The proxy reports from its own queue; the panel refreshes
/// on a short timer, and only when something changed.
@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    @Published private(set) var snapshot = MenuSnapshot()
    @Published private(set) var activeConnections = 0

    let known: KnownHosts
    private let runtime: ProxyRuntime?
    private let dirty = DirtyFlag()
    private var timer: Timer?
    private var scope: SummaryScope = .latest
    private var pendingBlock: String?
    private var notice: String?
    private var noticeExpires: Date?
    private var startError: String?
    private var port: UInt16?

    private init() {
        var runtime: ProxyRuntime?
        do {
            let candidate = try ProxyRuntime()
            if let other = ProxyRuntime.running(in: candidate.storage.directory) {
                startError = "Another TattleBar proxy is already running (pid \(other.pid), port \(other.port)). Quit it first."
            } else {
                port = try candidate.start().port
                runtime = candidate
            }
        } catch {
            startError = "Could not start the proxy: \(error)"
        }
        self.runtime = runtime
        known = runtime?.knownHosts ?? KnownHosts.loadDefault(appSupport: Storage.defaultDirectory())

        let flag = dirty
        runtime?.store.onChange = { flag.set() }
        runtime?.rules.onChange = { _ in flag.set() }
        refresh()
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private var ticks = 0

    private func tick() {
        ticks += 1
        if let expires = noticeExpires, Date() > expires {
            notice = nil
            noticeExpires = nil
            dirty.set()
        }
        // "12s ago" labels need a refresh every couple of seconds even when nothing moved.
        if dirty.take() || ticks % 4 == 0 {
            refresh()
        }
    }

    private func refresh() {
        let records = runtime?.store.records() ?? []
        let agents = Summarizer.agents(from: records, scope: scope)
        activeConnections = records.filter(\.isActive).count
        snapshot = MenuSnapshot(
            agents: agents,
            scope: scope,
            blockedPatterns: runtime?.rules.hosts ?? [],
            port: port,
            error: startError,
            now: Date(),
            pendingBlock: pendingBlock,
            notice: notice,
            runCommand: runCommand
        )
    }

    /// The bundled command, with its full path, so it works without touching PATH or shell profiles.
    var runCommand: String {
        let bundled = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/tattle").path
        let path = FileManager.default.isExecutableFile(atPath: bundled) ? bundled : "tattle"
        let quoted = path.contains(" ") ? "\"\(path)\"" : path
        return "\(quoted) run claude"
    }

    var actions: MenuActions {
        MenuActions(
            setScope: { [weak self] scope in
                self?.scope = scope
                self?.refresh()
            },
            requestBlock: { [weak self] host in
                self?.pendingBlock = host
                self?.refresh()
            },
            confirmBlock: { [weak self] in
                guard let self, let host = self.pendingBlock else { return }
                self.runtime?.block(host)
                self.pendingBlock = nil
                self.refresh()
            },
            cancelBlock: { [weak self] in
                self?.pendingBlock = nil
                self?.refresh()
            },
            unblock: { [weak self] host in
                self?.runtime?.unblock(host)
                self?.refresh()
            },
            receipt: { [weak self] agent in
                self?.exportReceipt(for: agent)
            },
            copyCommand: { [weak self] in
                guard let self else { return }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(self.runCommand, forType: .string)
                self.show("Copied. Paste it in a terminal to start Claude Code through the proxy.")
            },
            clear: { [weak self] in
                self?.runtime?.store.clear()
                self?.show("Cleared recorded connections.")
            },
            quit: {
                NSApp.terminate(nil)
            }
        )
    }

    private func show(_ message: String) {
        notice = message
        noticeExpires = Date().addingTimeInterval(6)
        refresh()
    }

    /// Writes the receipt as PNG and markdown into the app's own folder, copies the picture,
    /// and shows the files in Finder.
    private func exportReceipt(for agent: AgentSummary) {
        guard let runtime else { return }
        let receipt = Receipt(summary: agent, knownHosts: known)
        let folder = runtime.storage.receiptsURL
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let base = "receipt-\(agent.agent)-\(formatter.string(from: receipt.start))"
        let pngURL = folder.appendingPathComponent(base + ".png")
        let markdownURL = folder.appendingPathComponent(base + ".md")
        guard let png = Renderer.receiptPNG(receipt) else {
            show("Could not draw the receipt.")
            return
        }
        do {
            try png.write(to: pngURL)
            try Data(receipt.markdown().utf8).write(to: markdownURL)
        } catch {
            show("Could not save the receipt: \(error.localizedDescription)")
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setData(png, forType: .png)
        NSWorkspace.shared.activateFileViewerSelecting([pngURL, markdownURL])
        show("Receipt saved and copied: \(receipt.headline)")
    }

    func shutdown() {
        timer?.invalidate()
        runtime?.stop()
    }
}

/// Set from any thread, read on the main thread.
final class DirtyFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = true

    func set() {
        lock.lock()
        value = true
        lock.unlock()
    }

    func take() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let was = value
        value = false
        return was
    }
}
