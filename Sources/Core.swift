import Foundation

// Pure logic, no AppKit/IOKit: panel report decoding, Tangent Hub framing, controls.xml,
// profiles and the mapping engine. Compiled into tests/main.swift as well as the app.

// MARK: - Panel

/// A physical control on the Micro Color Panel. Stable string keys are used in profile files.
enum Control: Hashable {
    case button(Int)          // 0...51 (0...11 are the knob pushes)
    case knob(Int)            // 0...11
    case ballX(Int), ballY(Int), ring(Int)  // 0 lift, 1 gamma, 2 gain

    var key: String {
        switch self {
        case .button(let i): return "button \(i)"
        case .knob(let i): return "knob \(i)"
        case .ballX(let i): return "ball \(i) x"
        case .ballY(let i): return "ball \(i) y"
        case .ring(let i): return "ring \(i)"
        }
    }

    init?(key: String) {
        let p = key.split(separator: " ")
        guard p.count >= 2, let i = Int(p[1]) else { return nil }
        switch (p[0], p.count == 3 ? String(p[2]) : nil) {
        case ("button", nil): self = .button(i)
        case ("knob", nil): self = .knob(i)
        case ("ring", nil): self = .ring(i)
        case ("ball", "x"): self = .ballX(i)
        case ("ball", "y"): self = .ballY(i)
        default: return nil
        }
    }
}

enum PanelEvent: Equatable {
    case button(Int, pressed: Bool)
    case move(Control, Int)   // relative movement in panel steps
}

enum PanelReport {
    static let vendorID = 0x1EDB, productID = 0xDA0F
    static let ballStep: Int32 = 4096   // = 16 raw on the s24 value Bipedal documents
    static let knobStep: Int32 = 360    // 1 count; about 4096 counts per turn (Bipedal)
    /// Buttons that carry an LED -> LED bit in output report 4 (Bipedal's LED names matched to the button
    /// labels: Bypass, User, Offset, Disable, the two arrow keys, Play/Wipe Still, H/Lite, Viewer, Cursor).
    static let ledBit: [Int: Int] = [20: 0, 22: 1, 13: 2, 21: 3, 24: 4, 25: 5, 26: 6, 27: 7, 29: 8, 30: 9, 31: 10]

    /// Decode one input report (first byte = report ID). `buttons` keeps the last button mask.
    static func decode(_ r: [UInt8], buttons: inout UInt64) -> [PanelEvent] {
        guard let id = r.first else { return [] }
        func i32(_ at: Int) -> Int32 {
            Int32(bitPattern: UInt32(r[at]) | UInt32(r[at + 1]) << 8 | UInt32(r[at + 2]) << 16 | UInt32(r[at + 3]) << 24)
        }
        var out: [PanelEvent] = []
        switch id {
        case 2 where r.count >= 9:
            var mask: UInt64 = 0
            for i in 0..<8 { mask |= UInt64(r[1 + i]) << (8 * UInt64(i)) }
            let changed = mask ^ buttons
            buttons = mask
            for i in 0..<64 where changed >> UInt64(i) & 1 == 1 {
                out.append(.button(i, pressed: mask >> UInt64(i) & 1 == 1))
            }
        case 5 where r.count >= 37:
            for b in 0..<3 {
                let base = 1 + b * 12
                for (n, c) in [Control.ballX(b), .ballY(b), .ring(b)].enumerated() {
                    // ball axes are inverted relative to the screen; rings are clockwise = +
                    let v = i32(base + n * 4) / ballStep * (n < 2 ? -1 : 1)
                    if v != 0 { out.append(.move(c, Int(v))) }
                }
            }
        case 6 where r.count >= 65:
            for k in 0..<12 {
                let raw = i32(1 + k * 4)
                if raw != 0 { out.append(.move(.knob(k), Int(raw))) }  // raw; scaled by the mapper
            }
        default: break
        }
        return out
    }
}

// MARK: - Tangent Hub protocol

enum Hub {
    static let port: UInt16 = 64246
    // Hub -> app
    static let initiateComms: UInt32 = 0x01, parameterChange: UInt32 = 0x02, parameterReset: UInt32 = 0x03
    static let menuChange: UInt32 = 0x05, actionOn: UInt32 = 0x08, modeChange: UInt32 = 0x09
    static let actionOff: UInt32 = 0x0B, panelConnectionState: UInt32 = 0x35
    // Unmanaged panels (Resolve): raw button presses and encoder counts, the app decides what they do.
    static let buttonDown: UInt32 = 0x31, buttonUp: UInt32 = 0x32, encoderChange: UInt32 = 0x33
    // app -> Hub
    static let applicationDefinition: UInt32 = 0x81, parameterValue: UInt32 = 0x82, modeValue: UInt32 = 0x85
    static let panelConnectionStatesRequest: UInt32 = 0xA5, displayWrite: UInt32 = 0xA1
    static let displayRefresh: UInt32 = 0x34  // Hub -> app: "write this panel's displays"
    /// Panels we announce: an Element set. IDs numbered like the real Hub: type << 16 | unit number.
    static let elementTypes: [String: UInt32] = ["tk": 0x0C, "mf": 0x0D, "kb": 0x0E, "bt": 0x0F]
    static let panels: [(type: UInt32, id: UInt32)] = [0x0C, 0x0D, 0x0E, 0x0F].map { ($0, $0 << 16 | 1) }
    static func panelID(_ element: String) -> UInt32? { elementTypes[element].map { $0 << 16 | 1 } }

