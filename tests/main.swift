import Foundation

// Run by build.sh before every build. Uses bytes captured from the real panel and from Livegrade.
var failures = 0
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if !ok { failures += 1; print("FAIL line \(line): \(what)") }
}
func hex(_ s: String) -> [UInt8] {
    var out: [UInt8] = []; var i = s.startIndex
    while i < s.endIndex { let j = s.index(i, offsetBy: 2); out.append(UInt8(s[i..<j], radix: 16)!); i = j }
    return out
}
func cmdAndFields(_ d: Data) -> (UInt32, [UInt32]) {
    let b = [UInt8](d)
    let words = stride(from: 4, to: b.count, by: 4).map { UInt32(b[$0]) << 24 | UInt32(b[$0+1]) << 16 | UInt32(b[$0+2]) << 8 | UInt32(b[$0+3]) }
    return (words[0], Array(words.dropFirst()))
}

// Panel reports
var buttons: UInt64 = 0
check(PanelReport.decode(hex("020010000000000000"), buttons: &buttons) == [.button(12, pressed: true)], "button press")
check(PanelReport.decode(hex("020000000000000000"), buttons: &buttons) == [.button(12, pressed: false)], "button release")
let ball = hex("0500c0ffff" + String(repeating: "00", count: 32))      // captured: left ball raw X -16384
check(PanelReport.decode(ball, buttons: &buttons) == [.move(.ballX(0), 4)], "ball X, inverted")
let ring = hex("05" + String(repeating: "00", count: 8) + "00100000" + String(repeating: "00", count: 24))
check(PanelReport.decode(ring, buttons: &buttons) == [.move(.ring(0), 1)], "ring not inverted")
let knob = hex("0620c2ffff" + String(repeating: "00", count: 60))      // captured: knob 0 raw -15840
check(PanelReport.decode(knob, buttons: &buttons) == [.move(.knob(0), -15840)], "knob raw")

// Control keys
for c in [Control.button(3), .knob(11), .ballX(2), .ballY(0), .ring(1)] { check(Control(key: c.key) == c, "key \(c.key)") }

// Hub framing
let hello = Hub.hello()
check(Array(hello.prefix(8)) == [0, 0, 0, 0x2C, 0, 0, 0, 1], "InitiateComms length + command")
var reader = HubReader()
let appDef = Data(hex("00000039") + hex("00000081000000094c6976656772616465") + hex("00000020") + Array("/Applications/Livegrade.app/defs".utf8) + hex("00000000"))
let mode = Data(hex("000000080000008500010001"))
// split in odd places to check buffering
let msgs = reader.feed(appDef.prefix(10)) + reader.feed(appDef.dropFirst(10) + mode.prefix(3)) + reader.feed(mode.dropFirst(3))
check(msgs == [.definition(name: "Livegrade", controlsPath: "/Applications/Livegrade.app/defs"), .mode(0x00010001)], "reader: \(msgs)")
check(reader.feed(Data(hex("00000004000000a5"))) == [.panelStatesRequest], "0xA5")

// controls.xml
let xml = """
<TangentWave><Modes><Mode id="0x00010001"><Name>CDL</Name></Mode></Modes><Controls><Group name="CDL">
<Parameter id="0x00033001"><Name>Offset Level</Name><Name9>Offs L</Name9><MinValue>-0.5</MinValue><MaxValue>0.5</MaxValue><StepSize>0.0001</StepSize></Parameter>
<Action id="0x200c0500"><Name>Stop</Name></Action></Group></Controls></TangentWave>
"""
let controls = AppControls.parse(Data(xml.utf8))
check(controls.parameters[0x00033001]?.step == 0.0001 && controls.parameters[0x00033001]?.name == "Offset Level", "parameter")
check(controls.actions[0x200c0500] == "Stop" && controls.modes[0x00010001] == "CDL", "action + mode")

// Mapper
let profile = Profile(app: "Livegrade", layouts: ["default": Layout(controls: [
    "ring 0": Assignment(type: .parameter, id: "0x00033001"),
    "knob 0": Assignment(type: .parameter, id: "0x00033001", sensitivity: 2, invert: true),
    "button 51": Assignment(type: .action, id: "0x200c0500"),
    "button 24": Assignment(type: .shift), "button 25": Assignment(type: .fine),
], shift: ["ring 0": Assignment(type: .reset, id: "0x00033001")])])
var m = Mapper()
var out = m.handle(.move(.ring(0), 3), profile: profile, mode: nil, controls: controls)
var (cmd, f) = cmdAndFields(out[0])
check(cmd == Hub.parameterChange && f[0] == 0x00033001 && abs(Float(bitPattern: f[1]) - Float(3 * 0.0001 * Mapper.ringBase)) < 1e-7, "ring -> ParameterChange")
out = m.handle(.move(.knob(0), 360 * 4), profile: profile, mode: nil, controls: controls)
(cmd, f) = cmdAndFields(out[0])
check(abs(Float(bitPattern: f[1]) - Float(-4 * 0.0001 * Mapper.knobBase * 2)) < 1e-7, "knob sensitivity + invert")
_ = m.handle(.button(25, pressed: true), profile: profile, mode: nil, controls: controls)
out = m.handle(.move(.ring(0), 4), profile: profile, mode: nil, controls: controls)
(cmd, f) = cmdAndFields(out[0])
check(abs(Float(bitPattern: f[1]) - Float(4 * 0.0001 * Mapper.ringBase * Mapper.fineFactor)) < 1e-7, "fine")
_ = m.handle(.button(25, pressed: false), profile: profile, mode: nil, controls: controls)
check(cmdAndFields(m.handle(.button(51, pressed: true), profile: profile, mode: nil, controls: controls)[0]).0 == Hub.actionOn, "action on")
check(cmdAndFields(m.handle(.button(51, pressed: false), profile: profile, mode: nil, controls: controls)[0]).0 == Hub.actionOff, "action off")
check(m.handle(.button(24, pressed: true), profile: profile, mode: nil, controls: controls).isEmpty, "shift sends nothing")
check(m.handle(.move(.ring(0), 1), profile: profile, mode: nil, controls: controls).isEmpty, "shifted ring: reset only on buttons")
_ = m.handle(.button(24, pressed: false), profile: profile, mode: nil, controls: controls)
check(!m.handle(.move(.ring(0), 1), profile: profile, mode: nil, controls: controls).isEmpty, "unshifted again")

