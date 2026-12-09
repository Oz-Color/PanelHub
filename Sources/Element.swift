import Foundation
import IOKit.hid

/// One of the four Tangent Element panels. Raw values = Tangent panel type (Hub.elementTypes).
enum ElementPanel: UInt32, CaseIterable {
    case tk = 0x0C, mf = 0x0D, kb = 0x0E, bt = 0x0F

    var productID: Int { [ElementPanel.tk: 0xFA1C, .mf: 0xFA1A, .kb: 0xFA1E, .bt: 0xFA1F][self]! }
    var key: String { [ElementPanel.tk: "tk", .mf: "mf", .kb: "kb", .bt: "bt"][self]! }
    var name: String { "Element " + key.capitalized }
    /// Panel ID as the Hub announces it to apps (type << 16 | unit 1, like Tangent Hub).
    var hubID: UInt32 { rawValue << 16 | 1 }
    /// Displays on the panel: the Mf has two (its right one shows timecode in Resolve).
    var displays: Int { self == .mf ? 2 : 1 }

    init?(productID: Int) {
        guard let p = Self.allCases.first(where: { $0.productID == productID }) else { return nil }
        self = p
    }
    init?(hubID: UInt32) {
        guard hubID & 0xFFFF == 1, let p = ElementPanel(rawValue: hubID >> 16) else { return nil }
        self = p
    }
}

/// Something done on an Element panel, numbered the way Tangent Hub numbers it for apps.
struct ElementEvent: Equatable {
    enum Kind: Equatable { case button(Int, pressed: Bool), encoder(Int, delta: Int) }
    var panel: ElementPanel
    var kind: Kind
    /// Which panel of its kind, from 1, by serial number (several Bt, say). Unit 1 is the one apps see.
    var unit = 1
}

/// One physical Element panel: its kind and unit number (1, 2... among panels of that kind, by serial number).
struct ElementUnit: Hashable {
    var panel: ElementPanel
    var unit: Int
    var name: String { unit == 1 ? panel.name : "\(panel.name) \(unit)" }
}

/// Element controls in an Element preset, numbered on the Micro's control names so the same mapping engine,
/// editor and drawing serve both. Kb: buttons 0-13 (0-11 = knob pushes, like the Micro's), knobs 0-11.
/// Bt buttons 100+, Tk 200+, Mf 300+. Balls and rings: Tk 0-2 (left to right), Mf 3.
enum ElementMap {
    static let buttonBase: [ElementPanel: Int] = [.kb: 0, .bt: 100, .tk: 200, .mf: 300]
    /// Further panels of a kind (unit 2, 3...): buttons + 1000 per unit, knobs + 12, balls and rings + 4.
    static let unitButtons = 1000, unitKnobs = 12, unitBalls = 4

    /// The preset's control for something done on a panel (nil: an encoder nothing uses).
    static func event(_ e: ElementEvent) -> PanelEvent? {
        switch e.kind {
        case .button(let n, let pressed): return .button(button(e.panel, unit: e.unit, n), pressed: pressed)
        case .encoder(let n, let delta): return control(e.panel, unit: e.unit, encoder: n).map { .move($0, delta) }
        }
    }

    static func button(_ p: ElementPanel, unit: Int = 1, _ n: Int) -> Int { (unit - 1) * unitButtons + buttonBase[p]! + n }

    static func control(_ p: ElementPanel, unit: Int = 1, encoder n: Int) -> Control? {
        let u = unit - 1
        switch p {
        case .tk where n < 9: let b = u * unitBalls + n / 3; return [Control.ballX(b), .ballY(b), .ring(b)][n % 3]
        case .mf where n < 3: let b = u * unitBalls + 3; return [Control.ballX(b), .ballY(b), .ring(b)][n]
        case .kb where n < 12: return .knob(u * unitKnobs + n)
        default: return nil
        }
    }