    enum Field { case u32(UInt32), i32(Int32), f32(Float), string(String) }

    /// One framed message: 4-byte BE length, then command and fields.
    static func frame(_ command: UInt32, _ fields: [Field] = []) -> Data {
        var body = Data()
        func put(_ v: UInt32) { withUnsafeBytes(of: v.bigEndian) { body.append(contentsOf: $0) } }
        put(command)
        for f in fields {
            switch f {
            case .u32(let v): put(v)
            case .i32(let v): put(UInt32(bitPattern: v))
            case .f32(let v): put(v.bitPattern)
            case .string(let s): let d = Data(s.utf8); put(UInt32(d.count)); body.append(d)
            }
        }
        var out = Data()
        withUnsafeBytes(of: UInt32(body.count).bigEndian) { out.append(contentsOf: $0) }
        return out + body
    }

    static func hello() -> Data {
        frame(initiateComms, [.u32(5), .u32(UInt32(panels.count))] + panels.flatMap { [Field.u32($0.type), .u32($0.id)] })
    }
}

/// Resolve's Bt page panel: Bt 12 = back to the main page, Bt 13 = next main page (found by experiment),
/// then the page's own button. A page is [main page index, page button].
enum ResolveNav {
    static let home = 12, nextMain = 13
    /// Mf keys 0-11 follow the Mf's menu: Mf 12 selects Menu A (frames, keyframes), Mf 18 Menu B (nodes, stills).
    /// Found by probing Resolve 2026-12-01. Selecting the menu it's already on does nothing.
    static let mfMenuA = 12, mfMenuB = 18

    static func press(_ n: Int, on panel: String = "bt") -> [Data] {
        guard let id = Hub.panelID(panel) else { return [] }
        return [Hub.frame(Hub.buttonDown, [.u32(id), .u32(UInt32(n))]), Hub.frame(Hub.buttonUp, [.u32(id), .u32(UInt32(n))])]
    }

    static func frames(to page: [Int]) -> [Data] {
        guard page.count == 2 else { return [] }
        return press(home) + (0..<max(0, page[0])).flatMap { _ in press(nextMain) } + press(page[1])
    }

    /// A display line holds three labels, one per column of buttons or knobs, each centred in its third
    /// of the 32-character line; long ones spill over (" Base Mem Reset        Cursor On"). Phrases are
    /// split by two or more spaces. A phrase spanning two columns ("Auto Color Switch TL") is split at the
    /// word gap that puts both parts closest to their column centres, if the right part clearly sits in
    /// the next column. Labels that aren't plain text (Resolve's drawn section headings) are dropped.
    static func columns(_ line: String) -> [String] {
        let chars = Array(line), width = Double(max(32, chars.count))
        func col(_ a: Int, _ b: Int) -> Int { min(2, Int((Double(a + b) / 2) / width * 3)) }
        func centre(_ c: Int) -> Double { (Double(c) + 0.5) * width / 3 }
        // phrases: (start, end) of runs separated by 2+ spaces
        var phrases: [(Int, Int)] = [], i = 0
        while i < chars.count {
            guard chars[i] != " " else { i += 1; continue }
            var j = i
            while j < chars.count, !(chars[j] == " " && (j + 1 >= chars.count || chars[j + 1] == " ")) { j += 1 }
            phrases.append((i, j))
            i = j
        }
        var parts: [(Int, Int)] = []
        for (a, b) in phrases {
            // Cut at one or two word gaps ("En/Dis All En/Dis Node Del Node" spans all three columns).
            var best: ([(Int, Int)], Double)?
            func consider(_ cuts: [Int]) {
                let bounds = [a - 1] + cuts + [b]
                let ps = (0..<bounds.count - 1).map { (bounds[$0] + 1, bounds[$0 + 1]) }
                let cs = ps.map { col($0.0, $0.1) }
                guard zip(cs, cs.dropFirst()).allSatisfy({ $1 == $0 + 1 }),
                      zip(ps, cs).dropFirst().allSatisfy({ Double($0.0 + $0.1) / 2 - Double($1) * width / 3 >= 2 }) else { return }
                let score = zip(ps, cs).map { abs(Double($0.0 + $0.1) / 2 - centre($1)) }.reduce(0, +)
                if best == nil || score < best!.1 { best = (ps, score) }
            }
            let gaps = (a..<b).filter { chars[$0] == " " }
            for g in gaps { consider([g]); for h in gaps where h > g { consider([g, h]) } }
            parts += best?.0 ?? [(a, b)]
        }
        var cols = ["", "", ""]
        for (a, b) in parts {
            let text = String(chars[a..<b])
            guard text.unicodeScalars.allSatisfy({ $0.isASCII }) else { continue }
            let c = col(a, b)
            cols[c] += (cols[c].isEmpty ? "" : " ") + text
        }
        return cols
    }
}

/// What an app sent us.
enum AppMessage: Equatable {
    case definition(name: String, controlsPath: String)
    case mode(UInt32)
    case value(UInt32, Float)
    case panelStatesRequest
    case displayWrite(panel: UInt32, display: UInt32, line: UInt32, text: String)  // unmanaged panels (Resolve)
    case other(UInt32)
}

/// Accumulates bytes from one app connection and splits them into messages.
struct HubReader {
    private var buffer = Data()

