import AppKit
import Carbon

// CGEvent 以屏幕左上角为原点。斜向、短距离和折回起点都不触发切换。
enum Swipe: CaseIterable {
    case left, right, up, down

    static func direction(dx: CGFloat, dy: CGFloat, sensitivity: Int) -> Swipe? {
        let distance: CGFloat = sensitivity == 0 ? 64 : (sensitivity == 2 ? 26 : 42)
        guard dx.isFinite, dy.isFinite else { return nil }
        if abs(dx) >= distance && abs(dx) >= 1.4 * abs(dy) { return dx < 0 ? .left : .right }
        if abs(dy) >= distance && abs(dy) >= 1.4 * abs(dx) { return dy < 0 ? .up : .down }
        return nil
    }

    var key: Int {
        switch self {
        case .left: kVK_LeftArrow
        case .right: kVK_RightArrow
        case .up: kVK_UpArrow
        case .down: kVK_DownArrow
        }
    }

    // macOS 会给方向键附加 Fn 标志。未保留该组合键时不要移动文本光标。
    static func validModifiers(_ value: Int) -> Bool {
        value == controlKey || value == (controlKey | kEventKeyModifierFnMask)
    }

    var reserved: Bool {
        var list: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&list) == noErr,
              let keys = list?.takeRetainedValue() as? [[String: Any]] else { return false }
        return keys.contains {
            $0[kHISymbolicHotKeyEnabled as String] as? Bool == true &&
            $0[kHISymbolicHotKeyCode as String] as? Int == key &&
            Self.validModifiers($0[kHISymbolicHotKeyModifiers as String] as? Int ?? -1)
        }
    }

    func events() -> [CGEvent]? {
        guard let source = CGEventSource(stateID: .privateState) else { return nil }
        source.localEventsSuppressionInterval = 0
        let control = CGKeyCode(kVK_Control), arrow = CGKeyCode(key)
        guard let start = CGEvent(keyboardEventSource: source, virtualKey: control, keyDown: true),
              let down = CGEvent(keyboardEventSource: source, virtualKey: arrow, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: arrow, keyDown: false),
              let end = CGEvent(keyboardEventSource: source, virtualKey: control, keyDown: false)
        else { return nil }
        start.flags = .maskControl
        down.flags = [.maskControl, .maskNumericPad, .maskSecondaryFn]
        up.flags = down.flags
        end.flags = []
        return [start, down, up, end]
    }
}

private struct MiddleDrag {
    enum Result: Equatable { case click, cancel, swipe(Swipe) }
    let start: CGPoint
    let time: Double
    let pid: pid_t
    let activity: UInt32
    var moved = false

    mutating func track(_ point: CGPoint) {
        if hypot(point.x - start.x, point.y - start.y) > 7 { moved = true }
    }

    func finish(_ point: CGPoint, at now: Double, pid front: pid_t, activity count: UInt32,
                sensitivity: Int) -> Result {
        guard pid == front, activity == count, now >= time, now - time <= 5 else { return .cancel }
        let dx = point.x - start.x, dy = point.y - start.y
        if !moved && hypot(dx, dy) <= 7 { return .click }
        if let gesture = Swipe.direction(dx: dx, dy: dy, sensitivity: sensitivity) { return .swipe(gesture) }
        return .cancel
    }
}

@MainActor final class MouseGestures {
    private var port: CFMachPort?
    private var feed: CFRunLoopSource?
    private var drag: MiddleDrag?
    // 已接管按下时，即使手势在中途取消，也不能把孤立的松开交给另一扇窗口。
    private var ownsMiddlePress = false
    private func ownsContinuation(_ type: CGEventType) -> Bool {
        guard ownsMiddlePress else { return false }
        if type == .otherMouseUp { ownsMiddlePress = false }
        return true
    }
    private var click: CGEvent?
    private var expiry: Timer?
    private var serial: UInt = 0
    private let ownPID = ProcessInfo.processInfo.processIdentifier
    private static let modifiers: CGEventFlags = [.maskCommand, .maskAlternate, .maskShift, .maskControl, .maskSecondaryFn]
    private(set) var enabled = UserDefaults.standard.bool(forKey: "middleGestures")
    private(set) var sensitivity = min(2, max(0, UserDefaults.standard.object(forKey: "gestureDistance") as? Int ?? 1))
    var running: Bool { port.map { CGEvent.tapIsEnabled(tap: $0) } ?? false }
    var onNotice: ((String) -> Void)?
    var canBegin: (() -> Bool)?

