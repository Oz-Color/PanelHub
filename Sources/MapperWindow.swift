import AppKit
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

// The mapping window: a drawing of the Micro Color Panel, a toolbar (app, preset, layer, combos,
// sensitivity) and the selected control's action. Select by clicking the drawing or touching the panel.

enum Theme {
    static let background = Color(red: 0.075, green: 0.08, blue: 0.09)
    static let card = Color(white: 0.115)
    static let cardBorder = Color.white.opacity(0.07)
    static let accent = Color(red: 0.04, green: 0.52, blue: 1.0)
    static let text2 = Color.white.opacity(0.55)
}

/// Something you can select on the drawing. A knob covers its turn and its push; a ball its X and Y.
enum Spot: Hashable {
    case button(Int), knob(Int), ball(Int), ring(Int)

    init(_ c: Control) {
        switch c {
        case .button(let i) where i % ElementMap.unitButtons < 12:  // knob pushes select their knob (Element Kb 2: + 1000)
            self = .knob(i / ElementMap.unitButtons * ElementMap.unitKnobs + i % ElementMap.unitButtons)
        case .button(let i): self = .button(i)
        case .knob(let i): self = .knob(i)
        case .ballX(let i), .ballY(let i): self = .ball(i)
        case .ring(let i): self = .ring(i)
        }
    }
}

extension Spot {
    var text: String {
        switch self {
        case .button(let i): return "button \(i)"
        case .knob(let i): return "knob \(i)"
        case .ball(let i): return "ball \(i)"
        case .ring(let i): return "ring \(i)"
        }
    }

    init?(text: String) {
        let p = text.split(separator: " ")
        guard p.count == 2, let i = Int(p[1]) else { return nil }
        switch p[0] {
        case "button": self = .button(i)
        case "knob": self = .knob(i)
        case "ball": self = .ball(i)
        case "ring": self = .ring(i)
        default: return nil
        }
    }

    /// The panel controls a spot stands for, in a fixed order so two spots of the same kind line up.
    var controls: [Control] {
        switch self {
        case .knob(let i): return [.knob(i), ElementMap.push(ofKnob: i)]
        case .button(let i): return [.button(i)]
        case .ball(let i): return [.ballX(i), .ballY(i)]
        case .ring(let i): return [.ring(i)]
        }
    }

    func sameKind(_ o: Spot) -> Bool {
        switch (self, o) {
        case (.button, .button), (.knob, .knob), (.ball, .ball), (.ring, .ring): return true
        default: return false
        }
    }

    /// Top-centre of the control in the drawing, where its hover bubble goes.
    var anchor: CGPoint {
        switch self {
        case .knob(let i): return CGPoint(x: PanelLayout.knobX[i], y: PanelLayout.knobY - 40)
        case .button(let i):
            let k = PanelLayout.buttons.first { $0.index == i }
            return CGPoint(x: k?.x ?? 0, y: (k?.y ?? 0) - 30)
        case .ball(let i): let c = PanelLayout.ballCenters[i]; return CGPoint(x: c.x, y: c.y - 96)
        case .ring(let i): let c = PanelLayout.ballCenters[i]; return CGPoint(x: c.x, y: c.y - 166)
        }
    }
}

/// Positions measured from the panel's top view, in a 1630 x 820 drawing.
enum PanelLayout {
    static let size = CGSize(width: 1630, height: 820)
    static let knobX: [CGFloat] = [91, 216, 341, 466, 628, 753, 878, 1003, 1165, 1290, 1415, 1540]
    static let knobY: CGFloat = 160
    static let knobLabels = ["Y LIFT", "Y GAMMA", "Y GAIN", "CONTRAST", "PIVOT", "MID DETAIL", "COLOR BOOST",
                             "SHADOWS", "HIGHLIGHTS", "SATURATION", "HUE", "LUM MIX"]
    static let ballCenters: [CGPoint] = [CGPoint(x: 431, y: 572), CGPoint(x: 816, y: 572), CGPoint(x: 1200, y: 572)]
    static let ballNames = ["Left ball", "Middle ball", "Right ball"]
    static let ringNames = ["Left ring", "Middle ring", "Right ring"]
    static let wheelNames = ["Left wheel", "Middle wheel", "Right wheel"]
    /// Ball, ring or wheel n. Element presets: 4 per unit (Tk left, middle, right, then the Mf's); unit 2 on adds its number.
    static func ballName(_ n: Int) -> String { name(n, "ball") }
    static func ringName(_ n: Int) -> String { name(n, "ring") }
    static func wheelName(_ n: Int) -> String { name(n, "wheel") }
    private static func name(_ n: Int, _ what: String) -> String {
        let w = n % ElementMap.unitBalls, unit = n / ElementMap.unitBalls + 1
        let base = w < 3 ? ["Left", "Middle", "Right"][w] + " " + what : "Mf " + what
        return unit == 1 ? base : base + " (\(w < 3 ? "Tk" : "Mf") \(unit))"
    }

    struct Key { let index: Int; let label: String; let x: CGFloat; let y: CGFloat; var width: CGFloat = 72 }
    static let buttons: [Key] = [
        .init(index: 12, label: "AUTO\nCOLOR", x: 92, y: 284), .init(index: 13, label: "OFFSET", x: 182, y: 284),
        .init(index: 14, label: "COPY", x: 92, y: 351), .init(index: 15, label: "PASTE", x: 182, y: 351),
        .init(index: 16, label: "UNDO", x: 92, y: 418), .init(index: 17, label: "REDO", x: 182, y: 418),
        .init(index: 18, label: "DELETE", x: 92, y: 485), .init(index: 19, label: "RESET", x: 182, y: 485),
        .init(index: 20, label: "BYPASS", x: 92, y: 552), .init(index: 21, label: "DISABLE", x: 182, y: 552),
        .init(index: 22, label: "USER", x: 92, y: 648), .init(index: 23, label: "LOOP", x: 182, y: 648),
        .init(index: 24, label: "◤", x: 92, y: 715), .init(index: 25, label: "◢", x: 182, y: 715),
        .init(index: 26, label: "PLAY\nSTILL", x: 341, y: 284), .init(index: 27, label: "WIPE\nSTILL", x: 431, y: 284),
        .init(index: 28, label: "GRAB\nSTILL", x: 521, y: 284), .init(index: 29, label: "H/LITE", x: 680, y: 284),
        .init(index: 30, label: "VIEWER", x: 770, y: 284), .init(index: 31, label: "CURSOR", x: 860, y: 284),
        .init(index: 32, label: "SELECT", x: 950, y: 284), .init(index: 36, label: "ADD\nNODE", x: 1110, y: 284),
        .init(index: 37, label: "ADD\nWINDOW", x: 1200, y: 284), .init(index: 38, label: "ADD\nKEYFRM", x: 1290, y: 284),
        .init(index: 33, label: "RESET\nLIFT", x: 725, y: 351), .init(index: 34, label: "RESET\nGAMMA", x: 815, y: 351),
        .init(index: 35, label: "RESET\nGAIN", x: 905, y: 351),
        .init(index: 39, label: "PREV\nSTILL", x: 1449, y: 284), .init(index: 40, label: "NEXT\nSTILL", x: 1539, y: 284),
        .init(index: 41, label: "PREV\nKEYFRM", x: 1449, y: 351), .init(index: 42, label: "NEXT\nKEYFRM", x: 1539, y: 351),
        .init(index: 43, label: "PREV\nNODE", x: 1449, y: 418), .init(index: 44, label: "NEXT\nNODE", x: 1539, y: 418),
        .init(index: 45, label: "PREV\nFRAME", x: 1449, y: 485), .init(index: 46, label: "NEXT\nFRAME", x: 1539, y: 485),
        .init(index: 47, label: "PREV\nCLIP", x: 1449, y: 552), .init(index: 48, label: "NEXT\nCLIP", x: 1539, y: 552),
        .init(index: 49, label: "◀", x: 1447, y: 648), .init(index: 50, label: "▶", x: 1538, y: 648),
        .init(index: 51, label: "■", x: 1492, y: 715, width: 162),
    ]

    static func title(_ s: Spot) -> String {
        switch s {
        case .knob(let i): return knobLabels[i].capitalized + " knob"
        case .button(let i): return (buttons.first { $0.index == i }?.label.replacingOccurrences(of: "\n", with: " ").capitalized ?? "Button") + " button"
        case .ball(let i): return ballName(i)
        case .ring(let i): return ringName(i)
        }
    }
}

// MARK: - Model

final class MapperModel: ObservableObject {
    let store: PresetStore
    @Published var app: String {
        didSet {
            layout = Profile.defaultLayout
            if element && !canElement { element = false } else if element { store.ensureElement(app) }
            refreshControls()
        }
    }
    /// Which panel is shown and edited: the Micro or the Element (Element presets are separate, per app).
    @Published var element = false {
        didSet {
            guard element != oldValue else { return }
            if element { store.ensureElement(app) }
            layout = Profile.defaultLayout
            bank = 1
            selected = nil; hovered = nil
            onPanel?()
        }
    }
    var onPanel: (() -> Void)?
    /// What the Element's displays show right now ("<panel> <display>" -> 5 lines of bytes), for the drawing.
    @Published var elementDisplays: [String: [[UInt8]]] = [:]
    /// Keyboard-only apps get no Element preset (the Element drives Tangent apps).
    var canElement: Bool { !app.isEmpty && app != Profile.anyApp && store.current(app)?.keyboardOnly != true }
    /// The presets edited: this app's, for the panel shown.
    var key: String { Profile.key(app, element: element) }
    /// Wheels a Speed key or a Reset can name: 3 on the Micro; on the Element 4 per unit of the drawing's panels.
    var wheels: [Int] {
        guard element else { return [0, 1, 2] }
        let units = ElementLayout.placed.filter { $0.kind == .tk || $0.kind == .mf }
        return units.flatMap { p -> [Int] in
            let base = (p.unit - 1) * ElementMap.unitBalls
            return p.kind == .tk ? [base, base + 1, base + 2] : [base + 3]
        }.sorted()
    }