let ballProfileUnit = Profile(app: "x", layouts: ["default": Layout(controls: ["ball 0 x": Assignment(type: .parameter, id: "0x00033001")])])
// Balls use Tangent Hub's fixed unit, not the step size
var bmMapper = Mapper()
let bm = bmMapper.handle(.move(.ballX(0), 2), profile: ballProfileUnit, mode: nil, controls: controls)
check(abs(Float(bitPattern: cmdAndFields(bm[0]).1[1]) - Float(2 * 1.0 * Mapper.ballRangeUnit)) < 1e-7, "ball unit: range x count")

// Separate left/right and up/down speeds
var sp = Profile(app: "x", layouts: ["default": Layout(controls: [
    "ball 0 x": Assignment(type: .parameter, id: "0x00033001"), "ball 0 y": Assignment(type: .parameter, id: "0x00033001")])])
sp.ballYSpeed = 0.25
var spm = Mapper()
let fx = Float(bitPattern: cmdAndFields(spm.handle(.move(.ballX(0), 4), profile: sp, mode: nil, controls: controls)[0]).1[1])
let fy = Float(bitPattern: cmdAndFields(spm.handle(.move(.ballY(0), 4), profile: sp, mode: nil, controls: controls)[0]).1[1])
check(abs(fy - fx * 0.25) < 1e-7, "ball Y speed")
let round = try! JSONDecoder().decode(Profile.self, from: JSONEncoder().encode(sp))
check(round.ballYSpeed == 0.25 && round.ballXSpeed == nil, "speeds saved")

// Ring guard: ball movement right after its ring moves is ignored
var g = Mapper()
let ballProfile = Profile(app: "x", layouts: ["default": Layout(controls: [
    "ball 0 x": Assignment(type: .parameter, id: "0x00033002"), "ring 0": Assignment(type: .parameter, id: "0x00033001"),
    "button 33": Assignment(type: .resetBall, ball: 0), "button 34": Assignment(type: .resetRing, ball: 0)])])
let t0 = Date()
_ = g.handle(.move(.ring(0), 1), profile: ballProfile, mode: nil, controls: nil, now: t0)
check(g.handle(.move(.ballX(0), 5), profile: ballProfile, mode: nil, controls: nil, now: t0.addingTimeInterval(0.1)).isEmpty, "ball muted after ring")
check(!g.handle(.move(.ballX(0), 5), profile: ballProfile, mode: nil, controls: nil, now: t0.addingTimeInterval(0.5)).isEmpty, "ball back after guard")
let resets = g.handle(.button(33, pressed: true), profile: ballProfile, mode: nil, controls: nil).map { cmdAndFields($0) }
check(resets.count == 1 && resets[0].0 == Hub.parameterReset && resets[0].1[0] == 0x00033002, "reset ball: X and Y only")
let ringResets = g.handle(.button(34, pressed: true), profile: ballProfile, mode: nil, controls: nil).map { cmdAndFields($0) }
check(ringResets.count == 1 && ringResets[0].1[0] == 0x00033001, "reset ring")
check(reader.feed(Data(hex("0000001000000082000330013e80000000000000"))) == [.value(0x00033001, 0.25)], "parameter value")

// Bindings and menus in controls.xml
let xml2 = """
<TangentWave><Controls><Group name="x"><Menu id="0x00050001"><Name>LUT</Name></Menu>
<Binding name="CDL Offset"><Member id="0x00033002"/><Member id="0x00033003"/><Member id="0x00033001"/></Binding></Group></Controls></TangentWave>
"""
let c2 = AppControls.parse(Data(xml2.utf8))
check(c2.bindings == [.init(name: "CDL Offset", members: [0x00033002, 0x00033003, 0x00033001])], "binding")
check(c2.menus[0x00050001] == "LUT", "menu")

