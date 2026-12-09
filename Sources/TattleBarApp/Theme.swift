import SwiftUI

/// One fixed dark palette, so the live panel and exported pictures look the same.
enum Theme {
    static let background = Color(red: 0.063, green: 0.071, blue: 0.086)
    static let card = Color(red: 0.102, green: 0.114, blue: 0.137)
    static let cardRaised = Color(red: 0.137, green: 0.153, blue: 0.180)
    static let stroke = Color.white.opacity(0.09)
    static let text = Color(red: 0.953, green: 0.957, blue: 0.965)
    static let secondary = Color(red: 0.690, green: 0.714, blue: 0.753)
    static let tertiary = Color(red: 0.553, green: 0.580, blue: 0.624)

    /// Bytes leaving the machine. The number that matters most, so it gets the warm colour.
    static let up = Color(red: 1.0, green: 0.741, blue: 0.290)
    /// Bytes coming back.
    static let down = Color(red: 0.400, green: 0.765, blue: 1.0)
    static let live = Color(red: 0.310, green: 0.851, blue: 0.537)
    static let telemetry = Color(red: 1.0, green: 0.541, blue: 0.298)
    static let blocked = Color(red: 1.0, green: 0.420, blue: 0.420)
    static let neutralBadge = Color(red: 0.600, green: 0.680, blue: 0.800)

    static let panelWidth: CGFloat = 460

    static func mono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }

    static func ui(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight)
    }
}

/// Receipt colours: black and red ink on warm paper.
enum Paper {
    static let desk = Color(red: 0.055, green: 0.059, blue: 0.071)
    static let sheet = Color(red: 0.973, green: 0.957, blue: 0.914)
    static let ink = Color(red: 0.094, green: 0.094, blue: 0.106)
    static let faint = Color(red: 0.094, green: 0.094, blue: 0.106).opacity(0.62)
    static let red = Color(red: 0.776, green: 0.165, blue: 0.118)
    static let width: CGFloat = 430
}

/// A small filled capsule with text, used for host categories.
struct Badge: View {
    let text: String
    let color: Color
    var filled = false

    var body: some View {
        Text(text)
            .font(Theme.ui(10.5, .bold))
            .tracking(0.4)
            .foregroundStyle(filled ? Theme.background : color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2.5)
            .background(
                Capsule().fill(filled ? color : color.opacity(0.16))
            )
            .fixedSize()
    }
}

/// Bars for bytes over time. Heights use a square-root scale so small bursts stay visible.
struct ActivityBars: View {
    let values: [Int]
    var color: Color = Theme.up
    var idle: Color = Color.white.opacity(0.07)
    var gap: CGFloat = 1.5

    var body: some View {
        Canvas { context, size in
            guard !values.isEmpty else { return }
            let peak = Double(values.max() ?? 0)
            let slot = size.width / CGFloat(values.count)
            let barWidth = max(1, slot - gap)
            for (index, value) in values.enumerated() {
                let x = CGFloat(index) * slot
                if value > 0, peak > 0 {
                    let ratio = (Double(value) / peak).squareRoot()
                    let height = max(2, CGFloat(ratio) * size.height)
                    let rect = CGRect(x: x, y: size.height - height, width: barWidth, height: height)
                    context.fill(Path(roundedRect: rect, cornerRadius: min(1.5, barWidth / 2)), with: .color(color))
                } else {
                    let rect = CGRect(x: x, y: size.height - 1.5, width: barWidth, height: 1.5)
                    context.fill(Path(rect), with: .color(idle))
                }
            }
        }
    }
}

/// A quiet text button.
struct QuietButtonStyle: ButtonStyle {
    var color: Color = Theme.secondary
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.ui(11.5, .semibold))
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(prominent ? Theme.background : color)
            .padding(.horizontal, 9)
            .padding(.vertical, 4.5)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(prominent ? color : Color.white.opacity(configuration.isPressed ? 0.16 : 0.08))
            )
            .opacity(configuration.isPressed ? 0.8 : 1)
            .contentShape(Rectangle())
    }
}
