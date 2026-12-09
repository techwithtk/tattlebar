import SwiftUI
import TattleCore

/// The shareable picture of one session. Every number comes from the `Receipt`, which comes
/// from recorded connections. Nothing here is estimated or decorative data.
struct ReceiptView: View {
    let receipt: Receipt
    var timeZone: TimeZone = .current

    var body: some View {
        sheet
            .padding(.horizontal, 44)
            .padding(.vertical, 40)
            .background(Paper.desk)
    }

    private var sheet: some View {
        VStack(spacing: 0) {
            VStack(spacing: 13) {
                masthead
                rule
                facts
                rule
                hostTable
                rule
                totals
                rule
                activity
                footnote
            }
            .padding(.horizontal, 24)
            .padding(.top, 26)
            .padding(.bottom, 30)
        }
        .frame(width: Paper.width)
        .background(
            // The shadow belongs to the paper, not to each line of text on it.
            TornEdge()
                .fill(Paper.sheet)
                .shadow(color: .black.opacity(0.55), radius: 18, x: 0, y: 12)
        )
    }

    // MARK: Pieces

    private var masthead: some View {
        VStack(spacing: 5) {
            HStack(spacing: 7) {
                Image(systemName: "dot.radiowaves.left.and.right")
                    .font(.system(size: 15, weight: .bold))
                Text("TATTLEBAR")
                    .font(Theme.mono(19, .heavy))
                    .tracking(3)
            }
            .foregroundStyle(Paper.ink)
            Text("SESSION RECEIPT")
                .font(Theme.mono(11.5, .medium))
                .tracking(2.4)
                .foregroundStyle(Paper.faint)
        }
    }

    private var rule: some View {
        DashedRule()
            .stroke(Paper.ink.opacity(0.55), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
            .frame(height: 1)
    }

    private var facts: some View {
        VStack(spacing: 5) {
            pair("AGENT", receipt.displayName)
            if let session = receipt.session {
                pair("SESSION", session)
            } else if receipt.sessions > 1 {
                pair("RUNS", "\(receipt.sessions)")
            }
            pair("STARTED", Format.dateTime(receipt.start, timeZone: timeZone))
            pair("DURATION", Format.duration(receipt.duration))
        }
    }

    private var hostTable: some View {
        VStack(spacing: 10) {
            HStack {
                Text("HOST")
                Spacer()
                Text("SENT").frame(width: 78, alignment: .trailing)
                Text("RECEIVED").frame(width: 78, alignment: .trailing)
            }
            .font(Theme.mono(10.5, .bold))
            .tracking(1)
            .foregroundStyle(Paper.faint)

            ForEach(receipt.lines) { line in
                // The host name gets a full line of its own, so long names are never cut.
                VStack(alignment: .leading, spacing: 3) {
                    Text(line.host)
                        .font(Theme.mono(12.5, .bold))
                        .foregroundStyle(Paper.ink)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(detail(line))
                            .font(Theme.mono(10.5, line.isTelemetry ? .bold : .regular))
                            .foregroundStyle(line.isTelemetry ? Paper.red : Paper.faint)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text(Format.bytes(line.bytesUp))
                            .font(Theme.mono(12.5, .bold))
                            .frame(width: 78, alignment: .trailing)
                        Text(Format.bytes(line.bytesDown))
                            .font(Theme.mono(12.5))
                            .frame(width: 78, alignment: .trailing)
                    }
                    .foregroundStyle(Paper.ink)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func detail(_ line: Receipt.Line) -> String {
        var parts: [String] = []
        if let badge = line.badge, badge != "SEEN" {
            parts.append(line.isTelemetry ? "▲ \(badge)" : badge)
        }
        // The owner's name stays in the markdown receipt; here it would not fit on one line.
        parts.append("\(line.connections) CONN")
        if line.blockedAttempts > 0 { parts.append("\(line.blockedAttempts) REFUSED") }
        return parts.joined(separator: " · ")
    }

    private var totals: some View {
        VStack(spacing: 5) {
            pair("HOSTS", "\(receipt.lines.count)")
            pair("CONNECTIONS", "\(receipt.connections)")
            pair(
                "TELEMETRY / ANALYTICS HOSTS",
                "\(receipt.telemetryHosts)",
                color: receipt.telemetryHosts > 0 ? Paper.red : Paper.ink
            )
            if receipt.blockedAttempts > 0 {
                pair("CONNECTIONS REFUSED", "\(receipt.blockedAttempts)")
            }
            pair("RECEIVED", Format.bytes(receipt.bytesDown))
            HStack(alignment: .firstTextBaseline) {
                Text("SENT")
                    .font(Theme.mono(15, .heavy))
                    .tracking(1.5)
                Spacer()
                Text(Format.bytes(receipt.bytesUp))
                    .font(Theme.mono(24, .heavy))
            }
            .foregroundStyle(Paper.ink)
            .padding(.top, 5)
        }
    }

    private var activity: some View {
        VStack(spacing: 6) {
            ActivityBars(values: receipt.timeline, color: Paper.ink, idle: Paper.ink.opacity(0.18), gap: 2)
                .frame(height: 38)
            HStack {
                Text("START")
                Spacer()
                Text("BYTES OVER TIME")
                Spacer()
                Text("END")
            }
            .font(Theme.mono(9.5, .medium))
            .tracking(1)
            .foregroundStyle(Paper.faint)
        }
    }

    private var footnote: some View {
        VStack(spacing: 3) {
            Text("HOST NAMES AND BYTE COUNTS ONLY.")
            Text("TLS IS NEVER DECRYPTED. CONTENT IS NEVER SEEN.")
            Text("RECORDED LOCALLY BY TATTLEBAR \(Tattle.version)")
                .padding(.top, 4)
        }
        .font(Theme.mono(9.5, .medium))
        .tracking(0.8)
        .foregroundStyle(Paper.faint)
        .multilineTextAlignment(.center)
        .padding(.top, 4)
    }

    private func pair(_ label: String, _ value: String, color: Color = Paper.ink) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .font(Theme.mono(11.5, .medium))
                .tracking(0.8)
                .foregroundStyle(color == Paper.ink ? Paper.faint : color)
            Spacer(minLength: 8)
            Text(value)
                .font(Theme.mono(12.5, .bold))
                .foregroundStyle(color)
                .lineLimit(1)
        }
    }
}

struct DashedRule: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        return path
    }
}

/// A sheet with a zig-zag edge at the top and bottom, like paper torn off a roll.
struct TornEdge: Shape {
    var tooth: CGFloat = 9
    var depth: CGFloat = 5

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let count = max(1, Int((rect.width / tooth).rounded()))
        let step = rect.width / CGFloat(count)
        path.move(to: CGPoint(x: rect.minX, y: rect.minY + depth))
        for index in 0..<count {
            let x = rect.minX + CGFloat(index) * step
            path.addLine(to: CGPoint(x: x + step / 2, y: rect.minY))
            path.addLine(to: CGPoint(x: x + step, y: rect.minY + depth))
        }
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - depth))
        for index in 0..<count {
            let x = rect.maxX - CGFloat(index) * step
            path.addLine(to: CGPoint(x: x - step / 2, y: rect.maxY))
            path.addLine(to: CGPoint(x: x - step, y: rect.maxY - depth))
        }
        path.closeSubpath()
        return path
    }
}