// Editing layouts: a new mode layout copies the default, shift layer is separate
var ed = Profile(app: "x", layouts: ["default": Layout(controls: ["knob 0": Assignment(type: .parameter, id: "0x1")])])
ed.assign(Assignment(type: .action, id: "0x2"), to: "button 3", layout: "0x00010001", shift: false)
check(ed.layouts["0x00010001"]?.controls["knob 0"]?.id == "0x1" && ed.layouts["0x00010001"]?.controls["button 3"]?.id == "0x2", "mode layout copies default")
check(ed.layouts["default"]?.controls["button 3"] == nil, "default untouched")
ed.assign(Assignment(type: .reset, id: "0x1"), to: "button 0", layout: "default", shift: true)
check(ed.assignment("button 0", layout: "default", shift: true)?.type == .reset && ed.assignment("button 0", layout: "default", shift: false) == nil, "shift layer")
ed.assign(nil, to: "button 0", layout: "default", shift: true)
check(ed.layouts["default"]?.shift == nil, "empty shift layer removed")

// Element panel controls (Resolve): raw encoder counts and button presses on the announced panel IDs
var em = Mapper()
let ep = Profile(app: "DaVinci Resolve", layouts: ["default": Layout(controls: [
    "ring 1": Assignment(type: .element, panel: "tk", number: 5), "button 33": Assignment(type: .element, panel: "tk", number: 6)])])
let enc = cmdAndFields(em.handle(.move(.ring(1), 3), profile: ep, mode: nil, controls: nil)[0])
check(enc.0 == Hub.encoderChange && enc.1[0] == 0x000C0001 && enc.1[1] == 5 && Float(bitPattern: enc.1[2]) == 24, "element encoder (ring x8)")
// knob: whole counts only, fractions carried over (360 raw = 1 Micro count = 0.25 Element count)
let kp = Profile(app: "DaVinci Resolve", layouts: ["default": Layout(controls: ["knob 0": Assignment(type: .element, panel: "kb", number: 0)])])
var km = Mapper()
check(km.handle(.move(.knob(0), 360 * 3), profile: kp, mode: nil, controls: nil).isEmpty, "knob fraction held back")
let k1 = km.handle(.move(.knob(0), 360), profile: kp, mode: nil, controls: nil)
check(k1.count == 1 && Float(bitPattern: cmdAndFields(k1[0]).1[2]) == 1, "knob fractions add up to a whole count")
let down = cmdAndFields(em.handle(.button(33, pressed: true), profile: ep, mode: nil, controls: nil)[0])
check(down.0 == Hub.buttonDown && down.1 == [0x000C0001, 6], "element button down")
check(cmdAndFields(em.handle(.button(33, pressed: false), profile: ep, mode: nil, controls: nil)[0]).0 == Hub.buttonUp, "element button up")
check(Hub.panels.map(\.id) == [0x000C0001, 0x000D0001, 0x000E0001, 0x000F0001], "panel IDs like the real Hub")

// Colour wheels and combos
let xml3 = """
<TangentWave><Controls><Group name="x">
<Parameter id="0x20033002"><Name>Lift Hue</Name></Parameter>
<Binding name="Lift"><Member id="0x20033002"/><Member id="0x20033003"/><Member id="0x20033001"/></Binding>
<Binding name="Gamma"><Member id="0x20033012"/><Member id="0x20033013"/><Member id="0x20033011"/></Binding>
<Binding name="Gain"><Member id="0x20033022"/><Member id="0x20033023"/><Member id="0x20033021"/></Binding>
<Binding name="CDL Offset"><Member id="0x00033002"/><Member id="0x00033003"/><Member id="0x00033001"/></Binding>
</Group></Controls></TangentWave>
"""
let c3 = AppControls.parse(Data(xml3.utf8))
check(c3.combos.map(\.title) == ["CDL: Lift / Gamma / Gain"], "only complete combos offered: \(c3.combos.map(\.title))")
var wp = Profile(app: "x", layouts: ["default": Layout(controls: ["ball 0 x": Assignment(type: .parameter, id: "0x1", sensitivity: 2)])])
wp.assignWheel(c3.bindings[0], ball: 0, withRing: false, layout: "default", shift: false, names: c3.parameters)
check(wp.assignment("ball 0 x", layout: "default", shift: false)?.id == "0x20033002"
      && wp.assignment("ball 0 x", layout: "default", shift: false)?.sensitivity == 2
      && wp.assignment("ball 0 x", layout: "default", shift: false)?.name == "Lift Hue", "wheel X keeps sensitivity")
check(wp.assignment("ball 0 y", layout: "default", shift: false)?.id == "0x20033003", "wheel Y")
check(wp.assignment("ring 0", layout: "default", shift: false) == nil, "ring untouched without withRing")
for (b, w) in c3.combos[0].wheels.enumerated() { wp.assignWheel(w, ball: b, withRing: true, layout: "default", shift: false, names: c3.parameters) }
check(wp.assignment("ring 2", layout: "default", shift: false)?.id == "0x20033021", "combo sets rings")

// Resolve packs several display lines into one frame (bytes from the Ripple recording)
var dr = HubReader()
let line0 = "000000a1000c0001000000000000000000000000000000" + "20" + String(repeating: "20", count: 32)
let line2 = "000000a1000c000100000000000000020000000000000005" + "4461566e63"
let lines = dr.feed(Data(hex(String(format: "%08x", (line0.count + line2.count) / 2) + line0 + line2)))
check(lines == [.displayWrite(panel: 0x000C0001, display: 0, line: 0, text: String(repeating: " ", count: 32)),
                .displayWrite(panel: 0x000C0001, display: 0, line: 2, text: "DaVnc")], "several commands per frame: \(lines)")

