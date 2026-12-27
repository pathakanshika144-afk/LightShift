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
    var name: String { self == .abc ? "ABC" : "简体拼音" }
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
        guard let pair = events() else { preconditionFailure("无法构造系统快捷键") }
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
        print("Shortcut checks 14 (no posting), release interval ms",Double(gap)/1e6,"Control-space reserved",reserved())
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
        if compatibility { return "兼容切换 · 短暂移交焦点" }
        if !CGPreflightPostEventAccess() { return "兼容切换 · 等待辅助功能授权" }
        return SystemShortcut.reserved() ? "系统切换 · 保持窗口焦点" : "请启用系统 Control＋空格"
    }
    private var front: NSRunningApplication? { NSWorkspace.shared.frontmostApplication }
    private var ownPID: pid_t { ProcessInfo.processInfo.processIdentifier }

    func begin(from current: Language, completion: @escaping (String) -> Void) {
        guard !busy, !menuOpen else { return }
        guard !IsSecureEventInputEnabled(), Language.current() == current,
              let origin = front, origin.isActive, origin.processIdentifier != ownPID,
              !origin.isTerminated, !origin.isHidden, origin.activationPolicy == .regular
        else { completion("当前窗口请用 Win+空格"); return }
        serial &+= 1
        let token = serial
        cancelledAt = nil
        returning = false
        if !compatibility && CGPreflightPostEventAccess() {
            let before = Sample.read()
            guard SystemShortcut.reserved(), let events = SystemShortcut.events() else {
                completion("请检查系统的 Control＋空格快捷键")
                return
            }
            guard front?.processIdentifier == origin.processIdentifier, origin.isActive,
                  current == Language.current(), CGPreflightPostEventAccess(),
                  !IsSecureEventInputEnabled(), SystemShortcut.safe(before, Sample.read()) else {
                completion("窗口或按键状态有变化，已跳过")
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
                    completion("窗口已变化，请核对输入源")
                    return
                }
                completion(Language.current() == current.other ? "系统显示" + current.other.name :
                           "切换未确认，可启用兼容切换")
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
        cancel("已换窗口，取消切换")
    }
    func cancel(_ message: String = "本次未切换，可用 Win+空格") {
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
            cancel("原窗口已关闭或隐藏")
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
            cancel("窗口已变化，请核对输入源")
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
                ? "系统显示" + request.target.name : "切换未确认，可用 Win+空格")
        }
    }
}

