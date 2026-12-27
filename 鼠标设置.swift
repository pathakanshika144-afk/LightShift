import AppKit

private enum MouseText: String, CaseIterable {
    case title, wheel, gestures, off, ready, waiting, access
    case speed, slow, standard, fast, duration, quick, smooth, gentle
    case reverse, reverseHint, sideways, sidewaysHint, distance, long, medium, short
    case practice, practiceHint, dragMore, preview, left, right, up, down, privacy, done

    var text: String {
        Bundle.main.localizedString(forKey: rawValue, value: nil, table: "Mouse")
    }
}

private extension Swipe {
    var previewTitle: String {
        switch self {
        case .left: MouseText.left.text
        case .right: MouseText.right.text
        case .up: MouseText.up.text
        case .down: MouseText.down.text
        }
    }
}

@MainActor
private class TopDownView: NSView {
    override var isFlipped: Bool { true }
}

@MainActor
private final class OptionsGroup: TopDownView {
    override func draw(_ dirtyRect: NSRect) {
        let outline = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 16, yRadius: 16)
        NSColor.controlBackgroundColor.withAlphaComponent(0.78).setFill()
        outline.fill()
        NSColor.separatorColor.setStroke()
        outline.lineWidth = 0.7
        outline.stroke()
    }
}

// 练习区只处理本视图收到的鼠标事件，共用方向判断，不接入全局手势或快捷键投递。
@MainActor
private final class GesturePractice: TopDownView {
    private var start: NSPoint?
    private var button: Int?
    private(set) var selection: Swipe?
    private var offset = CGPoint.zero
    var sensitivity = 1
    weak var caption: NSTextField?
    private let mint = NSColor(srgbRed: 0.51, green: 1, blue: 0.89, alpha: 1)

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
    }

    func reset() {
        start = nil
        button = nil
        selection = nil
        offset = .zero
        caption?.stringValue = MouseText.practiceHint.text
        setAccessibilityValue(MouseText.practiceHint.text)
        needsDisplay = true
    }

    func begin(_ point: CGPoint, button: Int) {
        guard start == nil, button == 0 || button == 2 else { return }
        start = point
        self.button = button
        track(point, button: button)
    }

    func track(_ point: CGPoint, button: Int, release: Bool = false) {
        guard let start, button == self.button else { return }
        let dx = point.x - start.x, dy = point.y - start.y
        selection = Swipe.direction(dx: dx, dy: dy, sensitivity: sensitivity)
        let ratio = 13 / max(13, hypot(dx, dy))
        offset = CGPoint(x: dx * ratio, y: dy * ratio)
        if release {
            self.start = nil
            self.button = nil
            offset = .zero
        }
        let title = selection.map {
            MouseText.preview.text.replacingOccurrences(of: "%@", with: $0.previewTitle)
        } ?? MouseText.dragMore.text
        if caption?.stringValue != title {
            caption?.stringValue = title
            setAccessibilityValue(title)
        }
        needsDisplay = true
    }

    private func point(_ e: NSEvent) -> NSPoint { convert(e.locationInWindow, from: nil) }
    override func mouseDown(with e: NSEvent) { begin(point(e), button: 0) }
    override func mouseDragged(with e: NSEvent) { track(point(e), button: 0) }
    override func mouseUp(with e: NSEvent) { track(point(e), button: 0, release: true) }
    override func otherMouseDown(with e: NSEvent) { begin(point(e), button: e.buttonNumber) }
    override func otherMouseDragged(with e: NSEvent) { track(point(e), button: e.buttonNumber) }
    override func otherMouseUp(with e: NSEvent) { track(point(e), button: e.buttonNumber, release: true) }

    override func draw(_ dirtyRect: NSRect) {
        let area = NSBezierPath(roundedRect: bounds, xRadius: 12, yRadius: 12)
        let navy = NSColor(srgbRed: 0.055, green: 0.10, blue: 0.26, alpha: 1)
        let blue = NSColor(srgbRed: 0.17, green: 0.30, blue: 0.77, alpha: 1)
        NSGradient(starting: navy, ending: blue)?.draw(in: area, angle: 25)
        let cx = bounds.midX, cy = bounds.midY
        let dots = NSBezierPath()
        for x in stride(from: cx - 140, through: cx + 140, by: 14) {
            for y in stride(from: cy - 70, through: cy + 70, by: 14) {
                dots.appendOval(in: NSRect(x: x - 0.8, y: y - 0.8, width: 1.6, height: 1.6))
            }
        }
        NSColor.white.withAlphaComponent(0.11).setFill()
        dots.fill()

        func direction(_ value: Swipe, arrow: String, x: CGFloat, y: CGFloat, labelY: CGFloat) {
            let chosen = selection == value
            let ink = chosen ? mint : NSColor.white.withAlphaComponent(selection == nil ? 0.94 : 0.65)
            if chosen {
                ink.withAlphaComponent(0.17).setFill()
                NSBezierPath(ovalIn: NSRect(x: x-15, y: y-15, width: 30, height: 30)).fill()
            }
            func drawText(_ text: String, size: CGFloat, y: CGFloat) {
                let word = NSAttributedString(string: text, attributes: [
                    .font: NSFont.systemFont(ofSize: size, weight: chosen ? .bold : .medium),
                    .foregroundColor: ink
                ])
                let fit = word.size()
                word.draw(at: NSPoint(x: (x - fit.width/2).rounded(), y: (y - fit.height/2).rounded()))
            }
            drawText(arrow, size: 21, y: y)
            drawText(value.previewTitle, size: 12, y: labelY)
        }
        direction(.left, arrow: "←", x: 65, y: cy-9, labelY: cy+16)
        direction(.right, arrow: "→", x: bounds.width-65, y: cy-9, labelY: cy+16)
        direction(.up, arrow: "↑", x: cx, y: 41, labelY: 17)
        direction(.down, arrow: "↓", x: cx, y: bounds.height-41, labelY: bounds.height-17)

        // 跟随手势小幅移动，松手后回到中心，保留最后一次预览。
        let x = cx + offset.x, y = cy + offset.y
        func fill(_ rect: NSRect, radius: CGFloat, color: NSColor) {
            color.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
        }
        fill(NSRect(x: x-17, y: y-21, width: 34, height: 48), radius: 17, color: navy.withAlphaComponent(0.6))
        fill(NSRect(x: x-17, y: y-24, width: 34, height: 48), radius: 17, color: .white)
        fill(NSRect(x: x-5, y: y-18, width: 10, height: 19), radius: 5, color: navy)
        fill(NSRect(x: x-3, y: y-16, width: 6, height: 12), radius: 3, color: mint)
    }
}

