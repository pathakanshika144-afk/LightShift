import AppKit
import Carbon
import QuartzCore
// 每次刻度为一段独立的减速曲线。用累计差值取整，避免小位移被舍掉。
struct Ease {
    struct Burst {
        let start: Double
        let delta: Int
        var sent = 0
    }
    var time = 0.155
    private var queue: [Burst] = []
    var active: Bool { !queue.isEmpty }
    mutating func clear() { queue.removeAll(keepingCapacity: true) }
    mutating func add(_ distance: Int, now: Double) {
        if distance == 0 { return }
        if let old = queue.last, (old.delta > 0) != (distance > 0) { clear() }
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

// 单独识别物理滚轮的纵向刻度。其余事件不做重写。
func wheelDistance(_ event: CGEvent) -> Int? {
    let ignore:CGEventFlags = [.maskControl,.maskAlternate,.maskShift,.maskCommand,.maskSecondaryFn]
    guard event.type == .scrollWheel, event.flags.intersection(ignore).isEmpty else { return nil }
    let passThrough:[CGEventField] = [.scrollWheelEventIsContinuous,.scrollWheelEventScrollPhase,
        .scrollWheelEventMomentumPhase,.scrollWheelEventPointDeltaAxis2,.scrollWheelEventDeltaAxis2,
        .scrollWheelEventFixedPtDeltaAxis2,.scrollWheelEventPointDeltaAxis3,.scrollWheelEventDeltaAxis3]
    guard passThrough.allSatisfy({event.getIntegerValueField($0)==0}) else { return nil }
    let points=event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)
    let lines=event.getIntegerValueField(.scrollWheelEventDeltaAxis1)
    guard points != 0 || lines != 0 else { return nil }
    let amount = points == 0 ? lines : points
    let magnitude = points == 0 ? min(lines.magnitude, 4)*30 : points.magnitude
    return (amount > 0 ? 1 : -1) * Int(max(40,min(magnitude,130)))
}
func checkFilter(){
    func make(_ n:Int32,_ h:Int32=0,_ unit:CGScrollEventUnit = .line)->CGEvent {
        CGEvent(scrollWheelEvent2Source:nil,units:unit,wheelCount:2,wheel1:n,wheel2:h,wheel3:0)!
    }
    let up=make(1), down=make(-1)
    up.flags=[]; down.flags=[]
    precondition((wheelDistance(up) ?? 0)>0 && (wheelDistance(down) ?? 0)<0)
    precondition(wheelDistance(make(1,1))==nil && wheelDistance(make(1,0,.pixel))==nil)
    for flag:CGEventFlags in [.maskControl,.maskAlternate,.maskShift,.maskCommand,.maskSecondaryFn] {
        up.flags=flag
        precondition(wheelDistance(up)==nil)
    }
    down.setIntegerValueField(.scrollWheelEventMomentumPhase,value:1)
    precondition(wheelDistance(down)==nil)
    print(tr(.testFilter))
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
    print(tr(.testMotion),cases+3)
}
// 只有鼠标垂直滚轮通过此过滤器。回调在主 RunLoop 执行，不订阅键盘事件。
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
        guard enabled, let display, let pixels=wheelDistance(event),
              !IsSecureEventInputEnabled(), CGPreflightPostEventAccess() else {
            stopMotion();return
        }
        let stamp=CACurrentMediaTime()
        if !display.isPaused && stamp-lastTime>0.11 {
            stopMotion()
            DispatchQueue.main.async { [weak self] in self?.reconnect() }
            return
        }
        if display.isPaused { lastTime=stamp }
        buttons=interactions()
        if motion.active && (hypot(event.location.x-anchor.x,event.location.y-anchor.y)>28) { motion.clear() }
        anchor=event.location
        let now=CACurrentMediaTime()
        let mode=durations.indices.contains(durationIndex) ? durationIndex : 1
        motion.time=durations[mode]
        // 首帧直接交还原有事件的最小位移，余下部分才分帧。
        let first = (pixels>0 ? 1 : -1)*max(1,Int((abs(Double(pixels))*0.10).rounded()))
        guard let immediate=pixelEvent(first) else {stopMotion();return}
        if display.isPaused {sentExtraFrame=false}
        observedWheel=true
        event.setIntegerValueField(.scrollWheelEventIsContinuous,value:1)
        for field:CGEventField in [.scrollWheelEventDeltaAxis1,.scrollWheelEventPointDeltaAxis1,.scrollWheelEventFixedPtDeltaAxis1] {
            event.setIntegerValueField(field,value:immediate.getIntegerValueField(field))
        }
        event.setIntegerValueField(.eventSourceUserData,value:mark)
        motion.add(pixels-first,now:now)
        display.isPaused=false
    }
    private func pixelEvent(_ distance:Int)->CGEvent? {
        guard let source,let event=CGEvent(scrollWheelEvent2Source:source,units:.pixel,wheelCount:1,
                    wheel1:Int32(clamping:distance),wheel2:0,wheel3:0) else {return nil}
        event.flags=[]
        event.location=anchor
        event.setIntegerValueField(.eventSourceUserData,value:mark)
        return event
    }
    @objc private func frame(_ clock:CADisplayLink) {
        let now=CACurrentMediaTime()
        guard enabled, motion.active, now-lastTime<0.11, interactions()==buttons,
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

