import AppKit
import Carbon
import QuartzCore

private enum WheelAxis {
    case vertical, horizontal

    // 开始时和每一帧都检查修饰键，松开 Shift 就停止横滚。
    func accepts(_ flags: CGEventFlags) -> Bool {
        flags.intersection([.maskControl, .maskAlternate, .maskCommand, .maskSecondaryFn]).isEmpty
            && flags.contains(.maskShift) == (self == .horizontal)
    }

    func pixel(_ distance: Int, source: CGEventSource?) -> CGEvent? {
        let amount = Int32(clamping: distance)
        guard let e = CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2,
                              wheel1: self == .vertical ? amount : 0,
                              wheel2: self == .horizontal ? amount : 0, wheel3: 0) else { return nil }
        // 横向位移已经放到第二轴，避免应用按 Shift 再换一次轴。
        e.flags = []
        return e
    }

    func replaceFirstFrame(_ original: CGEvent, with pixel: CGEvent) {
        if self == .horizontal { original.flags.remove(.maskShift) }
        original.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        // 两轴同时覆盖，防止原事件上残留另一轴的行数或小数位移。
        for field: CGEventField in [.scrollWheelEventDeltaAxis1, .scrollWheelEventPointDeltaAxis1,
                                    .scrollWheelEventFixedPtDeltaAxis1, .scrollWheelEventDeltaAxis2,
                                    .scrollWheelEventPointDeltaAxis2, .scrollWheelEventFixedPtDeltaAxis2] {
            original.setIntegerValueField(field, value: pixel.getIntegerValueField(field))
        }
    }
}

// 每次刻度为一段独立的减速曲线。用累计差值取整，避免小位移被舍掉。
private struct Ease {
    struct Burst {
        let start: Double
        let delta: Int
        var sent = 0
    }
    var time = 0.155
    private(set) var axis = WheelAxis.vertical
    private var queue: [Burst] = []
    var active: Bool { !queue.isEmpty }
    mutating func clear() { queue.removeAll(keepingCapacity: true) }
    mutating func add(_ distance: Int, now: Double, axis: WheelAxis = .vertical) {
        if distance == 0 { return }
        if let old = queue.last, self.axis != axis || (old.delta > 0) != (distance > 0) { clear() }
        self.axis = axis
        if queue.count >= 40 { queue.removeFirst() }
        queue.append(Burst(start: now, delta: distance))
    }
    mutating func step(_ now: Double) -> Int {
        var result = 0
        for i in queue.indices {
            let elapsed = max(0, now - queue[i].start)
            let fraction = min(1.0, elapsed / time)
            let desired = Int((Double(queue[i].delta) * fraction * (2 - fraction)).rounded())
            result += desired - queue[i].sent
            queue[i].sent = desired
        }
        queue.removeAll { $0.sent == $0.delta }
        return result
    }
}

// 仅接管单轴的滚轮刻度。连续滚动、惯性、触控手势和其他快捷键保持原样。
private struct WheelStep: Equatable {
    let axis: WheelAxis
    let distance: Int
    static let speeds = [0.65, 1.0, 1.5]