    mutating func feed(_ data: Data) -> [AppMessage] {
        buffer.append(data)
        var out: [AppMessage] = []
        while buffer.count >= 4 {
            let len = Int(u32(buffer, 0))
            guard len < 1 << 20 else { buffer.removeAll(); break }  // garbage: drop rather than grow forever
            guard buffer.count >= 4 + len else { break }
            let p = Data(buffer[buffer.startIndex + 4 ..< buffer.startIndex + 4 + len])
            buffer = Data(buffer.dropFirst(4 + len))
            out += Self.parse(p)
        }
        return out
    }

    private func u32(_ d: Data, _ at: Int) -> UInt32 { Self.u32(d, at) }
    static func u32(_ d: Data, _ at: Int) -> UInt32 {
        let s = d.startIndex + at
        return UInt32(d[s]) << 24 | UInt32(d[s + 1]) << 16 | UInt32(d[s + 2]) << 8 | UInt32(d[s + 3])
    }

    /// One frame can hold several commands back to back (Resolve sends its display lines that way).
    /// Commands carry no length, so an unknown one ends the frame.
    static func parse(_ p: Data) -> [AppMessage] {
        var at = 0, out: [AppMessage] = []
        func int() -> UInt32? {
            guard at + 4 <= p.count else { return nil }
            defer { at += 4 }
            return u32(p, at)
        }
        func string(latin1: Bool = false) -> String? {
            guard let n = int().map(Int.init), at + n <= p.count else { return nil }
            defer { at += n }
            let bytes = p[p.startIndex + at ..< p.startIndex + at + n]
            // Display text is one byte a character, high bit = highlighted: keep every byte as it is.
            return latin1 ? String(bytes.map { Character(Unicode.Scalar($0)) }) : String(decoding: bytes, as: UTF8.self)
        }
        while let cmd = int() {
            switch cmd {
            case Hub.applicationDefinition:
                guard let name = string(), let path = string(), string() != nil else { return out }
                out.append(.definition(name: name, controlsPath: path))
            case Hub.modeValue:
                guard let id = int() else { return out }
                out.append(.mode(id))
            case Hub.parameterValue:
                guard let id = int(), let v = int(), int() != nil else { return out }
                out.append(.value(id, Float(bitPattern: v)))
            case Hub.panelConnectionStatesRequest:
                out.append(.panelStatesRequest)
            case Hub.displayWrite:
                guard let panel = int(), let display = int(), let line = int(), int() != nil, let text = string(latin1: true) else { return out }
                out.append(.displayWrite(panel: panel, display: display, line: line, text: text))
            default:
                out.append(.other(cmd))
                return out
            }
        }
        return out
    }
}

// MARK: - App controls file (controls.xml)

struct AppControls {
    struct Parameter { var name: String; var min: Double; var max: Double; var step: Double }
    struct Binding: Equatable { var name: String; var members: [UInt32] }  // ball sets: X, Y, Z (ring)
    var parameters: [UInt32: Parameter] = [:]
    var actions: [UInt32: String] = [:]
    var modes: [UInt32: String] = [:]
    var menus: [UInt32: String] = [:]
    var bindings: [Binding] = []

    static func load(folder: String) -> AppControls? {
        guard let data = FileManager.default.contents(atPath: folder + "/controls.xml") else { return nil }
        return parse(data)
    }

    static func parse(_ data: Data) -> AppControls {
        let d = Delegate()
        let p = XMLParser(data: data)
        p.delegate = d
        p.parse()
        return d.result
    }

    private final class Delegate: NSObject, XMLParserDelegate {
        var result = AppControls()
        var kind = "", id: UInt32 = 0, field = "", text = ""
        var values: [String: String] = [:]
        var binding: Binding?

        func parser(_ p: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String] = [:]) {
            if ["Parameter", "Action", "Mode", "Menu"].contains(e), let s = a["id"], let v = UInt32(hex: s) {
                kind = e; id = v; values = [:]
            } else if e == "Binding" {
                binding = Binding(name: a["name"] ?? "Binding", members: [])
            } else if e == "Member", let s = a["id"], let v = UInt32(hex: s) {
                binding?.members.append(v)
            }
            text = ""
        }
        func parser(_ p: XMLParser, foundCharacters s: String) { text += s }
        func parser(_ p: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName: String?) {
            if e == "Binding", let b = binding { result.bindings.append(b); binding = nil; return }
            let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !kind.isEmpty, ["Name", "MinValue", "MaxValue", "StepSize"].contains(e), values[e] == nil { values[e] = t }
            guard e == kind else { return }
            let name = values["Name"] ?? String(format: "0x%08X", id)
            switch kind {
            case "Parameter":
                result.parameters[id] = .init(name: name, min: Double(values["MinValue"] ?? "") ?? 0,
                                              max: Double(values["MaxValue"] ?? "") ?? 1,
                                              step: Double(values["StepSize"] ?? "") ?? 0.001)
            case "Action": result.actions[id] = name
            case "Mode": result.modes[id] = name
            case "Menu": result.menus[id] = name
            default: break
            }
            kind = ""
        }
    }
}

extension UInt32 {
    init?(hex: String) {
        let s = hex.lowercased().hasPrefix("0x") ? String(hex.dropFirst(2)) : hex
        self.init(s, radix: 16)
    }
}

// MARK: - Profiles