// Acceleration: steady by default, faster moves count for more
check(Mapper.boost(9, nil) == 1 && Mapper.boost(9, 0.5) == 3 && Mapper.boost(0.2, 1) == 1 && Mapper.boost(1, 2) == 1 && Mapper.boost(5, 2) == 25, "acceleration curve")
var am = Mapper()
var ap = Profile(app: "DaVinci Resolve", layouts: ["default": Layout(controls: ["ring 2": Assignment(type: .element, panel: "mf", number: 2)])])
ap.layouts["default"]?.controls["ring 2"]?.acceleration = 1
let fast = Float(bitPattern: cmdAndFields(am.handle(.move(.ring(2), 4), profile: ap, mode: nil, controls: nil)[0]).1[2])
check(fast == 4 * 8 * 4, "accelerated element encoder")

// Resolve pages: labels split into columns, and switching to an action's page before sending it
for (line, want) in [("  Sizing    Primary      Log    ", ["Sizing", "Primary", "Log"]),
                     ("   Node    Primary Adj          ", ["Node", "Primary Adj", ""]),
                     ("Base Mem  Auto Color Switch TL  ", ["Base Mem", "Auto Color", "Switch TL"]),
                     ("Base Mem Reset        Cursor On ", ["Base Mem Reset", "", "Cursor On"]),
                     ("Saturation    Hue  Master Offset", ["Saturation", "Hue", "Master Offset"]),
                     ("En/Dis All En/Dis Node Del Node ", ["En/Dis All", "En/Dis Node", "Del Node"]),
                     (" Add Ser.   Add Par.   Add Lay. ", ["Add Ser.", "Add Par.", "Add Lay."]),
                     ("  \u{FFFD}\u{FFFD}\u{FFFD}     Lum Lift            ", ["", "Lum Lift", ""])] {
    check(ResolveNav.columns(line) == want, "columns of '\(line)': \(ResolveNav.columns(line))")
}
var pm = Mapper()
let pp = Profile(app: "DaVinci Resolve", layouts: ["default": Layout(controls: [
    "knob 9": Assignment(type: .element, panel: "kb", number: 6, page: [0, 1]), "button 26": Assignment(type: .element, panel: "bt", number: 0)])])
let first = pm.handle(.move(.knob(9), 360 * 8), profile: pp, mode: nil, controls: nil).map { cmdAndFields($0) }
check(first.map(\.0) == [Hub.buttonDown, Hub.buttonUp, Hub.buttonDown, Hub.buttonUp, Hub.encoderChange]
      && first[0].1[1] == 12 && first[2].1[1] == 1, "switch to page [0, 1], then the knob: \(first.map { $0.1 })")
check(pm.handle(.move(.knob(9), 360 * 8), profile: pp, mode: nil, controls: nil).count == 1, "already on the page: knob only")
_ = pm.handle(.button(26, pressed: true), profile: pp, mode: nil, controls: nil)  // a plain Bt press: page unknown again
check(pm.handle(.move(.knob(9), 360 * 8), profile: pp, mode: nil, controls: nil).count == 5, "page switched again after a Bt press")

// "Open page" = just the page switch
var om = Mapper()
let op = Profile(app: "DaVinci Resolve", layouts: ["default": Layout(controls: ["button 27": Assignment(type: .element, panel: "bt", page: [1, 2])])])
let opened = om.handle(.button(27, pressed: true), profile: op, mode: nil, controls: nil).map { cmdAndFields($0).1[1] }
check(opened == [12, 12, 13, 13, 2, 2], "open page [1, 2]: home, next main page, page button: \(opened)")
check(om.handle(.button(27, pressed: false), profile: op, mode: nil, controls: nil).isEmpty, "open page release sends nothing")

// Mf keys 0-11 select their Mf menu first: Menu B (page [1]) = Mf 18, Menu A = Mf 12; transport keys don't
var mfm = Mapper()
let mfp = Profile(app: "DaVinci Resolve", layouts: ["default": Layout(controls: [
    "button 43": Assignment(type: .element, panel: "mf", number: 9, page: [1]), "button 45": Assignment(type: .element, panel: "mf", number: 0),
    "button 50": Assignment(type: .element, panel: "mf", number: 15)])])
let mfPress = { (b: Int) in mfm.handle(.button(b, pressed: true), profile: mfp, mode: nil, controls: nil).map { cmdAndFields($0) } }
check(mfPress(43).map { $0.1[1] } == [18, 18, 9] && mfPress(43)[0].1[0] == Hub.panelID("mf"), "Menu B, then Prev Node")
check(mfPress(45).map { $0.1[1] } == [12, 12, 0], "Menu A, then Prev Frame")
check(mfPress(50).map { $0.1[1] } == [15], "Play Forward: no menu")
check(mfm.handle(.button(43, pressed: false), profile: mfp, mode: nil, controls: nil).count == 1, "release: just the key")