    static func displayKey(_ u: ElementUnit, _ display: Int) -> String { "\(u.panel.key)\(u.unit) \(display)" }

    func title(_ s: Spot) -> String { element ? ElementLayout.title(s) : PanelLayout.title(s) }
    @Published var layout = Profile.defaultLayout { didSet { if layout != oldValue { bank = 1 } } }
    /// Bank shown and edited (1 = the normal one). Follows the panel when it drives this app (App.touchMapper).
    @Published var bank = 1
    var bankCount: Int { profile?.layouts[layout]?.bankCount ?? 1 }
    func addBank() { edit { bank = $0.addBank(layout: layout) } }
    func removeBank() {
        let n = bank
        guard n > 1 else { return }
        bank = n - 1
        edit { $0.removeBank(n, layout: layout) }
    }
    /// Shift layer shown. Follows the bridge's Shift (and its LED) when the bridge drives this app.
    @Published var shift = false { didSet { if shift != oldValue { onShift?(shift) } } }
    var onShift: ((Bool) -> Void)?
    /// Use the drawing as a panel: clicks and drags become panel events, sent to the bridge (App.emulate).
    /// It counts as a plugged-in panel: Panel Hub takes over from Tangent Hub while it's on (App.update).
    @Published var emulate = false { didSet { if emulate != oldValue { onEmulate?() } } }
    var emulated: ((PanelEvent) -> Void)?, onEmulate: (() -> Void)?
    /// While used as a panel: the control under the mouse button, lit only while it's held (no selection).
    @Published var held: Spot?
    /// Tangent apps connected to Panel Hub right now (kept current by App).
    @Published var connectedApps: [String] = []
    /// The drawing drives the app shown here; keyboard-only apps get menu commands, no connection needed.
    var appConnected: Bool { profile?.keyboardOnly == true || connectedApps.contains(app) }
    @Published var selected: Spot? = .ball(0)
    @Published var touchSelects = true
    @Published var showActions = UserDefaults.standard.bool(forKey: "mapper.showActions") {
        didSet { UserDefaults.standard.set(showActions, forKey: "mapper.showActions") }
    }
    @Published var hovered: Spot?
    /// Cmd held: show the panel's own printed labels, nothing of the mapping (to see what's under an action).
    @Published var peek = false
    var actionsShown: Bool { showActions && !peek }
    @Published private(set) var controls: AppControls?

    init(store: PresetStore, app: String) {
        self.store = store
        self.app = app
        refreshControls()
    }

    /// Read the app's parameter/action list; again whenever an app connects (it may not have yet).
    func refreshControls() {
        controls = UserDefaults.standard.string(forKey: "controlsPath.\(app)").flatMap { AppControls.load(folder: $0) }
        resolveCatalog = ResolveCatalog.load()
    }

    /// The Micro panel, kept current by the app (Panel Hub's App) for the toolbar.
    @Published var panelConnected = false
    @Published var battery: (charging: Bool, level: Int)?

    /// The app's menu bar items (title paths), read when a "Menu command" editor shows; empty if it isn't running.
    @Published private(set) var appMenus: [[String]] = []
    func loadMenus() { appMenus = profile.flatMap(AppMenus.running).map(AppMenus.read) ?? [] }
    /// The actions on Stream Deck's MCP Deck, read when a "Stream Deck action" editor shows.
    @Published private(set) var streamDeckActions: [StreamDeckMCP.Action] = []
    func loadStreamDeck() { StreamDeckMCP.list { [weak self] in self?.streamDeckActions = $0 } }

    /// Resolve's pages and their knob/button names, shipped in the app.
    @Published private(set) var resolveCatalog: ResolveCatalog?

    var profile: Profile? { store.current(key) }

    func assignment(_ c: Control) -> Assignment? { profile?.assignment(c.key, layout: layout, shift: shift, bank: bank) }

    func set(_ a: Assignment?, for c: Control) {
        edit { $0.assign(a, to: c.key, layout: layout, shift: shift, bank: bank) }
    }

    func edit(_ change: (inout Profile) -> Void) {
        remember()
        objectWillChange.send()
        store.update(key, change)
    }

    // MARK: Undo (Cmd-Z, Cmd-Shift-Z)

    /// Earlier versions of the presets edited here. Edits less than 0.7 s apart on one preset
    /// (a slider drag, a kind and its knob push) are one step.
    private var undoStack: [Profile] = [], redoStack: [Profile] = []
    private var lastEdit = (at: Date.distantPast, preset: "")

    private func remember() {
        guard let p = profile, let name = p.name else { return }
        let preset = p.storeKey + "/" + name
        if Date().timeIntervalSince(lastEdit.at) > 0.7 || lastEdit.preset != preset {
            undoStack.append(p)
            if undoStack.count > 200 { undoStack.removeFirst() }
        }
        lastEdit = (Date(), preset)
        redoStack = []
    }

    func undo() { step(back: true) }
    func redo() { step(back: false) }

    /// Put back the last saved version, keeping the current one for the other direction.
    private func step(back: Bool) {
        guard let old = back ? undoStack.popLast() : redoStack.popLast(), let name = old.name else { return }
        let k = old.storeKey
        if store.current(k)?.name != name { store.select(k, name) }
        guard let now = store.current(k), now.name == name else { return }  // that preset was deleted or renamed
        if back { redoStack.append(now) } else { undoStack.append(now) }
        if app != old.app { app = old.app }
        if element != old.isElement { element = old.isElement }
        objectWillChange.send()
        store.update(k) { $0 = old }
        lastEdit = (.distantPast, "")
    }

    /// Remove whatever the selected control does (a knob: its turn and its push; a ball: both axes).
    func clearSelected() {
        guard let s = selected else { return }
        for c in s.controls { set(nil, for: c) }
    }

    /// A touch on the real panel selects that control (presses, or clear movement).
    /// bridgeShift: whether the bridge's Shift is on after this event, when it drives this same app.
    func touched(_ e: PanelEvent, bridgeShift: Bool? = nil) {
        // The panel's own Shift button: show the layer the panel is really in (Thomas, 4 Dec 2026: toggling
        // it from Normal while Mapping showed Shift used to leave the two the wrong way round).
        if case .button(let i, let pressed) = e,
           let a = profile?.assignment(Control.button(i).key, layout: layout, shift: false), a.type == .shift {
            if let on = bridgeShift { shift = on }
            else if a.toggle == true { if pressed { shift.toggle() } } else { shift = pressed }
            return
        }
        guard touchSelects, !emulate else { return }  // used as a panel: presses light up while held, nothing gets selected
        let spot: Spot
        switch e {
        case .button(let i, let pressed): guard pressed else { return }; spot = Spot(.button(i))
        case .move(let c, let amount): guard abs(amount) > 1 else { return }; spot = Spot(c)
        }
        if spot != selected { selected = spot }
    }

    /// Drag and drop: swap what two controls of the same kind do (nothing is lost).
    func move(from: Spot, to: Spot) {
        guard from != to, from.sameKind(to) else { return }
        edit { p in
            for (a, b) in zip(from.controls, to.controls) {
                let x = p.assignment(a.key, layout: layout, shift: shift, bank: bank), y = p.assignment(b.key, layout: layout, shift: shift, bank: bank)
                p.assign(y, to: a.key, layout: layout, shift: shift, bank: bank)
                p.assign(x, to: b.key, layout: layout, shift: shift, bank: bank)
            }
        }
        selected = to
    }

    /// Text for the hover bubble and the drawing: what a spot does.
    func summary(_ s: Spot) -> String {
        switch s {
        case .knob(let i):
            let turn = label(assignment(.knob(i))), push = label(assignment(ElementMap.push(ofKnob: i)))
            if turn == nil && push == nil { return notAssigned }
            return "Turn: \(turn ?? "nothing")" + (push.map { "\nPush: \($0)" } ?? "")
        case .ball(let i): return wheel(i).map { "Wheel: \($0)" } ?? notAssigned
        default: return s.controls.compactMap { label(assignment($0)) }.first ?? notAssigned
        }
    }

    /// The wheel on a ball, by name, when its X and Y match one of the app's bindings.
    func wheel(_ ball: Int) -> String? {
        let ax = assignment(.ballX(ball)), ay = assignment(.ballY(ball))
        if ax?.type == .element, ax?.panel == "tk", let n = ax?.number {  // Resolve: Tk encoders 0/1, 3/4, 6/7
            return n % 3 == 0 && n < 9 && ay?.panel == "tk" && ay?.number == n + 1 ? Self.resolveWheels[n / 3] : "Custom"
        }
        guard let x = ax?.tangentID, let y = ay?.tangentID else { return nil }
        return controls?.wheels.first { $0.members[0] == x && $0.members[1] == y }?.name ?? "Custom"
    }

    static let resolveWheels = ["Lift", "Gamma", "Gain"]

    /// An Element control nothing remaps does what it does without Panel Hub (in Resolve).
    private var notAssigned: String { bank > 1 ? "Same as bank 1" : element ? "Not remapped" : "Not assigned" }

    /// A bank button's name: "Next bank", "Knobs: previous bank", "Bank 2"...
    static func bankName(_ a: Assignment) -> String {
        let what = a.step.map { $0 < 0 ? "Previous bank" : "Next bank" } ?? "Bank \(a.bank ?? 1)"
        let group = ["knobs": "Knobs", "buttons": "Buttons", "balls": "Balls"][a.group ?? ""]
        return group.map { "\($0): " + what.prefix(1).lowercased() + what.dropFirst() } ?? what
    }

    func label(_ a: Assignment?) -> String? { Self.label(a, controls: controls) }