    func setEnabled(_ value: Bool) {
        enabled = value
        UserDefaults.standard.set(value, forKey: "middleGestures")
        if value { connect() } else { disconnect() }
    }

    func setSensitivity(_ value: Int) {
        guard (0...2).contains(value) else { return }
        cancel()
        sensitivity = value
        UserDefaults.standard.set(value, forKey: "gestureDistance")
    }

    func cancel() {
        serial &+= 1
        drag = nil
        click = nil
        expiry?.invalidate()
        expiry = nil
    }

    func disconnect() {
        cancel()
        ownsMiddlePress = false
        if let port { CGEvent.tapEnable(tap: port, enable: false) }
        if let feed { CFRunLoopRemoveSource(CFRunLoopGetMain(), feed, .commonModes) }
        feed = nil
        if let port { CFMachPortInvalidate(port) }
        port = nil
    }

    func connect() {
        guard enabled, !running, CGPreflightPostEventAccess() else { return }
        disconnect()
        let mask = [CGEventType.otherMouseDown, .otherMouseDragged, .otherMouseUp]
            .reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
        let handler: CGEventTapCallBack = { proxy, type, event, context in
            guard let context else { return .passUnretained(event) }
            let owner = Unmanaged<MouseGestures>.fromOpaque(context).takeUnretainedValue()
            nonisolated(unsafe) let input = event
            nonisolated(unsafe) let target = proxy
            let pass = MainActor.assumeIsolated { owner.receive(type, input, target) }
            return pass ? .passUnretained(event) : nil
        }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap,
            options: .defaultTap, eventsOfInterest: mask, callback: handler,
            userInfo: Unmanaged.passUnretained(self).toOpaque()),
            let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else { return }
        port = tap
        feed = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    // 只比较事件总次数。手势过程中开始打字、滚动或点按别的键，立即放弃。
    private static func activity() -> UInt32 {
        [CGEventType.keyDown, .keyUp, .flagsChanged, .leftMouseDown, .rightMouseDown, .scrollWheel]
            .reduce(UInt32(0)) { $0 &+ CGEventSource.counterForEventType(.combinedSessionState, eventType: $1) }
    }
    private var front: pid_t? {
        guard !NSApp.isActive, canBegin?() != false,
              let app = NSWorkspace.shared.frontmostApplication, app.isActive,
              !app.isHidden, !app.isTerminated, app.activationPolicy == .regular,
              app.processIdentifier != ownPID else { return nil }
        return app.processIdentifier
    }

