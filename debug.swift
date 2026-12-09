import Cocoa
import IOKit.hid

// Listens to scrolling only (changes nothing, reads no keys). Logs three points:
//   MOUSE = raw device report (IOKit HID)
//   MACOS = system event, before ScrollFix
//   APP   = event actually delivered to the app
// Usage: scrolldebug [seconds]   (default 600)

setbuf(stdout, nil)
let logPath = NSHomeDirectory() + "/Library/Logs/ScrollFix-debug.log"
FileManager.default.createFile(atPath: logPath, contents: nil)
let log = FileHandle(forWritingAtPath: logPath)!
let start = DispatchTime.now().uptimeNanoseconds
func now() -> Double { Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6 }
func write(_ s: String) { log.write((s + "\n").data(using: .utf8)!) }
func line(_ s: String) { write(String(format: "%10.1f  ", now()) + s) }
func say(_ s: String) { print(s); write(s) }

struct Gesture {
    var begin = 0.0, last = 0.0
    var hidReports = 0, hidUp = 0, hidDown = 0, hidMax = 0
    var inEvents = 0, inLines = 0, inMax = 0
    var outEvents = 0, outPx = 0, outLines = 0
    var app = "?"
}
var g: Gesture?
var count = 0

func touch(_ change: (inout Gesture) -> Void) {
    var x = g ?? Gesture(begin: now())
    x.last = now()
    change(&x)
    g = x
}

// A gesture ends after 500 ms without events.
func flush() {
    guard let x = g, now() - x.last > 500 else { return }
    g = nil
    count += 1
    say("""
    ── gesture \(count) · \(Int(x.last - x.begin)) ms · \(x.app)
       MOUSE  \(x.hidReports) reports, notches +\(x.hidUp) / -\(x.hidDown), max per report \(x.hidMax)
       MACOS  \(x.inEvents) events, sum \(x.inLines) lines, max per event \(x.inMax)
       APP    \(x.outEvents) events, sum \(x.outPx) px / \(x.outLines) lines
    """)
}

// MOUSE
let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
IOHIDManagerSetDeviceMatching(manager, [kIOHIDDeviceUsagePageKey: 1, kIOHIDDeviceUsageKey: 2] as CFDictionary)
IOHIDManagerRegisterInputValueCallback(manager, { _, _, _, value in
    let element = IOHIDValueGetElement(value)
    let page = IOHIDElementGetUsagePage(element), usage = IOHIDElementGetUsage(element)
    let n = IOHIDValueGetIntegerValue(value)
    guard page == 1, usage == 0x38, n != 0 else { return }  // vertical wheel
    line("MOUSE wheel=\(n)")
    touch {
        $0.hidReports += 1
        if n > 0 { $0.hidUp += n } else { $0.hidDown -= n }
        $0.hidMax = max($0.hidMax, abs(n))
    }
}, nil)
IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
let hid = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))

// MACOS and APP
func describe(_ e: CGEvent) -> String {
    func i(_ f: CGEventField) -> Int64 { e.getIntegerValueField(f) }
    return "cont=\(i(.scrollWheelEventIsContinuous)) lines=\(i(.scrollWheelEventDeltaAxis1)),\(i(.scrollWheelEventDeltaAxis2))"
        + String(format: " fixed=%.3f", e.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1))
        + " px=\(i(.scrollWheelEventPointDeltaAxis1)),\(i(.scrollWheelEventPointDeltaAxis2))"
        + " flags=0x\(String(e.flags.rawValue, radix: 16)) source=\(i(.eventSourceUserData) == 0x5C4011 ? "ScrollFix" : "system")"
}

func listen(_ location: CGEventTapLocation, _ place: CGEventTapPlacement, _ callback: CGEventTapCallBack) -> Bool {
    guard let tap = CGEvent.tapCreate(tap: location, place: place, options: .listenOnly,
                                      eventsOfInterest: 1 << CGEventType.scrollWheel.rawValue,
                                      callback: callback, userInfo: nil) else { return false }
    CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
    return true
}

let inOK = listen(.cghidEventTap, .headInsertEventTap) { _, type, e, _ in
    if type == .scrollWheel {
        line("MACOS " + describe(e))
        let n = Int(e.getIntegerValueField(.scrollWheelEventDeltaAxis1))
        touch { $0.inEvents += 1; $0.inLines += n; $0.inMax = max($0.inMax, abs(n)) }
    }
    return Unmanaged.passUnretained(e)
}
let outOK = listen(.cgAnnotatedSessionEventTap, .tailAppendEventTap) { _, type, e, _ in
    if type == .scrollWheel {
        let pid = pid_t(e.getIntegerValueField(.eventTargetUnixProcessID))
        let app = NSRunningApplication(processIdentifier: pid)?.localizedName ?? "?"
        line("APP   " + describe(e) + " target=\(app)")
        let continuous = e.getIntegerValueField(.scrollWheelEventIsContinuous) != 0
        touch {
            $0.outEvents += 1
            $0.app = app
            if continuous { $0.outPx += Int(e.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)) }
            else { $0.outLines += Int(e.getIntegerValueField(.scrollWheelEventDeltaAxis1)) }
        }
    }
    return Unmanaged.passUnretained(e)
}

say("MOUSE: \(hid == kIOReturnSuccess ? "ok" : "NO ACCESS (0x\(String(UInt32(bitPattern: hid), radix: 16)))") · MACOS: \(inOK ? "ok" : "NO ACCESS") · APP: \(outOK ? "ok" : "NO ACCESS")")
say("full log: \(logPath)")

let seconds = Double(CommandLine.arguments.dropFirst().first ?? "") ?? 600
Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in
    flush()
    if now() > seconds * 1000 { exit(0) }
}
RunLoop.main.run()