    /// Name of what a control does, for labels and the on-screen overlay. Never an ID.
    static func label(_ a: Assignment?, controls: AppControls?) -> String? {
        guard let a else { return nil }
        if let t = a.title?.trimmingCharacters(in: .whitespaces), !t.isEmpty { return t }
        switch a.type {
        case .shift: return "Shift"
        case .fine: return "Fine"
        case .bank: return bankName(a)
        case .speed: return "\(a.ball.map { PanelLayout.wheelName($0) } ?? "All wheels") ×\(String(format: "%g", a.speed ?? Mapper.wheelSpeedDefault))"
        case .keys:
            let k = (a.keys ?? []).filter { $0.code != Shortcut.none }.map(\.label)
            return k.isEmpty ? "Keys: not chosen" : k.joined(separator: " / ")
        case .element:
            if let n = a.name, !n.isEmpty { return n }
            let panel = AssignmentEditor.elementPanels.first { $0.0 == a.panel }?.1 ?? "Element"
            return "\(panel) \(a.number ?? 0)"
        case .menuItem: return a.menuPath?.last ?? "Menu command: not chosen"
        case .streamDeck: return a.name ?? "Stream Deck action: not chosen"
        case .resetBall: return "Reset \(PanelLayout.ballName(a.ball ?? 0).lowercased())"
        case .resetRing: return "Reset \(PanelLayout.ringName(a.ball ?? 0).lowercased())"
        default:
            guard a.tangentID != nil else {   // kind chosen, target not yet
                return ["parameter": "Parameter", "reset": "Reset", "action": "Action", "menu": "Menu", "mode": "Mode"][a.type.rawValue, default: "Action"] + ": not chosen"
            }
            if let id = a.tangentID, let n = controls?.parameters[id]?.name ?? controls?.actions[id]
                ?? controls?.menus[id] ?? controls?.modes[id] {
                return a.type == .reset ? "Reset \(n)" : n
            }
            return a.name ?? "Unknown"
        }
    }

    // MARK: Apps without Tangent (keyboard only)

    /// Running apps with a Dock icon that don't have a preset yet.
    var addableApps: [NSRunningApplication] {
        let taken = Set(store.presets.values.joined().compactMap(\.bundleID))
        let tangent = Set(store.apps.map { $0.lowercased() })
        return NSWorkspace.shared.runningApplications.filter { r in
            guard r.activationPolicy == .regular, let id = r.bundleIdentifier, id != Bundle.main.bundleIdentifier, !taken.contains(id) else { return false }
            let name = (r.localizedName ?? "").lowercased()
            return !tangent.contains { name.hasPrefix($0) }  // Tangent apps already have their own presets
        }
            .sorted { ($0.localizedName ?? "").localizedStandardCompare($1.localizedName ?? "") == .orderedAscending }
    }

    func addApp(_ name: String?, _ bundleID: String?) {
        guard let bundleID else { return }
        objectWillChange.send()
        app = store.addApp(name: name ?? bundleID, bundleID: bundleID)
    }

    func addOtherApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK, let url = panel.url, let b = Bundle(url: url) else { return }
        addApp(FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: ""), b.bundleIdentifier)
    }

    // MARK: Presets (name prompts and files)

    func newPreset(copy: Bool) {
        guard let name = Self.askName(copy ? "Duplicate preset" : "New preset",
                                      default: copy ? "\(profile?.name ?? "Preset") copy" : "New preset") else { return }
        objectWillChange.send()
        store.create(key, named: name, copy: copy)
    }

    func renamePreset() {
        guard let old = profile?.name, let new = Self.askName("Rename preset", default: old) else { return }
        objectWillChange.send()
        store.rename(key, from: old, to: new)
    }

    func deletePreset() {
        guard let name = profile?.name else { return }
        let alert = NSAlert()
        alert.messageText = "Delete the preset “\(name)”?"
        alert.informativeText = "This can't be undone. Export it first if you may want it back."
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        objectWillChange.send()
        store.delete(key, name)
    }

    func exportPreset() {
        guard let name = profile?.name else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "\(app)\(element ? " Element" : "") - \(name).json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try store.export(key, name, to: url) } catch { Self.problem("Could not export the preset", error) }
    }

    func importPreset() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            objectWillChange.send()
            let imported = PresetStore.split(try store.importPreset(from: url))
            if imported.app != app { app = imported.app }
            if imported.element != element { element = imported.element }
        } catch {
            Self.problem("That file isn't a Panel Hub preset", error)
        }
    }

    static func askName(_ title: String, default value: String) -> String? {
        let alert = NSAlert()
        alert.messageText = title
        let field = NSTextField(string: value)
        field.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let name = field.stringValue.trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? nil : name
    }

    static func problem(_ title: String, _ error: Error) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = error.localizedDescription
        alert.runModal()
    }
}

// MARK: - Panel drawing

struct PanelDrawing: View {
    @ObservedObject var model: MapperModel
    @State private var emulator = PanelEmulator()

    var body: some View {
        GeometryReader { geo in
            let s = min(geo.size.width / PanelLayout.size.width, geo.size.height / PanelLayout.size.height)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 70)
                    .fill(LinearGradient(colors: [Color(white: 0.16), Color(white: 0.08)], startPoint: .top, endPoint: .bottom))
                    .overlay(RoundedRectangle(cornerRadius: 70).stroke(Color.white.opacity(0.08), lineWidth: 2))
                    .shadow(color: .black.opacity(0.6), radius: 30, y: 16)
                RoundedRectangle(cornerRadius: 14).fill(Color.black.opacity(0.55))   // the tablet slot
                    .frame(width: 1450, height: 44).position(x: 815, y: 62)
                ForEach(0..<12, id: \.self) { knob($0) }
                ForEach(PanelLayout.buttons, id: \.index) { key($0) }
                ForEach(0..<3, id: \.self) { ball($0) }
                bubble
            }
            .frame(width: PanelLayout.size.width, height: PanelLayout.size.height, alignment: .topLeading)
            .coordinateSpace(name: "panel")
            .scaleEffect(s, anchor: .topLeading)
            .frame(width: PanelLayout.size.width * s, height: PanelLayout.size.height * s, alignment: .topLeading)
        }
        .aspectRatio(PanelLayout.size.width / PanelLayout.size.height, contentMode: .fit)
    }

    private func isSelected(_ s: Spot) -> Bool { model.emulate ? model.held == s : model.selected == s }

    private func knob(_ i: Int) -> some View {
        let assigned = model.peek ? nil : model.label(model.assignment(.knob(i)))
        let on = isSelected(.knob(i))
        let x = PanelLayout.knobX[i], y = PanelLayout.knobY
        return ZStack {
            Circle()   // flat-topped knob: plain cap, thin rim, no sphere shading
                .fill(Color(white: 0.2))
                .overlay(Circle().inset(by: 5).fill(Color(white: 0.24)))
                .overlay(Circle().stroke(on ? Theme.accent : Color.white.opacity(0.14), lineWidth: on ? 5 : 1.5))
                .shadow(color: on ? Theme.accent.opacity(0.8) : .black.opacity(0.5), radius: on ? 14 : 4, y: on ? 0 : 3)
                .frame(width: 64, height: 64)
                .position(x: x, y: y)
            Text(PanelLayout.knobLabels[i]).font(.system(size: 14, weight: .semibold)).tracking(0.5)
                .foregroundStyle(Color.white.opacity(0.7))
                .position(x: x, y: y + 52)
            Text(assigned ?? "–").font(.system(size: 14, weight: .medium))
                .foregroundStyle(assigned == nil ? Color.white.opacity(0.25) : Theme.accent)
                .lineLimit(1).minimumScaleFactor(0.6).frame(width: 118)
                .position(x: x, y: y + 72)
            interactive(.knob(i), Color.clear.contentShape(Rectangle()).frame(width: 120, height: 130))
                .position(x: x, y: y + 22)
        }
    }

    private func key(_ k: PanelLayout.Key) -> some View {
        let a = model.peek ? nil : model.assignment(.button(k.index))
        let on = isSelected(.button(k.index))
        let face = model.actionsShown ? (model.label(a) ?? k.label) : k.label
        return interactive(.button(k.index),
            Text(face).font(.system(size: model.actionsShown && a != nil ? 10.5 : 12.5, weight: .bold))
                .multilineTextAlignment(.center).lineLimit(3).minimumScaleFactor(0.6)
                .foregroundStyle(a == nil ? Color.white.opacity(model.actionsShown ? 0.35 : 0.75) : Color.white)
                .padding(.horizontal, 3)
                .frame(width: k.width, height: 48)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(LinearGradient(colors: a == nil ? [Color(white: 0.24), Color(white: 0.17)]
                                                              : [Theme.accent.opacity(0.55), Theme.accent.opacity(0.3)],
                                             startPoint: .top, endPoint: .bottom)))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(on ? Theme.accent : Color.white.opacity(0.1), lineWidth: on ? 4 : 1))
                .shadow(color: on ? Theme.accent.opacity(0.8) : .black.opacity(0.5), radius: on ? 12 : 3, y: on ? 0 : 2)
                .contentShape(Rectangle()))
            .position(x: k.x, y: k.y)
    }

    private func ball(_ i: Int) -> some View {
        let c = PanelLayout.ballCenters[i]
        let ringOn = isSelected(.ring(i)), ballOn = isSelected(.ball(i))
        let ringLabel = model.label(model.assignment(.ring(i)))
        return ZStack {
            interactive(.ring(i),
                Circle()   // ring: knurled band
                    .fill(RadialGradient(colors: [Color(white: 0.2), Color(white: 0.12)], center: .center, startRadius: 90, endRadius: 160))
                    .overlay(knurl.opacity(0.5))
                    .overlay(Circle().stroke(ringOn ? Theme.accent : Color.white.opacity(0.1), lineWidth: ringOn ? 6 : 1.5))
                    .shadow(color: ringOn ? Theme.accent.opacity(0.7) : .black.opacity(0.6), radius: ringOn ? 18 : 10, y: ringOn ? 0 : 6)
                    .frame(width: 320, height: 320)
                    .contentShape(Circle()))
            Circle().fill(Color.black.opacity(0.7)).frame(width: 212, height: 212).allowsHitTesting(false)
            interactive(.ball(i),
                Circle()   // ball: glossy sphere
                    .fill(RadialGradient(colors: [Color(white: 0.42), Color(white: 0.1), Color(white: 0.02)],
                                         center: UnitPoint(x: 0.35, y: 0.3), startRadius: 4, endRadius: 110))
                    .overlay(Ellipse().fill(Color.white.opacity(0.28)).frame(width: 46, height: 26).offset(x: -34, y: -42))
                    .overlay(Circle().stroke(ballOn ? Theme.accent : Color.white.opacity(0.08), lineWidth: ballOn ? 6 : 1))
                    .shadow(color: ballOn ? Theme.accent.opacity(0.8) : .clear, radius: 16)
                    .frame(width: 180, height: 180)
                    .contentShape(Circle()))
            VStack(spacing: 2) {
                Text(model.peek ? "" : model.wheel(i) ?? "").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.accent)
                if model.actionsShown, let ringLabel {
                    Text("Ring: \(ringLabel)").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.accent.opacity(0.8))
                }
            }
            .offset(y: model.actionsShown ? 190 : 182).allowsHitTesting(false)
        }
        .position(c)
    }

    /// Click to select, hover to see what it does, drag onto another control of the same kind to swap.
    /// Used as a panel: press, turn and roll it with the mouse instead.
    @ViewBuilder private func interactive<V: View>(_ spot: Spot, _ view: V) -> some View {
        let hovered = view.onHover { inside in
            if inside { model.hovered = spot } else if model.hovered == spot { model.hovered = nil }
        }
        if model.emulate {
            hovered.gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("panel"))
                .onChanged { g in
                    if model.held != spot { model.held = spot }
                    emulator.changed(spot, at: g.location, translation: g.translation) { model.emulated?($0) }
                }
                .onEnded { _ in
                    emulator.ended(spot) { model.emulated?($0) }
                    model.held = nil
                })
        } else {
            hovered
            .onTapGesture { model.selected = spot }
            .onDrag { NSItemProvider(object: spot.text as NSString) }
            .onDrop(of: [.plainText], isTargeted: nil) { providers in
                guard let p = providers.first else { return false }
                _ = p.loadObject(ofClass: NSString.self) { obj, _ in
                    guard let text = obj as? String, let from = Spot(text: text) else { return }
                    DispatchQueue.main.async { model.move(from: from, to: spot) }
                }
                return true
            }
        }
    }

    /// Hover bubble: what the control under the pointer does, right above it.
    @ViewBuilder private var bubble: some View {
        if let h = model.hovered {
            Text(model.summary(h)).font(.system(size: 15, weight: .medium)).foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 9).fill(Color.black.opacity(0.88)))
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(Theme.accent.opacity(0.6)))
                .fixedSize()
                .position(h.anchor)
                .allowsHitTesting(false)
        }
    }

    private var knurl: some View {
        ZStack {
            ForEach(0..<72, id: \.self) { n in
                Rectangle().fill(Color.white.opacity(0.18)).frame(width: 2, height: 28)
                    .offset(y: -132).rotationEffect(.degrees(Double(n) * 5))
            }
        }
        .allowsHitTesting(false)
    }
}