/// What one control does. Stored in JSON as {"type": "parameter", "id": "0x00033002", ...}.
struct Assignment: Codable, Equatable {
    enum Kind: String, Codable { case parameter, reset, resetBall, resetRing, action, menu, mode, shift, fine, element, keys, menuItem, speed, streamDeck, bank }
    var type: Kind
    var id: String?             // hex Tangent ID for parameter/reset/action/menu/mode; streamDeck: the MCP Deck action's ID
    var ball: Int?              // resetBall / resetRing: resets what ball n (X, Y) or ring n is assigned to; speed: wheel n, nil = all
    var panel: String?          // element: "tk", "mf", "kb" or "bt" (Element panel the control belongs to)
    var number: Int?            // element: button or encoder number on that panel
    var page: [Int]?            // element on a Resolve page: [main page index, page button]; switched to first
    var sensitivity: Double?    // multiplies the movement, default 1
    var invert: Bool?
    var acceleration: Double?   // 0 = steady; up to 3: fast moves count for more (counts ^ (1 + acceleration))
    var toggle: Bool?           // shift / fine / speed: one press turns it on, the next off (default: on while held)
    var nudge: Double?          // parameter on a button (Stream Deck): % of the parameter's range per press, signed
    var name: String?           // label only, for humans reading the file
    var keys: [Shortcut]?       // keys: a button's shortcut; knobs and rings: [clockwise, counter-clockwise]
    var menuPath: [String]?     // menuItem: the app's menu bar item, by titles ["File", "Export", "ProRes"]
    var speed: Double?          // speed: how much faster (2) or slower (0.5) the wheel's ball and ring move while on
    var title: String?          // custom name shown in Mapping and the on-screen label instead of the action's (display only)
    var step: Int?              // bank: +1 next bank, -1 previous (wraps round); nil = go to `bank`
    var bank: Int?              // bank: the bank to go to (1, 2...) when there's no step
    var group: String?          // bank: which controls change bank: "knobs", "buttons" or "balls"; nil = all three
                                // (bank's `panel`: nil = the panel the button is on, "all" = every panel)

    var tangentID: UInt32? { id.flatMap { UInt32(hex: $0) } }
}

/// A keyboard shortcut: macOS virtual key code, modifier flags (NSEvent/CGEvent bits) and a label.
struct Shortcut: Codable, Equatable {
    var code: UInt16; var mods: UInt; var label: String
    static let none: UInt16 = 0xFFFF  // placeholder: a knob with only its counter-clockwise key set
}

/// A key the bridge presses or releases in the front app.
struct KeyPress: Equatable { var shortcut: Shortcut; var down: Bool }

struct Layout: Codable, Equatable {
    var controls: [String: Assignment] = [:]
    var shift: [String: Assignment]? = nil   // used while a "shift" button is held
    /// Banks 2, 3... ("2" -> what controls do there). Bank 1 is `controls` and `shift` above. A control a bank
    /// doesn't set does what it does in bank 1, so a bank only needs what changes.
    var banks: [String: Bank]? = nil

    struct Bank: Codable, Equatable {
        var controls: [String: Assignment] = [:]
        var shift: [String: Assignment]? = nil
    }

    /// How many banks: 1 plus the highest one made in Mapping (an empty bank still counts).
    var bankCount: Int { max(1, banks?.keys.compactMap { Int($0) }.max() ?? 1) }

    /// What a control does in a bank, Shift on or off, falling back to bank 1 and to the normal layer.
    func lookup(_ key: String, bank: Int = 1, shifted: Bool) -> Assignment? {
        let b = bank > 1 ? banks?[String(bank)] : nil
        if shifted, let a = b?.shift?[key] ?? shift?[key] { return a }
        return b?.controls[key] ?? controls[key]
    }
}

struct Profile: Codable, Equatable {
    var app: String                         // Tangent application name (ApplicationDefinition)
    var layouts: [String: Layout]           // key: mode ID ("0x00010001") or "default"
    /// Feel multipliers (Feel window), 1 = default. Step 2 adds acceleration curves.
    var ballXSpeed: Double? = nil, ballYSpeed: Double? = nil, ringSpeed: Double? = nil, knobSpeed: Double? = nil
    /// Preset name; it's the file name on disk, so it isn't stored inside the file.
    var name: String? = nil
    /// Apps that don't speak Tangent: matched to the front app by bundle ID (keyboard only).
    var bundleID: String? = nil
    /// Speed while Fine is on (default Mapper.fineFactor, a quarter).
    var fineSpeed: Double? = nil
    /// On-screen label for this app (default on), and for its balls and rings (default on).
    var label: Bool? = nil, labelBallsRings: Bool? = nil
    /// Which panel the preset is for: nil = the Micro, "element" = the Tangent Element (its own presets per app).
    var panel: String? = nil

    static let element = "element"
    var isElement: Bool { panel == Self.element }
    /// Key of the app's presets for one panel in PresetStore (the app's name for the Micro).
    static func key(_ app: String, element: Bool) -> String { element ? app + " (Element)" : app }
    var storeKey: String { Self.key(app, element: isElement) }

    static let defaultLayout = "default"
    /// Used when the front app has no preset and no Tangent app is connected.
    static let anyApp = "Any Other App"
    /// Keyboard-only presets: no Tangent parameter list.
    var keyboardOnly: Bool { bundleID != nil || app == Self.anyApp }

    /// What a control does in one layout, bank and layer, without falling back (for editing).
    func assignment(_ key: String, layout: String, shift: Bool, bank: Int = 1) -> Assignment? {
        if bank > 1 {
            let b = layouts[layout]?.banks?[String(bank)]
            return shift ? b?.shift?[key] : b?.controls[key]
        }
        return shift ? layouts[layout]?.shift?[key] : layouts[layout]?.controls[key]
    }

