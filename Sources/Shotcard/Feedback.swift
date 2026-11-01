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

    /// The card's entrance and exit.
    var arrival: Animation { full ? .bouncy(duration: 0.5, extraBounce: 0.08) : .easeOut(duration: 0.18) }
    /// Layout changes inside the stack: fan out, collapse, a card leaving.
    var layout: Animation { full ? .snappy(duration: 0.34) : .easeInOut(duration: 0.18) }
    /// Hover reveal and small state changes.
    var reveal: Animation { full ? .smooth(duration: 0.22) : .easeInOut(duration: 0.15) }
    /// A swipe that falls short springs back with a little overshoot.
    var settle: Animation { full ? .bouncy(duration: 0.4, extraBounce: 0.1) : .easeOut(duration: 0.15) }
}

enum HapticEvent: String, Sendable {
    /// A swipe crossed the dismiss threshold, either way.
    case threshold
    /// Pin opacity reached its floor or 100 %.
    case limit
    /// A pin window opened, or an action committed.
    case commit
}

@MainActor
protocol HapticPerforming: AnyObject {
    func perform(_ event: HapticEvent)
}

/// Force Touch trackpad feedback. Felt only while a finger rests on the trackpad, which is
/// exactly when a swipe or scroll is happening.
@MainActor
final class Haptics: HapticPerforming {
    static let shared = Haptics()
    var override: HapticPerforming?
    var isEnabled: () -> Bool = { AppSettings.shared.haptics }

    func perform(_ event: HapticEvent) {
        guard isEnabled() else { return }
        if let override { override.perform(event); return }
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
