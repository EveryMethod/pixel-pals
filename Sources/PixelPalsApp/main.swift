import AppKit

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = PetAppDelegate()
    app.delegate = delegate
    app.run()
}