    /// Set or clear (nil) what a control does. A new mode layout starts as a copy of the default one,
    /// because the bridge uses a mode's layout instead of the default, not on top of it.
    mutating func assign(_ a: Assignment?, to key: String, layout: String, shift: Bool, bank: Int = 1) {
        var l = layouts[layout] ?? layouts[Self.defaultLayout] ?? Layout()
        if bank > 1 {
            var banks = l.banks ?? [:]
            var b = banks[String(bank)] ?? Layout.Bank()
            if shift {
                var sh = b.shift ?? [:]
                sh[key] = a
                b.shift = sh.isEmpty ? nil : sh
            } else {
                b.controls[key] = a
            }
            banks[String(bank)] = b
            l.banks = banks
        } else if shift {
            var sh = l.shift ?? [:]
            sh[key] = a
            l.shift = sh.isEmpty ? nil : sh
        } else {
            l.controls[key] = a
        }
        layouts[layout] = l
    }

    /// Put a colour wheel (an app binding: X, Y, level) on a ball, keeping each control's sensitivity
    /// and invert. withRing also puts the level on that ball's ring.
    mutating func assignWheel(_ b: AppControls.Binding, ball: Int, withRing: Bool, layout: String, shift: Bool, bank: Int = 1,
                              names: [UInt32: AppControls.Parameter]) {
        var targets: [(Control, Int)] = [(.ballX(ball), 0), (.ballY(ball), 1)]
        if withRing { targets.append((.ring(ball), 2)) }
        for (c, n) in targets where n < b.members.count {
            var a = assignment(c.key, layout: layout, shift: shift, bank: bank) ?? Assignment(type: .parameter)
            a.type = .parameter
            a.id = String(format: "0x%08X", b.members[n])
            a.name = names[b.members[n]]?.name
            assign(a, to: c.key, layout: layout, shift: shift, bank: bank)
        }
    }

    /// Add a bank (empty: it does what bank 1 does until controls are set in it) to a layout. Returns its number.
    @discardableResult
    mutating func addBank(layout: String) -> Int {
        var l = layouts[layout] ?? layouts[Self.defaultLayout] ?? Layout()
        let n = l.bankCount + 1
        l.banks = (l.banks ?? [:]).merging([String(n): Layout.Bank()]) { a, _ in a }
        layouts[layout] = l
        return n
    }

    /// Remove bank n (2 or more) from a layout; the banks after it move down one.
    mutating func removeBank(_ n: Int, layout: String) {
        guard n > 1, var l = layouts[layout], let banks = l.banks else { return }
        var next: [String: Layout.Bank] = [:]
        for (k, b) in banks { if let i = Int(k), i != n { next[String(i > n ? i - 1 : i)] = b } }
        l.banks = next.isEmpty ? nil : next
        layouts[layout] = l
    }

    func layout(mode: UInt32?) -> Layout? {
        if let m = mode, let l = layouts[String(format: "0x%08X", m)] ?? layouts[String(format: "0x%08x", m)] { return l }
        return layouts["default"]
    }
}

// MARK: - Mapping engine

/// Turns panel events into Hub messages for one app, given its profile, mode and controls file.
struct Mapper {
    var shiftHeld = 0     // count of held shift buttons
    var fineHeld = 0
    static let fineFactor = 0.25, wheelSpeedDefault = 2.0
    /// Speed buttons that are on: wheel (0...2, -1 = all wheels) -> factor for its ball and ring.
    var wheelSpeed: [Int: Double] = [:]
    /// Keys to press or release in the front app, from the last handle() calls; the caller sends and clears them.
    var keyPresses: [KeyPress] = []
    var menuPresses: [[String]] = []   // menu bar items for the app to press (App does it, through Accessibility)
    var streamDeckPresses: [Assignment] = []   // MCP Deck actions to fire (App does it, through StreamDeckMCP)
    /// Bank each panel's knobs, buttons and balls are on ("micro knobs", "kb1 knobs", "tk2 balls"), 1 if not set;
    /// allBanks: per group, set by a bank button for every panel.
    var banks: [String: Int] = [:], allBanks: [String: Int] = [:]
    static let bankGroups = ["knobs", "buttons", "balls"]
    /// The bank the last bank button went to (App shows it and turns Mapping to it).
    var lastBank: Int?

    /// The bank group of a control: knobs (with their pushes), buttons, or balls and rings.
    func bankGroup(_ c: Control) -> String {
        switch c {
        case .knob: return "knobs"
        case .ballX, .ballY, .ring: return "balls"
        case .button(let i):
            if element { return ElementMap.source(c).map { $0.panel == .kb && $0.number < 12 } == true ? "knobs" : "buttons" }
            return i < 12 ? "knobs" : "buttons"
        }
    }
    /// The panel a control is on, for banks: "micro", or an Element unit ("kb1", "tk2").
    func bankPanel(_ c: Control) -> String {
        guard element, let s = ElementMap.source(c) else { return "micro" }
        return "\(s.panel.key)\(s.unit)"
    }
    /// The bank a control is on now (never past the layout's last bank).
    func bank(of c: Control, layout: Layout) -> Int {
        let g = bankGroup(c)
        return min(layout.bankCount, banks["\(bankPanel(c)) \(g)"] ?? allBanks[g] ?? 1)
    }
    /// What a control does now: its bank, the Shift layer while Shift is on, falling back to bank 1.
    func assignment(_ c: Control, layout: Layout) -> Assignment? {
        layout.lookup(c.key, bank: bank(of: c, layout: layout), shifted: shiftHeld > 0)
    }