// Keyboard shortcuts
let cmdS = Shortcut(code: 1, mods: 1 << 20, label: "⌘S"), right = Shortcut(code: 124, mods: 0, label: "→"), left = Shortcut(code: 123, mods: 0, label: "←")
var keyProfile = Profile(app: "Finder", layouts: ["default": Layout(controls: [
    "button 30": Assignment(type: .keys, keys: [cmdS]), "button 24": Assignment(type: .shift),
    "knob 3": Assignment(type: .keys, keys: [right, left]), "ring 1": Assignment(type: .keys, keys: [right, left]),
    "ball 0 x": Assignment(type: .keys, keys: [right, left]),
], shift: ["button 30": Assignment(type: .keys, keys: [right])])], bundleID: "com.apple.finder")
var keyMapper = Mapper()
_ = keyMapper.handle(.button(30, pressed: true), profile: keyProfile, mode: nil, controls: nil)
_ = keyMapper.handle(.button(24, pressed: true), profile: keyProfile, mode: nil, controls: nil)   // Shift while ⌘S is held
_ = keyMapper.handle(.button(30, pressed: false), profile: keyProfile, mode: nil, controls: nil)
check(keyMapper.keyPresses == [KeyPress(shortcut: cmdS, down: true), KeyPress(shortcut: cmdS, down: false)], "button key follows press, released as pressed")
keyMapper.keyPresses = []
_ = keyMapper.handle(.button(24, pressed: false), profile: keyProfile, mode: nil, controls: nil)
_ = keyMapper.handle(.move(.knob(3), 360 * 100), profile: keyProfile, mode: nil, controls: nil)
check(keyMapper.keyPresses.isEmpty, "knob: under one key's worth sends nothing")
_ = keyMapper.handle(.move(.knob(3), 360 * 30), profile: keyProfile, mode: nil, controls: nil)
check(keyMapper.keyPresses == [KeyPress(shortcut: right, down: true), KeyPress(shortcut: right, down: false)], "knob: remainder adds up to one key")
keyMapper.keyPresses = []
_ = keyMapper.handle(.move(.ring(1), -25), profile: keyProfile, mode: nil, controls: nil)
check(keyMapper.keyPresses.count == 4 && keyMapper.keyPresses[0].shortcut == left, "ring backwards: two left keys")
keyMapper.keyPresses = []
_ = keyMapper.handle(.move(.ballX(0), 500), profile: keyProfile, mode: nil, controls: nil)
check(keyMapper.keyPresses.isEmpty, "balls never send keys")
_ = keyMapper.handle(.button(30, pressed: true), profile: keyProfile, mode: nil, controls: nil)
keyMapper.releaseKeys()
check(keyMapper.keyPresses.last == KeyPress(shortcut: cmdS, down: false), "releaseKeys lets go of held keys")
check(keyProfile.keyboardOnly && !profile.keyboardOnly, "keyboard-only presets")

// A button pressed in the Shift layer is released there, even after Shift was let go first
let actionProfile = Profile(app: "Livegrade", layouts: ["default": Layout(controls: [
    "button 24": Assignment(type: .shift), "button 30": Assignment(type: .action, id: "0x00000001"),
], shift: ["button 30": Assignment(type: .action, id: "0x00000002")])])
var actionMapper = Mapper()
_ = actionMapper.handle(.button(24, pressed: true), profile: actionProfile, mode: nil, controls: nil)
let on = actionMapper.handle(.button(30, pressed: true), profile: actionProfile, mode: nil, controls: nil).map(cmdAndFields)
_ = actionMapper.handle(.button(24, pressed: false), profile: actionProfile, mode: nil, controls: nil)
let off = actionMapper.handle(.button(30, pressed: false), profile: actionProfile, mode: nil, controls: nil).map(cmdAndFields)
check(on.first?.1 == [2] && off.first?.0 == Hub.actionOff && off.first?.1 == [2], "shifted action released as pressed: \(on) \(off)")

// LEDs and Shift / Fine toggle
let ledProfile = Profile(app: "Livegrade", layouts: ["default": Layout(controls: [
    "button 24": Assignment(type: .shift), "button 25": Assignment(type: .fine, toggle: true),
    "button 20": Assignment(type: .mode, id: "0x00010001"), "button 30": Assignment(type: .action, id: "0x200c0500"),
])])
var ledMapper = Mapper()
func bit(_ b: Int) -> UInt64 { 1 << UInt64(PanelReport.ledBit[b]!) }
check(ledMapper.leds(profile: ledProfile, mode: 0x00010001) == bit(20), "mode button lit for the current mode")
check(ledMapper.leds(profile: ledProfile, mode: 0x00010002) == 0, "other mode: off")
_ = ledMapper.handle(.button(24, pressed: true), profile: ledProfile, mode: nil, controls: nil)
check(ledMapper.leds(profile: ledProfile, mode: nil) == bit(24) && ledMapper.shiftHeld == 1, "held shift lit")
_ = ledMapper.handle(.button(24, pressed: false), profile: ledProfile, mode: nil, controls: nil)
_ = ledMapper.handle(.button(25, pressed: true), profile: ledProfile, mode: nil, controls: nil)
_ = ledMapper.handle(.button(25, pressed: false), profile: ledProfile, mode: nil, controls: nil)
check(ledMapper.leds(profile: ledProfile, mode: nil) == bit(25) && ledMapper.fineHeld == 1, "toggled fine stays on and lit")
_ = ledMapper.handle(.button(25, pressed: true), profile: ledProfile, mode: nil, controls: nil)
_ = ledMapper.handle(.button(25, pressed: false), profile: ledProfile, mode: nil, controls: nil)
check(ledMapper.fineHeld == 0 && ledMapper.leds(profile: ledProfile, mode: nil) == 0, "second press turns fine off")
_ = ledMapper.handle(.button(30, pressed: true), profile: ledProfile, mode: nil, controls: nil)
check(ledMapper.leds(profile: ledProfile, mode: nil) == bit(30), "LED button lit while pressed")

