import AppKit
import Carbon
import QuartzCore
import ServiceManagement

// 仅比较两次采样的事件总数。没有普通按键的键码、字符、事件对象或事件回放。
struct Sample {
    let time: Double
    let shift: Bool
    let blocked: Bool
    let mods: UInt32
    let activity: UInt32
    let ready: Bool

    static func read() -> Sample {
        let session = CGEventSourceStateID.combinedSessionState
        let flags = CGEventSource.flagsState(session)
        let mods = CGEventSource.counterForEventType(session, eventType: .flagsChanged)
        var sum: UInt32 = 0
        var keysReady = false
        for kind in activityTypes {
            let count = CGEventSource.counterForEventType(session, eventType: kind)
            if kind == .keyDown { keysReady = count != 0 }
            sum &+= count
        }
        let shift = flags.contains(.maskShift)
        let other = !flags.intersection([.maskControl,.maskCommand,.maskAlternate,.maskSecondaryFn]).isEmpty
        let dragging = shift && (CGEventSource.buttonState(session, button: .left)
                              || CGEventSource.buttonState(session, button: .right)
                              || CGEventSource.buttonState(session, button: .center))
        return Sample(time: ProcessInfo.processInfo.systemUptime, shift: shift,
                      blocked: other || dragging || (shift && IsSecureEventInputEnabled()),
                      mods: mods, activity: sum,
                      ready: keysReady && CGEventSource.flagsState(session) == flags
                           && CGEventSource.counterForEventType(session, eventType: .flagsChanged) == mods)
    }
    static let activityTypes: [CGEventType] = [.keyDown, .keyUp, .leftMouseDown, .leftMouseUp,
        .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp, .leftMouseDragged,
        .rightMouseDragged, .otherMouseDragged, .scrollWheel]
}

struct Tap {
    enum Result: Equatable { case none, begin, change, cancel }
    private var last: Sample?
    private var start: Double?
    mutating func step(_ point: Sample) -> Result {
        defer { last = point }
        guard let p = last, point.ready, p.ready, point.time >= p.time, point.time - p.time < 0.09,
              !p.blocked, !point.blocked, point.activity == p.activity,
              point.mods &- p.mods == (point.shift == p.shift ? 0 : 1)
        else { start = nil; return .cancel }
        if !p.shift && point.shift { start = point.time; return .begin }
        if p.shift && !point.shift {
            defer { start = nil }
            if let t = start, (0.018...0.35).contains(point.time - t) { return .change }
            return .cancel
        }
        return .none
    }
}

enum Language: String {
    case abc = "com.apple.keylayout.ABC"
    case pinyin = "com.apple.inputmethod.SCIM.ITABC"
    var name: String { self == .abc ? "ABC" : tr(.pinyin) }
    var other: Language { self == .abc ? .pinyin : .abc }
    static func current() -> Language? {
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let id = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else { return nil }
        return Language(rawValue: Unmanaged<CFString>.fromOpaque(id).takeUnretainedValue() as String)
    }
    func select() -> Bool {
        // 不添加或启用输入法，只在这台电脑现有的两种输入源之间切换。
        let q: [CFString: Any] = [kTISPropertyInputSourceID: rawValue,
                                  kTISPropertyInputSourceIsEnabled: true,
                                  kTISPropertyInputSourceIsSelectCapable: true]
        guard let list = TISCreateInputSourceList(q as CFDictionary, false)?.takeRetainedValue()
                          as? [TISInputSource], let destination = list.first else { return false }
        return TISSelectInputSource(destination) == noErr
    }
}

