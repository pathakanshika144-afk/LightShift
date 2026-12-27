import AppKit

@MainActor
enum Welcome {
    static func makeAlert(firstLaunch: Bool = false) -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.icon = NSApplication.shared.applicationIconImage
        alert.messageText = firstLaunch ? "欢迎使用轻切" : "轻切使用说明"
        alert.informativeText = """
        单按左边或右边的 Shift，切换 ABC 和简体拼音。按住 Shift 打大写字母，照常使用。

        在「辅助功能」里打开轻切，普通鼠标滚动会更顺滑。轻切会用 Control＋空格切换输入法，输入框不必失去焦点。轻切不记录输入文字。

        在屏幕顶端点 ⇧，可以调滚轮、暂停切换或管理登录自启。
        """
        alert.addButton(withTitle: "前往辅助功能")
        alert.addButton(withTitle: firstLaunch ? "稍后再说" : "关闭").keyEquivalent = "\u{1b}"
        if firstLaunch {
            let login = NSButton(checkboxWithTitle: "登录 Mac 时自动启动轻切", target: nil, action: nil)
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