// Menu command: a press queues the menu path for the app; release does nothing
var mm = Mapper()
let mp = Profile(app: "Livegrade", layouts: ["default": Layout(controls: ["button 22": Assignment(type: .menuItem, menuPath: ["View", "Show Scopes"])])])
check(mm.handle(.button(22, pressed: true), profile: mp, mode: nil, controls: nil).isEmpty && mm.menuPresses == [["View", "Show Scopes"]], "menu command queued")
mm.menuPresses = []
_ = mm.handle(.button(22, pressed: false), profile: mp, mode: nil, controls: nil)
check(mm.menuPresses.isEmpty, "menu command: nothing on release")

// Stream Deck action: a press queues it (id and name) for StreamDeckMCP; release does nothing
var sdm = Mapper()
let sda = Assignment(type: .streamDeck, id: "4253f3ab-6e9d-423a-9fa8-2cee9d2d9c29", name: "Website")
let sdp = Profile(app: "Livegrade", layouts: ["default": Layout(controls: ["button 22": sda])])
check(sdm.handle(.button(22, pressed: true), profile: sdp, mode: nil, controls: nil).isEmpty && sdm.streamDeckPresses == [sda], "Stream Deck action queued")
sdm.streamDeckPresses = []
_ = sdm.handle(.button(22, pressed: false), profile: sdp, mode: nil, controls: nil)
check(sdm.streamDeckPresses.isEmpty, "Stream Deck action: nothing on release")

// Fine speed per preset
var fineProfile = ledProfile
fineProfile.fineSpeed = 0.1
fineProfile.layouts["default"]?.controls["ring 0"] = Assignment(type: .parameter, id: "0x00033001")
var fineMapper = Mapper()
_ = fineMapper.handle(.button(25, pressed: true), profile: fineProfile, mode: nil, controls: controls)  // toggle on
let fineMsg = fineMapper.handle(.move(.ring(0), 10), profile: fineProfile, mode: nil, controls: controls)
check(abs(Float(bitPattern: cmdAndFields(fineMsg[0]).1[1]) - Float(10 * 0.0001 * Mapper.ringBase * 0.1)) < 1e-7, "fine uses the preset's speed")

// run(): one assignment without a layout (Stream Deck); nudge
var runMapper = Mapper(), handleMapper = Mapper()
let ringA = Assignment(type: .parameter, id: "0x00033001")
let ringProfile = Profile(app: "Livegrade", layouts: ["default": Layout(controls: ["ring 0": ringA])])
check(runMapper.run(ringA, event: .move(.ring(0), 3), profile: ringProfile, controls: controls)
      == handleMapper.handle(.move(.ring(0), 3), profile: ringProfile, mode: nil, controls: controls), "run = handle")
let range = controls.parameters[0x00033001].map { $0.max - $0.min } ?? 1
let up = runMapper.run(Assignment(type: .parameter, id: "0x00033001", nudge: 2), event: .button(0, pressed: true), profile: ringProfile, controls: controls)
check(up.count == 1 && abs(Float(bitPattern: cmdAndFields(up[0]).1[1]) - Float(range * 0.02)) < 1e-6, "nudge +2% of range")
let nudgeDown = runMapper.run(Assignment(type: .parameter, id: "0x00033001", nudge: -1), event: .button(0, pressed: true), profile: ringProfile, controls: controls)
check(Float(bitPattern: cmdAndFields(nudgeDown[0]).1[1]) < 0, "negative nudge goes down")
check(runMapper.run(Assignment(type: .parameter, id: "0x00033001", nudge: 2), event: .button(0, pressed: false), profile: ringProfile, controls: controls).isEmpty, "nudge only on press")

// Speed button: toggles a wheel's ball and ring speed, lights its LED, leaves other wheels alone
let speedProfile = Profile(app: "Livegrade", layouts: ["default": Layout(controls: [
    "ring 0": ringA, "ring 1": ringA,
    "button 24": Assignment(type: .speed, ball: 0, toggle: true, speed: 3)])])
var speedMapper = Mapper()
func ringInc(_ r: Int) -> Float { Float(bitPattern: cmdAndFields(speedMapper.handle(.move(.ring(r), 10), profile: speedProfile, mode: nil, controls: controls)[0]).1[1]) }
let plain = ringInc(0)
_ = speedMapper.handle(.button(24, pressed: true), profile: speedProfile, mode: nil, controls: controls)
_ = speedMapper.handle(.button(24, pressed: false), profile: speedProfile, mode: nil, controls: controls)
check(abs(ringInc(0) - plain * 3) < 1e-6, "speed x3 on its wheel")
check(abs(ringInc(1) - plain) < 1e-6, "other wheel unchanged")
check(speedMapper.leds(profile: speedProfile, mode: nil) == 1 << 4, "speed LED on")
_ = speedMapper.handle(.button(24, pressed: true), profile: speedProfile, mode: nil, controls: controls)
check(abs(ringInc(0) - plain) < 1e-6, "second press: back to normal")

// Starter profile parses and names real controls
for starter in ["Livegrade", "Silverstack"] {
let starterURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)  // build.sh runs from the project root
    .appendingPathComponent("Resources/Profiles/\(starter).json")