    /// A bank button pressed (button `i`): move its panel's (or every panel's) groups to the next, previous or
    /// a given bank. Returns the bank it went to, for the on-screen label and Mapping.
    @discardableResult
    mutating func switchBank(_ a: Assignment, from i: Int, layout: Layout) -> Int {
        let count = layout.bankCount, here = Control.button(i)
        let groups = a.group.map { [$0] } ?? Self.bankGroups
        let all = a.panel == "all", panel = bankPanel(here)
        var to = 1
        for g in groups {
            let now = min(count, (all ? allBanks[g] : banks["\(panel) \(g)"] ?? allBanks[g]) ?? 1)
            if let s = a.step { to = ((now - 1 + s) % count + count) % count + 1 } else { to = min(count, max(1, a.bank ?? 1)) }
            if all {
                allBanks[g] = to
                for k in banks.keys where k.hasSuffix(" " + g) { banks[k] = nil }
            } else {
                banks["\(panel) \(g)"] = to
            }
        }
        return to
    }
    /// What each held button did when pressed: its release goes to the same control even if Shift changed in between.
    private var held: [Int: Assignment] = [:]
    private var pressed: Set<Int> = []
    private var keyRemainder: [String: Double] = [:]
    /// Knobs and rings sending keys: panel counts per key press at sensitivity 1
    /// (knob ~4096 counts a turn = 32 keys; ring ~300 a turn = 30 keys).
    static let knobCountsPerKey = 128.0, ringCountsPerKey = 10.0

    /// Which LEDs to light (output report 4 bits): Panel Hub's own state only, since apps don't report
    /// button states over Tangent. Shift / Fine while on, the button of the current app mode, any LED button while pressed.
    func leds(profile: Profile, mode: UInt32?) -> UInt64 {
        let layout = profile.layout(mode: mode)
        var mask: UInt64 = 0
        for (button, bit) in PanelReport.ledBit {
            let a = layout.flatMap { $0.lookup(Control.button(button).key, bank: bank(of: .button(button), layout: $0), shifted: false) }
            let on = pressed.contains(button)
                || (a?.type == .shift && shiftHeld > 0) || (a?.type == .fine && fineHeld > 0)
                || (a?.type == .mode && mode != nil && a?.tangentID == mode)
                || (a?.type == .speed && wheelSpeed[a?.ball ?? -1] != nil)
            if on { mask |= 1 << UInt64(bit) }
        }
        return mask
    }

    /// Release every key still held, e.g. before switching to another app's preset.
    mutating func releaseKeys() {
        for (i, a) in held where a.type == .keys {
            if let s = a.keys?.first, s.code != Shortcut.none { keyPresses.append(KeyPress(shortcut: s, down: false)) }
            held[i] = nil
        }
    }

    /// Acceleration curve: a report with more movement (a faster turn) counts for more than its size, while a
    /// slow move (1 count a report) keeps the plain sensitivity. So: low sensitivity for precision, high acceleration for speed.
    static func boost(_ counts: Double, _ acceleration: Double?) -> Double {
        guard let a = acceleration, a > 0 else { return 1 }
        return pow(max(1, abs(counts)), a)
    }
    /// Turning a ring nudges its ball's sensor: ignore that ball for this long after the ring moves.
    static let ringGuard: TimeInterval = 0.25
    private var lastRingMove: [Int: Date] = [:]
    /// Element encoders: fractions not sent yet, per panel/encoder. Real panels only send whole counts,
    /// and Resolve ignores fractions.
    private var elementRemainder: [String: Double] = [:]
    /// Resolve page the Bt is on, as far as we know ([main page, page button]); nil = unknown.
    /// The Micro's and the Element's mappers pass it to each other (App).
    var resolvePage: [Int]?
    /// A Bt press that didn't come through here (the Element's own Bt): Resolve's page is unknown now.
    mutating func forgetResolvePage() { resolvePage = nil }

    /// Before an action that lives on a Resolve page, switch to that page unless it's already there.
    /// A plain Bt button (no page) may change pages behind our back, so the page becomes unknown.
    private mutating func pageSwitch(for a: Assignment) -> [Data] {
        guard let page = a.page else {
            if a.panel == "bt" { resolvePage = nil }
            return []
        }
        guard page != resolvePage else { return [] }
        resolvePage = page
        return ResolveNav.frames(to: page)
    }

    /// Balls: fraction of the parameter's range per Micro ball count. Livegrade treats a ball's Hue
    /// (0 to 360) as left/right and Saturation (0 to 1) as up/down; scaled by range both feel the same.
    /// Tuned by Thomas in Livegrade, 2026-12-01: 0.062 per count on Hue felt right.
    static let ballRangeUnit = 0.062 / 360
    /// Rings and knobs: parameter step sizes per panel count (Thomas's tuning: rings 5 x 0.24).
    static let ringBase = 1.2, knobBase = 0.25

    /// Where the events come from: the Micro (default) or the Element (its own Mapper, own Shift and Fine).
    var element = false
    /// Element movement in the Micro's units, so one mapping engine serves both. Balls: the same counts.
    /// Rings: the Element gives 8 counts for one of the Micro's. Knobs: one Element count = 4 Micro knob counts.
    /// An Element control mapped to an Element control (Resolve) gets exactly its own counts back.
    static let elementRingCounts = 8.0, elementKnobCounts = 4.0