/// The mouse on the drawing, turned into panel events at the real panel's scales: rings 300 steps a turn
/// around the drawn ring, knobs about a turn per 512 points dragged up, balls 2 counts per point.
/// shortcut: ball and knob scales are first guesses; tune with Thomas.
final class PanelEmulator {
    private var last: CGPoint?, moved = false, rest: [String: Double] = [:]

    func changed(_ s: Spot, at p: CGPoint, translation t: CGSize, send: (PanelEvent) -> Void) {
        defer { last = p }
        guard let l = last else {  // mouse down
            if case .button(let i) = s { send(.button(i, pressed: true)) }
            moved = false
            return
        }
        if abs(t.width) + abs(t.height) > 3 { moved = true }
        switch s {
        case .ball(let b):  // right = +X, up = +Y, as the panel reports after its inversion
            emit(.ballX(b), Double(p.x - l.x) * 2, send)
            emit(.ballY(b), Double(l.y - p.y) * 2, send)
        case .ring(let b):
            let c = PanelLayout.ballCenters[b]
            var a = atan2(p.y - c.y, p.x - c.x) - atan2(l.y - c.y, l.x - c.x)  // y down: clockwise on screen = +
            if a > .pi { a -= 2 * .pi } else if a < -.pi { a += 2 * .pi }
            emit(.ring(b), Double(a) / (2 * .pi) * 300, send)
        case .knob(let k):
            emit(.knob(k), Double(l.y - p.y) * 8 * Double(PanelReport.knobStep), send)  // knobs report raw units
        case .button: break
        }
    }

    func ended(_ s: Spot, send: (PanelEvent) -> Void) {
        switch s {
        case .button(let i): send(.button(i, pressed: false))
        case .knob(let k) where !moved: send(.button(k, pressed: true)); send(.button(k, pressed: false))  // a click pushes it
        default: break
        }
        last = nil
        rest = [:]
    }

    /// Whole steps only, like the panel; the remainder waits for the next move.
    private func emit(_ c: Control, _ amount: Double, _ send: (PanelEvent) -> Void) {
        let total = (rest[c.key] ?? 0) + amount, whole = total.rounded(.towardZero)
        rest[c.key] = total - whole
        if whole != 0 { send(.move(c, Int(whole))) }
    }
}

// MARK: - Window content

struct MapperView: View {
    @ObservedObject var model: MapperModel
    @ObservedObject var store: PresetStore
    @State private var showSensitivity = false
    @AppStorage("backlight") private var backlight = 100   // read by Panel, for every app
    @State private var openAtLogin = SMAppService.mainApp.status == .enabled
    @State private var popoverDrawn = false

