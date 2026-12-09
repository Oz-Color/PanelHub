// Logs raw input reports from Tangent Element panels (Tk, Mf, Kb, Bt), opened shared so Tangent Hub keeps them.
// Run: swiftc -O tools/element_log.swift -o build/element_log && build/element_log [seconds]
// Prints: time, panel, hex bytes (only when a report differs from that panel's last one).
import Foundation
import IOKit.hid

let names: [Int: String] = [0xFA1C: "Tk", 0xFA1A: "Mf", 0xFA1E: "Kb", 0xFA1F: "Bt"]
let start = Date()
var last: [String: [UInt8]] = [:]
setvbuf(stdout, nil, _IOLBF, 0)

let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
IOHIDManagerSetDeviceMatching(manager, [kIOHIDVendorIDKey: 0x04D8] as CFDictionary)

let callback: IOHIDReportCallback = { context, result, sender, type, id, report, length in
    guard let sender else { return }
    let device = Unmanaged<IOHIDDevice>.fromOpaque(sender).takeUnretainedValue()
    let pid = IOHIDDeviceGetProperty(device, kIOHIDProductIDKey as CFString) as? Int ?? 0
    let name = names[pid] ?? String(format: "%04X", pid)
    let bytes = Array(UnsafeBufferPointer(start: report, count: length))
    if last[name] == bytes { return }
    last[name] = bytes
    let t = String(format: "%8.3f", Date().timeIntervalSince(start))
    print(t, name, bytes.map { String(format: "%02x", $0) }.joined(separator: " "))
}

IOHIDManagerRegisterDeviceMatchingCallback(manager, { _, _, _, device in
    let pid = IOHIDDeviceGetProperty(device, kIOHIDProductIDKey as CFString) as? Int ?? 0
    let size = IOHIDDeviceGetProperty(device, kIOHIDMaxInputReportSizeKey as CFString) as? Int ?? 64
    let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: max(size, 64))
    IOHIDDeviceRegisterInputReportCallback(device, buffer, max(size, 64), callback, nil)
    print("found", names[pid] ?? String(format: "%04X", pid))
}, nil)

IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)
let r = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
print("open:", r == kIOReturnSuccess ? "ok" : String(format: "0x%08x", r))
let seconds = Double(CommandLine.arguments.dropFirst().first ?? "") ?? 30
CFRunLoopRunInMode(.defaultMode, seconds, false)
