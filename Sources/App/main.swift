import AppKit

SingleInstance.handOverIfRunning()

MainActor.assumeIsolated {
    Brand.register()
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
