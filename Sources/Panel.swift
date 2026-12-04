import Foundation
import IOKit.hid

/// The Micro Color Panel over IOKit HID: finds it (and notices plug/unplug), switches it on,
/// keeps it alive, and turns input reports into PanelEvents. Runs on the main run loop.
final class Panel {
    var onConnect: ((Bool) -> Void)?
    var onEvent: ((PanelEvent) -> Void)?
    var onBattery: (() -> Void)?
    private(set) var connected = false
    /// From feature/input report 8 = [charging, level %], charging also true on USB; nil until read.
    private(set) var battery: (charging: Bool, level: Int)? { didSet { onBattery?() } }
    /// 0 to 100, set in the mapping window's settings.
    static var backlight: UInt8 { UInt8(min(100, max(0, UserDefaults.standard.object(forKey: "backlight") as? Int ?? 100))) }

    private let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    private var device: IOHIDDevice?
    private var buttons: UInt64 = 0
    private var keepAlive: Timer?
    private let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 128)
    /// While false the panel is left alone (e.g. handed to Resolve).
    var active = true { didSet { if active != oldValue { active ? grab() : release() } } }
    private var found: IOHIDDevice?

    init() {
        IOHIDManagerSetDeviceMatching(manager, [
            kIOHIDVendorIDKey: PanelReport.vendorID, kIOHIDProductIDKey: PanelReport.productID,
        ] as CFDictionary)
        let me = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { ctx, _, _, dev in
            Unmanaged<Panel>.fromOpaque(ctx!).takeUnretainedValue().matched(dev)
        }, me)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { ctx, _, _, dev in
            Unmanaged<Panel>.fromOpaque(ctx!).takeUnretainedValue().removed(dev)
        }, me)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.feature(3, [Panel.backlight, Panel.backlight])  // no-op while the panel isn't ours
        }
    }

    private func matched(_ dev: IOHIDDevice) {
        guard found == nil else { return }  // one panel; a second one is ignored
        found = dev
        if active { grab() }
    }

    private func removed(_ dev: IOHIDDevice) {
        guard dev == found else { return }
        found = nil
        stopKeepAlive()
        device = nil
        battery = nil
        setConnected(false)
    }

    private func grab() {
        guard let dev = found, device == nil else { return }
        // Seize: exclusive, so Resolve (or anything else) doesn't also act on the controls.
        guard IOHIDDeviceOpen(dev, IOOptionBits(kIOHIDOptionsTypeSeizeDevice)) == kIOReturnSuccess else {
            NSLog("Panel Hub: could not open the panel")
            return
        }
        device = dev
        buttons = 0
        IOHIDDeviceRegisterInputReportCallback(dev, buffer, 128, { ctx, _, _, _, reportID, report, length in
            let me = Unmanaged<Panel>.fromOpaque(ctx!).takeUnretainedValue()
            var bytes = Array(UnsafeBufferPointer(start: report, count: length))
            if bytes.first != UInt8(reportID) { bytes.insert(UInt8(reportID), at: 0) }  // macOS may strip the ID
            if bytes.first == 8 { me.setBattery(bytes) }
            for e in PanelReport.decode(bytes, buttons: &me.buttons) { me.onEvent?(e) }
        }, Unmanaged.passUnretained(self).toOpaque())
        switchOn()
        keepAlive = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in self?.switchOn() }
        setConnected(true)
    }

    /// Give the panel back idle: backlight and LEDs off, then let its 60 s timer run out.
    func release() {
        stopKeepAlive()
        guard let dev = device else { return }
        feature(3, [0, 0])
        output(4, [UInt8](repeating: 0, count: 6))
        IOHIDDeviceRegisterInputReportCallback(dev, buffer, 128, nil, nil)
        IOHIDDeviceClose(dev, IOOptionBits(kIOHIDOptionsTypeSeizeDevice))
        device = nil
        battery = nil
        setConnected(false)
    }

    private func switchOn() {
        feature(10, [1])       // on / keep-alive: the panel switches off ~60 s after the last one
        feature(3, [Panel.backlight, Panel.backlight])
        sendLEDs()             // LEDs too: they're lost if the panel ever timed out
        readBattery()
    }

    private var usb = false
    private func readBattery() {
        guard let dev = device else { return }
        var power = [UInt8](repeating: 0, count: 8), size = CFIndex(power.count)  // feature 7: [7, connection, ...], 0 = Bluetooth
        if IOHIDDeviceGetReport(dev, kIOHIDReportTypeFeature, 7, &power, &size) == kIOReturnSuccess, size >= 2 {
            usb = power[power[0] == 7 ? 1 : 0] != 0
        }
        var bytes = [UInt8](repeating: 0, count: 8), length = CFIndex(bytes.count)
        guard IOHIDDeviceGetReport(dev, kIOHIDReportTypeFeature, 8, &bytes, &length) == kIOReturnSuccess else { return }
        if bytes.first != 8 { bytes.insert(8, at: 0); length += 1 }
        setBattery(Array(bytes.prefix(length)))
    }

    private func setBattery(_ bytes: [UInt8]) {  // [8, charging, level]
        guard bytes.count >= 3, bytes[2] <= 100 else { return }
        let b = (charging: bytes[1] != 0 || usb, level: Int(bytes[2]))
        if battery?.charging != b.charging || battery?.level != b.level { battery = b }
    }

    /// LEDs to light, bit n = LED n (PanelReport.ledBit). Sent only when it changes, and on every keep-alive.
    var leds: UInt64 = 0 { didSet { if leds != oldValue { sendLEDs() } } }
    /// Testing: every LED bit on (all 48, so unknown LEDs show too), whatever Panel Hub's state.
    var allLEDs = false { didSet { sendLEDs() } }
    private func sendLEDs() {
        let bits = allLEDs ? 0xFFFF_FFFF_FFFF : leds
        output(4, (0..<6).map { UInt8(truncatingIfNeeded: bits >> UInt64(8 * $0)) })
    }

    private func stopKeepAlive() { keepAlive?.invalidate(); keepAlive = nil }

    private func setConnected(_ c: Bool) {
        guard c != connected else { return }
        connected = c
        onConnect?(c)
    }

    private func feature(_ id: UInt8, _ data: [UInt8]) { report(kIOHIDReportTypeFeature, id, data) }
    private func output(_ id: UInt8, _ data: [UInt8]) { report(kIOHIDReportTypeOutput, id, data) }
    private func report(_ type: IOHIDReportType, _ id: UInt8, _ data: [UInt8]) {
        guard let dev = device else { return }
        let bytes = [id] + data  // like hidapi: report ID first
        let r = IOHIDDeviceSetReport(dev, type, CFIndex(id), bytes, bytes.count)
        if r != kIOReturnSuccess { NSLog("Panel Hub: report %d failed: 0x%x", id, r) }
    }
}
