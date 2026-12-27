import SwiftUI

/// The shared look: a black panel, softly lit rounded tiles, round glassy buttons.
enum Style {
    static let live = Color(red: 1, green: 0.27, blue: 0.32)
    static let accent = Color(red: 0.36, green: 0.56, blue: 1)
    static let good = Color(red: 0.27, green: 0.83, blue: 0.5)
    static let warning = Color(red: 1, green: 0.72, blue: 0.25)
    static let secondary = Color.white.opacity(0.6)
    static let tile = Color.white.opacity(0.075)
    static let gap: CGFloat = 8
    static let tileRadius: CGFloat = 18
    static let panelRadius: CGFloat = 26
}

extension View {
    func tile(_ fill: Color = Style.tile, padding: CGFloat = 14) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(fill, in: .rect(cornerRadius: Style.tileRadius, style: .continuous))
    }
}

struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(.rect)
            .opacity(configuration.isPressed ? 0.65 : 1)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// A rounded text button, used for the smaller actions.
struct PillStyle: ButtonStyle {
    var fill = Color.white.opacity(0.14)
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background(fill, in: .capsule)
            .opacity(isEnabled ? (configuration.isPressed ? 0.65 : 1) : 0.4)
    }
}

struct RoundButton: View {
    let symbol: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(0.85))
                .frame(width: 36, height: 36)
                .background(.white.opacity(0.13), in: .circle)
                .overlay(Circle().strokeBorder(.white.opacity(0.1)))
        }
        .buttonStyle(PressableStyle())
        .help(label)
        .accessibilityLabel(label)
    }
}

extension WebhookStatus {
    func text(hasURL: Bool) -> String {
        switch self {
        case .never: return hasURL ? "Nothing sent yet" : "Add your webhook URL in Settings"
        case .sending: return "Sending…"
        case .delivered(let date): return "Delivered at \(date.formatted(date: .omitted, time: .shortened))"
        case .failed(let message): return message
        }
    }

    var color: Color {
        switch self {
        case .never, .sending: return Style.secondary
        case .delivered: return Style.good
        case .failed: return Style.warning
        }
    }
}