@MainActor
final class Switcher: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let input = InputSwitch()
    let wheel = Wheel()
    let menu = NSMenu()
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    var timer: DispatchSourceTimer?
    var tap = Tap()
    var first: Language?
    var foreground: pid_t?
    var paused = false
    var result = "轻按左右任一 Shift 切换" { didSet { item.button?.toolTip = "轻切 · " + result } }

    func applicationDidFinishLaunching(_ note: Notification) {
        menu.delegate = self
        item.menu = menu
        item.button?.toolTip = "轻切 · 轻按 Shift 切中英"
        refresh()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.willSleepNotification,
                     NSWorkspace.didWakeNotification, NSWorkspace.sessionDidResignActiveNotification,
                     NSWorkspace.sessionDidBecomeActiveNotification, NSWorkspace.screensDidSleepNotification] {
            center.addObserver(self, selector: #selector(contextChanged(_:)), name: name, object: nil)
        }
        NotificationCenter.default.addObserver(self,selector:#selector(contextChanged(_:)),
                   name:NSApplication.didChangeScreenParametersNotification,object:nil)
        let firstLaunch = !UserDefaults.standard.bool(forKey:"wheelSetup")
        if firstLaunch {
            DispatchQueue.main.async { [weak self] in self?.showHelp(firstLaunch: true) }
        } else {
            configureLogin()
            startTimer()
            wheel.connect(ask: CommandLine.arguments.contains("--setup"))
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
        if note.name == NSWorkspace.willSleepNotification || note.name == NSWorkspace.screensDidSleepNotification
            || note.name == NSWorkspace.sessionDidResignActiveNotification { input.cancel() }
        if note.name == NSWorkspace.didWakeNotification || note.name == NSApplication.didChangeScreenParametersNotification {
            wheel.reconnect()
            return
        }
        if note.name == NSWorkspace.didActivateApplicationNotification {
            if let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication {
                input.changed(to: app)
            }
            if wheel.enabled && !wheel.running && CGPreflightPostEventAccess() { wheel.connect() }
        }
    }
    func reset() { tap = Tap(); first = nil; foreground = nil }
    func refresh() {
        item.button?.title = paused ? "⇧ Ⅱ" : "⇧"
        item.button?.setAccessibilityLabel(paused ? "轻切，Shift 已暂停" : "轻切，Shift 切换中英文")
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
        guard !input.busy else { return }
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
        guard !IsSecureEventInputEnabled() else { result = "安全输入期间暂停切换"; return }
        wheel.stopMotion()
        reset()
        input.begin(from: current) { [weak self] message in self?.result = message }
    }
    func menuWillOpen(_ menu: NSMenu) {
        input.menuOpen = true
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
        func line(_ label: String, _ action: Selector? = nil) {
            let entry = NSMenuItem(title: label, action: action, keyEquivalent: "")
            entry.target = self
            menu.addItem(entry)
        }
        line("轻切   ·   " + (paused ? "已暂停" : "单按 Shift 切中英"))
        line("系统输入源   " + (Language.current()?.name ?? "其他"))
        line(input.method)
        line(result)
        menu.addItem(.separator())
        line(paused ? "恢复 Shift 切换" : "暂停 Shift 切换", #selector(togglePause))
        if let lang = Language.current() { line("切换到" + lang.other.name, #selector(manual)) }
        if CGPreflightPostEventAccess() {
            line(input.compatibility ? "改用系统快捷键切换" : "改用兼容切换（可能闪屏）", #selector(toggleMethod))
        }
        menu.addItem(.separator())
        line("平滑滚动   ·   " + wheel.state)
        line(wheel.running ? "暂停平滑滚动" : (wheel.enabled ? "检查滚动授权并连接…" : "开启平滑滚动"),#selector(controlWheel))
        for (idx,title) in ["跟手   ·   105 毫秒","顺滑   ·   155 毫秒","柔和   ·   205 毫秒"].enumerated() {
            let mode = NSMenuItem(title:title,action:#selector(chooseMode(_:)),keyEquivalent:"")
            mode.tag=idx
            mode.target=self
            mode.state=wheel.durationIndex == idx ? .on : .off
            menu.addItem(mode)
        }
        menu.addItem(.separator())
        line(loginText,#selector(startAtLogin))
        line("使用说明与权限…", #selector(showGuide))
        line("退出轻切", #selector(quit))
    }
    var loginText:String {
        switch SMAppService.mainApp.status {
        case .enabled:return "登录时启动   ·   已开启"
        case .requiresApproval:return "登录时启动   ·   待系统批准"
        case .notRegistered:return "登录时启动   ·   已关闭"
        default:return "登录时启动   ·   未注册"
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
        } catch { result = "登录项未注册，请在菜单重试" }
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
        } catch { result="请在系统设置中检查登录项" }
    }
    @objc func controlWheel() {
        if wheel.running {wheel.setEnabled(false)}
        else if !wheel.enabled { wheel.setEnabled(true) }
        else {
            wheel.connect(ask:true)
            if !CGPreflightPostEventAccess() { openAccessSettings() }
        }
    }
    @objc func chooseMode(_ entry:NSMenuItem) { wheel.preference(entry.tag) }
    @objc func toggleMethod() {
        input.compatibility.toggle()
        UserDefaults.standard.set(input.compatibility,forKey:"legacyFocus")
        reset()
        result = "轻按左右任一 Shift 切换"
    }
    func applicationWillTerminate(_ note:Notification){wheel.disconnect();timer?.cancel()}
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
    print("Tap cases passed",passed)
}
@MainActor
func checkSystem() -> Bool {
    let sample = Sample.read()
    let state = CGEventSourceStateID.combinedSessionState
    let hasCounts = CGEventSource.counterForEventType(state,eventType:.keyDown) > 0 &&
                    CGEventSource.counterForEventType(state,eventType:.flagsChanged) > 0
    print("Aggregate counts available",hasCounts,"stable",sample.ready,"secure",IsSecureEventInputEnabled())
    guard hasCounts, sample.ready, !sample.shift, !sample.blocked, !IsSecureEventInputEnabled(),
          let start = Language.current() else { return false }
    print("System input source", start.name, "(read only, typing is tested separately)")
    return true
}

if CommandLine.arguments.contains("--status") {
    _ = NSApplication.shared
    let svc=SMAppService.mainApp
    print("Login enabled",svc.status == .enabled,"requires approval",svc.status == .requiresApproval)
    print("Wheel preference", !UserDefaults.standard.bool(forKey:"wheelOff"))
    print("Shift preference", InputSwitch().compatibility ? "兼容切换" : "优先系统快捷键")
    print("独立命令行进程的权限与菜单栏进程可能不同。运行状态请查看 ⇧ 菜单。")
    exit(0)
} else if CommandLine.arguments.contains("--self-test") {
    checkTaps()
    checkWheel()
    checkFilter()
    _ = NSApplication.shared
    let initial = Welcome.makeAlert(firstLaunch:true)
    precondition(initial.buttons.count == 2 && (initial.accessoryView as? NSButton)?.state == .on)
    precondition(Welcome.makeAlert().accessoryView == nil)
    print("Welcome checks 2")
    SystemShortcut.check()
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