    /// Panel, unit and button or encoder number of a preset control: the inverse of event().
    static func source(_ c: Control) -> (panel: ElementPanel, unit: Int, number: Int)? {
        switch c {
        case .button(let i):
            let r = i % unitButtons
            guard let e = buttonBase.first(where: { r >= $0.value && r < $0.value + 24 }) else { return nil }
            return (e.key, i / unitButtons + 1, r - e.value)
        case .knob(let k): return (.kb, k / unitKnobs + 1, k % unitKnobs)
        case .ballX(let b), .ballY(let b), .ring(let b):
            let axis: Int = { if case .ballX = c { return 0 }; if case .ballY = c { return 1 }; return 2 }()
            let w = b % unitBalls
            return w < 3 ? (.tk, b / unitBalls + 1, 3 * w + axis) : (.mf, b / unitBalls + 1, axis)
        }
    }

    /// A knob's push: Kb button n of the same unit.
    static func push(ofKnob k: Int) -> Control { .button((k / unitKnobs) * unitButtons + k % unitKnobs) }

    /// The control named in a display slot: 4 rows x 3 columns under the title line. Bt buttons, Kb knobs, Mf buttons.
    static func slot(_ p: ElementPanel, unit: Int = 1, row: Int, column: Int) -> Control? {
        let n = row * 3 + column
        switch p {
        case .bt, .mf: return .button(button(p, unit: unit, n))
        case .kb: return .knob((unit - 1) * unitKnobs + n)
        case .tk: return nil
        }
    }

    /// Put labels in a display line's columns (33 characters, 3 columns of 11), each cut to 10 and centred.
    static func relabel(_ line: [UInt8], _ labels: [Int: String]) -> [UInt8] {
        guard !labels.isEmpty else { return line }
        var out = Array(line.prefix(ElementReport.width)) + [UInt8](repeating: 0x20, count: max(0, ElementReport.width - line.count))
        for (column, text) in labels where (0..<3).contains(column) {
            let t = ElementReport.bytes(String(text.prefix(10)).trimmingCharacters(in: .whitespaces))
            let start = column * 11 + (11 - t.count) / 2
            out.replaceSubrange(column * 11 ..< column * 11 + 11, with: [UInt8](repeating: 0x20, count: 11))
            out.replaceSubrange(start ..< start + t.count, with: t)
        }
        return out
    }

    /// A name short enough for a display slot: a Resolve action's own part ("Primary · Saturation" -> "Saturation").
    static func short(_ label: String) -> String {
        String((label.components(separatedBy: " · ").last ?? label).trimmingCharacters(in: .whitespaces))
    }
}

/// The Element's USB reports (found 8 Dec 2026, see CLAUDE.md "Element panels over USB").
enum ElementReport {
    static let vendorID = 0x04D8
    static let lines = 5, width = 33
    static let keepAlive: [UInt8] = [0x0D]

    /// Input: bytes 0-2 = 24-bit button mask, bytes 3-14 = 12 signed deltas (encoder n = byte 3 + n).
    static func decode(_ bytes: [UInt8], panel: ElementPanel, buttons: inout UInt32) -> [ElementEvent] {
        guard bytes.count >= 15 else { return [] }
        var out: [ElementEvent] = []
        let now = UInt32(bytes[0]) | UInt32(bytes[1]) << 8 | UInt32(bytes[2]) << 16
        let changed = now ^ buttons
        for n in 0..<24 where changed & (1 << n) != 0 {
            out.append(ElementEvent(panel: panel, kind: .button(n, pressed: now & (1 << n) != 0)))
        }
        buttons = now
        for n in 0..<12 where bytes[3 + n] != 0 {
            out.append(ElementEvent(panel: panel, kind: .encoder(n, delta: Int(Int8(bitPattern: bytes[3 + n])))))
        }
        return out
    }

    /// Output: one display line, `01 <display> <line> 00` + 33 characters (high bit = highlighted).
    static func line(display: Int, line: Int, _ text: [UInt8]) -> [UInt8] {
        let t = Array(text.prefix(width)) + [UInt8](repeating: 0x20, count: max(0, width - text.count))
        return [0x01, UInt8(display), UInt8(line), 0x00] + t
    }

    /// Text as the panel's bytes: Latin-1, one byte a character (Resolve's highlighted characters are 0x80-0xFF).
    static func bytes(_ s: String) -> [UInt8] {
        s.unicodeScalars.map { $0.value < 256 ? UInt8($0.value) : 0x3F }
    }

