import FitEngine
import SwiftUI

enum Theme {
    enum Spacing {
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 16
        static let l: CGFloat = 24
        static let xl: CGFloat = 32
    }

    static let cornerRadius: CGFloat = 14

    /// A colour with its own value in dark appearance, from 0xRRGGBB.
    private static func dynamic(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(uiColor: UIColor { rgb($0.userInterfaceStyle == .dark ? dark : light) })
    }

    private static func rgb(_ hex: UInt32) -> UIColor {
        UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }

    /// Neutral grounds, so the clothes and the fit colours are what stands out.
    static let screenBackground = dynamic(0xF5F5F4, 0x000000)
    static let cardBackground = dynamic(0xFFFFFF, 0x1C1C1E)
    static let hairline = dynamic(0xE6E5E3, 0x2E2E31)
    /// The one brand colour, the icon's plum, dark enough for white text in both appearances.
    static let accentFill = dynamic(0x4E2350, 0x7A4479)
    /// Fit results and warnings only.
    static let good = dynamic(0x2F7D5B, 0x5FBF93)
    static let warning = dynamic(0x9A6108, 0xE0A84A)
    static let bad = dynamic(0xB23B35, 0xF07A70)
}

extension FitSeverity {
    /// Green = fits, amber = small mismatch, red = clear mismatch, grey = no data.
    /// Always shown together with text, never colour alone (accessibility).
    var color: Color {
        switch self {
        case .good: Theme.good
        case .minor: Theme.warning
        case .major: Theme.bad
        case .unknown: .gray
        }
    }

    var symbol: String {
        switch self {
        case .good: "checkmark.circle.fill"
        case .minor: "exclamationmark.circle.fill"
        case .major: "xmark.circle.fill"
        case .unknown: "questionmark.circle.fill"
        }
    }
}

/// The card used across the app: flat, with a hairline edge.
struct Card<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) { content }
            .padding(Theme.Spacing.m + 2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                    .strokeBorder(Theme.hairline, lineWidth: 1)
            }
    }
}

struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: 54)
            .foregroundStyle(.white)
            .background {
                RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                    .fill(isEnabled ? AnyShapeStyle(Theme.accentFill) : AnyShapeStyle(Color.gray.opacity(0.45)))
            }
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
            .sensoryFeedback(.impact(weight: .light), trigger: configuration.isPressed) { _, pressed in pressed }
            .onChange(of: configuration.isPressed) { _, pressed in if pressed { AppSounds.shared.play(.tick) } }
    }
}

extension ButtonStyle where Self == PrimaryButtonStyle {
    static var primary: PrimaryButtonStyle { PrimaryButtonStyle() }
}

/// Tappable cards: they give a little under the finger.
struct PressableStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
            .opacity(configuration.isPressed ? 0.92 : 1)
            .animation(.snappy(duration: 0.2), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == PressableStyle {
    static var pressable: PressableStyle { PressableStyle() }
}
