// Theme.swift — the look, shared with Floating Timer: rounded type, a warm gradient accent,
// pills, round icon buttons and soft cards on frosted glass.

import SwiftUI

enum Theme {
    static let accent = Color.orange
    static let palette: [Color] = [.orange, .pink, .purple]
    static let gradient = LinearGradient(colors: [.orange, .pink], startPoint: .topLeading, endPoint: .bottomTrailing)
    static let cardFill = Color.primary.opacity(0.045)
    static let hoverFill = Color.primary.opacity(0.085)
    static let stroke = Color.primary.opacity(0.1)
    static let focus = Color.pink

    static func rounded(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }

    /// "25m" or "1h 5m".
    static func duration(minutes: Int) -> String {
        minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes)m"
    }
}

/// A small capsule label, e.g. a due date or a list name.
struct Chip: View {
    let text: String
    var icon: String? = nil
    var tint: Color = .secondary
    var strong = false

    var body: some View {
        HStack(spacing: 3) {
            if let symbol = icon {
                Image(systemName: symbol)
                    .font(.system(size: 8.5, weight: .bold))
            }
            Text(text)
                .lineLimit(1)
        }
        .font(.system(size: 10.5, weight: .medium, design: .rounded))
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(Capsule().fill(tint.opacity(strong ? 0.18 : 0.09)))
        .foregroundStyle(tint)
    }
}

/// A round icon button, like the reset and skip buttons on the timer.
struct CircleIconButton: View {
    let icon: String
    var size: CGFloat = 24
    var filled = false
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size * 0.42, weight: .bold))
                .frame(width: size, height: size)
                .background(Circle().fill(filled ? AnyShapeStyle(Theme.gradient) : AnyShapeStyle(Color.primary.opacity(0.08))))
                .foregroundStyle(filled ? Color.white : Color.primary)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .help(help)
    }
}

/// A capsule button. The prominent one is filled with the gradient.
struct PillButton: View {
    let title: String
    var icon: String? = nil
    var prominent = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let symbol = icon {
                    Image(systemName: symbol)
                        .font(.system(size: 9.5, weight: .bold))
                }
                Text(title)
            }
            .font(.system(size: 11.5, weight: .semibold, design: .rounded))
            .padding(.horizontal, 10)
            .padding(.vertical, 4.5)
            .background(Capsule().fill(prominent ? AnyShapeStyle(Theme.gradient) : AnyShapeStyle(Color.primary.opacity(0.07))))
            .overlay {
                Capsule().stroke(Color.primary.opacity(prominent ? 0 : 0.1))
            }
            .foregroundStyle(prominent ? Color.white : Color.primary)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .focusable(false)
    }
}

/// A thin capsule progress bar with the timer's gradient.
struct ProgressBar: View {
    let value: Double
    var height: CGFloat = 5

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule()
                    .fill(LinearGradient(colors: Theme.palette, startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(height, geo.size.width * min(max(value, 0), 1)))
            }
        }
        .frame(height: height)
        .animation(.easeOut(duration: 0.3), value: value)
    }
}