    var body: some View {
        VStack(spacing: 0) {
            toolbar  // under the title bar: controls in the title bar band don't get clicks
                .frame(height: MapperWindow.toolbarHeight)
                .padding(.leading, 84).padding(.trailing, 12)
            Divider().overlay(Color.white.opacity(0.06))
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    if model.element { ElementDrawing(model: model) } else { PanelDrawing(model: model) }
                    Spacer(minLength: MapperWindow.footerGap)  // equal space above and below: the row sits centred
                    HStack(spacing: 24) {
                        Toggle("Emulate Panel", isOn: $model.emulate)
                            .help("Use the drawing as the panel, without the Micro. Start or restart the app after switching it on: apps connect to Panel Hub when they start.")
                        Toggle("Select a control by touching it on the panel", isOn: $model.touchSelects)
                        Toggle("Show actions on the buttons", isOn: $model.showActions)
                        Spacer()
                        Text(model.emulate ? "Click buttons  ·  Drag balls  ·  Drag around rings  ·  Drag knobs up and down, click to push"
                             : "Drag to swap  ·  ⇧ locks Shift  ·  Hold ⌘ for the panel's own labels  ·  ⌘Z undo")
                            .foregroundStyle(Theme.text2.opacity(0.7))
                    }
                    .font(.callout).foregroundStyle(Theme.text2)
                    .frame(height: MapperWindow.footerHeight)
                    Spacer(minLength: MapperWindow.footerGap)
                }
                .padding([.horizontal, .top], 20)
                .frame(minWidth: 640)
                ScrollView { inspector.padding(18) }
                    .frame(width: 370)
                    .background(Color.white.opacity(0.025))
            }
        }
        .background(Theme.background)
        .tint(Theme.accent)
    }

    // MARK: Toolbar

    private var toolbar: some View {
        HStack(spacing: 12) {
            AppIcon(app: model.app, bundleID: model.profile?.bundleID)
            Menu {
                ForEach(store.apps, id: \.self) { a in
                    Button(a) { model.app = a }
                }
                Divider()
                Menu("Add App") {
                    ForEach(model.addableApps, id: \.bundleIdentifier) { r in
                        Button(r.localizedName ?? r.bundleIdentifier ?? "App") { model.addApp(r.localizedName, r.bundleIdentifier) }
                    }
                    Divider()
                    Button("Other…") { model.addOtherApp() }
                }
            } label: {
                Text("App: " + (model.app.isEmpty ? "None" : model.app)).font(.system(size: 13, weight: .medium))
            }
            .menuStyle(.borderlessButton).fixedSize().tint(Color.white.opacity(0.75)).focusable(false)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 7).fill(Theme.card))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(Theme.cardBorder))
            .help("The app this mapping is for")

            Menu {
                ForEach(store.names(model.key), id: \.self) { name in
                    Button { model.objectWillChange.send(); store.select(model.key, name) } label: {
                        if name == model.profile?.name { Label(name, systemImage: "checkmark") } else { Text(name) }
                    }
                }
                Divider()
                Button("New Preset…") { model.newPreset(copy: false) }
                Button("Duplicate…") { model.newPreset(copy: true) }
                Button("Rename…") { model.renamePreset() }
                Button("Delete…") { model.deletePreset() }.disabled(store.names(model.key).count < 2)
                Divider()
                Button("Import…") { model.importPreset() }
                Button("Export…") { model.exportPreset() }
            } label: {
                Text("Preset: \(model.profile?.name ?? "None")").font(.system(size: 13, weight: .medium))
            }
            .menuStyle(.borderlessButton).fixedSize().tint(Color.white.opacity(0.75)).focusable(false)
            .disabled(model.emulate)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 7).fill(Theme.card))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(Theme.cardBorder))

            if model.canElement {
                Picker("", selection: $model.element) {
                    Text("Micro").tag(false)
                    Text("Element").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 150)
                .focusable(false)
                .help("Which panel's mapping: each panel has its own presets for \(model.app)")
            }

            if let modes = model.controls?.modes, modes.count > 1 {
                Menu {
                    Button("All modes") { model.layout = Profile.defaultLayout }
                    ForEach(modes.keys.sorted(), id: \.self) { id in
                        Button(modes[id] ?? "") { model.layout = String(format: "0x%08X", id) }
                    }
                } label: {
                    Text("Mode: " + (model.layout == Profile.defaultLayout ? "All modes"
                                     : UInt32(hex: model.layout).flatMap { modes[$0] } ?? "Mode"))
                        .font(.system(size: 13, weight: .medium))
                }
                .menuStyle(.borderlessButton).fixedSize().tint(Color.white.opacity(0.75)).focusable(false)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 7).fill(Theme.card))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(Theme.cardBorder))
            }

            Spacer()

            let combos = model.controls?.combos ?? []
            if !combos.isEmpty {
                Menu {
                    ForEach(combos, id: \.title) { combo in
                        Button(combo.title) {
                            let names = model.controls?.parameters ?? [:]
                            model.edit { p in
                                for (b, wheel) in combo.wheels.enumerated() {
                                    p.assignWheel(wheel, ball: b, withRing: true, layout: model.layout, shift: model.shift, bank: model.bank, names: names)
                                }
                            }
                        }
                    }
                } label: {
                    Text("Balls & rings").font(.system(size: 13, weight: .medium))
                }
                .menuStyle(.borderlessButton).fixedSize().tint(Color.white.opacity(0.75)).focusable(false)
                .disabled(model.emulate)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 7).fill(Theme.card))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(Theme.cardBorder))
                .help("Put a whole set on all three balls and rings")
            }

            PanelStatus(connected: model.panelConnected, battery: model.battery, onScreen: model.emulate, appConnected: model.appConnected)

            Menu {
                ForEach(1...model.bankCount, id: \.self) { n in
                    Button { model.bank = n } label: {
                        if n == model.bank { Label("Bank \(n)", systemImage: "checkmark") } else { Text("Bank \(n)") }
                    }
                }
                Divider()
                Button("Add Bank") { model.addBank() }
                if model.bank > 1 { Button("Remove Bank \(model.bank)") { model.removeBank() } }
            } label: {
                Text("Bank \(min(model.bank, model.bankCount))").font(.system(size: 13, weight: .medium))
            }
            .menuStyle(.borderlessButton).fixedSize().tint(Color.white.opacity(0.75)).focusable(false)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 7).fill(Theme.card))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(Theme.cardBorder))
            .help("Banks: other sets of functions for the same controls, switched by a Bank button. In bank 2 and up, a control left alone does what it does in bank 1.")

            Picker("", selection: $model.shift) {
                Text("Normal").tag(false)
                Text("Shift held").tag(true)
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 170)
            .focusable(false)

            Button { showSensitivity.toggle() } label: {
                Image(systemName: "slider.horizontal.3").font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(width: 32, height: 26)
                    .background(RoundedRectangle(cornerRadius: 7).fill(Theme.card))
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(Theme.cardBorder))
            }
            .buttonStyle(.plain)
            .focusable(false)   // no focus ring on it when the window opens
            .disabled(model.emulate).opacity(model.emulate ? 0.4 : 1)
            .help("Settings: \(model.app) sensitivity and label, panel backlight, open at login")
            .popover(isPresented: $showSensitivity, arrowEdge: .bottom) {
                // The popover is its own window and gets its dark look a moment after it opens: sliders drawn
                // before that keep hollow knobs until touched. Rebuild them once it's open.
                sensitivity.environment(\.colorScheme, .dark).tint(Theme.accent)
                    .id(popoverDrawn)
                    .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { popoverDrawn = true } }
                    .onDisappear { popoverDrawn = false }
            }
            .onChange(of: openAtLogin) { on in
                if on { try? SMAppService.mainApp.register() } else { try? SMAppService.mainApp.unregister() }
            }
        }
    }

    private var sensitivity: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("\(model.app) sensitivity").font(.headline)
            speed("Balls", model.profile?.ballXSpeed ?? 1) { v in model.edit { $0.ballXSpeed = v; $0.ballYSpeed = v } }
            speed("Rings", model.profile?.ringSpeed ?? 1) { v in model.edit { $0.ringSpeed = v } }
            speed("Knobs", model.profile?.knobSpeed ?? 1) { v in model.edit { $0.knobSpeed = v } }
            Text("For \(model.app) only, saved in its \(model.profile?.name ?? "current") preset, on top of each control's own sensitivity.")
                .font(.caption).foregroundStyle(.secondary)
            Toggle("Show label on screen for \(model.app)", isOn: Binding(get: { model.profile?.label != false },
                                                                         set: { v in model.edit { $0.label = v ? nil : false } }))
            Toggle("Also for balls and rings", isOn: Binding(get: { model.profile?.labelBallsRings != false },
                                                             set: { v in model.edit { $0.labelBallsRings = v ? nil : false } }))
                .disabled(model.profile?.label == false).padding(.leading, 20)
            Divider()
            Toggle("Open Panel Hub at login", isOn: $openAtLogin)
            VStack(alignment: .leading, spacing: 2) {
                Text("Panel backlight").font(.callout.weight(.medium))
                HStack {
                    Slider(value: Binding(get: { Double(backlight) }, set: { backlight = Int($0.rounded()) }), in: 0...100)
                    Text("\(backlight)%").monospacedDigit().frame(width: 44, alignment: .trailing)
                }
                .resetOnDoubleClick { backlight = 100 }
            }
        }
        .padding(16)
        .frame(width: 360)
    }

    private func speed(_ title: String, _ value: Double, set: @escaping (Double?) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.callout.weight(.medium))
            SensitivityRow(value: value, set: set, label: nil)
        }
    }

    // MARK: Inspector

    @ViewBuilder private var inspector: some View {
        if model.emulate {
            VStack(alignment: .leading, spacing: 10) {
                Text("Emulate Panel").font(.system(size: 20, weight: .bold))
                Text("Click and drag the drawing as if it were the panel. It drives \(model.app).")
                    .font(.callout).foregroundStyle(Theme.text2)
                if model.appConnected {
                    Label("\(model.app) is connected", systemImage: "checkmark.circle.fill").font(.callout).foregroundStyle(.green)
                } else {
                    Label("Waiting for \(model.app) to connect…", systemImage: "hourglass").font(.callout).foregroundStyle(.orange)
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                        Text("Start \(model.app) now, or quit and restart it if it's already open: apps connect to Panel Hub when they start, so it must start after Emulate Panel is on."
                             + (model.app == "DaVinci Resolve" ? " Resolve may also connect by itself within about 20 seconds." : ""))
                            .font(.callout).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.yellow.opacity(0.12)))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.yellow.opacity(0.35)))
                }
                Text("Settings are locked. Switch off Emulate Panel to edit the mapping.")
                    .font(.callout).foregroundStyle(Theme.text2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            editingInspector
        }
    }

    private var editingInspector: some View {
        VStack(alignment: .leading, spacing: 14) {
            if model.controls == nil, model.profile?.keyboardOnly != true, model.app != "DaVinci Resolve" {  // Resolve has no list
                Card(title: "Parameter list") {
                    Text("Launch \(model.app) once with Panel Hub running so its parameters and actions can be read.")
                        .font(.callout).foregroundStyle(.orange)
                }
            }
            if let s = model.selected {
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.title(s)).font(.system(size: 20, weight: .bold))
                    Text(model.shift ? "Shift layer" : "Normal layer").font(.caption).foregroundStyle(Theme.text2)
                }
                switch s {
                case .knob(let i):
                    AssignmentEditor(title: "Turn", control: .knob(i), movement: true, model: model)
                    AssignmentEditor(title: "Push", control: ElementMap.push(ofKnob: i), movement: false, model: model)
                case .button(let i):
                    AssignmentEditor(title: "Press", control: .button(i), movement: false, model: model)
                case .ball(let i):
                    BallEditor(ball: i, model: model)
                case .ring(let i):
                    AssignmentEditor(title: "Turn", control: .ring(i), movement: true, model: model)
                }
                Text("Delete clears this control.").font(.caption).foregroundStyle(Theme.text2)
            } else {
                Text("Click a control on the drawing, or touch it on the panel.").foregroundStyle(Theme.text2)
            }
        }
    }
}

/// Toolbar: is the panel there, and its battery.
struct PanelStatus: View {
    let connected: Bool
    let battery: (charging: Bool, level: Int)?
    var onScreen = false   // no Micro, but the drawing is used as a panel
    var appConnected = true

    var body: some View {
        HStack(spacing: 5) {
            if !connected {
                if onScreen && !appConnected { Image(systemName: "hourglass").foregroundStyle(.orange) }
                Text(onScreen ? "Panel on screen" : "No panel").foregroundStyle(Theme.text2)
            } else if let b = battery {
                Image(systemName: "battery.\([0, 25, 50, 75, 100].min { abs($0 - b.level) < abs($1 - b.level) }!)percent")
                    .foregroundStyle(b.level <= 10 && !b.charging ? .red : Theme.text2)
                Text("\(b.level)%").monospacedDigit()
                if b.charging { Image(systemName: "bolt.fill").foregroundStyle(.yellow) }
            } else {
                Text("Panel connected").foregroundStyle(Theme.text2)
            }
        }
        .font(.system(size: 13, weight: .medium))
        .help(!connected ? "No Micro Color Panel" : battery.map { "Micro Color Panel battery \($0.level)%" + ($0.charging ? ", charging or plugged in" : ", on battery") } ?? "Micro Color Panel connected")
    }
}

