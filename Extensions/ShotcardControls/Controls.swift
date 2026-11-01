// The Control Center and menu bar control for Shotcard. Its action, ToggleShotcardIntent, is
// shared with the app and runs only in the app's own process.
import AppIntents
import SwiftUI
import WidgetKit

@main
struct ShotcardControls: WidgetBundle {
    var body: some Widget {
        PauseControl()
    }
}

struct PauseControl: ControlWidget {
    static let kind = "info.gabrimatic.shotcard.toggle"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: ToggleShotcardIntent()) {
                Label("Pause or Resume Shotcard", systemImage: "camera.viewfinder")
            }
        }
        .displayName("Shotcard")
        .description("Pauses or resumes copying new screenshots and recordings.")
    }
}
