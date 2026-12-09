import AppKit
import SwiftUI
import TattleCore

/// Turns the app's own SwiftUI views into PNG files. No screen capture, so no screen-recording
/// permission: the views are drawn off-screen from the same data the panel shows.
@MainActor
enum Renderer {
    static func png<V: View>(_ view: V, scale: CGFloat) -> Data? {
        let renderer = ImageRenderer(content: view)
        renderer.scale = scale
        guard let image = renderer.cgImage else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }

    static func receiptPNG(_ receipt: Receipt) -> Data? {
        png(ReceiptView(receipt: receipt), scale: 3)
    }

    static func menuPNG(_ snapshot: MenuSnapshot, known: KnownHosts) -> Data? {
        png(MenuPanel(snapshot: snapshot, known: known), scale: 2)
    }

    /// The size the dropdown under the menu-bar icon asks for. macOS makes that window as large
    /// as its content asks to be, so this is the question it puts to the view.
    static func dropdownSize(_ snapshot: MenuSnapshot, known: KnownHosts) -> CGSize {
        NSHostingView(rootView: DropdownPanel(snapshot: snapshot, known: known)).fittingSize
    }

    /// The smallest height the dropdown lets itself be squeezed to.
    static func dropdownSmallestHeight(_ snapshot: MenuSnapshot, known: KnownHosts) -> CGFloat {
        let controller = NSHostingController(rootView: DropdownPanel(snapshot: snapshot, known: known))
        return controller.sizeThatFits(in: CGSize(width: Theme.panelWidth, height: 0)).height
    }

    /// The same panel with nothing cut off and nothing scrolling.
    static func fullSize(_ snapshot: MenuSnapshot, known: KnownHosts) -> CGSize {
        NSHostingView(rootView: MenuPanel(snapshot: snapshot, known: known)).fittingSize
    }
}

/// `TattleBar --render-...`: draw pictures from the recorded data and exit, without starting the app.
///
///   --render-menu OUT.png      the panel, as of --at (default: just after the last activity)
///   --render-receipt OUT.png   a session receipt; --md OUT.md writes the markdown too
///   --render-frames DIR        the panel at --frames moments from first to last activity
///   --render-dropdown-size     print the size of the dropdown under the menu-bar icon, in points
///
///   --home DIR       data folder (default: the app-support folder, or $TATTLE_HOME)
///   --scope latest|all
///   --agent LABEL, --session ID   which session the receipt is for (default: the most recent)
///   --at ISO8601     moment to draw the panel at
///   --frames N       number of frames (default 40)
@MainActor
enum RenderCLI {
    static func run(_ arguments: [String]) -> Never {
        var values: [String: String] = [:]
        var index = 1
        while index < arguments.count {
            let name = arguments[index]
            if name.hasPrefix("--"), index + 1 < arguments.count, !arguments[index + 1].hasPrefix("--") {
                values[name] = arguments[index + 1]
                index += 2
            } else {
                values[name] = ""
                index += 1
            }
        }

        let directory = values["--home"].map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath, isDirectory: true) }
            ?? Storage.defaultDirectory()
        guard let storage = try? Storage(directory: directory) else { die("cannot open \(directory.path)") }
        // A running app holds open connections in memory. Ask it; fall back to the file on disk.
        var records = storage.loadRecords()
        if let runtime = ProxyRuntime.running(in: directory),
           let response = ControlClient(runtime: runtime).request("records"), response.status == 200,
           let live = try? ControlAPI.decoder().decode([ConnectionRecord].self, from: response.body) {
            records = live
        }
        guard !records.isEmpty else { die("no recorded connections in \(directory.path)") }
        let known = KnownHosts.loadDefault(appSupport: directory)
        let scope = SummaryScope(rawValue: values["--scope"] ?? "latest") ?? .latest
        let port = storage.readRuntime()?.port
        let blocked = storage.loadBlockedHosts()
        let first = records.map(\.start).min() ?? Date()
        let last = records.map(\.lastActivity).max() ?? Date()

        func snapshot(at moment: Date) -> MenuSnapshot {
            MenuSnapshot(
                agents: Summarizer.agents(from: Summarizer.replay(records, at: moment), scope: scope),
                scope: scope,
                blockedPatterns: blocked,
                port: port,
                now: moment
            )
        }

        if let path = values["--render-menu"] {
            let moment = values["--at"].flatMap(Storage.date(fromTimestamp:)) ?? last.addingTimeInterval(2)
            guard let data = Renderer.menuPNG(snapshot(at: moment), known: known) else { die("could not render the panel") }
            write(data, to: path)
            print("panel: \(path) (\(records.count) recorded connections, as of \(Storage.timestamp(moment)))")
        }

        if values["--render-dropdown-size"] != nil {
            // Three moments: everything recorded, only the first connection, and nothing yet.
            let moments = [
                ("all recorded data", last.addingTimeInterval(2)),
                ("first connection only", first.addingTimeInterval(0.001)),
                ("nothing recorded yet", first.addingTimeInterval(-1)),
            ]
            for (label, moment) in moments {
                let shot = snapshot(at: moment)
                let dropdown = Renderer.dropdownSize(shot, known: known)
                let full = Renderer.fullSize(shot, known: known)
                let smallest = Renderer.dropdownSmallestHeight(shot, known: known)
                print("dropdown, \(label): asks for \(Int(dropdown.width)) x \(Int(dropdown.height)) points, can be squeezed to \(Int(smallest)); everything at full height: \(Int(full.height))")
            }
        }

        if let path = values["--render-receipt"] {
            var summary: AgentSummary?
            if let session = values["--session"] {
                summary = Summarizer.session(session, from: records)
            } else {
                let agents = Summarizer.agents(from: records, scope: scope)
                summary = values["--agent"].flatMap { label in agents.first { $0.agent == label } } ?? agents.first
            }
            guard let summary else { die("no such agent or session") }
            let receipt = Receipt(summary: summary, knownHosts: known)
            guard let data = Renderer.receiptPNG(receipt) else { die("could not render the receipt") }
            write(data, to: path)
            if let markdownPath = values["--md"] {
                write(Data(receipt.markdown().utf8), to: markdownPath)
            }
            print("receipt: \(path) (\(receipt.headline))")
        }

        if let path = values["--render-frames"] {
            let count = max(2, Int(values["--frames"] ?? "") ?? 40)
            let folder = URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let span = last.timeIntervalSince(first) + 1.5
            for frame in 0..<count {
                let moment = first.addingTimeInterval(span * Double(frame) / Double(count - 1))
                guard let data = Renderer.menuPNG(snapshot(at: moment), known: known) else { continue }
                let name = String(format: "frame-%04d.png", frame + 1)
                try? data.write(to: folder.appendingPathComponent(name))
            }
            print("frames: \(count) in \(folder.path), real time span \(Format.duration(span))")
        }
        exit(0)
    }

    private static func write(_ data: Data, to path: String) {
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        do {
            try data.write(to: url)
        } catch {
            die("could not write \(url.path): \(error.localizedDescription)")
        }
    }

    private static func die(_ message: String) -> Never {
        FileHandle.standardError.write(Data(("TattleBar: " + message + "\n").utf8))
        exit(1)
    }
}
