import Cocoa
import IOKit.hid
import ServiceManagement
import SwiftUI

// One wheel notch = a fixed distance per app. No acceleration.

struct Profile: Codable {
    var unit: String    // "px" or "lines"
    var amount: Double  // distance per notch
    var smoothMs: Double?  // "px" only; 0 = instant jump
    var invert: Bool?
}

struct Config: Codable {
    var shiftMultiplier: Double
    var fallback: Profile
    var apps: [String: Profile]  // bundle id or executable name
    var order: [String]?         // display order in the settings window

    static let initial: Config = {
        let browser = Profile(unit: "px", amount: 100, smoothMs: 100)
        let editor = Profile(unit: "px", amount: 60, smoothMs: 80)
        let terminal = Profile(unit: "lines", amount: 3)
        return Config(shiftMultiplier: 4, fallback: Profile(unit: "px", amount: 80, smoothMs: 80), apps: [
            "com.google.Chrome": browser,
            "com.microsoft.VSCode": editor,
            "com.apple.Terminal": terminal,
            "com.superlogical.rex": terminal,
        ])
    }()
}

final class Store {
    let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/scrollfix/config.json")
    private(set) var config = Config.initial
    private var loaded: Date?

    init() {
        if !FileManager.default.fileExists(atPath: url.path) { save(config) }
        reload()
    }

    // Rereads only when the file changes. Invalid JSON keeps the previous config.
    func reload() {
        let date = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        guard date != loaded else { return }
        loaded = date
        do { config = try JSONDecoder().decode(Config.self, from: Data(contentsOf: url)) }
        catch { NSLog("ScrollFix: invalid config: \(error)") }
    }

    func save(_ new: Config) {
        config = new
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? enc.encode(new).write(to: url, options: .atomic)
    }
}

let marker: Int64 = 0x5C4011  // tags the events we generate ourselves

// Direction of the event on each axis: sign only, ignoring the accelerated value.
func notches(_ e: CGEvent, shift: Bool) -> (v: Double, h: Double) {
    func sign(_ f: CGEventField) -> Double {
        let x = e.getDoubleValueField(f)
        return x > 0 ? 1 : (x < 0 ? -1 : 0)
    }
    var v = sign(.scrollWheelEventFixedPtDeltaAxis1)
    var h = sign(.scrollWheelEventFixedPtDeltaAxis2)
    // macOS may turn Shift+wheel into horizontal scrolling; undo that.
    if shift && v == 0 { v = h; h = 0 }
    return (v, h)
}

// A posted event drags the cursor to its location, so only pass `at` for an immediate
// replacement. Without it the event takes the cursor's current position.
func scrollEvent(_ unit: CGScrollEventUnit, v: Int32, h: Int32, at: CGPoint? = nil, flags: CGEventFlags) -> CGEvent? {
    guard let e = CGEvent(scrollWheelEvent2Source: nil, units: unit, wheelCount: 2, wheel1: v, wheel2: h, wheel3: 0) else { return nil }
    if let at { e.location = at }
    e.flags = flags
    e.setIntegerValueField(.eventSourceUserData, value: marker)
    return e
}

// Spreads an exact distance over smoothMs at constant speed.
final class Animator {
    private struct Part { var v, h, stepV, stepH: Double; var ticks: Int }
    private var parts: [Part] = []
    private var carryV = 0.0, carryH = 0.0
    private var timer: Timer?
    private var flags = CGEventFlags()

    func add(v: Double, h: Double, ms: Double, flags: CGEventFlags) {
        // Direction reversed: drop what was left.
        if parts.contains(where: { $0.v * v < 0 || $0.h * h < 0 }) { parts = []; carryV = 0; carryH = 0 }
        self.flags = flags
        let n = max(1, Int((ms / 1000 * 120).rounded()))
        parts.append(Part(v: v, h: h, stepV: v / Double(n), stepH: h / Double(n), ticks: n))
        if timer == nil {
            let t = Timer(timeInterval: 1.0 / 120, repeats: true) { [unowned self] _ in tick() }
            RunLoop.main.add(t, forMode: .common)
            timer = t
            tick()
        }
    }

