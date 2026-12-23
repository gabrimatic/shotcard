import AppKit
import SwiftUI

/// The design language (docs/DESIGN.md) as the shared windows use it: ink, ice and one accent, and
/// their alpha blends. Dark is an ink ground with ice text. Light is a paper ground with ink text.
enum Look {
    static let inkNS = NSColor(srgbRed: 0x1B / 255.0, green: 0x26 / 255.0, blue: 0x2C / 255.0, alpha: 1)
    static let iceNS = NSColor(srgbRed: 0xBB / 255.0, green: 0xE1 / 255.0, blue: 0xFA / 255.0, alpha: 1)
    static let accentNS = NSColor(srgbRed: 0x32 / 255.0, green: 0x82 / 255.0, blue: 0xB8 / 255.0, alpha: 1)
    /// Ice blended 80% towards white.
    static let paperNS = NSColor(srgbRed: 0xF1 / 255.0, green: 0xF9 / 255.0, blue: 0xFE / 255.0, alpha: 1)

    static func dynamic(dark: NSColor, light: NSColor) -> NSColor {
        NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light }
    }

    /// Ice on ink, ink on paper, at the alphas given.
    private static func tone(_ dark: CGFloat, _ light: CGFloat) -> Color {
        Color(nsColor: dynamic(dark: iceNS.withAlphaComponent(dark), light: inkNS.withAlphaComponent(light)))
    }

    static let groundNS = dynamic(dark: inkNS, light: paperNS)
    static let ground = Color(nsColor: groundNS)
    static let text = tone(1, 1)
    static let secondary = tone(0.68, 0.7)
    static let tertiary = tone(0.44, 0.5)
    static let hairline = tone(0.18, 0.16)
    static let divider = tone(0.08, 0.08)
    static let fill = tone(0.1, 0.07)
    static let surface = tone(0.06, 0.045)
    static let accent = Color(nsColor: accentNS)
    static let onAccent = Color(nsColor: paperNS)
    static let ice = Color(nsColor: iceNS)
    static let ink = Color(nsColor: inkNS)

    // MARK: Type

    enum Weight {
        case light, regular, medium

        fileprivate var face: String {
            switch self {
            case .light: "IBMPlexSans-Light"
            case .regular: "IBMPlexSans-Regular"
            case .medium: "IBMPlexSans-Medium"
            }
        }

        fileprivate var system: NSFont.Weight {
            switch self {
            case .light: .light
            case .regular: .regular
            case .medium: .medium
            }
        }
    }

    /// IBM Plex Sans, which ships in Resources/Fonts under the SIL Open Font License. Without it the
    /// system font takes its place.
    static func nsFont(_ size: CGFloat, _ weight: Weight = .regular) -> NSFont {
        _ = registerFont
        return NSFont(name: weight.face, size: size) ?? .systemFont(ofSize: size, weight: weight.system)
    }

    static func font(_ size: CGFloat, _ weight: Weight = .regular) -> Font { Font(nsFont(size, weight) as CTFont) }

    /// Registered once, for this process only.
    private static let registerFont: Void = {
        guard let url = Bundle.main.url(forResource: "IBMPlexSans", withExtension: "ttf", subdirectory: "Fonts") else { return }
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
    }()

    // MARK: Motion

    @MainActor static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// A change of state: quick, with no overshoot. Reduce Motion makes it a short fade.
    @MainActor static var settle: Animation { reduceMotion ? .easeOut(duration: 0.12) : .snappy(duration: 0.28, extraBounce: 0) }
}

extension View {
    /// A flat card on the ground: a faint fill and a hairline.
    func lookCard(radius: CGFloat = 14) -> some View {
        background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Look.surface))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Look.hairline, lineWidth: 1))
    }
}

/// A capsule text button, flat, for the welcome window and the permission rows. It lifts under the
/// pointer and settles under a press.
struct PillButton: View {
    let title: String
    var prominent = false
    var height: CGFloat = 26
    var fullWidth = false
    let action: @MainActor () -> Void

    var body: some View {
        Button(title, action: action)
            .buttonStyle(PillButtonStyle(prominent: prominent, height: height, fullWidth: fullWidth))
    }
}

struct PillButtonStyle: ButtonStyle {
    var prominent = false
    var height: CGFloat = 26
    var fullWidth = false

    func makeBody(configuration: Configuration) -> some View {
        Pill(style: self, configuration: configuration)
    }

    private struct Pill: View {
        let style: PillButtonStyle
        let configuration: Configuration
        @State private var hovering = false
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            configuration.label
                .font(Look.font(style.height > 30 ? 13 : 12, .medium))
                .lineLimit(1)
                .padding(.horizontal, style.height > 30 ? 18 : 12)
                .frame(maxWidth: style.fullWidth ? .infinity : nil)
                .frame(height: style.height)
                .foregroundStyle(style.prominent ? Look.onAccent : Look.text)
                .background(Capsule().fill(style.prominent ? Look.accent : Look.fill))
                .overlay(Capsule().fill(Look.ice.opacity(hovering && !configuration.isPressed ? 0.1 : 0)))
                .contentShape(Capsule())
                .scaleEffect(configuration.isPressed && !Look.reduceMotion ? 0.97 : 1)
                .opacity(enabled ? (configuration.isPressed ? 0.85 : 1) : 0.45)
                .animation(.easeOut(duration: 0.15), value: hovering)
                .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
                .onHover { hovering = $0 }
                .fixedSize(horizontal: !style.fullWidth, vertical: true)
        }
    }
}
