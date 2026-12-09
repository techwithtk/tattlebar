import SwiftUI
import TattleCore

/// Everything the panel shows, as plain data. The live app and the picture renderer both build one.
struct MenuSnapshot {
    var agents: [AgentSummary] = []
    var scope: SummaryScope = .latest
    var blockedPatterns: [String] = []
    var port: UInt16?
    var error: String?
    var now = Date()
    var pendingBlock: String?
    var notice: String?
    var runCommand = "tattle run claude"

    func isBlocked(_ host: String) -> Bool {
        blockedPatterns.contains { HostPattern.matches(pattern: $0, host: host) }
    }
}

struct MenuActions {
    var setScope: (SummaryScope) -> Void = { _ in }
    var requestBlock: (String) -> Void = { _ in }
    var confirmBlock: () -> Void = {}
    var cancelBlock: () -> Void = {}
    var unblock: (String) -> Void = { _ in }
    var receipt: (AgentSummary) -> Void = { _ in }
    var copyCommand: () -> Void = {}
    var clear: () -> Void = {}
    var quit: () -> Void = {}
}

/// What opens under the menu-bar icon.
struct DropdownPanel: View {
    let snapshot: MenuSnapshot
    let known: KnownHosts
    var actions = MenuActions()

    var body: some View {
        MenuPanel(snapshot: snapshot, known: known, actions: actions, scrolls: true)
    }
}

