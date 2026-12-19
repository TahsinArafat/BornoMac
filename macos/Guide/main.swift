import AppKit

final class BornoGuideApp: NSObject, NSApplicationDelegate {
    private var window: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let guide = BornoGuideWindows.standalone()
        guide.makeKeyAndOrderFront(nil)
        window = guide
        if #available(macOS 14.0, *) {
            NSApplication.shared.activate()
        } else {
            NSApplication.shared.activate(ignoringOtherApps: true)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { window?.makeKeyAndOrderFront(nil) }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

let app = NSApplication.shared
if CommandLine.arguments.dropFirst().elementsEqual(["--smoke-guide"]) {
    guard Bundle.main.bundleIdentifier == "org.borno.guide.Borno", BornoBridge.abiAvailable else { exit(1) }
    app.setActivationPolicy(.prohibited)
    let window = BornoGuideWindows.standalone()
    guard window.contentView is BornoGuideView, !window.isVisible else { exit(1) }
    print("PASS standalone Borno Guide: bundle, real engine bridge, and native view; no IMK listener")
} else {
    app.setActivationPolicy(.regular)
    let menu = NSMenu()
    let title = NSMenuItem()
    let options = NSMenu(title: "Borno Guide")
    options.addItem(withTitle: "Quit Borno Guide", action: #selector(NSApplication.terminate(_:)),
                    keyEquivalent: "q")
    title.submenu = options
    menu.addItem(title)
    app.mainMenu = menu
    let delegate = BornoGuideApp()
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
}