    private func tick() {
        for i in parts.indices {
            carryV += parts[i].stepV
            carryH += parts[i].stepH
            parts[i].v -= parts[i].stepV
            parts[i].h -= parts[i].stepH
            parts[i].ticks -= 1
        }
        parts.removeAll { $0.ticks <= 0 }
        let v = carryV.rounded(), h = carryH.rounded()
        carryV -= v
        carryH -= h
        if v != 0 || h != 0 {
            scrollEvent(.pixel, v: Int32(v), h: Int32(h), flags: flags)?.post(tap: .cgSessionEventTap)
        }
        if parts.isEmpty { timer?.invalidate(); timer = nil; carryV = 0; carryH = 0 }
    }
}

// When spun fast, the mouse packs several notches into one report, and the macOS
// event doesn't say how many (its value is accelerated). Ask the mouse itself.
final class Wheel {
    private var pending: [(clicks: Int, time: TimeInterval)] = []
    private let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    private(set) var ok = false

    func start() {
        IOHIDManagerSetDeviceMatching(manager, [kIOHIDDeviceUsagePageKey: 1, kIOHIDDeviceUsageKey: 2] as CFDictionary)
        IOHIDManagerRegisterInputValueCallback(manager, { ref, _, _, value in
            let element = IOHIDValueGetElement(value)
            let clicks = abs(IOHIDValueGetIntegerValue(value))
            guard IOHIDElementGetUsagePage(element) == 1, IOHIDElementGetUsage(element) == 0x38, clicks > 0 else { return }
            Unmanaged<Wheel>.fromOpaque(ref!).takeUnretainedValue().pending.append((clicks, ProcessInfo.processInfo.systemUptime))
        }, Unmanaged.passUnretained(self).toOpaque())
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        ok = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess
    }

    // Notches in the report behind the current event; 1 if there is no recent reading.
    func take() -> Double {
        let now = ProcessInfo.processInfo.systemUptime
        pending.removeAll { now - $0.time > 0.05 }
        return pending.isEmpty ? 1 : Double(pending.removeFirst().clicks)
    }
}

// Owner of the window under the cursor (it gets the scroll, not the focused app).
func appUnder(_ p: CGPoint) -> NSRunningApplication? {
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    for w in list {
        guard w[kCGWindowLayer as String] as? Int == 0,
              let b = w[kCGWindowBounds as String] as? NSDictionary,
              let r = CGRect(dictionaryRepresentation: b), r.contains(p),
              let pid = w[kCGWindowOwnerPID as String] as? pid_t else { continue }
        return NSRunningApplication(processIdentifier: pid)
    }
    return NSWorkspace.shared.frontmostApplication
}

final class App: NSObject, NSApplicationDelegate {
    let store = Store()
    let animator = Animator()
    let wheel = Wheel()
    var tap: CFMachPort?
    var window: NSWindow?
    var settings: SettingsModel?
    var enabled = true

    func applicationDidFinishLaunching(_: Notification) {
        AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        startTap()
        watchPermission()
        // Enable launch at login on first run only; afterwards the checkbox decides.
        if !UserDefaults.standard.bool(forKey: "loginConfigured") {
            do {
                try SMAppService.mainApp.register()
                UserDefaults.standard.set(true, forKey: "loginConfigured")
            } catch { NSLog("ScrollFix: launch at login: \(error)") }
        }
        // Opened by the user: show the window. Started at login: stay quiet.
        let event = NSAppleEventManager.shared().currentAppleEvent
        let atLogin = event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
        if !atLogin { showSettings() }
    }