    /// Movement in Micro units: ball and ring counts, knob counts (the Micro's raw / 360).
    func units(_ c: Control, _ amount: Int) -> Double {
        switch c {
        case .knob: return element ? Double(amount) * Self.elementKnobCounts : Double(amount) / Double(PanelReport.knobStep)
        case .ring: return element ? Double(amount) / Self.elementRingCounts : Double(amount)
        default: return Double(amount)
        }
    }

    /// Whether this event goes through the preset: the control has an assignment now (Shift layer first),
    /// or a button is released that was pressed through one. Otherwise the Element passes it through as it is.
    func handles(_ event: PanelEvent, profile: Profile, mode: UInt32?) -> Bool {
        guard let layout = profile.layout(mode: mode) else { return false }
        let c: Control
        switch event {
        case .button(let i, let pressed):
            if !pressed {
                let normal = layout.lookup(Control.button(i).key, bank: bank(of: .button(i), layout: layout), shifted: false)
                return held[i] != nil || normal.map { $0.type == .shift || $0.type == .fine } == true
            }
            c = .button(i)
        case .move(let m, _): c = m
        }
        return assignment(c, layout: layout) != nil
    }

    mutating func handle(_ event: PanelEvent, profile: Profile, mode: UInt32?, controls: AppControls?, now: Date = Date()) -> [Data] {
        guard let layout = profile.layout(mode: mode) else { return [] }
        let current = self
        func assignment(_ c: Control) -> Assignment? { current.assignment(c, layout: layout) }
        switch event {
        case .button(let i, let pressed):
            if pressed { self.pressed.insert(i) } else { self.pressed.remove(i) }
            // shift/fine look at the normal layer so releasing works even while shifted
            if let a = layout.lookup(Control.button(i).key, bank: bank(of: .button(i), layout: layout), shifted: false),
               a.type == .shift || a.type == .fine {
                func change(_ n: inout Int) {
                    if a.toggle == true { if pressed { n = n > 0 ? 0 : 1 } }
                    else { n = max(0, n + (pressed ? 1 : -1)) }
                }
                if a.type == .shift { change(&shiftHeld) } else { change(&fineHeld) }
                return []
            }
            if pressed { held[i] = assignment(.button(i)) }
            guard let a = pressed ? held[i] : held.removeValue(forKey: i) else { return [] }
            if a.type == .bank {
                if pressed { lastBank = switchBank(a, from: i, layout: layout) }
                return []
            }
            return run(a, event: event, profile: profile, controls: controls, lookup: assignment)
        case .move(let c, _):
            switch c {
            case .ring(let b): lastRingMove[b] = now
            case .ballX(let b), .ballY(let b):  // the Element's rings don't nudge its balls
                if !element, let t = lastRingMove[b], now.timeIntervalSince(t) < Self.ringGuard { return [] }
            default: break
            }
            guard let a = assignment(c) else { return [] }
            return run(a, event: event, profile: profile, controls: controls, lookup: assignment)
        }
    }