if let d = try? Data(contentsOf: starterURL), let p = try? JSONDecoder().decode(Profile.self, from: d) {
    let keys = p.layouts["default"]?.controls.keys ?? [:].keys
    check(keys.allSatisfy { Control(key: $0) != nil }, "starter keys valid")
    check(p.layouts["default"]?.controls.values.allSatisfy { $0.type == .shift || $0.type == .fine || $0.ball != nil || $0.tangentID != nil || $0.number != nil } == true, "starter IDs")
} else { check(false, "starter profile at \(starterURL.path)") }
}

// Element panels (captured 8 Dec 2026, see CLAUDE.md)
var eb: UInt32 = 0
check(ElementReport.decode(hex("010000" + String(repeating: "00", count: 12)), panel: .bt, buttons: &eb)
      == [ElementEvent(panel: .bt, kind: .button(0, pressed: true))], "Element button press")
check(ElementReport.decode(hex("000000" + String(repeating: "00", count: 12)), panel: .bt, buttons: &eb)
      == [ElementEvent(panel: .bt, kind: .button(0, pressed: false))], "Element button release")
check(ElementReport.decode(hex("000010" + String(repeating: "00", count: 12)), panel: .mf, buttons: &eb)
      == [ElementEvent(panel: .mf, kind: .button(20, pressed: true))], "Element button 20 (third byte)")
eb = 0
check(ElementReport.decode(hex("000000" + "eb" + "ea" + String(repeating: "00", count: 10)), panel: .mf, buttons: &eb)
      == [ElementEvent(panel: .mf, kind: .encoder(0, delta: -21)), ElementEvent(panel: .mf, kind: .encoder(1, delta: -22))], "Mf ball deltas signed")
check(ElementReport.decode(hex("000000" + String(repeating: "00", count: 11) + "25"), panel: .kb, buttons: &eb)
      == [ElementEvent(panel: .kb, kind: .encoder(11, delta: 37))], "Kb knob 11")
let tkLine = ElementReport.line(display: 0, line: 2, ElementReport.bytes(ElementReport.centred("DaVinci Resolve")))
check(tkLine.count == 37 && tkLine.prefix(4) == [1, 0, 2, 0], "display line header")
check(Array(tkLine.dropFirst(4)) == hex("202020202020202020446156696e6369205265736f6c7665202020202020202020"), "display line matches Tangent Hub's")
check(ElementReport.line(display: 1, line: 4, Array(repeating: 0x41, count: 40)).count == 37, "long lines cut to 33")
check(ElementPanel(hubID: 0x000F0001) == .bt && ElementPanel(hubID: 0x000C0002) == nil, "panel from Hub ID")
// Resolve's highlighted page title survives as bytes (captured "Menu A" in high-bit characters)
var title = Data([0, 0, 0, 0xA1, 0, 0x0D, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 4, 0xA0, 0xCD, 0xE5, 0xEE])
title.insert(contentsOf: [0, 0, 0, UInt8(title.count)], at: 0)
var tr = HubReader()
if case .displayWrite(_, _, _, let t)? = tr.feed(title).first { check(ElementReport.bytes(t) == [0xA0, 0xCD, 0xE5, 0xEE], "high-bit text kept") }
else { check(false, "display write parsed") }

// Element presets (phase 2): Element controls on the Micro's names, its own counts back when mapped to itself
check(ElementMap.event(ElementEvent(panel: .kb, kind: .button(3, pressed: true))) == .button(3, pressed: true), "Kb push = knob push")
check(ElementMap.event(ElementEvent(panel: .bt, kind: .button(12, pressed: true))) == .button(112, pressed: true), "Bt A")
check(ElementMap.event(ElementEvent(panel: .tk, kind: .encoder(5, delta: -3))) == .move(.ring(1), -3), "Tk middle ring")
check(ElementMap.event(ElementEvent(panel: .mf, kind: .encoder(1, delta: 2))) == .move(.ballY(3), 2), "Mf ball Y")
check(ElementMap.event(ElementEvent(panel: .mf, kind: .encoder(5, delta: 2))) == nil, "unused Mf encoder")
for (c, p, n) in [(Control.button(305), ElementPanel.mf, 5), (.button(207), .tk, 7), (.knob(11), .kb, 11),
                  (.ballX(2), .tk, 6), (.ring(3), .mf, 2), (.button(13), .kb, 13)] {
    check(ElementMap.source(c).map { $0.panel == p && $0.number == n } == true, "source of \(c)")
}
var eProf = Profile(app: "DaVinci Resolve", layouts: ["default": Layout()], panel: Profile.element)
check(eProf.storeKey == "DaVinci Resolve (Element)", "Element store key")
eProf.assign(Assignment(type: .element, panel: "kb", number: 4), to: "knob 1", layout: "default", shift: false)
eProf.assign(Assignment(type: .element, panel: "tk", number: 8), to: "ring 3", layout: "default", shift: false)
eProf.assign(Assignment(type: .shift, toggle: true), to: "button 112", layout: "default", shift: false)
eProf.assign(Assignment(type: .element, panel: "mf", number: 2, name: "Transport wheel"), to: "knob 1", layout: "default", shift: true)
var eMap = Mapper(); eMap.element = true
func encoderCount(_ d: [Data]) -> Float? {
    guard let f = d.last, f.count >= 20 else { return nil }
    return Float(bitPattern: UInt32(f[16]) << 24 | UInt32(f[17]) << 16 | UInt32(f[18]) << 8 | UInt32(f[19]))
}
check(encoderCount(eMap.handle(.move(.knob(1), 7), profile: eProf, mode: nil, controls: nil)) == 7, "Kb knob to Kb knob: same counts")
check(encoderCount(eMap.handle(.move(.ring(3), -16), profile: eProf, mode: nil, controls: nil)) == -16, "Mf ring to Tk ring: same counts")
check(!eMap.handles(.move(.knob(2), 3), profile: eProf, mode: nil) && eMap.handles(.move(.knob(1), 3), profile: eProf, mode: nil), "only remapped controls")
check(eMap.handles(.button(112, pressed: true), profile: eProf, mode: nil), "Shift key handled")
_ = eMap.handle(.button(112, pressed: true), profile: eProf, mode: nil, controls: nil)
check(eMap.shiftHeld == 1 && eMap.handles(.button(112, pressed: false), profile: eProf, mode: nil), "Element Shift on, release handled")
let shifted = eMap.handle(.move(.knob(1), 5), profile: eProf, mode: nil, controls: nil)
check(shifted.count == 1 && shifted[0][9] == 0x0D && shifted[0][15] == 2 && encoderCount(shifted) == 5, "Shift layer on the Element: Mf encoder")
check(!eMap.handles(.button(105, pressed: true), profile: eProf, mode: nil), "unmapped Bt button passes through")
// Display slots: a remapped name replaces its column only
let resolveLine = [UInt8(0x20)] + ElementReport.bytes("Saturation    Hue  Master Offset")
let relabelled = ElementMap.relabel(resolveLine, [1: "Transport wheel"])
check(String(decoding: relabelled, as: UTF8.self) == " Saturation Transport ster Offset", "relabel: \(String(decoding: relabelled, as: UTF8.self))")
check(ElementMap.short("Primary · Saturation") == "Saturation" && ElementMap.slot(.kb, row: 2, column: 1) == .knob(7), "slot names")

