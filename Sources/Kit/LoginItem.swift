import Observation
import ServiceManagement
import SwiftUI

/// The app's own login item. macOS keeps the truth; this reads it whenever a window comes forward.
@MainActor @Observable
final class LoginItem {
    static let shared = LoginItem()

    private(set) var status = SMAppService.mainApp.status
    private(set) var problem: String?

    /// The switch before the first run is finished: on, and nothing is registered until the user is done.
    private var firstChoice: Bool?
    /// Counts every try, so a switch macOS turned down goes back to the truth.
    private var tries = 0
    var isOn: Bool { _ = tries; return firstChoice ?? (status == .enabled) }
    /// Registered, but switched off in System Settings, so only the user can bring it back there.
    var needsApproval: Bool { status == .requiresApproval }

    /// A line for under the switch, when there is something to say.
    var note: String? {
        problem ?? (needsApproval ? "Switched off in System Settings. Turn \(AppFacts.name) on under Login Items." : nil)
    }

    func refresh() {
        let now = SMAppService.mainApp.status
        if now != status { status = now }
    }

    func set(_ on: Bool) {
        if firstChoice != nil { firstChoice = on; return }
        defer { tries += 1 }
        problem = nil
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            // Registering an item that waits for approval throws; that has its own line.
            if SMAppService.mainApp.status != .requiresApproval { problem = "Could not change the login item: \(error.localizedDescription)" }
        }
        refresh()
    }

    private static let key = "loginConfigured"

    /// Launch at login starts on. macOS announces a new login item, so it is registered when the welcome
    /// window closes and the user has seen the switch. After that the switch is the user's.
    func offerOnFirstRun() {
        if !UserDefaults.standard.bool(forKey: Self.key) { firstChoice = true }
    }

    func applyFirstChoice() {
        guard let choice = firstChoice else { return }
        firstChoice = nil
        UserDefaults.standard.set(true, forKey: Self.key)
        if choice != (status == .enabled) { set(choice) }
        if let problem { AppFacts.log("login").error("\(problem, privacy: .public)") }
    }

    static func openSettings() { SMAppService.openSystemSettingsLoginItems() }
}

/// The Launch at login switch with the state macOS reports, the same in Settings and the welcome window.
struct LoginItemRow: View {
    private var item = LoginItem.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("Launch at login").foregroundStyle(Look.text)
                Spacer(minLength: 8)
                Toggle("Launch at login", isOn: .snapshot(item.isOn) { LoginItem.shared.set($0) })
                    .labelsHidden()
                    .toggleStyle(.switch)
            }
            if let note = item.note {
                HStack(spacing: 8) {
                    Text(note).font(Look.font(11)).foregroundStyle(Look.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    if item.needsApproval { PillButton(title: "Open Login Items") { LoginItem.openSettings() } }
                }
                .transition(.opacity)
            }
        }
        .font(Look.font(13))
        .animation(Look.settle, value: item.note)
        .onAppear { item.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in item.refresh() }
    }
}