// 仅构造固定的系统快捷键。未注册、被修改或没有授权时，不向应用发送空格。
enum SystemShortcut {
    static func reserved() -> Bool {
        var list: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&list) == noErr,
              let keys = list?.takeRetainedValue() as? [[String: Any]] else { return false }
        return keys.contains {
            ($0[kHISymbolicHotKeyEnabled as String] as? Bool) == true &&
            ($0[kHISymbolicHotKeyCode as String] as? Int) == kVK_Space &&
            ($0[kHISymbolicHotKeyModifiers as String] as? Int) == controlKey
        }
    }
    static func events() -> [CGEvent]? {
        guard let source = CGEventSource(stateID: .privateState) else { return nil }
        source.localEventsSuppressionInterval = 0
        let control = CGKeyCode(kVK_Control), space = CGKeyCode(kVK_Space)
        guard let start = CGEvent(keyboardEventSource:source, virtualKey:control, keyDown:true),
              let down = CGEvent(keyboardEventSource:source, virtualKey:space, keyDown:true),
              let up = CGEvent(keyboardEventSource:source, virtualKey:space, keyDown:false),
              let end = CGEvent(keyboardEventSource:source, virtualKey:control, keyDown:false)
        else { return nil }
        start.flags = .maskControl
        down.flags = .maskControl
        up.flags = .maskControl
        end.flags = []
        return [start,down,up,end]
    }
    static func safe(_ before: Sample, _ after: Sample) -> Bool {
        before.ready && after.ready && !before.blocked && !after.blocked &&
        !before.shift && !after.shift && before.mods == after.mods &&
        before.activity == after.activity && after.time >= before.time && after.time - before.time < 0.08
    }
    // macOS 26 同批处理两次松开时可能先切换再回退。错开 Space 与 Control
    // 的释放，且在真正投递时更新时间戳。释放不依赖焦点或其他状态。
    @MainActor
    static func deliver(_ events: [CGEvent], send: @escaping @MainActor (CGEvent) -> Void) {
        precondition(events.count == 4)
        for event in events.prefix(3) {
            event.timestamp = DispatchTime.now().uptimeNanoseconds
            send(event)
        }
        let release = events[3]
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(20)) {
            release.timestamp = DispatchTime.now().uptimeNanoseconds
            send(release)
        }
    }
    @MainActor static func check() {
        guard let pair = events() else { preconditionFailure(tr(.shortcutFailed)) }
        precondition(pair.map(\.type) == [.flagsChanged,.keyDown,.keyUp,.flagsChanged])
        precondition(pair.map(\.flags) == [.maskControl,.maskControl,.maskControl,[]])
        precondition(pair.map { $0.getIntegerValueField(.keyboardEventKeycode) } == [59,49,49,59])
        func sample(_ t:Double=0, shift:Bool=false, block:Bool=false, mods:UInt32=2, count:UInt32=1, ready:Bool=true) -> Sample {
            Sample(time:t,shift:shift,blocked:block,mods:mods,activity:count,ready:ready)
        }
        precondition(safe(sample(),sample(0.01)))
        for other in [sample(0.1),sample(-0.1),sample(shift:true),sample(block:true),
                      sample(mods:3),sample(count:2),sample(ready:false)] {
            precondition(!safe(sample(), other))
        }
        var sent = [CGEvent]()
        deliver(pair) { sent.append($0) }
        precondition(sent.count == 3)
        let limit = Date(timeIntervalSinceNow: 1)
        while sent.count < 4 && Date() < limit { RunLoop.main.run(until:Date(timeIntervalSinceNow:0.005)) }
        precondition(sent.count == 4 && sent[3].flags.isEmpty)
        let gap = sent[3].timestamp - sent[2].timestamp
        precondition(gap >= 20_000_000)
        print(tr(.testShortcut),Double(gap)/1e6,tr(.reserved),localizedFlag(reserved()))
    }
}