struct MenuPanel: View {
    let snapshot: MenuSnapshot
    let known: KnownHosts
    var actions = MenuActions()
    /// The live panel scrolls. Pictures are rendered at full height instead.
    var scrolls = false
    /// In a window the panel takes the window's height: the list stretches and the footer stays
    /// at the bottom. Under the menu-bar icon it is as tall as its content, up to a limit.
    var fillsHeight = false

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(Theme.stroke)
            if let error = snapshot.error {
                errorBanner(error)
            }
            if snapshot.agents.isEmpty {
                emptyState
                if fillsHeight { Spacer(minLength: 0) }
            } else if scrolls {
                ScrollView(.vertical) { agentList }
                    .frame(maxHeight: fillsHeight ? .infinity : 560)
            } else {
                agentList
            }
            Divider().overlay(Theme.stroke)
            footer
        }
        .frame(width: Theme.panelWidth)
        // Outside a window the panel has exactly one height: its content's, with the list capped
        // at 560. Without this the list, a scroll view, can be squeezed to nothing, and macOS 27
        // opened the dropdown under the menu-bar icon that way: title and footer, no list.
        .fixedSize(horizontal: false, vertical: !fillsHeight)
        .frame(maxHeight: fillsHeight ? .infinity : nil, alignment: .top)
        .background(Theme.background)
        .environment(\.colorScheme, .dark)
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "dot.radiowaves.left.and.right")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.up)
            Text("TattleBar")
                .font(Theme.ui(15, .bold))
                .foregroundStyle(Theme.text)
            if let port = snapshot.port {
                HStack(spacing: 5) {
                    Circle().fill(Theme.live).frame(width: 6, height: 6)
                    Text("127.0.0.1:\(String(port))")
                        .font(Theme.mono(11))
                        .foregroundStyle(Theme.secondary)
                }
            }
            Spacer(minLength: 8)
            scopeSwitch
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    private var scopeSwitch: some View {
        HStack(spacing: 2) {
            scopeButton("Latest run", .latest)
            scopeButton("All time", .all)
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.white.opacity(0.06)))
    }

    private func scopeButton(_ title: String, _ scope: SummaryScope) -> some View {
        let selected = snapshot.scope == scope
        return Button {
            actions.setScope(scope)
        } label: {
            Text(title)
                .font(Theme.ui(11.5, selected ? .semibold : .regular))
                .foregroundStyle(selected ? Theme.text : Theme.secondary)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(selected ? Theme.cardRaised : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func errorBanner(_ message: String) -> some View {
        Text(message)
            .font(Theme.ui(12))
            .foregroundStyle(Theme.blocked)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(Theme.blocked.opacity(0.10))
    }

    // MARK: Body

    private var agentList: some View {
        VStack(spacing: 10) {
            ForEach(snapshot.agents) { agent in
                AgentCard(agent: agent, snapshot: snapshot, known: known, actions: actions)
            }
        }
        .padding(10)
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("No traffic yet")
                .font(Theme.ui(14, .semibold))
                .foregroundStyle(Theme.text)
            Text("Start an agent through the proxy. Only that command is affected: nothing system-wide changes.")
                .font(Theme.ui(12))
                .foregroundStyle(Theme.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Text(snapshot.runCommand)
                    .font(Theme.mono(11.5))
                    .foregroundStyle(Theme.up)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("Copy", action: actions.copyCommand)
                    .buttonStyle(QuietButtonStyle())
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.card))
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Footer

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let notice = snapshot.notice {
                Text(notice)
                    .font(Theme.ui(11.5))
                    .foregroundStyle(Theme.live)
                    .lineLimit(2)
            }
            HStack(spacing: 6) {
                Text("Hosts and bytes only. Never content.")
                    .font(Theme.ui(11))
                    .foregroundStyle(Theme.tertiary)
                    .lineLimit(1)
                    .fixedSize()
                Spacer(minLength: 6)
                Button("Copy command", action: actions.copyCommand).buttonStyle(QuietButtonStyle())
                Button("Clear", action: actions.clear).buttonStyle(QuietButtonStyle())
                Button("Quit", action: actions.quit).buttonStyle(QuietButtonStyle())
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

// MARK: One agent

struct AgentCard: View {
    let agent: AgentSummary
    let snapshot: MenuSnapshot
    let known: KnownHosts
    let actions: MenuActions

    private var telemetryHosts: Int {
        agent.hosts.filter { known.isTelemetry($0.host) }.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 7) {
                titleRow
                totalsRow
                ActivityBars(values: agent.timeline, color: Theme.up)
                    .frame(height: 22)
                    .padding(.top, 1)
            }
            .padding(.horizontal, 12)
            .padding(.top, 11)
            .padding(.bottom, 10)

            ForEach(agent.hosts) { host in
                Divider().overlay(Theme.stroke)
                HostRow(host: host, snapshot: snapshot, known: known.lookup(host.host), actions: actions)
            }
        }
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Theme.stroke, lineWidth: 1))
    }

    private var titleRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if agent.active > 0 {
                Circle().fill(Theme.live).frame(width: 7, height: 7).offset(y: -1)
            }
            Text(AgentNames.display(for: agent.agent))
                .font(Theme.ui(14.5, .bold))
                .foregroundStyle(Theme.text)
                .lineLimit(1)
            Text(subtitle)
                .font(Theme.ui(11.5))
                .foregroundStyle(Theme.tertiary)
                .lineLimit(1)
            Spacer(minLength: 6)
            Button {
                actions.receipt(agent)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "doc.text")
                        .font(.system(size: 10.5, weight: .semibold))
                    Text("Receipt")
                }
            }
            .buttonStyle(QuietButtonStyle(color: Theme.text))
        }
    }

    private var subtitle: String {
        var parts: [String] = []
        if agent.sessions > 1 {
            parts.append("\(agent.sessions) runs")
        } else {
            parts.append(Format.duration(agent.duration))
        }
        parts.append(agent.active > 0 ? "live" : Format.ago(agent.lastSeen, now: snapshot.now))
        return parts.joined(separator: " · ")
    }

    private var totalsRow: some View {
        HStack(spacing: 10) {
            Text(Format.count(agent.hosts.count, "host"))
                .foregroundStyle(Theme.text)
            amount("↑", agent.bytesUp, Theme.up)
            amount("↓", agent.bytesDown, Theme.down)
            Text(Format.count(agent.connections, "connection"))
                .foregroundStyle(Theme.secondary)
            Spacer(minLength: 4)
            if telemetryHosts > 0 {
                Badge(text: "\(telemetryHosts) TELEMETRY", color: Theme.telemetry)
            }
            if agent.blockedAttempts > 0 {
                Badge(text: "\(agent.blockedAttempts) REFUSED", color: Theme.blocked)
            }
        }
        .font(Theme.ui(12, .medium))
        .lineLimit(1)
    }

    private func amount(_ arrow: String, _ bytes: Int, _ color: Color) -> some View {
        HStack(spacing: 3) {
            Text(arrow).foregroundStyle(color)
            Text(Format.bytes(bytes)).foregroundStyle(Theme.text).monospacedDigit()
        }
    }
}

