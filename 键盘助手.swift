import AppKit

private enum KeyboardText: String, CaseIterable {
    case kgTitle, kgIntro, kgDetail, kgCheck, kgCancel, kgWaiting, kgWaitDetail
    case kgCommand, kgCommandDetail, kgControl, kgControlDetail, kgOther, kgOtherDetail
    case kgTimeout, kgTimeoutDetail, kgAfter, kgDiagram, kgCopy, kgPaste, kgCut
    case kgUndo, kgRedo, kgSelectAll, kgFind, kgSave, kgSwitchApp
    case kgSetup, kgOpen, kgPath, kgSwap, kgRestore, kgTerminal, kgPrivacy, kgOpenFailed, kgPassed

    var text: String {
        Bundle.main.localizedString(forKey: rawValue, value: nil, table: "Keyboard")
    }
}

// 物理键由用户按键帽辨认。只判断按下再松开期间 macOS 报告的修饰键，不推断 Win 的配置。
private struct CtrlProbe {
    enum Result { case command, control, other }
    private var held: Result?

    mutating func accept(_ flags: NSEvent.ModifierFlags) -> Result? {
        let active = flags.intersection([.command, .control, .option, .shift, .function, .help])
        if active.isEmpty {
            defer { held = nil }
            return held
        }
        let next: Result = active == .command ? .command : (active == .control ? .control : .other)
        held = held == nil || held == next ? next : .other
        return nil
    }
}

// 用应用图标的深蓝和薄荷色表示目标键位。旁白可直接朗读整张图。
private final class ModifierDiagram: NSView {
    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 76) }

    override func draw(_ dirtyRect: NSRect) {
        let navy = NSColor(srgbRed: 0.065, green: 0.11, blue: 0.28, alpha: 1)
        let blue = NSColor(srgbRed: 0.16, green: 0.28, blue: 0.77, alpha: 1)
        let mint = NSColor(srgbRed: 0.51, green: 1, blue: 0.88, alpha: 1)
        let card = NSBezierPath(roundedRect: bounds, xRadius: 14, yRadius: 14)
        NSGradient(starting: navy, ending: blue)?.draw(in: card, angle: 12)
        NSColor.white.withAlphaComponent(0.25).setFill()
        NSRect(x: bounds.midX, y: 18, width: 1, height: bounds.height - 36).fill()

        func title(_ text: String, _ center: CGFloat, _ size: CGFloat, _ color: NSColor) {
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: size, weight: .semibold), .foregroundColor: color
            ]
            let box = (text as NSString).size(withAttributes: attributes)
            let point = NSPoint(x: round(center - box.width/2), y: round(bounds.midY - box.height/2))
            (text as NSString).draw(at: point, withAttributes: attributes)
        }
        for (index, pair) in [("Ctrl", "⌘  Command"), ("Win", "⌃  Control")].enumerated() {
            let x = bounds.width * (CGFloat(index) + 0.5) / 2 - 86
            let key = NSRect(x: x - 30, y: bounds.midY - 17, width: 60, height: 35)
            NSColor.white.withAlphaComponent(0.64).setFill()
            NSBezierPath(roundedRect: key.offsetBy(dx: 0, dy: -3), xRadius: 8, yRadius: 8).fill()
            NSColor.white.setFill()
            NSBezierPath(roundedRect: key, xRadius: 8, yRadius: 8).fill()
            title(pair.0, x, 16, navy)
            title("→", x + 58, 23, mint)
            title(pair.1, x + 151, 18, .white)
        }
    }
}

@MainActor
final class KeyboardGuide: NSWindowController, NSWindowDelegate {
    private let headline = NSTextField(labelWithString: "")
    private let detail = NSTextField(labelWithString: "")
    private let testButton = NSButton()
    private var monitor: Any?
    private var timeout: Timer?
    private var probe = CtrlProbe()