// Several panels of one kind: unit 2 numbered past unit 1, and back
check(ElementMap.event(ElementEvent(panel: .bt, kind: .button(4, pressed: true), unit: 2)) == .button(1104, pressed: true), "Bt 2 key")
check(ElementMap.event(ElementEvent(panel: .kb, kind: .encoder(3, delta: 1), unit: 2)) == .move(.knob(15), 1), "Kb 2 knob")
check(ElementMap.event(ElementEvent(panel: .mf, kind: .encoder(2, delta: 1), unit: 2)) == .move(.ring(7), 1), "Mf 2 ring")
check(ElementMap.source(.knob(15)).map { $0.panel == .kb && $0.unit == 2 && $0.number == 3 } == true, "Kb 2 knob source")
check(ElementMap.source(.ballY(5)).map { $0.panel == .tk && $0.unit == 2 && $0.number == 4 } == true, "Tk 2 middle ball Y source")
check(ElementMap.push(ofKnob: 15) == .button(1003) && ElementMap.push(ofKnob: 4) == .button(4), "knob pushes")
check(ElementMap.slot(.bt, unit: 2, row: 1, column: 0) == .button(1103), "Bt 2 display slot")

// Banks: a bank button moves its group; bank 2 falls back to bank 1 for what it leaves alone
var bankProf = Profile(app: "Bankless", layouts: ["default": Layout(controls: [
    "button 20": Assignment(type: .bank, step: 1, group: "knobs"),
    "knob 0": Assignment(type: .action, id: "0x00000001"),
    "knob 1": Assignment(type: .action, id: "0x00000002"),
])])
check(bankProf.addBank(layout: "default") == 2, "add bank")
bankProf.assign(Assignment(type: .action, id: "0x00000009"), to: "knob 0", layout: "default", shift: false, bank: 2)
let bankLayout = bankProf.layouts["default"]!
var bankMap = Mapper()
check(bankMap.assignment(.knob(0), layout: bankLayout)?.id == "0x00000001", "bank 1 at first")
_ = bankMap.handle(.button(20, pressed: true), profile: bankProf, mode: nil, controls: nil)
_ = bankMap.handle(.button(20, pressed: false), profile: bankProf, mode: nil, controls: nil)
check(bankMap.lastBank == 2 && bankMap.assignment(.knob(0), layout: bankLayout)?.id == "0x00000009", "knob in bank 2")
check(bankMap.assignment(.knob(1), layout: bankLayout)?.id == "0x00000002", "bank 2 falls back to bank 1")
check(bankMap.bank(of: .button(30), layout: bankLayout) == 1, "buttons stay on bank 1")
_ = bankMap.handle(.button(20, pressed: true), profile: bankProf, mode: nil, controls: nil)
check(bankMap.lastBank == 1, "next bank wraps round")
bankProf.removeBank(2, layout: "default")
check(bankProf.layouts["default"]!.bankCount == 1, "remove bank")
var eBank = Mapper(); eBank.element = true
check(eBank.bankGroup(.button(1004)) == "knobs" && eBank.bankPanel(.button(1004)) == "kb2" && eBank.bankGroup(.button(104)) == "buttons", "Element bank groups")

if failures > 0 { print("\(failures) test(s) failed"); exit(1) }
print("tests ok")