    init?(_ event: CGEvent, speedIndex: Int = 1, reversed: Bool = false, horizontal: Bool = true) {
        guard event.type == .scrollWheel else { return nil }
        let shifted = event.flags.contains(.maskShift)
        axis = shifted ? .horizontal : .vertical
        guard (!shifted || horizontal), axis.accepts(event.flags) else { return nil }
        func read(_ field: CGEventField) -> Int64 { event.getIntegerValueField(field) }
        guard read(.scrollWheelEventIsContinuous) == 0, read(.scrollWheelEventScrollPhase) == 0,
              read(.scrollWheelEventMomentumPhase) == 0, read(.scrollWheelEventPointDeltaAxis3) == 0,
              read(.scrollWheelEventDeltaAxis3) == 0, read(.scrollWheelEventFixedPtDeltaAxis3) == 0
        else { return nil }

        // 有的驱动在 Shift 按下时已将刻度发到第二轴，有的仍发到第一轴。
        let hasY = read(.scrollWheelEventPointDeltaAxis1) != 0 || read(.scrollWheelEventDeltaAxis1) != 0
            || read(.scrollWheelEventFixedPtDeltaAxis1) != 0
        let hasX = read(.scrollWheelEventPointDeltaAxis2) != 0 || read(.scrollWheelEventDeltaAxis2) != 0
            || read(.scrollWheelEventFixedPtDeltaAxis2) != 0
        guard hasX != hasY, !hasX || shifted else { return nil }
        let points = read(hasX ? .scrollWheelEventPointDeltaAxis2 : .scrollWheelEventPointDeltaAxis1)
        let lines = read(hasX ? .scrollWheelEventDeltaAxis2 : .scrollWheelEventDeltaAxis1)
        let amount = points == 0 ? lines : points
        guard amount != 0 else { return nil }
        let magnitude = points == 0 ? min(lines.magnitude, 4) * 30 : points.magnitude
        let base = Double(max(40, min(magnitude, 130)))
        let factor = Self.speeds.indices.contains(speedIndex) ? Self.speeds[speedIndex] : 1.0
        distance = ((amount > 0) != reversed ? 1 : -1) * Int((base * factor).rounded())
    }
}
func checkFilter() {
    var cases = 0
    func expect(_ ok: Bool) {
        precondition(ok)
        cases += 1
    }
    func make(_ y: Int32, _ x: Int32 = 0, _ flags: CGEventFlags = []) -> CGEvent {
        let event = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 2,
                            wheel1: y, wheel2: x, wheel3: 0)!
        event.flags = flags
        return event
    }
    expect(WheelStep(make(0)) == nil)
    expect(WheelStep(make(0, 1)) == nil)
    for flags: CGEventFlags in [[], .maskShift] {
        expect(WheelStep(make(1, 1, flags)) == nil)
        for blocked: CGEventFlags in [.maskControl, .maskAlternate, .maskCommand, .maskSecondaryFn] {
            expect(WheelStep(make(1, 0, flags.union(blocked))) == nil)
        }
        for phase: CGEventField in [.scrollWheelEventMomentumPhase, .scrollWheelEventScrollPhase] {
            let event = make(1, 0, flags)
            event.setIntegerValueField(phase, value: 1)
            expect(WheelStep(event) == nil)
        }
        let precise = WheelAxis.vertical.pixel(4, source: nil)!
        precise.flags = flags
        expect(WheelStep(precise, reversed: true) == nil)
    }
    for sign: Int32 in [-1, 1] {
        let plain = make(sign)
        let base = WheelStep(plain)!
        expect(base.axis == .vertical && base.distance * Int(sign) > 0)
        expect(WheelStep(plain, reversed: true)?.distance == -base.distance)
        expect(WheelStep(plain, speedIndex: 99) == base)
        let slow = WheelStep(plain, speedIndex: 0)!
        let fast = WheelStep(plain, speedIndex: 2)!
        expect(abs(slow.distance) < abs(base.distance) && abs(base.distance) < abs(fast.distance))
        for event in [make(sign, 0, .maskShift), make(0, sign, .maskShift)] {
            expect(WheelStep(event, horizontal: false) == nil)
            let step = WheelStep(event)!
            expect(step.axis == .horizontal && step.distance == base.distance)
            expect(WheelStep(event, speedIndex: 2, reversed: true)?.distance == -fast.distance)
            let pixel = step.axis.pixel(Int(sign) * 4, source: nil)!
            step.axis.replaceFirstFrame(event, with: pixel)
            expect(!event.flags.contains(.maskShift) && WheelStep(event) == nil)
            expect(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis2) == Int64(sign) * 4
                   && event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1) == 0
                   && event.getIntegerValueField(.scrollWheelEventDeltaAxis1) == 0
                   && event.getIntegerValueField(.scrollWheelEventFixedPtDeltaAxis1) == 0)
        }
    }
    print(tr(.testFilter, String(cases)))
}
func checkWheel() {
    var cases=0
    for hz in [60,70,90,120,144] {
        for t in [0.105,0.155,0.205] {
            for distance in [-123,-42,-1,1,42,123] {
                var m=Ease(time:t)
                m.add(distance,now:0)
                let parts = (1...hz).map{m.step(Double($0)/Double(hz))}
                precondition(parts.reduce(0,+)==distance && !m.active)
                precondition(parts.allSatisfy{$0*distance>=0})
                cases+=1
            }
        }
    }
    var m=Ease()
    m.add(48,now:0)
    let first=m.step(1.0/70)
    m.add(48,now:0.018)
    precondition(first+m.step(0.041)+m.step(1.0)==96)
    m.add(-40,now:2)
    _=m.step(2.02)
    m.add(42,now:2.03)
    precondition(m.step(2.5)==42)
    m.add(49,now:3)
    m.clear()
    precondition(m.step(4)==0)
    m.add(40, now: 5)
    m.add(70, now: 5.01, axis: .horizontal)
    precondition(m.axis == .horizontal && m.step(5.5) == 70)
    m.add(-45, now: 6, axis: .horizontal)
    m.add(-30, now: 6.01, axis: .vertical)
    precondition(m.axis == .vertical && m.step(6.5) == -30)
    m.add(80, now: 7, axis: .horizontal)
    m.add(-36, now: 7.01, axis: .horizontal)
    precondition(m.step(7.5) == -36)
    precondition(!WheelAxis.horizontal.accepts([]) && WheelAxis.horizontal.accepts(.maskShift))
    precondition(!WheelAxis.vertical.accepts(.maskShift) && WheelAxis.vertical.accepts([]))
    print(tr(.testMotion), cases + 8)
}
// 回调在主 RunLoop 执行，只订阅滚轮事件。
@MainActor
final class Wheel: NSObject {
    private var port: CFMachPort?
    private var feed: CFRunLoopSource?
    private var display: CADisplayLink?
    private let source = CGEventSource(stateID:.privateState)
    private var motion = Ease()
    private var anchor = CGPoint.zero
    private var buttons:UInt32 = 0
    private var lastTime:Double = 0
    private var watcher:Timer?
    private let mark:Int64 = 0x4C5343524F4C4C
    private let ownPID = Int64(ProcessInfo.processInfo.processIdentifier)
    // 仅保留当前连续滚动是否发出了多帧，用于菜单确认，不存滚动历史或位置。
    private var sentExtraFrame = false
    private var observedWheel = false
    var enabled = !UserDefaults.standard.bool(forKey:"wheelOff")
    var durationIndex = UserDefaults.standard.object(forKey:"durationIndex") as? Int ?? 1
    private(set) var speedIndex: Int = {
        let index = UserDefaults.standard.object(forKey: "wheelSpeedIndex") as? Int ?? 1
        return WheelStep.speeds.indices.contains(index) ? index : 1
    }()
    private(set) var reversed = UserDefaults.standard.bool(forKey: "wheelReversed")
    private(set) var horizontal = !UserDefaults.standard.bool(forKey: "wheelHorizontalOff")
    let durations = [0.105,0.155,0.205]
    var running:Bool { port.map{ CGEvent.tapIsEnabled(tap:$0) } ?? false }
    var state:String {
        if !enabled {return tr(.paused)}
        if !CGPreflightPostEventAccess() {return tr(.needsAccess)}
        guard running else { return tr(.waiting) }
        if sentExtraFrame { return tr(.framesSent) }
        return observedWheel ? tr(.framesWaiting) : tr(.wheelWaiting)
    }
    func preference(_ choice:Int) {
        guard durations.indices.contains(choice) else{return}
        stopMotion()
        durationIndex=choice
        UserDefaults.standard.set(choice,forKey:"durationIndex")
    }
    func setSpeed(_ index: Int) {
        guard WheelStep.speeds.indices.contains(index) else { return }
        stopMotion()
        speedIndex = index
        UserDefaults.standard.set(index, forKey: "wheelSpeedIndex")
    }
    func setReversed(_ value: Bool) {
        stopMotion()
        reversed = value
        UserDefaults.standard.set(value, forKey: "wheelReversed")
    }
    func setHorizontal(_ value: Bool) {
        stopMotion()
        horizontal = value
        UserDefaults.standard.set(!value, forKey: "wheelHorizontalOff")
    }
    func setEnabled(_ on:Bool) {
        enabled=on
        UserDefaults.standard.set(!on,forKey:"wheelOff")
        if on {connect(ask:true)} else {disconnect()}
    }
    func connect(ask:Bool=false) {
        guard enabled else{return}
        guard CGPreflightPostEventAccess() else {
            disconnect()
            if ask {
                _ = CGRequestPostEventAccess()
                waitForAccess()
            }
            return
        }
        if running {return}
        disconnect()
        guard let screen=NSScreen.main ?? NSScreen.screens.first, let source else{return}
        source.localEventsSuppressionInterval=0
        let mask=CGEventMask(1) << CGEventType.scrollWheel.rawValue
        let callback:CGEventTapCallBack = { _, kind, event, ctx in
            guard let ctx else{return Unmanaged.passUnretained(event)}
            let owner=Unmanaged<Wheel>.fromOpaque(ctx).takeUnretainedValue()
            nonisolated(unsafe) let input=event
            MainActor.assumeIsolated { owner.filter(kind,input) }
            return Unmanaged.passUnretained(event)
        }
        guard let tap=CGEvent.tapCreate(tap:.cgSessionEventTap,place:.tailAppendEventTap,options:.defaultTap,
                    eventsOfInterest:mask,callback:callback,userInfo:Unmanaged.passUnretained(self).toOpaque()),
              let sourceRef=CFMachPortCreateRunLoopSource(kCFAllocatorDefault,tap,0) else {return}
        let clock=screen.displayLink(target:self,selector:#selector(frame(_:)))
        clock.isPaused=true
        clock.add(to:.main,forMode:.common)
        display=clock
        port=tap
        feed=sourceRef
        CFRunLoopAddSource(CFRunLoopGetMain(),sourceRef,.commonModes)
        CGEvent.tapEnable(tap:tap,enable:true)
    }
    private func waitForAccess() {
        watcher?.invalidate()
        // 只在主动授权时短时等待；不会尝试代替用户批准。
        let until=CACurrentMediaTime()+240
        watcher=Timer.scheduledTimer(withTimeInterval:1,repeats:true) { [weak self] timer in
            if CACurrentMediaTime()>until || CGPreflightPostEventAccess() {
                timer.invalidate()
                MainActor.assumeIsolated {self?.connect()}
            }
        }
    }
    func reconnect() {
        disconnect()
        if enabled && CGPreflightPostEventAccess() { connect() }
    }
    func disconnect(){
        watcher?.invalidate();watcher=nil
        stopMotion()
        sentExtraFrame=false
        observedWheel=false
        display?.invalidate();display=nil
        if let port { CGEvent.tapEnable(tap:port,enable:false) }
        if let feed {CFRunLoopRemoveSource(CFRunLoopGetMain(),feed,.commonModes)}
        feed=nil
        if let port {CFMachPortInvalidate(port)}
        port=nil
    }
    func stopMotion() {
        display?.isPaused=true
        motion.clear()
        anchor = .zero
        lastTime=0
    }
    private func interactions() -> UInt32 {
        var total:UInt32=0
        for kind:CGEventType in [.leftMouseDown,.rightMouseDown,.otherMouseDown,.flagsChanged] {
            total &+= CGEventSource.counterForEventType(.combinedSessionState,eventType:kind)
        }
        return total
    }
    private func filter(_ type:CGEventType,_ event:CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            stopMotion()
            if type == .tapDisabledByTimeout, let port, enabled, CGPreflightPostEventAccess() {
                CGEvent.tapEnable(tap:port,enable:true)
            }
            return
        }
        guard type == .scrollWheel,event.getIntegerValueField(.eventSourceUserData) != mark,
              event.getIntegerValueField(.eventSourceUnixProcessID) != ownPID else {return}
        guard enabled, let display,
              let step = WheelStep(event, speedIndex: speedIndex, reversed: reversed, horizontal: horizontal),
              !IsSecureEventInputEnabled(), CGPreflightPostEventAccess() else {
            stopMotion();return
        }
        let pixels = step.distance
        let stamp=CACurrentMediaTime()
        if !display.isPaused && stamp-lastTime>0.11 {
            stopMotion()
            DispatchQueue.main.async { [weak self] in self?.reconnect() }
            return
        }
        if display.isPaused { lastTime=stamp }
        let currentButtons = interactions()
        if motion.active && (buttons != currentButtons || hypot(event.location.x-anchor.x,event.location.y-anchor.y)>28) {
            motion.clear()
        }
        buttons=currentButtons
        anchor=event.location
        let now=CACurrentMediaTime()
        let mode=durations.indices.contains(durationIndex) ? durationIndex : 1
        motion.time=durations[mode]
        // 首帧直接交还原有事件的最小位移，余下部分才分帧。
        let first = (pixels>0 ? 1 : -1)*max(1,Int((abs(Double(pixels))*0.10).rounded()))
        guard let immediate=step.axis.pixel(first, source: source) else {stopMotion();return}
        if display.isPaused {sentExtraFrame=false}
        observedWheel=true
        step.axis.replaceFirstFrame(event, with: immediate)
        event.setIntegerValueField(.eventSourceUserData,value:mark)
        motion.add(pixels-first, now:now, axis:step.axis)
        display.isPaused=false
    }
    private func pixelEvent(_ distance:Int)->CGEvent? {
        guard let source, let event = motion.axis.pixel(distance, source: source) else { return nil }
        event.location=anchor
        event.setIntegerValueField(.eventSourceUserData,value:mark)
        return event
    }
    @objc private func frame(_ clock:CADisplayLink) {
        let now=CACurrentMediaTime()
        guard enabled, motion.active, now-lastTime<0.11, interactions()==buttons,
              motion.axis.accepts(CGEventSource.flagsState(.combinedSessionState)),
              running, !IsSecureEventInputEnabled() else {stopMotion();return}
        let mouse=NSEvent.mouseLocation
        let y=(NSScreen.screens.first?.frame.maxY ?? 0)-mouse.y
        guard hypot(mouse.x-anchor.x,y-anchor.y)<28 else {stopMotion();return}
        lastTime=now
        let distance=motion.step(now)
        if distance != 0,let e=pixelEvent(distance) {
            guard CGPreflightPostEventAccess() else { stopMotion(); return }
            e.post(tap:.cgSessionEventTap)
            sentExtraFrame=true
        }
        if !motion.active {stopMotion()}
    }
}

