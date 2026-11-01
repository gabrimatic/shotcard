import AppKit
import CoreText
import SwiftUI

/// Shotcard's look, in one place (docs/DESIGN.md): three colours and IBM Plex Sans.
///
/// Ink `#1b262c`, ice `#bbe1fa` and accent `#3282b8`, and alpha blends of them, nothing else. Dark
/// appearance is ink ground with ice text. Light appearance is paper (ice blended towards white)
/// with ink text. Every surface the app draws itself takes its colours and type from here.
enum Brand {
    // MARK: Colour

    static let inkNS = NSColor(srgbRed: 0x1b / 255, green: 0x26 / 255, blue: 0x2c / 255, alpha: 1)
    static let iceNS = NSColor(srgbRed: 0xbb / 255, green: 0xe1 / 255, blue: 0xfa / 255, alpha: 1)
    static let accentNS = NSColor(srgbRed: 0x32 / 255, green: 0x82 / 255, blue: 0xb8 / 255, alpha: 1)
    /// Ice blended a quarter of the way from white: the ground of the light appearance.
    static let paperNS = NSColor(srgbRed: 0xee / 255, green: 0xf8 / 255, blue: 0xfe / 255, alpha: 1)

    static let ink = Color(nsColor: inkNS)
    static let ice = Color(nsColor: iceNS)
    static let accent = Color(nsColor: accentNS)

    /// A colour that follows the appearance of the view it is drawn in.
    private static func adaptive(light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        }
    }

    /// The window and panel ground: ink in dark, paper in light.
    static let groundNS = adaptive(light: paperNS, dark: inkNS)
    /// Body text: ice in dark, ink in light.
    static let textNS = adaptive(light: inkNS, dark: iceNS)
    /// A quiet panel on the ground: ice alpha in dark, ice alpha over paper in light.
    static let surfaceNS = adaptive(light: iceNS.withAlphaComponent(0.34), dark: iceNS.withAlphaComponent(0.07))
    /// The hairline round a panel (ice 0.25 in dark).
    static let hairlineNS = adaptive(light: inkNS.withAlphaComponent(0.2), dark: iceNS.withAlphaComponent(0.25))
    /// A divider between rows (0.08).
    static let dividerNS = adaptive(light: inkNS.withAlphaComponent(0.1), dark: iceNS.withAlphaComponent(0.08))

    static let ground = Color(nsColor: groundNS)
    static let text = Color(nsColor: textNS)
    static let textSecondary = Color(nsColor: textNS.withAlphaComponent(0.68))
    static let textTertiary = Color(nsColor: textNS.withAlphaComponent(0.44))
    static let surface = Color(nsColor: surfaceNS)
    static let hairline = Color(nsColor: hairlineNS)
    static let divider = Color(nsColor: dividerNS)

    /// A real failure, the one place a colour outside the palette is allowed.
    static let error = Color(nsColor: .systemRed)

    // MARK: Type

    /// The family name of the bundled font.
    static let family = "IBM Plex Sans"

    /// The font ships as one variable file whose named instances macOS lists by PostScript name.
    /// Headings stay light to regular; nothing is heavier than semibold.
    static func postScriptName(for weight: Font.Weight) -> String {
        switch weight {
        case .ultraLight, .thin, .light: return "IBMPlexSans-Light"
        case .regular: return "IBMPlexSans-Regular"
        case .medium: return "IBMPlexSans-Medium"
        default: return "IBMPlexSans-SemiBold"
        }
    }

    nonisolated(unsafe) private static var registered = false

    /// Makes the bundled font available to this process. Safe to call more than once. Looks in the
    /// app bundle first, then in Resources/Fonts next to the working directory. Returns whether the font can be used.
    @discardableResult
    static func register() -> Bool {
        if registered { return true }
        let candidates = [
            Bundle.main.url(forResource: "IBMPlexSans", withExtension: "ttf", subdirectory: "Fonts"),
            Bundle.main.url(forResource: "IBMPlexSans", withExtension: "ttf"),
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Resources/Fonts/IBMPlexSans.ttf"),
        ].compactMap { $0 }
        for url in candidates where FileManager.default.fileExists(atPath: url.path) {
            var error: Unmanaged<CFError>?
            // A font that is already registered in this process counts as registered.
            if CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error) || NSFont(name: "IBMPlexSans-Regular", size: 12) != nil {
                registered = true
                return true
            }
        }
        return false
    }

    /// Whether the bundled font resolves.
    static var isAvailable: Bool { register() && NSFont(name: "IBMPlexSans-Regular", size: 12) != nil }

    static func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        Font.custom(postScriptName(for: weight), size: size)
    }

    /// For AppKit text: the same face, or the system font when the file is missing.
    static func nsFont(_ size: CGFloat, _ weight: Font.Weight = .regular) -> NSFont {
        _ = register()
        return NSFont(name: postScriptName(for: weight), size: size) ?? NSFont.systemFont(ofSize: size, weight: weight == .light ? .light : (weight == .regular ? .regular : .semibold))
    }
}

extension Font {
    /// IBM Plex Sans at a size and weight.
    static func plex(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font { Brand.font(size, weight) }

    /// The app's text styles.
    static let plexTitle = Font.plex(26, .light)
    static let plexHeadline = Font.plex(14, .medium)
    static let plexBody = Font.plex(13)
    static let plexCallout = Font.plex(12)
    static let plexCaption = Font.plex(11)
}

extension View {
    /// The base of every window the app draws: Plex for text, the accent for controls and the
    /// ground behind everything.
    func brandWindow() -> some View {
        font(.plexBody)
            .foregroundStyle(Brand.text)
            .tint(Brand.accent)
            .background(Brand.ground.ignoresSafeArea())
    }

    /// For a grouped Form: the ground and panels in the palette instead of the system's grey.
    func brandForm() -> some View {
        formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .background(Brand.ground)
            .font(.plexBody)
            .tint(Brand.accent)
    }

    /// One row of a grouped Form on the panel colour, in the text colour.
    func brandRow() -> some View {
        foregroundStyle(Brand.text)
            .listRowBackground(Brand.surface)
            .listRowSeparatorTint(Brand.divider)
    }

    /// The quiet line under a group of rows.
    func brandNote() -> some View {
        font(.plexCallout).foregroundStyle(Brand.textSecondary)
    }

    /// The title above a group of rows.
    func brandHeader() -> some View {
        font(.plex(12, .medium)).foregroundStyle(Brand.textSecondary)
    }
}