    private func receive(_ type: CGEventType, _ event: CGEvent, _ proxy: CGEventTapProxy) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            cancel()
            if type == .tapDisabledByTimeout, let port, enabled, CGPreflightPostEventAccess() {
                CGEvent.tapEnable(tap: port, enable: true)
            }
            return true
        }
        guard enabled, event.getIntegerValueField(.mouseEventButtonNumber) == 2,
              event.getIntegerValueField(.eventSourceUnixProcessID) != Int64(ownPID) else { return true }
        if type == .otherMouseDown {
            cancel()
            ownsMiddlePress = false
            guard event.flags.intersection(Self.modifiers).isEmpty, !IsSecureEventInputEnabled(),
                  !CGEventSource.buttonState(.combinedSessionState, button: .left),
                  !CGEventSource.buttonState(.combinedSessionState, button: .right),
                  CGPreflightPostEventAccess(), let pid = front, let saved = event.copy() else { return true }
            drag = MiddleDrag(start: event.location, time: ProcessInfo.processInfo.systemUptime,
                              pid: pid, activity: Self.activity())
            click = saved
            ownsMiddlePress = true
            expiry = Timer.scheduledTimer(withTimeInterval: 5, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.cancel() }
            }
            return false
        }
        guard ownsContinuation(type) else { return true }
        guard drag != nil else { return false }
        guard event.flags.intersection(Self.modifiers).isEmpty, !IsSecureEventInputEnabled() else {
            cancel()
            return false
        }
        if type == .otherMouseDragged {
            drag?.track(event.location)
            return false
        }
        guard type == .otherMouseUp, let held = drag, let original = click else { return true }
        cancel()
        guard let pid = front, CGPreflightPostEventAccess() else { return false }
        let count = Self.activity()
        switch held.finish(event.location, at: ProcessInfo.processInfo.systemUptime, pid: pid,
                           activity: count, sensitivity: sensitivity) {
        case .click:
            // 原始中键按下在本次松开事件之前进入下游，保留普通点按。
            original.tapPostEvent(proxy)
            return true
        case .cancel:
            return false
        case .swipe(let swipe):
            let token = serial
            let released = ProcessInfo.processInfo.systemUptime
            DispatchQueue.main.async { [weak self] in
                guard let self, self.enabled, self.serial == token, self.running else { return }
                guard swipe.reserved, let events = swipe.events() else {
                    self.onNotice?(tr(.gestureUnavailable))
                    return
                }
                guard self.front == pid, !IsSecureEventInputEnabled(), CGPreflightPostEventAccess(),
                      ProcessInfo.processInfo.systemUptime - released < 0.15,
                      Self.activity() == count, CGEventSource.flagsState(.combinedSessionState)
                        .intersection(Self.modifiers).isEmpty else { return }
                for e in events {
                    e.timestamp = DispatchTime.now().uptimeNanoseconds
                    e.post(tap: .cghidEventTap)
                }
            }
            return false
        }
    }

    static func check() {
        let start = CGPoint(x: 100, y: 100)
        var drag = MiddleDrag(start: start, time: 1, pid: 7, activity: 5)
        func finish(_ x: CGFloat, _ y: CGFloat, _ level: Int = 1, _ t: Double = 2,
                    _ pid: pid_t = 7, _ count: UInt32 = 5) -> MiddleDrag.Result {
            drag.finish(CGPoint(x: start.x + x, y: start.y + y), at: t, pid: pid,
                        activity: count, sensitivity: level)
        }
        precondition(finish(0, 0) == .click && finish(3, 4) == .click)
        precondition(finish(40, 0) == .cancel && finish(30, 0, 2) == .swipe(.right))
        precondition(finish(55, 0, 0) == .cancel && finish(-64, 0, 0) == .swipe(.left))
        precondition(finish(0, 42) == .swipe(.down) && finish(0, -42) == .swipe(.up))
        precondition(finish(80, 75) == .cancel && finish(80, 1, 1, 7) == .cancel)
        precondition(finish(80, 1, 1, 2, 9) == .cancel && finish(80, 1, 1, 2, 7, 6) == .cancel)
        drag.track(.zero)
        precondition(finish(0, 0) == .cancel)
        precondition(Swipe.validModifiers(controlKey | kEventKeyModifierFnMask))
        precondition(!Swipe.validModifiers(controlKey | shiftKey))
        let mouse = MouseGestures()
        precondition(!mouse.ownsContinuation(.otherMouseDragged))
        mouse.ownsMiddlePress = true
        mouse.drag = drag
        mouse.cancel()
        precondition(mouse.drag == nil && mouse.ownsContinuation(.otherMouseDragged))
        precondition(mouse.ownsContinuation(.otherMouseUp))
        precondition(!mouse.ownsContinuation(.otherMouseUp))
        for swipe in Swipe.allCases {
            guard let events = swipe.events() else { preconditionFailure() }
            precondition(events.map(\.type) == [.flagsChanged, .keyDown, .keyUp, .flagsChanged])
            precondition(events.map { $0.getIntegerValueField(.keyboardEventKeycode) } ==
                [59, Int64(swipe.key), Int64(swipe.key), 59])
            precondition(events[1].flags.contains(.maskControl) && events.last?.flags.isEmpty == true)
        }
        print(tr(.testGestures))
    }
}