/// A dark rounded section with a small caps title.
struct Card<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title.uppercased()).font(.system(size: 10, weight: .semibold)).tracking(0.9).foregroundStyle(Theme.text2)
            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.cardBorder))
    }
}

/// A ball takes one colour wheel: left/right and up/down always belong to the same wheel.
struct BallEditor: View {
    let ball: Int
    @ObservedObject var model: MapperModel

    var body: some View {
        let x = model.assignment(.ballX(ball)), y = model.assignment(.ballY(ball))
        let wheels = model.controls?.wheels ?? []
        Card(title: "Colour wheel") {
            Menu {
                Button("Nothing") { model.set(nil, for: .ballX(ball)); model.set(nil, for: .ballY(ball)) }
                Divider()
                if model.app == "DaVinci Resolve" {
                    ForEach(0..<3, id: \.self) { w in
                        Button(MapperModel.resolveWheels[w]) { setResolveWheel(w) }
                    }
                }
                ForEach(wheels, id: \.name) { w in
                    Button(w.name) {
                        let names = model.controls?.parameters ?? [:]
                        model.edit { $0.assignWheel(w, ball: ball, withRing: false, layout: model.layout, shift: model.shift, bank: model.bank, names: names) }
                    }
                }
            } label: {
                Text(model.wheel(ball) ?? "Nothing").frame(maxWidth: .infinity, alignment: .leading)
            }
            .focusable(false)   // no focus ring when the inspector shows
            if x != nil || y != nil {
                SensitivityRow(value: x?.sensitivity ?? y?.sensitivity ?? 1, set: { v in
                    for c in [Control.ballX(ball), .ballY(ball)] {
                        if var a = model.assignment(c) { a.sensitivity = v; model.set(a, for: c) }
                    }
                })
                Toggle("Invert left / right", isOn: invert(.ballX(ball)))
                Toggle("Invert up / down", isOn: invert(.ballY(ball)))
            }
            if let name = model.wheel(ball), let w = wheels.first(where: { $0.name == name }), w.members.count > 2 {
                Button("Also put its level on the \(PanelLayout.ringName(ball).lowercased())") {
                    let names = model.controls?.parameters ?? [:]
                    model.edit { $0.assignWheel(w, ball: ball, withRing: true, layout: model.layout, shift: model.shift, bank: model.bank, names: names) }
                }
                .buttonStyle(.link)
            }
        }
    }

    /// Resolve's wheels are Element Tk encoders: left/right = 3w, up/down = 3w + 1. Keeps sensitivity and invert.
    private func setResolveWheel(_ w: Int) {
        for (c, n, axis) in [(Control.ballX(ball), 3 * w, "left/right"), (.ballY(ball), 3 * w + 1, "up/down")] {
            var a = model.assignment(c) ?? Assignment(type: .element)
            a.type = .element; a.panel = "tk"; a.number = n; a.page = nil; a.id = nil
            a.name = "\(MapperModel.resolveWheels[w]) wheel \(axis)"
            model.set(a, for: c)
        }
    }

    private func invert(_ c: Control) -> Binding<Bool> {
        Binding(get: { model.assignment(c)?.invert == true }, set: { v in
            if var a = model.assignment(c) { a.invert = v ? true : nil; model.set(a, for: c) }
        })
    }
}

/// Edits one control's action in the current layout and layer.
struct AssignmentEditor: View {
    let title: String
    let control: Control
    let movement: Bool
    @ObservedObject var model: MapperModel

    private var kinds: [(Assignment.Kind?, String)] {
        if model.profile?.keyboardOnly == true {
            return movement ? [(nil, "Nothing"), (.keys, "Keyboard keys")]
                : [(nil, "Nothing"), (.keys, "Keyboard shortcut"), (.menuItem, "Menu command"), (.streamDeck, "Stream Deck action"), (.shift, "Shift"), (.fine, "Fine"), (.speed, "Wheel speed"), (.bank, "Bank")]
        }
        // Only what this app offers: kinds with an empty list are left out (Thomas: "hide empty ones").
        let c = model.controls, resolve = model.app == "DaVinci Resolve"
        let params = !(c?.parameters.isEmpty ?? true), menus = !(c?.menus.isEmpty ?? true)
        var k: [(Assignment.Kind?, String)] = [(nil, "Nothing")]
        if movement {
            if params { k.append((.parameter, "\(model.app) parameter")) }
            if menus { k.append((.menu, "Menu (step through)")) }
            if resolve { k.append((.element, elementTitle)) }
            k.append((.keys, "Keyboard keys"))
        } else {
            if resolve { k.append((.element, elementTitle)) }
            if !(c?.actions.isEmpty ?? true) { k.append((.action, "Action")) }
            if params { k.append((.reset, "Reset")) }
            if menus { k.append((.menu, "Menu, next item")) }
            if (c?.modes.count ?? 0) > 1 { k.append((.mode, "Switch app mode")) }
            k += [(.keys, "Keyboard shortcut"), (.menuItem, "Menu command"), (.streamDeck, "Stream Deck action"), (.shift, "Shift"), (.fine, "Fine"), (.speed, "Wheel speed"), (.bank, "Bank")]
        }
        // What the control already does stays listed, even if the app's list isn't loaded right now.
        if let t = Self.group(model.assignment(control)?.type), !k.contains(where: { $0.0 == t }) {
            k.append((t, t == .element ? elementTitle : t == .reset ? "Reset" : t.rawValue.capitalized))
        }
        return k
    }

    /// Reset a parameter / ball / ring share one entry in the Does menu.
    static func group(_ t: Assignment.Kind?) -> Assignment.Kind? { t == .resetBall || t == .resetRing ? .reset : t }

    private var elementTitle: String {
        model.app == "DaVinci Resolve" ? "Resolve action" : movement ? "Element panel control" : "Element panel button"
    }

    var body: some View {
        let a = model.assignment(control)
        Card(title: title) {
            Picker("Does", selection: Binding<Assignment.Kind?>(
                get: { Self.group(a?.type) },
                set: { k in if k != Self.group(a?.type) {
                    var b = k.map { $0 == .speed ? Assignment(type: .speed, toggle: true) : $0 == .bank ? Assignment(type: .bank, step: 1) : Assignment(type: $0) }
                    b?.title = a?.title   // the button keeps its display name
                    model.set(b, for: control)
                } })) {
                ForEach(kinds, id: \.1) { Text($0.1).tag($0.0) }
            }
            if let a, Self.group(a.type) == .reset {
                Picker("Resets", selection: Binding(get: { a.type }, set: { t in if t != a.type { model.set(Assignment(type: t), for: control) } })) {
                    Text("Parameter").tag(Assignment.Kind.reset)
                    Text("Ball").tag(Assignment.Kind.resetBall)
                    Text("Ring").tag(Assignment.Kind.resetRing)
                }
                .pickerStyle(.segmented)
            }
            if let a {
                target(a)
                if !movement {
                    HStack {
                        Text("Display name").foregroundStyle(Theme.text2)
                        TextField(Self.label(a, without: true, controls: model.controls), text: Binding(get: { a.title ?? "" }, set: { v in
                            var b = a; b.title = v.isEmpty ? nil : v; model.set(b, for: control)
                        }))
                        .textFieldStyle(.roundedBorder)
                    }
                    .help("Shown on the drawing and the on-screen label instead of the action's name. Leave empty for the action's name.")
                }
                if movement && [.parameter, .menu, .element, .keys].contains(a.type) {
                    SensitivityRow(value: a.sensitivity ?? 1) { v in
                        var b = a; b.sensitivity = v; model.set(b, for: control)
                    }
                    HStack {
                        Text("Acceleration")
                        Slider(value: Binding(get: { a.acceleration ?? 0 }, set: { v in
                            var b = a; b.acceleration = v < 0.02 ? nil : (v * 100).rounded() / 100; model.set(b, for: control)
                        }), in: 0...5)
                        Text(a.acceleration.map { String(format: "%.2f", $0) } ?? "Off").monospacedDigit().frame(width: 40, alignment: .trailing)
                    }
                    .resetOnDoubleClick { var b = a; b.acceleration = nil; model.set(b, for: control) }
                    .help("Sensitivity sets slow, precise moves. Acceleration bends the curve so fast moves go much further. Off = steady.")
                    Toggle("Invert direction", isOn: Binding(get: { a.invert == true }, set: { v in
                        var b = a; b.invert = v ? true : nil; model.set(b, for: control)
                    }))
                }
            }
        }
    }

