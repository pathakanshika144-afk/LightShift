import AppKit

@MainActor
enum Welcome {
    static func makeAlert(firstLaunch: Bool = false) -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.icon = NSApplication.shared.applicationIconImage
        alert.messageText = tr(firstLaunch ? .welcomeTitle : .helpTitle)
        alert.informativeText = tr(.welcomeBody)
        alert.addButton(withTitle: tr(.openSettings))
        alert.addButton(withTitle: tr(firstLaunch ? .later : .close)).keyEquivalent = "\u{1b}"
        if firstLaunch {
            let login = NSButton(checkboxWithTitle: tr(.startAtLogin), target: nil, action: nil)
            login.state = .on
            login.sizeToFit()
            alert.accessoryView = login
        }
        return alert
    }

    static func present(firstLaunch: Bool) -> (settings: Bool, login: Bool) {
        let alert = makeAlert(firstLaunch: firstLaunch)
        NSApplication.shared.activate(ignoringOtherApps: true)
        let open = alert.runModal() == .alertFirstButtonReturn
        return (open, (alert.accessoryView as? NSButton)?.state == .on)
    }
}