    init() {
        let panel = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 650, height: 530),
                             styleMask: [.titled, .closable, .miniaturizable],
                             backing: .buffered, defer: true)
        super.init(window: panel)
        panel.title = KeyboardText.kgTitle.text
        panel.delegate = self
        panel.isReleasedWhenClosed = false
        configure(panel)
        panel.center()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) unavailable") }

    func present() {
        stop()
        NSApp.activate()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowDidResignKey(_ notification: Notification) { stop() }
    func windowWillClose(_ notification: Notification) { stop() }

    private func show(_ heading: KeyboardText, _ message: KeyboardText) {
        headline.stringValue = heading.text
        detail.stringValue = message.text
        testButton.title = (heading == .kgWaiting ? KeyboardText.kgCancel : .kgCheck).text
    }

    private func stop(_ heading: KeyboardText = .kgIntro, _ message: KeyboardText = .kgDetail) {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        timeout?.invalidate()
        timeout = nil
        probe = CtrlProbe()
        show(heading, message)
    }

    @objc private func timedOut(_ timer: Timer) {
        guard timer === timeout else { return }
        stop(.kgTimeout, .kgTimeoutDetail)
    }

    @objc private func checkCtrl() {
        guard monitor == nil, NSApp.isActive, window?.isKeyWindow == true else { stop(); return }
        show(.kgWaiting, .kgWaitDetail)
        // 仅看本应用中发往当前向导的 flagsChanged。所有事件原样返回。
        monitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            guard let self, let window = self.window, window.isKeyWindow, NSApp.isActive,
                  event.window == nil || event.window === window else { return event }
            switch self.probe.accept(event.modifierFlags) {
            case .command: self.stop(.kgCommand, .kgCommandDetail)
            case .control: self.stop(.kgControl, .kgControlDetail)
            case .other: self.stop(.kgOther, .kgOtherDetail)
            case nil: break
            }
            return event
        }
        let timer = Timer(timeInterval: 10, target: self, selector: #selector(timedOut(_:)), userInfo: nil, repeats: false)
        timeout = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    @objc private func openSettings() {
        stop()
        if let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension?ModifierKeys"),
           NSWorkspace.shared.open(url) { return }
        show(.kgOpenFailed, .kgPath)
    }

    private func configure(_ panel: NSWindow) {
        let width: CGFloat = 600
        func label(_ key: KeyboardText, _ size: CGFloat = 13,
                   _ weight: NSFont.Weight = .regular, _ color: NSColor = .labelColor) -> NSTextField {
            let field = NSTextField(wrappingLabelWithString: key.text)
            field.font = .systemFont(ofSize: size, weight: weight)
            field.textColor = color
            field.preferredMaxLayoutWidth = width
            return field
        }
        func stack(_ views: [NSView], gap: CGFloat, vertical: Bool = false) -> NSStackView {
            let group = NSStackView(views: views)
            group.orientation = vertical ? .vertical : .horizontal
            group.alignment = vertical ? .leading : .centerY
            group.spacing = gap
            group.detachesHiddenViews = false
            return group
        }
        func note(_ symbol: String, _ text: KeyboardText) -> NSStackView {
            let image = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage())
            image.contentTintColor = .secondaryLabelColor
            return stack([image, label(text, 12, .regular, .secondaryLabelColor)], gap: 7)
        }

        headline.font = .systemFont(ofSize: 20, weight: .bold)
        detail.font = .systemFont(ofSize: 13)
        detail.textColor = .secondaryLabelColor
        testButton.bezelStyle = .rounded
        testButton.controlSize = .large
        testButton.target = self
        testButton.action = #selector(checkCtrl)
        testButton.bezelColor = .controlAccentColor
        show(.kgIntro, .kgDetail)
        let intro = stack([headline, detail], gap: 5, vertical: true)
        let header = stack([intro, NSView(), testButton], gap: 8)
        let diagram = ModifierDiagram()
        diagram.setAccessibilityElement(true)
        diagram.setAccessibilityRole(.image)
        diagram.setAccessibilityLabel(KeyboardText.kgDiagram.text)

        let shortcuts: [[(KeyboardText, String)]] = [
            [(.kgCopy, "C"), (.kgPaste, "V"), (.kgCut, "X")],
            [(.kgUndo, "Z"), (.kgRedo, "Shift + Z"), (.kgSelectAll, "A")],
            [(.kgFind, "F"), (.kgSave, "S"), (.kgSwitchApp, "Tab")]
        ]
        let columns = shortcuts.map { column in
            let rows = column.map { key, suffix in
                let keys = NSTextField(labelWithString: "Ctrl + " + suffix)
                keys.font = .systemFont(ofSize: 13, weight: .semibold)
                keys.textColor = .secondaryLabelColor
                let row = stack([label(key), NSView(), keys], gap: 4)
                row.widthAnchor.constraint(equalToConstant: 180).isActive = true
                return row
            }
            return stack(rows, gap: 10, vertical: true)
        }
        let grid = stack(columns, gap: 30)
        let summary = stack([label(.kgAfter, 14, .semibold), diagram, grid], gap: 12, vertical: true)
        diagram.widthAnchor.constraint(equalToConstant: width).isActive = true
        let separator = NSBox()
        separator.boxType = .separator
        separator.heightAnchor.constraint(equalToConstant: 1).isActive = true

        let settings = NSButton(title: KeyboardText.kgOpen.text, target: self, action: #selector(openSettings))
        let setupTitle = stack([label(.kgSetup, 14, .semibold), NSView(), settings], gap: 8)
        setupTitle.widthAnchor.constraint(equalToConstant: width).isActive = true
        let setup = stack([setupTitle, label(.kgPath, 13, .medium), label(.kgSwap),
                           label(.kgRestore, 13, .regular, .secondaryLabelColor)], gap: 7, vertical: true)
        let notes = stack([note("terminal", .kgTerminal), note("lock", .kgPrivacy)], gap: 6, vertical: true)
        let content = stack([header, summary, separator, setup, notes], gap: 20, vertical: true)
        for row in content.arrangedSubviews { row.widthAnchor.constraint(equalToConstant: width).isActive = true }
        guard let root = panel.contentView else { return }
        root.addSubview(content)
        content.translatesAutoresizingMaskIntoConstraints = false
        content.topAnchor.constraint(equalTo: root.topAnchor, constant: 22).isActive = true
        content.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 25).isActive = true
        panel.setContentSize(NSSize(width: width + 50, height: ceil(content.fittingSize.height) + 44))
    }

    // 只用构造的标志位，检查窗口与本地化资源时不显示窗口、不注册监听。
    static func check() {
        for key in KeyboardText.allCases {
            precondition(!key.text.isEmpty && key.text != key.rawValue, key.rawValue)
        }
        var probe = CtrlProbe()
        precondition(probe.accept([]) == nil)
        precondition(probe.accept([.capsLock, .command]) == nil && probe.accept(.capsLock) == .command)
        precondition(probe.accept(.control) == nil && probe.accept([]) == .control)
        precondition(probe.accept(.option) == nil && probe.accept([]) == .other)
        precondition(probe.accept(.command) == nil && probe.accept([.command, .shift]) == nil)
        precondition(probe.accept(.command) == nil && probe.accept([]) == .other)
        let guide = KeyboardGuide()
        precondition(guide.window?.isVisible == false && guide.monitor == nil && guide.timeout == nil)
        precondition(guide.window?.title == KeyboardText.kgTitle.text)
        print(KeyboardText.kgPassed.text)
    }
}