    @ViewBuilder private func target(_ a: Assignment) -> some View {
        let c = model.controls
        switch a.type {
        case .parameter, .reset:
            ItemPicker(items: (c?.parameters ?? [:]).mapValues(\.name), selected: a.tangentID, savedName: a.name,
                       placeholder: "Choose a parameter") { id, name in
                set(a, id: id, name: name)
                // A knob's push resets its parameter, unless the push already does something else.
                if a.type == .parameter, case .knob(let k) = control {
                    let push = model.assignment(ElementMap.push(ofKnob: k))
                    if push == nil || push?.type == .reset {
                        model.set(Assignment(type: .reset, id: String(format: "0x%08X", id), name: name), for: ElementMap.push(ofKnob: k))
                    }
                }
            }
        case .action:
            ItemPicker(items: c?.actions ?? [:], selected: a.tangentID, savedName: a.name, placeholder: "Choose an action") { set(a, id: $0, name: $1) }
        case .menu:
            ItemPicker(items: c?.menus ?? [:], selected: a.tangentID, savedName: a.name, placeholder: "Choose a menu") { set(a, id: $0, name: $1) }
        case .mode:
            ItemPicker(items: c?.modes ?? [:], selected: a.tangentID, savedName: a.name, placeholder: "Choose a mode") { set(a, id: $0, name: $1) }
        case .resetBall, .resetRing:
            let ring = a.type == .resetRing
            let names: (Int) -> String = ring ? PanelLayout.ringName : PanelLayout.ballName
            Picker(ring ? "Ring" : "Ball", selection: Binding(get: { a.ball ?? 0 }, set: { v in
                var b = a; b.ball = v; b.name = "Reset \(names(v).lowercased())"; model.set(b, for: control)
            })) {
                ForEach(model.wheels, id: \.self) { Text(names($0)).tag($0) }
            }
        case .element:
            // Resolve: pick an action by name; the bridge switches Resolve's page first when needed.
            let actions = ResolveAction.all(model.resolveCatalog).filter { $0.movement == movement }
            ItemPicker(items: Dictionary(uniqueKeysWithValues: actions.enumerated().map { (UInt32($0.offset), $0.element.name) }),
                       selected: actions.firstIndex { $0.panel == a.panel && $0.number == a.number && $0.page == a.page }.map(UInt32.init),
                       savedName: a.name, placeholder: "Choose a Resolve action") { i, name in
                let r = actions[Int(i)]
                var b = a; b.panel = r.panel; b.number = r.number; b.page = r.page; b.name = name
                model.set(b, for: control)
                // A Resolve knob's push (Kb button n, same page) resets it: give the Micro knob's push that too,
                // unless the push already does something else.
                if case .knob(let k) = control, r.panel == "kb" {
                    let push = model.assignment(ElementMap.push(ofKnob: k))
                    if push == nil || push?.name?.hasPrefix("Reset ") == true {
                        model.set(Assignment(type: .element, panel: "kb", number: r.number, page: r.page,
                                             name: "Reset " + (name.components(separatedBy: " · ").last ?? name)), for: ElementMap.push(ofKnob: k))
                    }
                }
            }
            // Raw Element control, for anything not in the list.
            DisclosureGroup("Advanced") {
                Picker("Panel", selection: Binding(get: { a.panel ?? "" }, set: { v in
                    var b = a; b.panel = v; b.number = b.number ?? 0; b.page = nil; b.name = nil; model.set(b, for: control)
                })) {
                    Text("Choose").tag("")
                    ForEach(Self.elementPanels, id: \.0) { Text($0.1).tag($0.0) }
                }
                Stepper(value: Binding(get: { a.number ?? 0 }, set: { v in
                    var b = a; b.number = v; b.page = nil; b.name = nil; model.set(b, for: control)
                }), in: 0...63) {
                    Text("\(movement ? "Encoder" : "Button") \(a.number ?? 0)")
                }
            }
            .font(.caption)
        case .streamDeck:
            let list = model.streamDeckActions
            ItemPicker(items: Dictionary(uniqueKeysWithValues: list.enumerated().map { (UInt32($0.offset), $0.element.name) }),
                       selected: list.firstIndex { $0.id == a.id }.map(UInt32.init), savedName: a.name,
                       placeholder: "Choose a Stream Deck action") { i, name in
                var b = a; b.id = list[Int(i)].id; b.name = name; model.set(b, for: control)
            }
            .onAppear { model.loadStreamDeck() }
            Text(list.isEmpty ? "In Stream Deck, turn on the MCP Deck (Preferences) and put actions on it. Then come back here."
                              : "Fires an action you put on Stream Deck's MCP Deck.")
                .font(.caption).foregroundStyle(Theme.text2)
        case .menuItem:
            let menus = model.appMenus
            ItemPicker(items: Dictionary(uniqueKeysWithValues: menus.enumerated().map { (UInt32($0.offset), $0.element.joined(separator: " › ")) }),
                       selected: menus.firstIndex { $0 == a.menuPath }.map(UInt32.init), savedName: a.name,
                       placeholder: "Choose a menu item") { i, name in
                var b = a; b.menuPath = menus[Int(i)]; b.name = name; model.set(b, for: control)
            }
            .onAppear { model.loadMenus() }
            if menus.isEmpty {
                Text(KeySender.allowed ? "Open \(model.app) to list its menus." : "Allow Panel Hub in Accessibility to read menus.")
                    .font(.caption).foregroundStyle(Theme.text2)
            }
            Text("Works like choosing it in \(model.app)'s menu bar.").font(.caption).foregroundStyle(Theme.text2)
            if !KeySender.allowed {
                Button("Allow Panel Hub in Accessibility") {
                    KeySender.askIfNeeded()
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                }
                .buttonStyle(.link).font(.caption)
            }
        case .keys:
            if movement {
                ForEach(0..<2, id: \.self) { n in
                    HStack {
                        Text(n == 0 ? "Clockwise" : "Counter-clockwise").foregroundStyle(Theme.text2).frame(width: 128, alignment: .leading)
                        ShortcutField(shortcut: a.keys.flatMap { $0.indices.contains(n) && $0[n].code != Shortcut.none ? $0[n] : nil }) { setKey($0, at: n, in: a) }
                    }
                }
            } else {
                ShortcutField(shortcut: a.keys?.first) { setKey($0, at: 0, in: a) }
                Text("Held for as long as the button is held, and repeats like a keyboard key.").font(.caption).foregroundStyle(Theme.text2)
            }
            if !KeySender.allowed {
                Button("Allow Panel Hub in Accessibility to send keys") {
                    KeySender.askIfNeeded()
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                }
                .buttonStyle(.link).font(.caption)
            }
        case .bank:
            Picker("Goes to", selection: Binding(get: { a.step.map { $0 < 0 ? -1 : 0 } ?? (a.bank ?? 1) }, set: { v in
                var b = a
                if v <= 0 { b.step = v < 0 ? -1 : 1; b.bank = nil } else { b.step = nil; b.bank = v }
                model.set(b, for: control)
            })) {
                Text("Next bank").tag(0)
                Text("Previous bank").tag(-1)
                ForEach(1...max(2, model.bankCount), id: \.self) { Text("Bank \($0)").tag($0) }
            }
            Picker("Changes", selection: Binding(get: { a.group ?? "" }, set: { v in
                var b = a; b.group = v.isEmpty ? nil : v; model.set(b, for: control)
            })) {
                Text("Knobs, buttons and balls").tag("")
                Text("Knobs").tag("knobs")
                Text("Buttons").tag("buttons")
                Text("Balls and rings").tag("balls")
            }
            if model.element {
                Picker("On", selection: Binding(get: { a.panel == "all" }, set: { v in
                    var b = a; b.panel = v ? "all" : nil; model.set(b, for: control)
                })) {
                    Text("This panel").tag(false)
                    Text("All panels").tag(true)
                }
            }
            Text(model.bankCount < 2 ? "There's only one bank: add one with the Bank menu in the toolbar."
                 : "Next and previous go round the \(model.bankCount) banks. A control a bank leaves alone does what it does in bank 1.")
                .font(.caption).foregroundStyle(Theme.text2)
        case .shift, .fine, .speed:
            if a.type == .speed {
                Picker("Wheel", selection: Binding(get: { a.ball ?? -1 }, set: { v in
                    var b = a; b.ball = v < 0 ? nil : v; model.set(b, for: control)
                })) {
                    ForEach(model.wheels, id: \.self) { Text(PanelLayout.wheelName($0)).tag($0) }
                    Text("All wheels").tag(-1)
                }
                let speed = a.speed ?? Mapper.wheelSpeedDefault
                HStack {
                    Text("Speed").foregroundStyle(Theme.text2)
                    Slider(value: Binding(get: { speed }, set: { v in
                        var b = a; let r = (v * 20).rounded() / 20
                        b.speed = r == Mapper.wheelSpeedDefault ? nil : r; model.set(b, for: control)
                    }), in: 0.1...5)
                    Text("×" + String(format: "%g", speed)).monospacedDigit().frame(width: 44, alignment: .trailing)
                }
                .resetOnDoubleClick { var b = a; b.speed = nil; model.set(b, for: control) }
                .help("Above 1 the wheel moves faster, below 1 slower")
            }
            Picker("Works", selection: Binding(get: { a.toggle == true }, set: { v in
                var b = a; b.toggle = v ? true : nil; model.set(b, for: control)
            })) {
                Text("While held").tag(false)
                Text("On / off with each press").tag(true)
            }
            if a.type == .fine {
                let speed = model.profile?.fineSpeed ?? Mapper.fineFactor
                HStack {
                    Text("Fine speed").foregroundStyle(Theme.text2)
                    Slider(value: Binding(get: { speed }, set: { v in
                        let r = (v * 100).rounded() / 100
                        model.edit { $0.fineSpeed = r == Mapper.fineFactor ? nil : r }
                    }), in: 0.05...0.9)
                    Text("\(Int((speed * 100).rounded()))%").monospacedDigit().frame(width: 44, alignment: .trailing)
                }
                .resetOnDoubleClick { model.edit { $0.fineSpeed = nil } }
                .help("How fast everything moves while Fine is on, for this app")
            }
            Text(a.type == .shift ? "Controls use the Shift layer while it's on."
                 : a.type == .fine ? "Everything moves slower while it's on." : "The wheel's ball and ring change speed while it's on.")
                .font(.caption).foregroundStyle(Theme.text2)
            if !model.element, PanelReport.ledBit[{ if case .button(let i) = control { return i } else { return -1 } }()] != nil {
                Text("Its light shows when it's on.").font(.caption).foregroundStyle(Theme.text2)
            }
        }
    }

    /// The action's own name, ignoring any display name (placeholder of the Display name field).
    static func label(_ a: Assignment, without: Bool, controls: AppControls?) -> String {
        var b = a; b.title = nil
        return MapperModel.label(b, controls: controls) ?? ""
    }

    static let elementPanels = [("tk", "Element Tk"), ("mf", "Element Mf"), ("kb", "Element Kb"), ("bt", "Element Bt")]