    /// `s` centred on a line.
    static func centred(_ s: String) -> String {
        let pad = max(0, (width - s.count) / 2)
        return String(repeating: " ", count: pad) + s
    }
}

/// The Element panels over IOKit HID, any number of each kind (numbered by serial number). Always watches which
/// are plugged in; only opens them (seized, so nothing else acts on them) while `active`, i.e. while Panel Hub is
/// the Hub. Main run loop.
final class ElementPanels {
    var onPresence: (() -> Void)?
    var onEvent: ((ElementEvent) -> Void)?
    /// Panels plugged in (whether or not they're ours).
    var present: Set<ElementUnit> { Set(units.keys) }
    var active = false { didSet { if active != oldValue { active ? grabAll() : releaseAll() } } }

    private let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    private var devices: [IOHIDDevice] = []
    private var units: [ElementUnit: IOHIDDevice] = [:]
    private var open: [ElementUnit: IOHIDDevice] = [:]
    private var buttons: [ElementUnit: UInt32] = [:]
    private var buffers: [ElementUnit: UnsafeMutablePointer<UInt8>] = [:]
    private var keepAlive: Timer?, retry: Timer?
    /// What each display line should show, and what was last sent; writes go out on `writer`, latest text wins.
    private var wanted: [ElementUnit: [[UInt8]]] = [:], sent: [ElementUnit: [[UInt8]]] = [:]
    private let writer = DispatchQueue(label: "Panel Hub Element displays")