// MARK: One host

struct HostRow: View {
    let host: HostSummary
    let snapshot: MenuSnapshot
    let known: KnownHost?
    let actions: MenuActions

    private var blocked: Bool { snapshot.isBlocked(host.host) }
    private var confirming: Bool { snapshot.pendingBlock == host.host }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 5) {
                nameLine
                detailLine
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            if confirming {
                confirmation
            }
        }
        .background(blocked ? Theme.blocked.opacity(0.06) : Color.clear)
    }

    private var nameLine: some View {
        HStack(spacing: 7) {
            Circle()
                .fill(host.active > 0 ? Theme.live : Color.white.opacity(0.16))
                .frame(width: 6, height: 6)
            Text(host.host)
                .font(Theme.mono(12.5, .medium))
                .foregroundStyle(blocked ? Theme.blocked : Theme.text)
                .strikethrough(blocked, color: Theme.blocked)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(known.map { "\($0.name): \($0.description)" } ?? "Not in the known-hosts list")
            if let known, known.category != "observed", known.category != "other" {
                Badge(text: known.badge, color: known.isTelemetry ? Theme.telemetry : Theme.neutralBadge)
            }
            if blocked {
                Badge(text: "BLOCKED", color: Theme.blocked, filled: true)
            }
            Spacer(minLength: 6)
            if blocked {
                Button("Unblock") { actions.unblock(host.host) }
                    .buttonStyle(QuietButtonStyle())
            } else if !confirming {
                Button {
                    actions.requestBlock(host.host)
                } label: {
                    Image(systemName: "nosign")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.tertiary)
                        .frame(width: 22, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Block this host")
            }
        }
    }

    private var detailLine: some View {
        HStack(spacing: 10) {
            HStack(spacing: 3) {
                Text("↑").foregroundStyle(Theme.up)
                Text(Format.bytes(host.bytesUp)).foregroundStyle(Theme.text)
            }
            HStack(spacing: 3) {
                Text("↓").foregroundStyle(Theme.down)
                Text(Format.bytes(host.bytesDown)).foregroundStyle(Theme.text)
            }
            Text(meta)
                .foregroundStyle(Theme.secondary)
                .lineLimit(1)
            Spacer(minLength: 4)
            ActivityBars(values: host.timeline, color: known?.isTelemetry == true ? Theme.telemetry : Theme.down, gap: 1)
                .frame(width: 96, height: 13)
        }
        .font(Theme.mono(11.5))
        .padding(.leading, 13)
    }

    private var meta: String {
        var parts = ["\(host.connections) conn"]
        if host.blockedAttempts > 0 { parts.append("\(host.blockedAttempts) refused") }
        if host.failed > 0 { parts.append("\(host.failed) failed") }
        parts.append(host.active > 0 ? "live" : Format.ago(host.lastSeen, now: snapshot.now))
        return parts.joined(separator: " · ")
    }

    private var confirmation: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Block \(host.host)? The proxy will refuse it for every agent. This can break the agent: its requests to this host will fail.")
                .font(Theme.ui(11.5))
                .foregroundStyle(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button("Block host", action: actions.confirmBlock)
                    .buttonStyle(QuietButtonStyle(color: Theme.blocked, prominent: true))
                Button("Cancel", action: actions.cancelBlock)
                    .buttonStyle(QuietButtonStyle())
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.blocked.opacity(0.12))
    }
}