// 首选系统快捷键，全程不激活轻切。没有事件投递授权时沿用 2.1 的兼容办法。
@MainActor
final class InputSwitch {
    private struct Request {
        let origin: NSRunningApplication
        let target: Language
        let started = ProcessInfo.processInfo.systemUptime
        let completion: (String) -> Void
    }
    private var pending: Request?
    private var returning = false
    private var serial = 0
    private var cancelledAt: Double?
    private var shortcutPending = false
    var compatibility = UserDefaults.standard.bool(forKey:"legacyFocus")
    var menuOpen = false
    var busy: Bool { pending != nil || shortcutPending }
    var method: String {
        if compatibility { return tr(.compatFocus) }
        if !CGPreflightPostEventAccess() { return tr(.compatPermission) }
        return SystemShortcut.reserved() ? tr(.keepFocus) : tr(.enableHotkey)
    }
    private var front: NSRunningApplication? { NSWorkspace.shared.frontmostApplication }
    private var ownPID: pid_t { ProcessInfo.processInfo.processIdentifier }

    func begin(from current: Language, completion: @escaping (String) -> Void) {
        guard !busy, !menuOpen else { return }
        guard !IsSecureEventInputEnabled(), Language.current() == current,
              let origin = front, origin.isActive, origin.processIdentifier != ownPID,
              !origin.isTerminated, !origin.isHidden, origin.activationPolicy == .regular
        else { completion(tr(.useShortcut)); return }
        serial &+= 1
        let token = serial
        cancelledAt = nil
        returning = false
        if !compatibility && CGPreflightPostEventAccess() {
            let before = Sample.read()
            guard SystemShortcut.reserved(), let events = SystemShortcut.events() else {
                completion(tr(.checkHotkey))
                return
            }
            guard front?.processIdentifier == origin.processIdentifier, origin.isActive,
                  current == Language.current(), CGPreflightPostEventAccess(),
                  !IsSecureEventInputEnabled(), SystemShortcut.safe(before, Sample.read()) else {
                completion(tr(.stateChanged))
                return
            }
            // 一次手势只发送一组，不重试，不转发打字内容，不切换应用。
            shortcutPending = true
            SystemShortcut.deliver(events) { $0.post(tap: .cghidEventTap) }
            DispatchQueue.main.asyncAfter(deadline: .now()+0.075) { [weak self] in
                guard let self, self.serial == token else { return }
                self.shortcutPending = false
            }
            DispatchQueue.main.asyncAfter(deadline: .now()+0.67) { [weak self] in
                guard let self, self.serial == token else { return }
                guard self.front?.processIdentifier == origin.processIdentifier else {
                    completion(tr(.windowChanged))
                    return
                }
                completion(Language.current() == current.other ? tr(.systemReports, current.other.name) :
                           tr(.tryCompat))
            }
            return
        }
        pending = Request(origin: origin, target: current.other, completion: completion)
        // 只在用户单击 Shift 或点菜单后请求一次，即使系统拒绝也不循环激活。
        NSApp.activate(ignoringOtherApps: true)
        if NSApp.isActive { activated() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.20) { [weak self] in
            guard let self, self.serial == token, self.busy else { return }
            self.cancel()
        }
    }
    func changed(to app: NSRunningApplication) {
        if app.processIdentifier == ownPID { releaseLateActivation(); return }
        guard let request = pending,
              app.processIdentifier != request.origin.processIdentifier else { return }
        // 用户选了第三个应用，绝不把它切回原窗口。
        cancel(tr(.cancelled))
    }
    func cancel(_ message: String = tr(.tryShortcut)) {
        guard let request = pending else { return }
        pending = nil
        cancelledAt = ProcessInfo.processInfo.systemUptime
        releaseLateActivation()
        request.completion(message)
    }
    // 请求超时或被打断后，系统仍可能迟到地激活无窗口的轻切。
    func releaseLateActivation() {
        guard let cancelledAt, !menuOpen, !busy, NSApp.isActive,
              ProcessInfo.processInfo.systemUptime - cancelledAt < 1,
              front?.processIdentifier == ownPID else { return }
        self.cancelledAt = nil
        NSApp.deactivate()
    }
    func activated() {
        guard let request = pending, NSApp.isActive else { releaseLateActivation(); return }
        guard !returning else { return }
        let origin = request.origin
        if let app = front, app.processIdentifier != ownPID,
           app.processIdentifier != origin.processIdentifier {
            changed(to: app)
            return
        }
        guard !origin.isTerminated, !origin.isHidden else {
            cancel(tr(.closed))
            return
        }
        returning = true
        let token = serial
        let ok = ProcessInfo.processInfo.systemUptime - request.started < 0.17
            && !IsSecureEventInputEnabled() && request.target.select()
        // 给输入法服务一个刷新间隔分发输入源变化，避免原窗口过早取回旧上下文。
        DispatchQueue.main.asyncAfter(deadline: .now() + (ok ? 0.018 : 0)) { [weak self] in
            guard let self, self.serial == token, let request = self.pending else { return }
            self.restore(request, selected: ok)
        }
    }
    private func restore(_ request: Request, selected ok: Bool) {
        let origin = request.origin
        guard NSApp.isActive, front?.processIdentifier == ownPID, !menuOpen,
              !origin.isTerminated, !origin.isHidden, !IsSecureEventInputEnabled() else {
            cancel(tr(.windowChanged))
            return
        }
        pending = nil
        NSApp.yieldActivation(to: origin)
        let returned = origin.activate(from: .current, options: [])
        if !returned && NSApp.isActive { NSApp.deactivate() }
        let token = serial
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            guard let self, self.serial == token else { return }
            if !self.menuOpen && NSApp.isActive && self.front?.processIdentifier == self.ownPID { NSApp.deactivate() }
            let restored = self.front?.processIdentifier == origin.processIdentifier
            request.completion(ok && returned && restored && Language.current() == request.target
                ? tr(.systemReports, request.target.name) : tr(.notConfirmed))
        }
    }
}