    init() {
        IOHIDManagerSetDeviceMatching(manager, [kIOHIDVendorIDKey: ElementReport.vendorID] as CFDictionary)
        let me = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { ctx, _, _, dev in
            Unmanaged<ElementPanels>.fromOpaque(ctx!).takeUnretainedValue().matched(dev)
        }, me)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { ctx, _, _, dev in
            Unmanaged<ElementPanels>.fromOpaque(ctx!).takeUnretainedValue().removed(dev)
        }, me)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
    }

    private static func panel(of dev: IOHIDDevice) -> ElementPanel? {
        (IOHIDDeviceGetProperty(dev, kIOHIDProductIDKey as CFString) as? Int).flatMap(ElementPanel.init(productID:))
    }
    private static func serial(of dev: IOHIDDevice) -> String {
        IOHIDDeviceGetProperty(dev, kIOHIDSerialNumberKey as CFString) as? String ?? ""
    }
    private func unit(of dev: IOHIDDevice) -> ElementUnit? { units.first { $0.value == dev }?.key }

    private func matched(_ dev: IOHIDDevice) {
        guard Self.panel(of: dev) != nil, !devices.contains(dev) else { return }
        devices.append(dev)
        renumber()
    }

    private func removed(_ dev: IOHIDDevice) {
        guard let i = devices.firstIndex(of: dev) else { return }
        devices.remove(at: i)
        renumber()
    }

    /// Units 1, 2... per kind in serial number order. A panel whose unit changes is closed and opened again.
    private func renumber() {
        var next: [ElementUnit: IOHIDDevice] = [:]
        for p in ElementPanel.allCases {
            let mine = devices.filter { Self.panel(of: $0) == p }.sorted { Self.serial(of: $0) < Self.serial(of: $1) }
            for (i, d) in mine.enumerated() { next[ElementUnit(panel: p, unit: i + 1)] = d }
        }
        for (u, d) in open where next[u] != d { close(u, d) }
        units = next
        if active { for u in units.keys { grab(u) } }
        onPresence?()
    }

    private func grabAll() {
        for u in units.keys { grab(u) }
        keepAlive?.invalidate()
        keepAlive = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.ping() }
    }

    private func grab(_ u: ElementUnit) {
        guard let dev = units[u], open[u] == nil else { return }
        // Tangent Hub may still hold them for a moment after it's stopped: try again shortly.
        guard IOHIDDeviceOpen(dev, IOOptionBits(kIOHIDOptionsTypeSeizeDevice)) == kIOReturnSuccess else {
            NSLog("Panel Hub: could not open %@ yet", u.name)
            retry?.invalidate()
            retry = Timer.scheduledTimer(withTimeInterval: 1, repeats: false) { [weak self] _ in
                guard let self, self.active else { return }
                for q in self.units.keys { self.grab(q) }
            }
            return
        }
        open[u] = dev
        buttons[u] = 0
        sent[u] = nil  // whatever is on it isn't ours: write everything
        let buffer = buffers[u] ?? UnsafeMutablePointer<UInt8>.allocate(capacity: 64)
        buffers[u] = buffer
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        IOHIDDeviceRegisterInputReportCallback(dev, buffer, 64, { ctx, _, sender, _, _, report, length in
            let me = Unmanaged<ElementPanels>.fromOpaque(ctx!).takeUnretainedValue()
            guard let sender else { return }
            let dev = Unmanaged<IOHIDDevice>.fromOpaque(sender).takeUnretainedValue()
            guard let u = me.unit(of: dev) else { return }
            let bytes = Array(UnsafeBufferPointer(start: report, count: length))
            var b = me.buttons[u] ?? 0
            var events = ElementReport.decode(bytes, panel: u.panel, buttons: &b)
            me.buttons[u] = b
            for i in events.indices { events[i].unit = u.unit }
            events.forEach { me.onEvent?($0) }
        }, ctx)
        flush()
    }

    /// Stop listening to one panel; its held buttons are released.
    private func close(_ u: ElementUnit, _ dev: IOHIDDevice) {
        if let buffer = buffers[u] { IOHIDDeviceRegisterInputReportCallback(dev, buffer, 64, nil, nil) }
        IOHIDDeviceClose(dev, IOOptionBits(kIOHIDOptionsTypeSeizeDevice))
        open[u] = nil
        sent[u] = nil
        if let b = buttons[u], b != 0 {  // held buttons: their releases won't come
            for n in 0..<24 where b & (1 << n) != 0 { onEvent?(ElementEvent(panel: u.panel, kind: .button(n, pressed: false), unit: u.unit)) }
        }
        buttons[u] = nil
    }

    private func releaseAll() {
        keepAlive?.invalidate(); keepAlive = nil
        retry?.invalidate(); retry = nil
        for (u, dev) in open { close(u, dev) }
    }

    /// Set what a display shows: up to 5 lines of up to 33 characters (bytes, high bit = highlighted).
    func show(_ u: ElementUnit, display: Int = 0, _ lines: [[UInt8]]) {
        var all = wanted[u] ?? Array(repeating: [], count: ElementReport.lines * u.panel.displays)
        for l in 0..<ElementReport.lines {
            let i = display * ElementReport.lines + l
            guard i < all.count else { continue }
            all[i] = l < lines.count ? lines[l] : []
        }
        wanted[u] = all
        flush()
    }

    /// One line of one display.
    func show(_ u: ElementUnit, display: Int, line: Int, _ text: [UInt8]) {
        var all = wanted[u] ?? Array(repeating: [], count: ElementReport.lines * u.panel.displays)
        let i = display * ElementReport.lines + line
        guard line < ElementReport.lines, i < all.count else { return }
        all[i] = text
        wanted[u] = all
        flush()
    }

    /// Send the lines that changed since they were last sent, off the main thread, in order.
    private func flush() {
        var writes: [(IOHIDDevice, [UInt8])] = []
        for (u, dev) in open {
            let w = wanted[u] ?? Array(repeating: [], count: ElementReport.lines * u.panel.displays)
            var s = sent[u] ?? Array(repeating: [0xFF], count: w.count)  // [0xFF]: unknown, always rewritten
            for i in w.indices where s[i] != w[i] {
                writes.append((dev, ElementReport.line(display: i / ElementReport.lines, line: i % ElementReport.lines, w[i])))
                s[i] = w[i]
            }
            sent[u] = s
        }
        guard !writes.isEmpty else { return }
        writer.async {
            for (dev, bytes) in writes {
                let r = IOHIDDeviceSetReport(dev, kIOHIDReportTypeOutput, 0, bytes, bytes.count)
                if r != kIOReturnSuccess { NSLog("Panel Hub: Element display write failed: 0x%x", r) }
            }
        }
    }

    private func ping() {
        let devs = Array(open.values)
        writer.async {
            for dev in devs { _ = IOHIDDeviceSetReport(dev, kIOHIDReportTypeOutput, 0, ElementReport.keepAlive, 1) }
        }
    }
}
