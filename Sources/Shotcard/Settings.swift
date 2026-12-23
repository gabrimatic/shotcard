import AppKit
import Observation

enum CardCorner: String, CaseIterable, Identifiable, Sendable {
    case bottomRight, bottomLeft

    var id: String { rawValue }

    var title: String {
        switch self {
        case .bottomRight: return "Bottom right"
        case .bottomLeft: return "Bottom left"
        }
    }

    /// +1 when cards leave toward the right screen edge, -1 toward the left.
    var edgeSign: CGFloat { self == .bottomRight ? 1 : -1 }
}

/// How long a card stays when the pointer is not on it. Zero keeps it until dismissed.
enum CardDuration: Double, CaseIterable, Identifiable, Sendable {
    case short = 4, standard = 6, long = 10, longer = 20, untilDismissed = 0

    var id: Double { rawValue }

    var title: String {
        switch self {
        case .untilDismissed: return "Until dismissed"
        default: return "\(Int(rawValue)) seconds"
        }
    }
}

/// How thick lines and how large letters are in the editor.
enum MarkupSize: String, CaseIterable, Identifiable, Sendable {
    case small, medium, large

    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var factor: CGFloat {
        switch self {
        case .small: return 0.6
        case .medium: return 1
        case .large: return 1.7
        }
    }
}

/// All settings, stored in UserDefaults under info.gabrimatic.shotcard.
@MainActor @Observable
final class AppSettings {
    static let shared = AppSettings()

    enum Keys {
        static let paused = "paused"
        static let focusPaused = "focusPaused"
        static let showCard = "showCard"
        static let duration = "cardDuration"
        static let corner = "cardCorner"
        static let haptics = "haptics"
        static let recognizeText = "recognizeText"
        static let readShots = "readShots"
        static let nameShots = "nameShots"
        static let onboardingDone = "onboardingDone"
        static let menuBarHintShown = "menuBarHintShown"
        static let showMenuBarIcon = "showMenuBarIcon"
        static let menuBarNoteDismissed = "menuBarNoteDismissed"
        static let markupColor = "markupColor"
        static let markupSize = "markupSize"
    }

    @ObservationIgnored private let defaults: UserDefaults
    /// Told when Shotcard pauses or resumes, by whatever way.
    @ObservationIgnored var onPauseChange: (() -> Void)?
    @ObservationIgnored var onMenuBarIconChange: (() -> Void)?
    /// Told when the card's time or corner changes.
    @ObservationIgnored var onCardChange: (() -> Void)?

    /// The user's own Pause switch.
    var paused: Bool { didSet { defaults.set(paused, forKey: Keys.paused); onPauseChange?() } }
    /// Set by the Focus filter while a chosen Focus is on. Separate from `paused` so the end of
    /// a Focus never turns off a pause the user chose.
    var focusPaused: Bool { didSet { defaults.set(focusPaused, forKey: Keys.focusPaused); onPauseChange?() } }
    var showCard: Bool { didSet { defaults.set(showCard, forKey: Keys.showCard) } }
    var duration: CardDuration { didSet { defaults.set(duration.rawValue, forKey: Keys.duration); onCardChange?() } }
    var corner: CardCorner { didSet { defaults.set(corner.rawValue, forKey: Keys.corner); onCardChange?() } }
    var haptics: Bool { didSet { defaults.set(haptics, forKey: Keys.haptics) } }
    var recognizeText: Bool { didSet { defaults.set(recognizeText, forKey: Keys.recognizeText) } }
    var readShots: Bool { didSet { defaults.set(readShots, forKey: Keys.readShots) } }
    var nameShots: Bool { didSet { defaults.set(nameShots, forKey: Keys.nameShots) } }
    /// Whether Shotcard puts its icon in the menu bar. On by default. With it off, everything
    /// stays reachable from Settings, which opens when Shotcard is opened again.
    var showMenuBarIcon: Bool { didSet { defaults.set(showMenuBarIcon, forKey: Keys.showMenuBarIcon); onMenuBarIconChange?() } }
    /// The user closed the quiet note in Settings > General about the missing menu bar icon.
    var menuBarNoteDismissed: Bool { didSet { defaults.set(menuBarNoteDismissed, forKey: Keys.menuBarNoteDismissed) } }

    /// The editor opens with the colour and size it was left on.
    var markupColor: MarkupColor { didSet { defaults.set(markupColor.rawValue, forKey: Keys.markupColor) } }
    var markupSize: MarkupSize { didSet { defaults.set(markupSize.rawValue, forKey: Keys.markupSize) } }

    var effectivelyPaused: Bool { paused || focusPaused }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        paused = defaults.bool(forKey: Keys.paused)
        focusPaused = defaults.bool(forKey: Keys.focusPaused)
        showCard = defaults.object(forKey: Keys.showCard) as? Bool ?? true
        duration = CardDuration(rawValue: defaults.double(forKey: Keys.duration)) ?? .standard
        if defaults.object(forKey: Keys.duration) == nil { duration = .standard }
        corner = CardCorner(rawValue: defaults.string(forKey: Keys.corner) ?? "") ?? .bottomRight
        haptics = defaults.object(forKey: Keys.haptics) as? Bool ?? true
        recognizeText = defaults.object(forKey: Keys.recognizeText) as? Bool ?? true
        readShots = defaults.object(forKey: Keys.readShots) as? Bool ?? true
        nameShots = defaults.object(forKey: Keys.nameShots) as? Bool ?? true
        showMenuBarIcon = defaults.object(forKey: Keys.showMenuBarIcon) as? Bool ?? true
        menuBarNoteDismissed = defaults.bool(forKey: Keys.menuBarNoteDismissed)
        markupColor = MarkupColor(rawValue: defaults.string(forKey: Keys.markupColor) ?? "") ?? .accent
        markupSize = MarkupSize(rawValue: defaults.string(forKey: Keys.markupSize) ?? "") ?? .medium
    }

    // Internal flags that the UI does not observe. `loginConfigured` belongs to the login item.

    /// The welcome window has been finished: its button, Esc and the close button all set this.
    var onboardingDone: Bool {
        get { defaults.bool(forKey: Keys.onboardingDone) }
        set { defaults.set(newValue, forKey: Keys.onboardingDone) }
    }

    /// Settings opened by itself once because the menu bar icon was not showing.
    var menuBarHintShown: Bool {
        get { defaults.bool(forKey: Keys.menuBarHintShown) }
        set { defaults.set(newValue, forKey: Keys.menuBarHintShown) }
    }
}