@MainActor
final class Switcher: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let input = InputSwitch()
    let wheel = Wheel()
    let gestures = MouseGestures()
    private var keyboardGuide: KeyboardGuide?
    private var mouseSettings: MouseSettings?
    let menu = NSMenu()
    lazy var item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    var timer: DispatchSourceTimer?
    var tap = Tap()
    var first: Language?
    var foreground: pid_t?
    var paused = false
    var result = tr(.tapHint) { didSet { item.button?.toolTip = tr(.tooltip, result) } }

    func applicationDidFinishLaunching(_ note: Notification) {
        gestures.onNotice = { [weak self] text in self?.result = text }
        gestures.canBegin = { [weak self] in
            guard let self, !self.input.menuOpen, !self.input.busy else { return false }
            for window in [self.mouseSettings?.window, self.keyboardGuide?.window].compactMap({ $0 }) {
                if window.isVisible, window.frame.contains(NSEvent.mouseLocation),
                   NSWindow.windowNumber(at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0) == window.windowNumber {
                    return false
                }
            }
            return true
        }
        menu.delegate = self
        item.menu = menu
        item.button?.toolTip = tr(.tooltip, tr(.tapTitle))
        refresh()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.willSleepNotification,
                     NSWorkspace.didWakeNotification, NSWorkspace.sessionDidResignActiveNotification,
                     NSWorkspace.sessionDidBecomeActiveNotification, NSWorkspace.screensDidSleepNotification] {
            center.addObserver(self, selector: #selector(contextChanged(_:)), name: name, object: nil)
        }
        NotificationCenter.default.addObserver(self,selector:#selector(contextChanged(_:)),
                   name:NSApplication.didChangeScreenParametersNotification,object:nil)
        NotificationCenter.default.addObserver(self, selector: #selector(settingsClosing(_:)),
                                               name: NSWindow.willCloseNotification, object: nil)
        let firstLaunch = !UserDefaults.standard.bool(forKey:"wheelSetup")
        if firstLaunch {
            DispatchQueue.main.async { [weak self] in self?.showHelp(firstLaunch: true) }
        } else {
            configureLogin()
            startTimer()
            wheel.connect(ask: CommandLine.arguments.contains("--setup"))
            gestures.connect()
        }
    }
    @objc private func settingsClosing(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              window === keyboardGuide?.window || window === mouseSettings?.window else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, NSApp.isActive, !self.input.menuOpen, NSApp.modalWindow == nil,
                  self.keyboardGuide?.window?.isVisible != true,
                  self.mouseSettings?.window?.isVisible != true else { return }
            NSApp.deactivate()
        }
    }
    @objc func showGuide() {
        DispatchQueue.main.async { [weak self] in self?.showHelp(firstLaunch: false) }
    }
    private func showHelp(firstLaunch: Bool) {
        reset()
        timer?.cancel()
        timer = nil
        wheel.stopMotion()
        let choice = Welcome.present(firstLaunch: firstLaunch)
        if firstLaunch {
            if choice.login { configureLogin() }
            else { UserDefaults.standard.set(true, forKey: "loginConfigured") }
        }
        UserDefaults.standard.set(true,forKey:"wheelSetup")
        startTimer()
        if choice.settings {
            if wheel.enabled { wheel.connect(ask:true) }
            else if !CGPreflightPostEventAccess() { _ = CGRequestPostEventAccess() }
            openAccessSettings()
        } else if firstLaunch { wheel.connect() }
        gestures.connect()
        if NSApp.isActive { NSApp.deactivate() }
    }
    private func openAccessSettings() {
        if let u = URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(u)
        }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        item.button?.performClick(nil)
        return true
    }
    func applicationDidBecomeActive(_ note: Notification) { input.activated() }
    @objc func contextChanged(_ note: Notification) {
        reset()
        wheel.stopMotion()
        gestures.cancel()
        if note.name == NSWorkspace.willSleepNotification || note.name == NSWorkspace.screensDidSleepNotification
            || note.name == NSWorkspace.sessionDidResignActiveNotification { input.cancel() }
        if note.name == NSWorkspace.didWakeNotification || note.name == NSApplication.didChangeScreenParametersNotification {
            wheel.reconnect()
            gestures.connect()
            return
        }
        if note.name == NSWorkspace.didActivateApplicationNotification {
            if let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication {
                input.changed(to: app)
            }
            if wheel.enabled && !wheel.running && CGPreflightPostEventAccess() { wheel.connect() }
            gestures.connect()
        }
    }
    func reset() { tap = Tap(); first = nil; foreground = nil }
    func refresh() {
        item.button?.title = paused ? "⇧ Ⅱ" : "⇧"
        item.button?.setAccessibilityLabel(paused ? tr(.axPaused) : tr(.axActive))
    }
    func startTimer() {
        guard timer == nil, !paused else { return }
        let source = DispatchSource.makeTimerSource(queue: .main)
        source.schedule(deadline: .now(), repeating: .milliseconds(12), leeway: .milliseconds(1))
        source.setEventHandler { [weak self] in self?.tick() }
        timer = source
        source.resume()
    }
    func tick() {
        guard !input.busy, !NSApp.isActive else { reset(); return }
        switch tap.step(Sample.read()) {
        case .begin:
            first = Language.current()
            foreground = NSWorkspace.shared.frontmostApplication?.processIdentifier
        case .change:
            defer { first = nil; foreground = nil }
            guard let first, let foreground, foreground == NSWorkspace.shared.frontmostApplication?.processIdentifier,
                  first == Language.current(), !IsSecureEventInputEnabled() else { return }
            performChange(first)
        case .cancel: first = nil; foreground = nil
        case .none: break
        }
    }
    func performChange(_ current: Language) {
        guard !IsSecureEventInputEnabled() else { result = tr(.secure); return }
        wheel.stopMotion()
        reset()
        input.begin(from: current) { [weak self] message in self?.result = message }
    }
    func menuWillOpen(_ menu: NSMenu) {
        input.menuOpen = true
        gestures.cancel()
        input.cancel()
        wheel.stopMotion()
        reset()
        timer?.cancel()
        timer = nil
    }
    func menuDidClose(_ menu: NSMenu) {
        input.menuOpen = false
        input.releaseLateActivation()
        reset()
        startTimer()
    }
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func line(_ label: String, _ action: Selector? = nil, _ symbol: String? = nil) {
            let entry = NSMenuItem(title: label, action: action, keyEquivalent: "")
            entry.target = self
            if let symbol { entry.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
            menu.addItem(entry)
        }
        line(tr(.tooltip, tr(paused ? .paused : .tapTitle)))
        line(tr(.mouseSettings), #selector(showMouseSettings), "computermouse")
        line(tr(.keyboardGuide), #selector(showKeyboardGuide), "keyboard")
        menu.addItem(.separator())
        line(tr(.inputSource, Language.current()?.name ?? tr(.other)))
        line(input.method)
        line(result)
        menu.addItem(.separator())
        line(paused ? tr(.resumeShift) : tr(.pauseShift), #selector(togglePause))
        if let lang = Language.current() { line(tr(.switchTo, lang.other.name), #selector(manual)) }
        if CGPreflightPostEventAccess() {
            line(input.compatibility ? tr(.useSystem) : tr(.useCompatibility), #selector(toggleMethod))
        }
        menu.addItem(.separator())
        line(tr(.scrollState, wheel.state))
        if gestures.enabled && !gestures.running { line(tr(.gestureWaiting)) }
        line(wheel.running ? tr(.pauseScroll) : (wheel.enabled ? tr(.reconnect) : tr(.enableScroll)),#selector(controlWheel))
        for (idx,title) in [tr(.quick),tr(.smooth),tr(.gentle)].enumerated() {
            let mode = NSMenuItem(title:title,action:#selector(chooseMode(_:)),keyEquivalent:"")
            mode.tag=idx
            mode.target=self
            mode.state=wheel.durationIndex == idx ? .on : .off
            menu.addItem(mode)
        }
        menu.addItem(.separator())
        line(loginText,#selector(startAtLogin))
        line(tr(.guide), #selector(showGuide))
        line(tr(.quit), #selector(quit))
    }
    var loginText:String {
        switch SMAppService.mainApp.status {
        case .enabled:return tr(.loginOn)
        case .requiresApproval:return tr(.loginPending)
        case .notRegistered:return tr(.loginOff)
        default:return tr(.loginMissing)
        }
    }
    func configureLogin() {
        let service=SMAppService.mainApp
        guard !UserDefaults.standard.bool(forKey:"loginConfigured") else {return}
        do {
            if service.status == .notRegistered { try service.register() }
            if service.status == .enabled || service.status == .requiresApproval {
                UserDefaults.standard.set(true,forKey:"loginConfigured")
            }
        } catch { result = tr(.loginRetry) }
    }
    @objc func startAtLogin(){
        let service=SMAppService.mainApp
        do {
            switch service.status {
            case .enabled:try service.unregister()
            case .requiresApproval:SMAppService.openSystemSettingsLoginItems()
            default:try service.register()
            }
            UserDefaults.standard.set(true,forKey:"loginConfigured")
        } catch { result=tr(.loginHelp) }
    }
    @objc func controlWheel() {
        if wheel.running {wheel.setEnabled(false)}
        else if !wheel.enabled { wheel.setEnabled(true) }
        else {
            wheel.connect(ask:true)
            if !CGPreflightPostEventAccess() { openAccessSettings() }
        }
        gestures.connect()
    }
    @objc func showKeyboardGuide() {
        if keyboardGuide == nil { keyboardGuide = KeyboardGuide() }
        keyboardGuide?.present()
    }
    @objc func showMouseSettings() {
        if mouseSettings == nil { mouseSettings = MouseSettings(wheel: wheel, gestures: gestures) }
        gestures.connect()
        mouseSettings?.present()
    }
    @objc func chooseMode(_ entry:NSMenuItem) { wheel.preference(entry.tag) }
    @objc func toggleMethod() {
        input.compatibility.toggle()
        UserDefaults.standard.set(input.compatibility,forKey:"legacyFocus")
        reset()
        result = tr(.tapHint)
    }
    func applicationWillTerminate(_ note:Notification){gestures.disconnect();wheel.disconnect();timer?.cancel()}
    @objc func togglePause() {
        paused.toggle()
        reset()
        if paused { timer?.cancel(); timer = nil } else { startTimer() }
        refresh()
    }
    @objc func manual() {
        guard let lang = Language.current() else { return }
        let origin = NSWorkspace.shared.frontmostApplication?.processIdentifier
        DispatchQueue.main.async { [weak self] in
            guard origin == NSWorkspace.shared.frontmostApplication?.processIdentifier else { return }
            self?.performChange(lang)
        }
    }
    @objc func quit() { NSApp.terminate(nil) }
}

// 自检使用虚构的计数，不发送按键，也不需要输入任何内容。
func checkTaps() {
    var passed = 0
    func sample(_ t: Int, _ shift: Bool, _ n: UInt32, _ count: UInt32 = 8, blocked: Bool = false, ok: Bool = true) -> Sample {
        Sample(time: Double(t)/1000,shift: shift,blocked: blocked,mods: n,activity: count,ready: ok)
    }
    func expect(_ name: String, _ samples: [Sample], _ expected: Int) {
        var state = Tap(), actual = 0
        for sample in samples { if state.step(sample) == .change { actual += 1 } }
        precondition(actual == expected, name)
        passed += 1
    }
    let a = sample(0,false,0), b = sample(12,true,1), c = sample(72,false,2)
    expect("tap",[a,b,c],1)
    expect("two taps",[a,b,c,sample(110,true,3),sample(178,false,4)],2)
    expect("no press",[a,c],0)
    expect("start held",[b,c],0)
    expect("hold",[a,b]+[65,120,190,250,320,375].map{sample($0,true,1)}+[sample(400,false,2)],0)
    expect("bounce",[a,b,sample(24,false,2)],0)
    expect("sleep",[a,b,sample(160,false,2)],0)
    expect("already modified",[sample(0,false,0,blocked:true),b,c],0)
    expect("modified",[a,b,sample(35,true,2,blocked:true),sample(75,false,4)],0)
    expect("two modifiers missed",[a,b,sample(72,false,4)],0)
    expect("two shifts",[a,b,sample(30,true,2),sample(44,true,3),sample(72,false,4)],0)
    expect("mouse held / secure input",[a,sample(12,true,1,blocked:true),c],0)
    expect("lost reading",[a,b,sample(40,true,1,ok:false),c],0)
    expect("no counts",[a,sample(12,true,1,ok:false),c],0)
    expect("counter wrap",[sample(0,false,.max),sample(12,true,0),sample(70,false,1)],1)
    expect("key with press",[a,sample(12,true,1,10),sample(50,false,2,10)],0)
    expect("key before release",[a,b,sample(55,false,2,10)],0)
    expect("other action then valid",[a,b,sample(30,true,1,9),sample(61,false,2,10),
          sample(92,true,3,10),sample(145,false,4,10)],1)
    for (i,type) in Sample.activityTypes.enumerated() {
        let changed = UInt32(i + 9)
        expect("activity \(type.rawValue)",[a,b,sample(36,true,1,changed),sample(72,false,2,changed)],0)
    }
    print(tr(.testTaps),passed)
}
@MainActor
func checkSystem() -> Bool {
    let sample = Sample.read()
    let state = CGEventSourceStateID.combinedSessionState
    let hasCounts = CGEventSource.counterForEventType(state,eventType:.keyDown) > 0 &&
                    CGEventSource.counterForEventType(state,eventType:.flagsChanged) > 0
    print(tr(.testAvailable),localizedFlag(hasCounts),tr(.testStable),localizedFlag(sample.ready),tr(.testSecure),localizedFlag(IsSecureEventInputEnabled()))
    guard hasCounts, sample.ready, !sample.shift, !sample.blocked, !IsSecureEventInputEnabled(),
          let start = Language.current() else { return false }
    print(tr(.inputSource,start.name), tr(.testReadOnly))
    return true
}

// 在内存中生成欢迎页和菜单。无需显示界面、请求权限或变更登录项。
@MainActor
func checkLocalization() -> Bool {
    let bundle = Bundle.main
    guard let locale = bundle.preferredLocalizations.first,
          let name = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String,
          let purpose = bundle.object(forInfoDictionaryKey: "NSAccessibilityUsageDescription") as? String,
          !name.isEmpty, purpose.contains(name), purpose.contains("Control") else { return false }
    for key in UIString.allCases {
        let value = tr(key)
        guard !value.isEmpty, value != key.rawValue else { return false }
    }
    let welcome = Welcome.makeAlert(firstLaunch: true)
    let help = Welcome.makeAlert()
    let ui = Switcher()
    ui.menuNeedsUpdate(ui.menu)
    let labels = ui.menu.items.map(\.title)
    guard welcome.messageText == tr(.welcomeTitle), welcome.informativeText.contains(name),
          welcome.buttons.first?.title == tr(.openSettings),
          (welcome.accessoryView as? NSButton)?.title == tr(.startAtLogin),
          help.messageText.contains(name), help.buttons.last?.title == tr(.close),
          labels.first?.contains(name) == true, labels.last == tr(.quit),
          labels.contains(tr(.guide)), labels.contains(tr(.pauseShift)),
          labels.contains(tr(.mouseSettings)), labels.contains(tr(.keyboardGuide)),
          labels.contains(tr(.quick)), labels.contains(tr(.smooth)), labels.contains(tr(.gentle)),
          !labels.contains(where: { $0.contains("%@") }) else { return false }
    ui.paused = true
    ui.menuNeedsUpdate(ui.menu)
    guard ui.menu.items.contains(where: { $0.title == tr(.resumeShift) }) else { return false }
    KeyboardGuide.check()
    MouseSettings.check(wheel: ui.wheel, gestures: ui.gestures)
    print([locale, name, welcome.messageText, tr(.openSettings), tr(.smooth), tr(.quit)].joined(separator: " | "))
    return true
}

if CommandLine.arguments.contains("--check-localization") {
    _ = NSApplication.shared
    exit(checkLocalization() ? 0 : 1)
} else if CommandLine.arguments.contains("--status") {
    _ = NSApplication.shared
    let svc=SMAppService.mainApp
    print(tr(.statusLogin), localizedFlag(svc.status == .enabled), tr(.statusPending), localizedFlag(svc.status == .requiresApproval))
    print(tr(.statusWheel), localizedFlag(!UserDefaults.standard.bool(forKey:"wheelOff")))
    print(tr(.statusShift), tr(InputSwitch().compatibility ? .statusCompat : .statusSystem))
    print(tr(.statusNote))
    exit(0)
} else if CommandLine.arguments.contains("--self-test") {
    checkTaps()
    checkWheel()
    checkFilter()
    _ = NSApplication.shared
    let initial = Welcome.makeAlert(firstLaunch:true)
    precondition(initial.buttons.count == 2 && (initial.accessoryView as? NSButton)?.state == .on)
    precondition(Welcome.makeAlert().accessoryView == nil)
    print(tr(.testWelcome))
    SystemShortcut.check()
    MouseGestures.check()
    KeyboardGuide.check()
    MouseSettings.check(wheel: Wheel(), gestures: MouseGestures())
    exit(checkSystem() ? 0 : 1)
} else {
    let app = NSApplication.shared
    if let id = Bundle.main.bundleIdentifier,
       let running = NSRunningApplication.runningApplications(withBundleIdentifier: id).first(where: { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }) {
        running.activate(options: [])
        exit(0)
    }
    let delegate = Switcher()
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
}