    // Opening the app while it is already running lands here.
    func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showSettings()
        return false
    }

    func showSettings() {
        if window == nil {
            let model = SettingsModel(app: self)
            let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(model: model)))
            w.title = "ScrollFix"
            w.styleMask = [.titled, .closable, .miniaturizable]
            w.isReleasedWhenClosed = false
            w.center()
            settings = model
            window = w
        }
        settings?.refresh()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        // Don't start with a text field focused.
        DispatchQueue.main.async { self.window?.makeFirstResponder(nil) }
    }

    // A process started without Accessibility permission doesn't reliably pick it
    // up later, so relaunch as soon as it is granted.
    func watchPermission() {
        var trusted = AXIsProcessTrusted()
        let timer = Timer(timeInterval: 0.5, repeats: true) { [unowned self] _ in
            guard AXIsProcessTrusted() != trusted else { return }
            trusted.toggle()
            if trusted { return relaunch() }
            // Revoked: drop the tap so it can't stall input.
            if let tap { CFMachPortInvalidate(tap) }
            tap = nil
            settings?.refresh()
        }
        RunLoop.main.add(timer, forMode: .common)
    }

    func relaunch() {
        let shell = Process()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        shell.arguments = ["-c", "while kill -0 $1 2>/dev/null; do sleep 0.1; done; open \"$0\"",
                           Bundle.main.bundlePath, String(ProcessInfo.processInfo.processIdentifier)]
        if (try? shell.run()) != nil { NSApp.terminate(nil) }
    }

    // Retries until Accessibility permission is granted.
    func startTap() {
        let callback: CGEventTapCallBack = { _, type, event, ref in
            Unmanaged<App>.fromOpaque(ref!).takeUnretainedValue().handle(type, event)
        }
        tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                eventsOfInterest: 1 << CGEventType.scrollWheel.rawValue,
                                callback: callback, userInfo: Unmanaged.passUnretained(self).toOpaque())
        guard let tap else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.startTap() }
            return
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
        wheel.start()
    }

    func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return pass
        }
        // Trackpads and Magic Mouse are "continuous": leave them alone.
        guard enabled, type == .scrollWheel,
              event.getIntegerValueField(.eventSourceUserData) != marker,
              event.getIntegerValueField(.scrollWheelEventIsContinuous) == 0 else { return pass }

        store.reload()
        let app = appUnder(event.location)
        let keys = [app?.bundleIdentifier, app?.executableURL?.lastPathComponent].compactMap { $0 }
        let key = keys.first { store.config.apps[$0] != nil }
        let profile = key.flatMap { store.config.apps[$0] } ?? store.config.fallback

        // Ctrl/Cmd + wheel is zoom: leave it as is.
        if !event.flags.intersection([.maskControl, .maskCommand]).isEmpty { return pass }

        let shift = event.flags.contains(.maskShift)
        let n = notches(event, shift: shift)
        if n.v == 0 && n.h == 0 { return pass }
        let clicks = n.v != 0 ? wheel.take() : 1
        let k = clicks * profile.amount * (shift ? store.config.shiftMultiplier : 1) * (profile.invert == true ? -1 : 1)
        let flags = event.flags.subtracting(.maskShift)

        if profile.unit == "lines" {
            let e = scrollEvent(.line, v: Int32((n.v * k).rounded()), h: Int32((n.h * k).rounded()), at: event.location, flags: flags)
            return e.map { Unmanaged.passRetained($0) } ?? pass
        }
        animator.add(v: n.v * k, h: n.h * k, ms: profile.smoothMs ?? 0, flags: flags)
        return nil
    }

    // Opens in a new VS Code window; without VS Code, uses the default editor.
    func openConfig() {
        if let vscode = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.microsoft.VSCode") {
            let code = Process()
            code.executableURL = vscode.appendingPathComponent("Contents/Resources/app/bin/code")
            code.arguments = ["--new-window", "--wait", store.url.path]
            if (try? code.run()) != nil { return }
        }
        NSWorkspace.shared.open(store.url)
    }
}

// Checks that the accelerated value is ignored: 1 or 10 "lines" count as one notch.
if CommandLine.arguments.contains("--selftest") {
    for (raw, shift, horizontal) in [(1, false, false), (10, false, false), (-7, false, false), (5, true, true)] {
        let e = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 2,
                        wheel1: Int32(horizontal ? 0 : raw), wheel2: Int32(horizontal ? raw : 0), wheel3: 0)!
        let n = notches(e, shift: shift)
        precondition(n.v == (raw > 0 ? 1 : -1) && n.h == 0, "failed: \(raw) -> \(n)")
        print("input \(raw)\(horizontal ? " (horizontal+shift)" : "") -> \(Int(n.v)) notch")
    }
    exit(0)
}

let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.accessory)

// Invisible menu, only so shortcuts work in the window (⌘W, ⌘C, ⌘V...).
let menu = NSMenu()
let edit = NSMenu(title: "Edit")
edit.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
menu.addItem(withTitle: "Edit", action: nil, keyEquivalent: "").submenu = edit
app.mainMenu = menu
app.run()