@MainActor
final class MouseSettings: NSWindowController, NSWindowDelegate {
    private let wheel: Wheel
    private let gestures: MouseGestures
    private let wheelSwitch = NSSwitch()
    private let gestureSwitch = NSSwitch()
    private let reverse = NSSwitch()
    private let sideways = NSSwitch()
    private let speed = NSSegmentedControl()
    private let duration = NSSegmentedControl()
    private let distance = NSSegmentedControl()
    private let wheelState = NSTextField(labelWithString: "")
    private let gestureState = NSTextField(labelWithString: "")
    private let speedDetail = NSTextField(labelWithString: "")
    private let timeDetail = NSTextField(labelWithString: "")
    private let distanceDetail = NSTextField(labelWithString: "")
    private let practice = GesturePractice()

    init(wheel: Wheel, gestures: MouseGestures) {
        self.wheel = wheel
        self.gestures = gestures
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 752, height: 476),
                              styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: true)
        window.title = MouseText.title.text
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        compose(window)
        syncControls()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func present() {
        guard let window else { return }
        if !window.isVisible { window.center() }
        practice.reset()
        syncControls()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func windowDidBecomeKey(_ note: Notification) { syncControls() }
    func windowDidResignKey(_ note: Notification) { practice.reset() }
    func windowWillClose(_ note: Notification) { practice.reset() }

    private func compose(_ window: NSWindow) {
        let root = TopDownView(frame: NSRect(origin: .zero, size: window.contentLayoutRect.size))
        window.contentView = root
        let left = OptionsGroup(frame: NSRect(x: 20, y: 16, width: 336, height: 394))
        let right = OptionsGroup(frame: NSRect(x: 372, y: 16, width: 360, height: 394))
        root.addSubview(left)
        root.addSubview(right)

        @discardableResult
        func label(_ text: MouseText, in group: NSView, _ rect: NSRect,
                   size: CGFloat = 13, weight: NSFont.Weight = .medium,
                   hint: Bool = false) -> NSTextField {
            let field = NSTextField(wrappingLabelWithString: text.text)
            field.frame = rect
            field.font = .systemFont(ofSize: size, weight: weight)
            field.textColor = hint ? .secondaryLabelColor : .labelColor
            group.addSubview(field)
            return field
        }
        func line(in group: NSView, at y: CGFloat) {
            let rule = NSBox(frame: NSRect(x: 18, y: y, width: group.bounds.width-36, height: 1))
            rule.boxType = .separator
            group.addSubview(rule)
        }
        func attach(_ control: NSControl, title: MouseText, in group: NSView, at y: CGFloat) {
            control.target = self
            control.action = #selector(changed(_:))
            control.setAccessibilityLabel(title.text)
            if control is NSSwitch {
                control.sizeToFit()
                control.setFrameOrigin(NSPoint(x: group.bounds.width - 18 - control.frame.width, y: y))
            }
            group.addSubview(control)
        }
        func header(_ key: MouseText, _ symbol: String, in group: NSView, toggle: NSSwitch, status: NSTextField) {
            let icon = NSImageView(frame: NSRect(x: 17, y: 19, width: 26, height: 26))
            icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 19, weight: .semibold)
            icon.contentTintColor = .controlAccentColor
            group.addSubview(icon)
            label(key, in: group, NSRect(x: 49, y: 19, width: group.bounds.width-120, height: 24),
                  size: 16, weight: .semibold)
            status.frame = NSRect(x: 49, y: 43, width: group.bounds.width-69, height: 19)
            status.font = .systemFont(ofSize: 12)
            group.addSubview(status)
            attach(toggle, title: key, in: group, at: 19)
            line(in: group, at: 74)
        }
        func options(_ key: MouseText, _ entries: [MouseText], in group: NSView, at y: CGFloat,
                     control: NSSegmentedControl, detail: NSTextField) {
            let width = group.bounds.width
            label(key, in: group, NSRect(x: 18, y: y, width: width-140, height: 22))
            detail.frame = NSRect(x: width-110, y: y, width: 92, height: 20)
            detail.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
            detail.alignment = .right
            detail.textColor = .secondaryLabelColor
            group.addSubview(detail)
            control.segmentCount = entries.count
            control.trackingMode = .selectOne
            control.segmentStyle = .rounded
            control.segmentDistribution = .fillEqually
            for (index, entry) in entries.enumerated() { control.setLabel(entry.text, forSegment: index) }
            control.frame = NSRect(x: 16, y: y+23, width: width-32, height: 29)
            attach(control, title: key, in: group, at: y)
        }
        func row(_ key: MouseText, hint: MouseText, at y: CGFloat, toggle: NSSwitch) {
            label(key, in: left, NSRect(x: 18, y: y, width: 246, height: 24))
            label(hint, in: left, NSRect(x: 18, y: y+24, width: 300, height: 36),
                  size: 12, weight: .regular, hint: true)
            attach(toggle, title: key, in: left, at: y-2)
        }
        header(.wheel, "computermouse.fill", in: left, toggle: wheelSwitch, status: wheelState)
        options(.speed, [.slow, .standard, .fast], in: left, at: 90, control: speed, detail: speedDetail)
        options(.duration, [.quick, .smooth, .gentle], in: left, at: 160, control: duration, detail: timeDetail)
        line(in: left, at: 232)
        row(.reverse, hint: .reverseHint, at: 252, toggle: reverse)
        row(.sideways, hint: .sidewaysHint, at: 320, toggle: sideways)

        header(.gestures, "arrow.up.and.down.and.arrow.left.and.right", in: right,
               toggle: gestureSwitch, status: gestureState)
        options(.distance, [.long, .medium, .short], in: right, at: 90, control: distance, detail: distanceDetail)
        practice.frame = NSRect(x: 18, y: 156, width: 324, height: 184)
        practice.setAccessibilityElement(true)
        practice.setAccessibilityRole(.group)
        practice.setAccessibilityLabel(MouseText.practice.text)
        practice.setAccessibilityHelp(MouseText.practiceHint.text)
        right.addSubview(practice)
        let caption = label(.practiceHint, in: right, NSRect(x: 17, y: 349, width: 326, height: 40),
                            size: 12, weight: .regular, hint: true)
        caption.alignment = .center
        practice.caption = caption
        practice.reset()

        let shield = NSImageView(frame: NSRect(x: 22, y: 430, width: 22, height: 22))
        shield.image = NSImage(systemSymbolName: "hand.raised", accessibilityDescription: nil)
        shield.contentTintColor = .secondaryLabelColor
        root.addSubview(shield)
        label(.privacy, in: root, NSRect(x: 52, y: 426, width: 566, height: 42),
              size: 12, weight: .regular, hint: true)
        let done = NSButton(title: MouseText.done.text, target: window, action: #selector(NSWindow.performClose(_:)))
        done.frame = NSRect(x: 644, y: 425, width: 90, height: 32)
        done.keyEquivalent = "\r"
        root.addSubview(done)
    }

    private func syncControls() {
        func show(_ status: NSTextField, enabled: Bool, running: Bool) {
            let state: MouseText = !enabled ? .off : running ? .ready :
                (CGPreflightPostEventAccess() ? .waiting : .access)
            status.stringValue = state.text
            status.textColor = running && enabled ? .systemGreen : .secondaryLabelColor
        }
        wheelSwitch.state = wheel.enabled ? .on : .off
        gestureSwitch.state = gestures.enabled ? .on : .off
        show(wheelState, enabled: wheel.enabled, running: wheel.running)
        show(gestureState, enabled: gestures.enabled, running: gestures.running)
        reverse.state = wheel.reversed ? .on : .off
        sideways.state = wheel.horizontal ? .on : .off
        speed.selectedSegment = wheel.speedIndex
        speedDetail.stringValue = ["0.65×", "1×", "1.5×"][wheel.speedIndex]
        let mode = wheel.durations.indices.contains(wheel.durationIndex) ? wheel.durationIndex : 1
        duration.selectedSegment = mode
        timeDetail.stringValue = String(Int((wheel.durations[mode] * 1000).rounded())) + " ms"
        distance.selectedSegment = gestures.sensitivity
        distanceDetail.stringValue = ["64 pt", "42 pt", "26 pt"][gestures.sensitivity]
        practice.sensitivity = gestures.sensitivity
    }

    @objc private func changed(_ control: NSControl) {
        if control === wheelSwitch { wheel.setEnabled(wheelSwitch.state == .on) }
        if control === gestureSwitch { gestures.setEnabled(gestureSwitch.state == .on) }
        if control === reverse { wheel.setReversed(reverse.state == .on) }
        if control === sideways { wheel.setHorizontal(sideways.state == .on) }
        if control === speed { wheel.setSpeed(speed.selectedSegment) }
        if control === duration { wheel.preference(duration.selectedSegment) }
        if control === distance {
            gestures.setSensitivity(distance.selectedSegment)
            practice.reset()
        }
        syncControls()
    }

    // 不调用任何控件的 action，不显示窗口。只用虚构坐标检查练习区。
    static func check(wheel: Wheel, gestures: MouseGestures) {
        let controller = MouseSettings(wheel: wheel, gestures: gestures)
        precondition(controller.window?.isVisible == false)
        precondition(controller.speed.selectedSegment == wheel.speedIndex)
        precondition(controller.distance.selectedSegment == gestures.sensitivity)
        precondition(controller.duration.segmentCount == 3)
        for key in MouseText.allCases {
            precondition(!key.text.isEmpty && key.text != key.rawValue)
        }
        let pad = controller.practice
        for button in [0, 2] {
            for (dx, dy, expected) in [(-80, 0, Swipe.left), (80, 0, .right), (0, -80, .up), (0, 80, .down)] {
                pad.begin(.zero, button: button)
                pad.track(CGPoint(x: dx, y: dy), button: button, release: true)
                precondition(pad.selection == expected)
                precondition(pad.caption?.stringValue.contains(expected.previewTitle) == true)
            }
        }
        pad.begin(.zero, button: 0)
        pad.track(CGPoint(x: 90, y: 90), button: 0, release: true)
        precondition(pad.selection == nil)
        pad.reset()
    }
}