    /// What one assignment does for one event, without looking it up in a layout: the Micro's mapping and
    /// Stream Deck keys and dials both end here. `lookup` finds what other controls do (reset a ball).
    mutating func run(_ a: Assignment, event: PanelEvent, profile: Profile, controls: AppControls?,
                      lookup: (Control) -> Assignment? = { _ in nil }) -> [Data] {
        switch event {
        case .button(_, let pressed):
            if a.type == .speed {
                let w = a.ball ?? -1
                if a.toggle == true { if pressed { wheelSpeed[w] = wheelSpeed[w] == nil ? a.speed ?? Self.wheelSpeedDefault : nil } }
                else { wheelSpeed[w] = pressed ? a.speed ?? Self.wheelSpeedDefault : nil }
                return []
            }
            if a.type == .menuItem {
                if pressed, let m = a.menuPath { menuPresses.append(m) }
                return []
            }
            if a.type == .streamDeck {
                if pressed, a.id != nil { streamDeckPresses.append(a) }
                return []
            }
            if a.type == .keys {
                if let s = a.keys?.first, s.code != Shortcut.none { keyPresses.append(KeyPress(shortcut: s, down: pressed)) }
                return []
            }
            if a.type == .element {
                if a.number == nil, a.page != nil { return pressed ? pageSwitch(for: a) : [] }  // "Open page"
                guard let p = a.panel.flatMap(Hub.panelID), let n = a.number else { return [] }
                let before: [Data]
                if !pressed { before = [] }
                else if a.panel == "mf", n < 12 {  // select its Mf menu every time: page [1] = Menu B, else Menu A
                    before = ResolveNav.press(a.page == [1] ? ResolveNav.mfMenuB : ResolveNav.mfMenuA, on: "mf")
                } else { before = pageSwitch(for: a) }
                return before + [Hub.frame(pressed ? Hub.buttonDown : Hub.buttonUp, [.u32(p), .u32(UInt32(n))])]
            }
            if a.type == .resetBall || a.type == .resetRing, pressed, let b = a.ball {
                let targets: [Control] = a.type == .resetBall ? [.ballX(b), .ballY(b)] : [.ring(b)]
                return targets.compactMap { lookup($0)?.tangentID }.map { Hub.frame(Hub.parameterReset, [.u32($0)]) }
            }
            guard let id = a.tangentID else { return [] }
            if a.type == .parameter, pressed, let n = a.nudge {
                let range = controls?.parameters[id].map { $0.max - $0.min } ?? 1
                return [Hub.frame(Hub.parameterChange, [.u32(id), .f32(Float(range * n / 100))])]
            }
            switch a.type {
            case .action: return [Hub.frame(pressed ? Hub.actionOn : Hub.actionOff, [.u32(id)])]
            case .reset where pressed: return [Hub.frame(Hub.parameterReset, [.u32(id)])]
            case .mode where pressed: return [Hub.frame(Hub.modeChange, [.u32(id)])]
            case .menu where pressed: return [Hub.frame(Hub.menuChange, [.u32(id), .i32(1)])]
            default: return []
            }
        case .move(let c, let amount):
            let u = units(c, amount)
            let sign: Double = a.invert == true ? -1 : 1
            var fine = fineHeld > 0 ? profile.fineSpeed ?? Self.fineFactor : 1
            switch c {  // a Speed button on this wheel, or on all wheels
            case .ballX(let w), .ballY(let w), .ring(let w): fine *= (wheelSpeed[w] ?? 1) * (wheelSpeed[-1] ?? 1)
            default: break
            }
            if a.type == .keys {
                let counts: Double, perKey: Double
                switch c {
                case .knob: counts = u; perKey = Self.knobCountsPerKey / (profile.knobSpeed ?? 1)
                case .ring: counts = u; perKey = Self.ringCountsPerKey / (profile.ringSpeed ?? 1)
                default: return []  // balls never send keys
                }
                let total = (keyRemainder[c.key] ?? 0) + counts / perKey * (a.sensitivity ?? 1) * Self.boost(counts, a.acceleration) * sign * fine
                let whole = total.rounded(.towardZero)
                keyRemainder[c.key] = total - whole
                guard whole != 0, let keys = a.keys, let s = whole > 0 ? keys.first : keys.dropFirst().first, s.code != Shortcut.none else { return [] }
                for _ in 0..<min(20, Int(abs(whole))) {  // a wild spin shouldn't fire hundreds of keys
                    keyPresses += [KeyPress(shortcut: s, down: true), KeyPress(shortcut: s, down: false)]
                }
                return []
            }
            if a.type == .element {
                // Element encoders take whole counts. Balls: Micro counts match the Ripple's. Rings: the Micro
                // gives ~300 counts a turn, the Ripple several times more, so x8. Knobs: 4096 a turn, so / 4.
                // shortcut: ring x8 and knob / 4 are first guesses from one Ripple recording; tune in Resolve.
                guard let p = a.panel.flatMap(Hub.panelID), let n = a.number else { return [] }
                let speed: Double
                switch c {
                case .ballX: speed = profile.ballXSpeed ?? 1
                case .ballY: speed = profile.ballYSpeed ?? 1
                case .ring: speed = Self.elementRingCounts * (profile.ringSpeed ?? 1)
                case .knob: speed = (profile.knobSpeed ?? 1) / Self.elementKnobCounts
                case .button: return []
                }
                let key = "\(p)/\(n)"
                let total = (elementRemainder[key] ?? 0)
                    + u * speed * (a.sensitivity ?? 1) * Self.boost(u, a.acceleration) * sign * fine
                let whole = total.rounded(.towardZero)
                elementRemainder[key] = total - whole
                return whole == 0 ? [] : pageSwitch(for: a) + [Hub.frame(Hub.encoderChange, [.u32(p), .u32(UInt32(n)), .f32(Float(whole))])]
            }
            guard let id = a.tangentID else { return [] }
            switch a.type {
            case .parameter:
                let step = controls?.parameters[id]?.step ?? 0.001
                let base: Double
                let units: Double
                switch c {
                case .ballX, .ballY:
                    let range = controls?.parameters[id].map { $0.max - $0.min } ?? 1
                    let axis = { if case .ballX = c { return profile.ballXSpeed ?? 1 } else { return profile.ballYSpeed ?? 1 } }()
                    let inc = u * range * Self.ballRangeUnit * axis * (a.sensitivity ?? 1)
                        * Self.boost(u, a.acceleration) * sign * fine
                    return [Hub.frame(Hub.parameterChange, [.u32(id), .f32(Float(inc))])]
                case .ring: base = Self.ringBase * (profile.ringSpeed ?? 1); units = u
                case .knob: base = Self.knobBase * (profile.knobSpeed ?? 1); units = u
                case .button: return []
                }
                let inc = units * step * base * (a.sensitivity ?? 1) * Self.boost(units, a.acceleration) * sign * fine
                return inc == 0 ? [] : [Hub.frame(Hub.parameterChange, [.u32(id), .f32(Float(inc))])]
            case .menu:
                // shortcut: one menu step per knob step, no accumulation of fractions yet
                let steps = Int32(u * sign)
                return steps == 0 ? [] : [Hub.frame(Hub.menuChange, [.u32(id), .i32(steps)])]
            default: return []
            }
        }
    }
}

extension AppControls {
    /// Ready-made sets for all three balls and rings, offered when the app has those wheels.
    static let comboNames: [(title: String, wheels: [String])] = [
        ("CDL: Lift / Gamma / Gain", ["Lift", "Gamma", "Gain"]),
        ("CDL: Offset / Power / Slope", ["CDL Offset", "CDL Power", "CDL Slope"]),
    ]

    var combos: [(title: String, wheels: [Binding])] {
        Self.comboNames.compactMap { title, names in
            let found = names.compactMap { n in bindings.first { $0.name == n } }
            return found.count == names.count ? (title, found) : nil
        }
    }

    /// Wheels a ball can take: bindings with at least an X and a Y.
    var wheels: [Binding] { bindings.filter { $0.members.count >= 2 } }
}