    /// Keys are stored [clockwise, counter-clockwise]; a missing one is kept as an empty placeholder.
    private func setKey(_ s: Shortcut?, at n: Int, in a: Assignment) {
        var keys = a.keys ?? []
        while keys.count <= n { keys.append(Shortcut(code: Shortcut.none, mods: 0, label: "")) }
        keys[n] = s ?? Shortcut(code: Shortcut.none, mods: 0, label: "")
        while let last = keys.last, last.code == Shortcut.none { keys.removeLast() }
        var b = a
        b.keys = keys.isEmpty ? nil : keys
        model.set(b, for: control)
    }

    private func set(_ a: Assignment, id: UInt32, name: String) {
        var b = a
        b.id = String(format: "0x%08X", id)
        b.name = name
        model.set(b, for: control)
    }
}

/// Logarithmic sensitivity slider, x0.05 to x20, 1 = default (stored as nil).
struct SensitivityRow: View {
    let value: Double
    let set: (Double?) -> Void
    var label: String? = "Sensitivity"

    var body: some View {
        HStack(spacing: 8) {
            if let label { Text(label).foregroundStyle(Theme.text2) }
            Slider(value: Binding(get: { log10(value) }, set: { v in
                let s = (pow(10, v) * 100).rounded() / 100
                set(s == 1 ? nil : s)
            }), in: log10(0.05)...log10(20))
            Text(String(format: "×%.2f", value)).monospacedDigit().frame(width: 50, alignment: .trailing)
            Button("1×") { set(nil) }.buttonStyle(.borderless).font(.caption)
        }
        .resetOnDoubleClick { set(nil) }
    }
}

extension View {
    /// Double-click a slider row (the slider or its value) to put it back to its default.
    func resetOnDoubleClick(_ reset: @escaping () -> Void) -> some View {
        contentShape(Rectangle()).simultaneousGesture(TapGesture(count: 2).onEnded(reset))
    }
}

/// A button showing the chosen item; opens a searchable list of the app's items.
struct ItemPicker: View {
    let items: [UInt32: String]
    let selected: UInt32?
    var savedName: String? = nil   // name stored in the preset, shown when the app's list isn't loaded
    let placeholder: String
    let choose: (UInt32, String) -> Void
    @State private var open = false
    @State private var search = ""
    @FocusState private var searchFocused: Bool

    var body: some View {
        Button { open = true } label: {
            HStack {
                Text(selected.flatMap { items[$0] } ?? savedName ?? (selected == nil ? placeholder : "Unknown"))
                    .lineLimit(1)
                Spacer()
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.text2)
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 7).fill(Color.white.opacity(0.06)))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(Theme.cardBorder))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onAppear { if selected == nil && savedName == nil { DispatchQueue.main.async { open = true } } }  // just picked this kind
        .popover(isPresented: $open, arrowEdge: .leading) {
            VStack(spacing: 8) {
                TextField("Search", text: $search).textFieldStyle(.roundedBorder)
                    .focused($searchFocused)
                    .onAppear { DispatchQueue.main.async { searchFocused = true } }
                List(filtered, id: \.0) { id, name in
                    Button {
                        choose(id, name)
                        open = false
                    } label: {
                        Text(name).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                if items.isEmpty {
                    Text("No list yet: launch the app once with Panel Hub running.").font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(10)
            .frame(width: 380, height: 420)
        }
    }

    private var filtered: [(UInt32, String)] {
        let words = search.lowercased().split(separator: " ")
        return items.filter { _, n in words.allSatisfy { n.lowercased().contains($0) } }
            .sorted { $0.value.localizedStandardCompare($1.value) == .orderedAscending }
            .map { ($0.key, $0.value) }
    }
}

/// Keeps one mapping window, reopened from the menu.
final class MapperWindow: NSObject, NSWindowDelegate {
    static let toolbarHeight: CGFloat = 40
    static let titleBar = NSWindow.frameRect(forContentRect: NSRect(x: 0, y: 0, width: 100, height: 100), styleMask: [.titled]).height - 100
    static let footerHeight: CGFloat = 22, footerGap: CGFloat = 18
    static let inspectorWidth: CGFloat = 370
    static let minWidth: CGFloat = 1080

    /// Window height for a width: the drawing fills the space left of the inspector, no dark margins.
    static func height(forWidth w: CGFloat) -> CGFloat {
        let drawing = (w - inspectorWidth - 40) * PanelLayout.size.height / PanelLayout.size.width
        return (titleBar + toolbarHeight + 1 + 20 + drawing + footerGap + footerHeight + footerGap).rounded()  // window frame height
    }

    /// Cmd-Tab away lets go of Cmd in another app: don't leave the drawing stuck on the panel's own labels.
    /// Closing Mapping ends Emulate Panel, so Tangent Hub gets its place back unless the real panel is there.
    func windowWillClose(_ n: Notification) { model?.emulate = false }

    func windowDidResignKey(_ n: Notification) {
        if model?.peek == true { model?.peek = false }
        shiftTap = false
    }
    /// Shift went down alone and nothing else happened yet: its release locks or unlocks the Shift layer.
    private var shiftTap = false

    func windowWillResize(_ sender: NSWindow, to size: NSSize) -> NSSize {
        let w = max(size.width, Self.minWidth)
        return NSSize(width: w, height: Self.height(forWidth: w))
    }

    private var window: NSWindow?
    private(set) var model: MapperModel?

    var isVisible: Bool { window?.isVisible == true }

    func show(store: PresetStore, app: String) {
        if window == nil {
            let m = MapperModel(store: store, app: app)
            model = m
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: Self.height(forWidth: 1180)),
                             styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.title = "Panel Hub"
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.delegate = self
            w.appearance = NSAppearance(named: .darkAqua)
            w.backgroundColor = NSColor(red: 0.075, green: 0.08, blue: 0.09, alpha: 1)
            w.isReleasedWhenClosed = false
            w.contentView = MapperHostingView(model: m, rootView: MapperView(model: m, store: store))
            w.center()
            w.setFrameAutosaveName("PanelHubMapper")
            let width = max(w.frame.width, Self.minWidth)   // a saved frame may predate the fixed proportions
            w.setFrame(NSRect(origin: w.frame.origin, size: NSSize(width: width, height: Self.height(forWidth: width))), display: false)
            DockPresence.track(w)
            window = w
            // Pressing Shift alone on the keyboard locks the Shift layer, the next press unlocks it (Thomas,
            // 4 Dec 2026). Cmd+Shift+M or Shift+Delete don't count. Cmd alone shows the panel's own labels,
            // and leaves the Shift lock as it is.
            NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] e in
                guard let self, e.window === self.window, let m = self.model, !ShortcutField.recording else { return e }
                let mods = e.modifierFlags.intersection([.shift, .command, .control, .option])
                if mods == .shift { self.shiftTap = true }
                else if mods.isEmpty {
                    if self.shiftTap, !(self.window?.firstResponder is NSText) { m.shift.toggle() }
                    self.shiftTap = false
                }
                else { self.shiftTap = false }
                if m.peek != (mods == .command) { m.peek = mods == .command }
                return e
            }
            // Delete / Backspace clears the selected control; Cmd-Z / Cmd-Shift-Z undo and redo
            // (not while typing in a field, which has its own).
            NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
                guard let self, let w = self.window, e.window === w else { return e }
                self.shiftTap = false
                guard !ShortcutField.recording, !(w.firstResponder is NSText), let m = self.model, !m.emulate else { return e }
                let mods = e.modifierFlags.intersection([.shift, .command, .control, .option])
                if e.keyCode == 6, mods == .command || mods == [.command, .shift] {  // Z
                    if mods.contains(.shift) { m.redo() } else { m.undo() }
                    return nil
                }
                guard e.keyCode == 51 || e.keyCode == 117 else { return e }
                m.clearSelected()
                return nil
            }
        } else if let m = model, !app.isEmpty, m.app != app {
            m.app = app
        } else {
            model?.refreshControls()
        }
        DockPresence.show()
        window?.makeKeyAndOrderFront(nil)
        DispatchQueue.main.async { [weak self] in self?.window?.makeFirstResponder(nil) }  // nothing highlighted on open
        window?.makeFirstResponder(nil)   // nothing highlighted when it opens
    }
}

/// Used as a panel, the first click on the window presses the control instead of only bringing Panel Hub
/// forward, so Resolve can stay in front between presses.
final class MapperHostingView: NSHostingView<MapperView> {
    private weak var model: MapperModel?
    init(model: MapperModel, rootView: MapperView) { self.model = model; super.init(rootView: rootView) }
    required init(rootView: MapperView) { super.init(rootView: rootView) }
    @MainActor required dynamic init?(coder: NSCoder) { fatalError() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { model?.emulate == true || super.acceptsFirstMouse(for: event) }
}

/// Icon of the app a mapping is for: by bundle ID (keyboard apps), else a running or installed app with that name.
struct AppIcon: View {
    let app: String
    let bundleID: String?

    var body: some View {
        if let icon = Self.icon(app, bundleID) {
            Image(nsImage: icon).resizable().frame(width: 26, height: 26).help(app)
        } else {
            Image(systemName: "app.dashed").font(.system(size: 20)).foregroundStyle(Theme.text2).frame(width: 26, height: 26)
        }
    }

    static func icon(_ app: String, _ bundleID: String?) -> NSImage? {
        let ws = NSWorkspace.shared
        if let id = bundleID, let url = ws.urlForApplication(withBundleIdentifier: id) { return ws.icon(forFile: url.path) }
        guard app != Profile.anyApp, !app.isEmpty else { return nil }
        let running = ws.runningApplications  // exact name first, so "Livegrade" isn't shown as Livegrade Frontier
        if let r = running.first(where: { $0.localizedName == app }) ?? running.first(where: { $0.localizedName?.hasPrefix(app) == true }),
           let i = r.icon { return i }
        let path = "/Applications/\(app).app"
        return FileManager.default.fileExists(atPath: path) ? ws.icon(forFile: path) : nil
    }
}
