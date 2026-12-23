import AppKit
import SwiftUI

/// How much motion the cards use right now: less under Reduce Motion, Low Power Mode, or
/// when the Mac is running hot.
struct MotionPolicy: Equatable, Sendable {
    var reduceMotion = false
    var lowPower = false
    var hot = false

    /// Springs, the fly-in and the swipe fly-out run only when nothing asks for less.
    var full: Bool { !reduceMotion && !lowPower && !hot }

    @MainActor
    static func current() -> MotionPolicy {
        let info = ProcessInfo.processInfo
        return MotionPolicy(reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
                            lowPower: info.isLowPowerModeEnabled,
                            hot: info.thermalState == .serious || info.thermalState == .critical)
    }

    /// A card's entrance: one overshoot, at rest within half a second.
    var arrival: Animation { full ? .spring(duration: 0.4, bounce: 0.24) : .easeOut(duration: 0.18) }
    /// Layout changes inside the stack: fan out, collapse, a card leaving.
    var layout: Animation { full ? .snappy(duration: 0.3) : .easeInOut(duration: 0.18) }
    /// Hover reveal and small state changes.
    var reveal: Animation { full ? .smooth(duration: 0.18) : .easeInOut(duration: 0.12) }
    /// A swipe that falls short springs back with a little overshoot.
    var settle: Animation { full ? .spring(duration: 0.34, bounce: 0.28) : .easeOut(duration: 0.15) }
}

extension Look {
    /// A real failure, the one place a colour outside the palette is used.
    static let failure = Color(nsColor: .systemRed)
}

/// Force Touch trackpad feedback. Felt only while a finger rests on the trackpad, which is
/// exactly when a swipe or scroll is happening.
@MainActor
final class Haptics {
    static let shared = Haptics()

    enum Event {
        /// A swipe crossed the dismiss threshold, either way.
        case threshold
        /// Pin opacity reached its floor or 100 %.
        case limit
        /// A pin was set down.
        case commit
    }

    func perform(_ event: Event) {
        guard AppSettings.shared.haptics else { return }
        let pattern: NSHapticFeedbackManager.FeedbackPattern
        switch event {
        case .threshold: pattern = .alignment
        case .limit: pattern = .levelChange
        case .commit: pattern = .generic
        }
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
    }
}

@MainActor
enum VoiceOver {
    static var isRunning: Bool { NSWorkspace.shared.isVoiceOverEnabled }

    static func announce(_ text: String) {
        guard isRunning else { return }
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
            .announcement: text,
            .priority: NSAccessibilityPriorityLevel.medium.rawValue,
        ])
    }
}
