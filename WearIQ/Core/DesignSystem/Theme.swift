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

    static let cornerRadius: CGFloat = 24

    /// A colour from 0xRRGGBB. The app is always dark, so there is one value each.
    private static func rgb(_ hex: UInt32) -> Color {
        Color(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
              blue: Double(hex & 0xFF) / 255)
    }

    /// Near black, so the clothes and the fit colours are what stands out.
    static let screenBackground = rgb(0x090A0A)
    static let cardBackground = Color.white.opacity(0.07)
    static let hairline = Color.white.opacity(0.08)
    /// Near white: whatever sits on it must use `onAccent`.
    static let accentFill = rgb(0xF2F3F2)
    static let onAccent = rgb(0x0A0B0B)
    /// Fit results and warnings only.
    static let good = rgb(0x52D69A)
    static let warning = rgb(0xE0A84A)
    static let bad = rgb(0xFF5F55)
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

/// The screen's ground: near black with two faint glows.
struct ScreenBackdrop: View {
    var body: some View {
        ZStack {
            Theme.screenBackground
            RadialGradient(colors: [Color(red: 0.36, green: 0.46, blue: 0.42).opacity(0.22), .clear],
                           center: .topTrailing, startRadius: 0, endRadius: 420)
            RadialGradient(colors: [Color(red: 0.42, green: 0.45, blue: 0.48).opacity(0.14), .clear],
                           center: .bottomLeading, startRadius: 0, endRadius: 380)
        }
        .ignoresSafeArea()
    }
}

extension View {
    /// A list or form on the app's backdrop.
    func themedList() -> some View {
        scrollContentBackground(.hidden).background(ScreenBackdrop())
    }

    /// The frosted surface: a soft gradient with a hairline edge.
    func glass(_ radius: CGFloat = Theme.cornerRadius) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background(LinearGradient(colors: [.white.opacity(0.09), .white.opacity(0.035)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing), in: shape)
            .overlay { shape.strokeBorder(Theme.hairline, lineWidth: 1).allowsHitTesting(false) }
    }
}

extension Font {
    /// Large thin figures: sizes and measurements.
    static func numeral(_ size: CGFloat) -> Font { .system(size: size, weight: .thin) }
}

/// The card used across the app.
struct Card<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) { content }
            .padding(Theme.Spacing.m + 2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glass()
    }
}

struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: 54)
            .foregroundStyle(isEnabled ? Theme.onAccent : Color.white.opacity(0.5))
            .background {
                RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                    .fill(isEnabled ? AnyShapeStyle(Theme.accentFill) : AnyShapeStyle(Color.white.opacity(0.12)))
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

/// The second choice beside a primary button: glass, no fill.
struct GhostButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: 54)
            .foregroundStyle(isEnabled ? Color.primary : Color.secondary)
            .glass()
            .contentShape(Rectangle())
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == GhostButtonStyle {
    static var ghost: GhostButtonStyle { GhostButtonStyle() }
}
