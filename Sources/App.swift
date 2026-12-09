import AppKit
import Combine
import ServiceManagement
import SwiftUI

@main
enum Main {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let panel = Panel()
    private let element = ElementPanels()
    /// Without the Micro, Panel Hub takes the Element only while this is on (menu bar menu). Off by default.
    private var elementSwitch = UserDefaults.standard.bool(forKey: "elementThroughPanelHub") {
        didSet { UserDefaults.standard.set(elementSwitch, forKey: "elementThroughPanelHub"); update() }
    }
    private let hub = HubServer()
    private let remote = Remote()
    private var mapper = Mapper()
    /// The Element's own mapping engine: its own Shift and Fine (Thomas, 8 Dec 2026).
    private var elementMapper = AppDelegate.newElementMapper()
    private static func newElementMapper() -> Mapper { var m = Mapper(); m.element = true; return m }
    private var lastElementTarget: String?
    private var storeWatch: AnyCancellable?
    private let store = PresetStore()
    private let mapperWindow = MapperWindow()
    private var profiles: [String: Profile] { store.profiles }
    private var activeLink: AppLink?
    private var statusItem: NSStatusItem!
    private var paused = UserDefaults.standard.bool(forKey: "paused") {
        didSet {
            UserDefaults.standard.set(paused, forKey: "paused")
            panel.active = !paused  // paused: the panel sleeps (backlight and LEDs off) until resumed
            if paused { KeySender.stopRepeats() }
            update()
        }
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        panel.active = !paused  // a pause survives a relaunch: leave the panel asleep
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        if !UserDefaults.standard.bool(forKey: "loginAsked") {  // start at login by default, once
            UserDefaults.standard.set(true, forKey: "loginAsked")
            try? SMAppService.mainApp.register()
        }
        MainMenu.install(about: #selector(openAbout), mapping: #selector(openMapper), updates: #selector(checkForUpdates), target: self)
        store.prepare()
        Updater.shared.start()

        panel.onConnect = { [weak self] c in self?.panelChanged(c) }
        panel.onEvent = { [weak self] e in self?.route(e) }
        panel.onBattery = { [weak self] in self?.refreshIcon() }  // tooltip; the menu reads it when opened
        element.onPresence = { [weak self] in self?.elementChanged() }
        element.onEvent = { [weak self] e in self?.routeElement(e) }
        hub.onDisplay = { [weak self] link, panel, display, line in self?.appWroteDisplay(link, panel, display, line) }
        hub.onChange = { [weak self] in self?.linksChanged() }
        // An edited Element preset changes the names on the Element's displays.
        storeWatch = store.objectWillChange.sink { [weak self] _ in DispatchQueue.main.async { self?.refreshElementDisplays() } }
        remote.handle = { [weak self] in self?.remoteCommand($0) ?? ["ok": false] }
        remote.start()
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(appActivated(_:)), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        // Release the panel while the Mac sleeps: kept awake, it reconnects over Bluetooth and wakes the Mac every few minutes.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            self?.panel.active = false
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.panel.active = !self.paused
        }
        update()
        if CommandLine.arguments.contains("--mapping") { openMapper() }  // open -a "Panel Hub" --args --mapping
    }

    func applicationWillTerminate(_ n: Notification) {
        panel.release()
        element.active = false
        hub.stop()
        Handoff.giveBack()
    }

    // MARK: State

    /// A panel that drops for a moment (Bluetooth, Mac sleep) keeps the Hub ours this long: restarting it
    /// disconnects Livegrade, which never reconnects by itself.
    static let dropGrace: TimeInterval = 20
    private var dropTimer: Timer?

    private func panelChanged(_ connected: Bool) {
        if !connected { KeySender.stopRepeats() }  // a held button's release won't come
        dropTimer?.invalidate()
        dropTimer = nil
        if !connected && hub.running && !paused {
            dropTimer = Timer.scheduledTimer(withTimeInterval: Self.dropGrace, repeats: false) { [weak self] _ in
                self?.dropTimer = nil
                self?.update()
            }
        }
        update()
    }

    /// The Element unplugged: same grace as the Micro.
    private var elementDropTimer: Timer?
    private var elementWasPresent = false

    private func elementChanged() {
        let present = !element.present.isEmpty
        elementDropTimer?.invalidate(); elementDropTimer = nil
        if elementWasPresent && !present && hub.running && !paused {
            elementDropTimer = Timer.scheduledTimer(withTimeInterval: Self.dropGrace, repeats: false) { [weak self] _ in
                self?.elementDropTimer = nil
                self?.update()
            }
        }
        elementWasPresent = present
        update()
        refreshElementDisplays()
    }

    /// Take over from Tangent Hub while the Micro is plugged in (or just dropped), Mapping's drawing is used as a
    /// panel, or the Element is in and "Element through Panel Hub" is on, and we're not paused. With the Micro in, the Element is ours too.
    private func update() {
        let micro = panel.connected || dropTimer != nil
        let elementIn = !element.present.isEmpty || elementDropTimer != nil
        let wanted = (micro || emulating || (elementSwitch && elementIn)) && !paused
        if wanted && !hub.running {
            Handoff.takeOver()
            hub.start()
            element.active = true
            refreshElementDisplays()
        } else if wanted && hub.running && !element.active {
            element.active = true
            refreshElementDisplays()
        } else if !wanted && hub.running {
            element.active = false
            hub.stop()
            Handoff.giveBack()
        } else if !wanted && !hub.running && Handoff.tangentInstalled && !Handoff.realHubLoaded {
            Handoff.giveBack()  // e.g. after a crash of an earlier run
        }
        refreshIcon()
    }

    private func linksChanged() {
        hub.links.forEach { store.adopt($0.name) }
        mapperWindow.model?.refreshControls()
        mapperWindow.model?.connectedApps = hub.links.map(\.name)
        if let a = activeLink, !hub.links.contains(where: { $0 === a }) { activeLink = nil }
        if activeLink == nil { activeLink = frontmostLink() ?? hub.links.last }
        refreshIcon()
        refreshElementDisplays()
        refreshLEDs()  // e.g. the app changed mode
    }

    /// The real Hub follows the frontmost app; keep the last one when an unconnected app comes forward.
    @objc private func appActivated(_ n: Notification) {
        if let l = frontmostLink(), l !== activeLink { activeLink = l; refreshIcon(); refreshElementDisplays() }
        refreshLEDs()
        // Mapping follows the app the panel drives; not when Panel Hub itself comes forward (you're editing).
        guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier != Bundle.main.bundleIdentifier else { return }
        lastFrontProfile = currentProfileName
        if mapperWindow.isVisible, let m = mapperWindow.model, m.app != lastFrontProfile, !lastFrontProfile!.isEmpty {
            m.app = lastFrontProfile!
        }
        syncMapperShift()
    }
    /// The preset the panel drove when another app was last in front, for opening Mapping from Panel Hub itself.
    private var lastFrontProfile: String?

    private func refreshLEDs() {
        let t = paused ? nil : target()
        panel.leds = t.map { mapper.leds(profile: $0.profile, mode: $0.link?.mode) } ?? 0
    }

    private func frontmostLink() -> AppLink? {
        guard let name = NSWorkspace.shared.frontmostApplication?.localizedName?.lowercased() else { return nil }
        // shortcut: matched by name (no PID on a TCP peer); fine while app names start with their Tangent name
        // the longest name that matches: "Livegrade Frontier" before "Livegrade"
        return hub.links.filter { !$0.name.isEmpty && name.hasPrefix($0.name.lowercased()) }.max { $0.name.count < $1.name.count }
    }

    /// Which preset the panel drives (agreed 2026-12-01): the front app's own preset; else the last Tangent
    /// app that was in front; "Any Other App" only when no Tangent app is connected.
    private func target() -> (profile: Profile, link: AppLink?)? {
        let link = hub.running ? activeLink : nil
        if let l = link, l === frontmostLink(), let p = profiles[l.name] { return (p, l) }
        if let id = NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
           let p = profiles.values.first(where: { $0.bundleID == id }) { return (p, nil) }
        if let l = link { return profiles[l.name].map { ($0, l) } }
        return profiles[Profile.anyApp].map { ($0, nil) }
    }
    private var lastTarget: String?

    /// `to`: the drawing in Mapping used as a panel drives the app Mapping shows, not the app in front.
    private func route(_ e: PanelEvent, to forced: (profile: Profile, link: AppLink?)? = nil) {
        let t = forced ?? (paused ? nil : target())
        if t?.profile.app != lastTarget {  // another app's preset: let go of its keys, start clean
            mapper.releaseKeys()
            sendKeys()
            mapper = Mapper()
            lastTarget = t?.profile.app
        }
        guard let t else { panel.leds = 0; touchMapper(e, nil, element: false); return }
        mapper.resolvePage = elementMapper.resolvePage
        for msg in mapper.handle(e, profile: t.profile, mode: t.link?.mode, controls: t.link?.controls) { t.link?.send(msg) }
        elementMapper.resolvePage = mapper.resolvePage
        touchMapper(e, t.profile.app, element: false)
        // Keys land in the front app: no new presses when the preset is a Tangent app in the background
        // From the drawing: Panel Hub is in front, so keys would land in Mapping itself (Delete clears a control)
        if forced != nil || (t.link != nil && t.link !== frontmostLink()) { mapper.keyPresses.removeAll { $0.down } }
        sendKeys()
        panel.leds = mapper.leds(profile: t.profile, mode: t.link?.mode)
        showOverlay(e, t)
    }

    /// Mouse on Mapping's drawing, as if on the panel (Thomas, 5 Dec 2026).
    private var emulating: Bool { mapperWindow.model?.emulate == true }
    private func emulate(_ e: PanelEvent) {
        guard let m = mapperWindow.model, let p = profiles[m.app] else { return }
        route(e, to: (p, hub.links.first { $0.name == m.app }))
    }

    // MARK: Element

    static let resolve = "DaVinci Resolve"

    /// The Element goes to the app Panel Hub drives (activeLink) through its Element preset. A control the preset
    /// doesn't remap passes straight through to Resolve, as with Tangent Hub; other apps get only what's remapped
    /// (Livegrade and Silverstack get Pomfort's Element maps in phase 4).
    private func routeElement(_ e: ElementEvent) {
        guard hub.running, !paused, let link = activeLink, let pe = ElementMap.event(e) else { return }
        let key = Profile.key(link.name, element: true)
        if key != lastElementTarget {  // another app: let go of its keys, start clean
            elementMapper.releaseKeys()
            sendKeys(&elementMapper, app: lastElementTarget.map { PresetStore.split($0).app })
            elementMapper = Self.newElementMapper()
            lastElementTarget = key
        }
        let wasShifted = elementMapper.shiftHeld > 0, wasBanks = (elementMapper.banks, elementMapper.allBanks)
        if let profile = store.current(key), elementMapper.handles(pe, profile: profile, mode: link.mode) {
            elementMapper.resolvePage = mapper.resolvePage
            for msg in elementMapper.handle(pe, profile: profile, mode: link.mode, controls: link.controls) { link.send(msg) }
            mapper.resolvePage = elementMapper.resolvePage
            if link !== frontmostLink() { elementMapper.keyPresses.removeAll { $0.down } }
            sendKeys(&elementMapper, app: link.name)
        } else if link.name == Self.resolve && e.unit == 1 {  // Resolve knows one panel of each kind
            switch e.kind {
            case .button(let n, let pressed):
                link.send(Hub.frame(pressed ? Hub.buttonDown : Hub.buttonUp, [.u32(e.panel.hubID), .u32(UInt32(n))]))
                if e.panel == .bt && pressed { mapper.forgetResolvePage(); elementMapper.forgetResolvePage() }  // page unknown now
            case .encoder(let n, let delta):
                link.send(Hub.frame(Hub.encoderChange, [.u32(e.panel.hubID), .u32(UInt32(n)), .f32(Float(delta))]))
            }
        }
        // Shift and banks relabel the displays
        if (elementMapper.shiftHeld > 0) != wasShifted || wasBanks != (elementMapper.banks, elementMapper.allBanks) { refreshElementDisplays() }
        touchMapper(pe, link.name, element: true)
    }

    private func appWroteDisplay(_ link: AppLink, _ panelID: UInt32, _ display: Int, _ line: Int) {
        guard element.active, link === activeLink, let p = ElementPanel(hubID: panelID) else { return }
        let u = ElementUnit(panel: p, unit: 1)
        let lines = elementLines(u, display: display)
        element.show(u, display: display, line: line, lines[line])
        mirror(u, display, lines)
    }

    /// The Element drawing in Mapping shows what the displays show.
    private func mirror(_ u: ElementUnit, _ display: Int, _ lines: [[UInt8]]) {
        guard mapperWindow.isVisible, let m = mapperWindow.model else { return }
        let key = MapperModel.displayKey(u, display)
        if m.elementDisplays[key] != lines { m.elementDisplays[key] = lines }
    }

    /// Redraw every Element display.
    private func refreshElementDisplays() {
        guard element.active else { return }
        // Plugged-in panels, plus unit 1 of each kind so the drawing in Mapping shows Resolve's text
        for u in element.present.union(ElementPanel.allCases.map { ElementUnit(panel: $0, unit: 1) }) {
            for d in 0..<u.panel.displays {
                let lines = elementLines(u, display: d)
                element.show(u, display: d, lines)
                mirror(u, d, lines)
            }
        }
    }

    /// What one Element display shows: Resolve's own text (else Panel Hub's screen on the Tk), with the names of
    /// remapped Bt buttons, Kb knobs and Mf buttons in their slots, cut to 10 characters. While the Element's
    /// Shift is on, controls with a Shift function show that one; the others keep their label.
    private func elementLines(_ u: ElementUnit, display d: Int) -> [[UInt8]] {
        let p = u.panel
        let link = activeLink
        var lines: [[UInt8]] = Array(repeating: [], count: ElementReport.lines)
        let profile = link.flatMap { store.current(Profile.key($0.name, element: true)) }
        if let link, link.name == Self.resolve {
            if u.unit == 1 { lines = link.displayLines(p, display: d) }
        } else if p == .tk && u.unit == 1 && d == 0 {
            let remapped = profile?.layouts.values.contains { !$0.controls.isEmpty || !($0.shift ?? [:]).isEmpty } == true
            let status = link.map { remapped ? $0.name : "\($0.name): no Element map yet" } ?? "Waiting for an app"
            lines = ["", ElementReport.centred("Panel Hub"), "", ElementReport.centred(status)].map(ElementReport.bytes)
        }
        guard d == 0, let link, let layout = profile?.layout(mode: link.mode) else { return lines }
        // Shift and banks only count while this app's preset is the one the Element drives
        let state = lastElementTarget == profile?.storeKey ? elementMapper : Self.newElementMapper()
        for row in 0..<4 {
            var labels: [Int: String] = [:]
            for column in 0..<3 {
                guard let c = ElementMap.slot(p, unit: u.unit, row: row, column: column),
                      let a = state.assignment(c, layout: layout),
                      let label = MapperModel.label(a, controls: link.controls) else { continue }
                labels[column] = ElementMap.short(label)
            }
            if !labels.isEmpty { lines[row + 1] = ElementMap.relabel(lines[row + 1], labels) }
        }
        return lines
    }

    /// One Shift state (Thomas, 4 Dec 2026): Mapping's Shift layer, the bridge's Shift and the panel's Shift LED
    /// always agree, while Mapping shows the app the panel drives.
    /// The Element's mapping follows the app Panel Hub drives (activeLink), the Micro's the target preset.
    private func drivesMapperApp() -> Bool {
        guard mapperWindow.isVisible, let m = mapperWindow.model, !paused else { return false }
        if m.element { return hub.running && activeLink?.name == m.app }
        return target()?.profile.app == m.app
    }

    /// Bridge to Mapping.
    private func syncMapperShift() {
        guard drivesMapperApp(), let m = mapperWindow.model else { return }
        let on = (m.element ? elementMapper : mapper).shiftHeld > 0
        if m.shift != on { m.shift = on }
    }

    /// Mapping to bridge (toolbar switch, Shift key tap): the bridge's controls and the LED follow.
    private func mapperShifted(_ on: Bool) {
        guard drivesMapperApp() else { return }
        if mapperWindow.model?.element == true {
            guard (elementMapper.shiftHeld > 0) != on, let link = activeLink else { return }
            let key = Profile.key(link.name, element: true)
            if key != lastElementTarget { elementMapper = Self.newElementMapper(); lastElementTarget = key }
            elementMapper.shiftHeld = on ? 1 : 0
            refreshElementDisplays()
            return
        }
        guard (mapper.shiftHeld > 0) != on else { return }
        if target()?.profile.app != lastTarget {  // same reset route() does for a new preset
            mapper.releaseKeys(); sendKeys(); mapper = Mapper(); lastTarget = target()?.profile.app
        }
        mapper.shiftHeld = on ? 1 : 0
        refreshLEDs()
    }

    /// A touch selects the control in Mapping. When the bridge drives the app shown there, Mapping's
    /// Shift layer follows the bridge's own Shift.
    /// Touching the other panel (Micro or Element) shows that panel in Mapping.
    private func touchMapper(_ e: PanelEvent, _ driven: String?, element fromElement: Bool) {
        guard mapperWindow.isVisible, let m = mapperWindow.model else { return }
        if m.element != fromElement {
            let clear: Bool
            switch e {
            case .button(_, let pressed): clear = pressed
            case .move(_, let amount): clear = abs(amount) > 1
            }
            guard m.touchSelects, clear, !fromElement || m.canElement else { return }
            m.element = fromElement
        }
        let state = fromElement ? elementMapper : mapper
        m.touched(e, bridgeShift: driven == m.app ? state.shiftHeld > 0 : nil)
        // A Bank button: Mapping shows the bank it went to
        guard driven == m.app, let layout = m.profile?.layout(mode: fromElement ? activeLink?.mode : target()?.link?.mode) else { return }
        let c: Control
        switch e {
        case .button(let i, let pressed): guard pressed else { return }; c = .button(i)
        case .move(let x, let amount): guard abs(amount) > 1 else { return }; c = x
        }
        guard state.assignment(c, layout: layout)?.type == .bank, let bank = state.lastBank else { return }
        if m.bank != bank, bank <= layout.bankCount { m.bank = bank }
    }

    /// Name of the touched control in the on-screen pill (presses and moves).
    private func showOverlay(_ e: PanelEvent, _ t: (profile: Profile, link: AppLink?)) {
        let c: Control
        switch e {
        case .button(let i, let pressed): guard pressed else { return }; c = .button(i)
        case .move(let m, let amount): guard abs(amount) > 0 else { return }; c = m
        }
        guard t.profile.label != false else { return }
        switch c {
        case .ballX, .ballY, .ring: if t.profile.labelBallsRings == false { return }
        default: break
        }
        guard let layout = t.profile.layout(mode: t.link?.mode), let a = mapper.assignment(c, layout: layout),
              var title = MapperModel.label(a, controls: t.link?.controls) else { return }
        if a.type == .bank, let n = mapper.lastBank { title = MapperModel.bankName(a) + ": bank \(n)" }
        switch c {
        case .ballX, .ballY:  // X and Y alternate: show the wheel's name so the label stays steady
            if let id = a.tangentID, let w = t.link?.controls?.wheels.first(where: { $0.members.prefix(2).contains(id) }) { title = w.name }
        default: break
        }
        Overlay.shared.show(title)
    }

    private func sendKeys() { sendKeys(&mapper, app: lastTarget) }

    /// Send a mapper's keys and menu commands (to `app`'s menu bar), then clear them.
    private func sendKeys(_ m: inout Mapper, app: String?) {
        m.keyPresses.forEach(KeySender.post)
        m.keyPresses = []
        if !m.menuPresses.isEmpty, let name = app,
           let running = AppMenus.running(profiles[name] ?? Profile(app: name, layouts: [:])) {
            m.menuPresses.forEach { AppMenus.press($0, in: running) }
        }
        m.menuPresses = []
        m.streamDeckPresses.forEach(StreamDeckMCP.execute)
        m.streamDeckPresses = []
    }

    // MARK: Stream Deck plugin (Remote port)

    static let appInFront = "App in front"
    /// Panel Hub functions a Stream Deck key can run.
    static let functions = ["Next preset", "Previous preset", "Shift", "Fine", "Pause", "Open Mapping"]

    /// The app a Stream Deck key names: a connected Tangent app, or the one the Micro drives for "App in front".
    private func remoteLink(_ app: String?) -> AppLink? {
        guard let app, app != Self.appInFront else { return hub.running && !paused ? target()?.link : nil }
        return hub.links.first { $0.name == app }
    }

    /// The running app a menu command key names. "App in front" follows the Micro's rule; Any Other App means the app in front.
    private func remoteMenuApp(_ app: String?) -> NSRunningApplication? {
        guard let app, app != Self.appInFront else {
            guard let p = target()?.profile, p.app != Profile.anyApp else { return NSWorkspace.shared.frontmostApplication }
            return AppMenus.running(p)
        }
        return AppMenus.running(store.current(app) ?? Profile(app: app, layouts: [:]))
    }
    /// Menu paths travel as JSON arrays of titles: ["File","Export","ProRes"].
    private static func menuID(_ path: [String]) -> String {
        (try? JSONSerialization.data(withJSONObject: path)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }

    private func remoteControls(_ app: String?) -> (name: String, controls: AppControls?)? {
        let link = remoteLink(app)
        guard let name = link?.name ?? (app == Self.appInFront ? nil : app) else { return nil }
        return (name, link?.controls ?? UserDefaults.standard.string(forKey: "controlsPath.\(name)").flatMap { AppControls.load(folder: $0) })
    }

    /// Resolve actions travel as "panel:number:page" ("kb:3:0,1"); number may be empty ("Open page").
    private static func resolveID(_ r: ResolveAction) -> String {
        "\(r.panel):\(r.number.map(String.init) ?? ""):\((r.page ?? []).map(String.init).joined(separator: ","))"
    }
    private static func resolveAssignment(_ id: String, name: String?) -> Assignment? {
        let p = id.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard p.count == 3 else { return nil }
        let page = p[2].split(separator: ",").compactMap { Int($0) }
        return Assignment(type: .element, panel: p[0], number: Int(p[1]), page: page.isEmpty ? nil : page, name: name)
    }

    /// What a Stream Deck key or dial asks for, as an assignment. kind: action, reset, mode, menu, parameter, resolve.
    private func remoteAssignment(_ r: [String: Any]) -> Assignment? {
        let kind = r["kind"] as? String ?? "", item = r["item"] as? String ?? ""
        let sensitivity = r["sensitivity"] as? Double
        if kind == "resolve" || kind == "resolveKnob" { var a = Self.resolveAssignment(item, name: r["name"] as? String); a?.sensitivity = sensitivity; return a }
        guard let type = ["action": Assignment.Kind.action, "reset": .reset, "mode": .mode, "menu": .menu, "parameter": .parameter][kind],
              UInt32(hex: item) != nil else { return nil }
        return Assignment(type: type, id: item, sensitivity: sensitivity, nudge: r["nudge"] as? Double)
    }

    /// One remote command (see Remote.swift). Replies always carry "ok".
    private func remoteCommand(_ r: [String: Any]) -> [String: Any] {
        let app = r["app"] as? String
        switch r["cmd"] as? String {
        case "apps":
            let connected = hub.links.map(\.name).filter { !$0.isEmpty }
            let others = store.apps.filter { !connected.contains($0) && $0 != Profile.anyApp }  // keyboard apps too: menu commands
            return ["ok": true, "apps": [Self.appInFront] + connected + others.sorted(), "connected": connected]
        case "items":
            let kind = r["kind"] as? String ?? ""
            if kind == "function" { return ["ok": true, "items": Self.functions.map { ["id": $0, "name": $0] }] }
            if kind == "menuItem" {
                guard let running = remoteMenuApp(app) else { return ["ok": true, "items": [], "listed": false] }
                return ["ok": true, "items": AppMenus.read(running).map { ["id": Self.menuID($0), "name": $0.joined(separator: " › ")] }, "listed": true]
            }
            let name = app == Self.appInFront ? remoteLink(app)?.name : app
            if kind == "resolve" || kind == "resolveKnob" {
                guard name == "DaVinci Resolve" || app == Self.appInFront else { return ["ok": true, "items": []] }
                let list = ResolveAction.all(ResolveCatalog.load()).filter { $0.movement == (kind == "resolveKnob") }
                return ["ok": true, "items": list.map { ["id": Self.resolveID($0), "name": $0.name] }]
            }
            let c = remoteControls(app)?.controls
            let pairs: [(UInt32, String)]
            switch kind {
            case "action": pairs = (c?.actions ?? [:]).map { ($0.key, $0.value) }
            case "mode": pairs = (c?.modes ?? [:]).map { ($0.key, $0.value) }
            case "menu": pairs = (c?.menus ?? [:]).map { ($0.key, $0.value) }
            default: pairs = (c?.parameters ?? [:]).map { ($0.key, $0.value.name) }
            }
            let items = pairs.sorted { $0.1.localizedStandardCompare($1.1) == .orderedAscending }
                .map { ["id": String(format: "0x%08X", $0.0), "name": $0.1] }
            return ["ok": true, "items": items, "listed": c != nil]
        case "press" where r["kind"] as? String == "menuItem":
            guard r["down"] as? Bool ?? true else { return ["ok": true] }
            guard KeySender.allowed else { KeySender.askIfNeeded(); return ["ok": false, "error": "Allow Panel Hub in Accessibility"] }
            guard let running = remoteMenuApp(app) else { return ["ok": false, "error": "\(app ?? "The app") isn't running"] }
            guard let data = (r["item"] as? String)?.data(using: .utf8),
                  let path = (try? JSONSerialization.jsonObject(with: data)) as? [String], !path.isEmpty else { return ["ok": false, "error": "Nothing chosen"] }
            return ["ok": AppMenus.press(path, in: running)]
        case "press", "turn", "reset":
            guard let link = remoteLink(app) else { return ["ok": false, "error": "\(app ?? "The app") isn't connected"] }
            guard var a = remoteAssignment(r) else { return ["ok": false, "error": "Nothing chosen"] }
            let profile = store.current(link.name) ?? Profile(app: link.name, layouts: [:])
            var frames: [Data] = []
            switch r["cmd"] as? String {
            case "turn":
                // shortcut: 1 dial tick = 64 Micro knob counts (1/64 turn); tune with the dial's sensitivity
                let ticks = r["ticks"] as? Int ?? 0
                frames = mapper.run(a, event: .move(.knob(15), ticks * 64 * Int(PanelReport.knobStep)), profile: profile, controls: link.controls)
            case "reset":  // dial push: a parameter resets; a Resolve knob presses its own Kb button (its reset)
                if a.type == .element && a.panel != "kb" { return ["ok": true] }  // wheels, transport: no reset button
                if a.type == .parameter { a.type = .reset }
                frames = mapper.run(a, event: .button(63, pressed: true), profile: profile, controls: link.controls)
                    + mapper.run(a, event: .button(63, pressed: false), profile: profile, controls: link.controls)
            default:
                frames = mapper.run(a, event: .button(63, pressed: r["down"] as? Bool ?? true), profile: profile, controls: link.controls)
            }
            frames.forEach(link.send)
            return ["ok": true]
        case "value":
            guard let link = remoteLink(app), let id = (r["item"] as? String).flatMap(UInt32.init(hex:)) else { return ["ok": false] }
            let p = link.controls?.parameters[id]
            var out: [String: Any] = ["ok": true, "name": p?.name ?? ""]
            if let v = link.values[id] { out["value"] = Double(v) }
            if let p { out["min"] = p.min; out["max"] = p.max }
            return out
        case "function":
            return remoteFunction(r["item"] as? String ?? "")
        default:
            return ["ok": false, "error": "unknown command"]
        }
    }

    private func remoteFunction(_ name: String) -> [String: Any] {
        switch name {
        case "Next preset", "Previous preset":
            guard let app = target()?.profile.app else { return ["ok": false, "error": "No preset in use"] }
            let names = store.names(app)
            guard let current = store.current(app)?.name, let i = names.firstIndex(of: current), names.count > 1 else { return ["ok": true, "title": names.first ?? ""] }
            let next = names[(i + (name == "Next preset" ? 1 : names.count - 1)) % names.count]
            store.select(app, next)
            mapperWindow.model?.objectWillChange.send()
            Overlay.shared.show("\(app): \(next)")
            return ["ok": true, "title": next]
        case "Shift":
            mapper.shiftHeld = mapper.shiftHeld > 0 ? 0 : 1
            refreshLEDs()
            syncMapperShift()
            return ["ok": true, "on": mapper.shiftHeld > 0]
        case "Fine":
            mapper.fineHeld = mapper.fineHeld > 0 ? 0 : 1
            refreshLEDs()
            return ["ok": true, "on": mapper.fineHeld > 0]
        case "Pause":
            paused.toggle()
            return ["ok": true, "on": paused]
        case "Open Mapping":
            openMapper()
            NSApp.activate(ignoringOtherApps: true)
            return ["ok": true]
        default:
            return ["ok": false, "error": "unknown function"]
        }
    }

    // MARK: Menu bar

    private func refreshIcon() {
        mapperWindow.model?.panelConnected = panel.connected
        mapperWindow.model?.battery = panel.battery
        guard let button = statusItem?.button else { return }
        let appOn = activeLink != nil && hub.running
        button.image = Self.icon(color: appOn ? .systemGreen : nil)
        button.alphaValue = (panel.connected || emulating || element.active) && !paused ? 1 : 0.4
        button.toolTip = statusLines().joined(separator: "\n")
    }

    /// A trackball in its ring: a solid ring band, a gap, then the ball with a small highlight.
    static func icon(color: NSColor?) -> NSImage {
        let img = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { r in
            (color ?? .black).set()
            let ring = NSBezierPath(ovalIn: r.insetBy(dx: 0.5, dy: 0.5))
            ring.append(NSBezierPath(ovalIn: r.insetBy(dx: 3, dy: 3)))   // inner edge of the ring band
            ring.windingRule = .evenOdd
            ring.fill()
            let ball = NSBezierPath(ovalIn: r.insetBy(dx: 4.6, dy: 4.6))
            ball.append(NSBezierPath(ovalIn: NSRect(x: 6.4, y: 9.6, width: 2.6, height: 2)))   // highlight, upper left
            ball.windingRule = .evenOdd
            ball.fill()
            return true
        }
        img.isTemplate = color == nil
        return img
    }

    private func statusLines() -> [String] {
        var lines = [paused ? "Paused: panel asleep" : panel.connected ? "Micro Color Panel connected" : "No Micro Color Panel"]
        if !element.present.isEmpty { lines.append(element.active ? "Element: through Panel Hub" : "Element: through Tangent Hub") }
        if paused { lines.append("Tangent Hub has the Tangent apps") }
        else if hub.running {
            if let l = activeLink {
                let mode = l.mode.flatMap { l.controls?.modes[$0] }
                lines.append("App: \(l.name)" + (mode.map { " (\($0))" } ?? ""))
                lines.append(store.current(l.name).map { "Preset: \($0.name ?? "")" } ?? "No preset for \(l.name)")
            } else {
                lines.append("Waiting for an app")
            }
            let others = hub.links.filter { $0 !== activeLink && !$0.name.isEmpty }.map(\.name)
            if !others.isEmpty { lines.append("Also connected: " + others.joined(separator: ", ")) }
        }
        return lines
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        // Compact status header, with a pause / resume button in its corner.
        let header = NSMenuItem()
        let t = target()  // what the panel drives right now, keyboard-only apps included
        let mode = t?.link?.mode.flatMap { t?.link?.controls?.modes[$0] }
        let app = t?.profile.app ?? activeLink?.name
        let view = NSHostingView(rootView: MenuHeader(
            panel: panel.connected, paused: paused, running: hub.running,
            app: app, mode: mode, preset: app.flatMap { store.current($0)?.name },
            others: hub.links.filter { !$0.name.isEmpty && $0.name != app }.map(\.name),
            battery: panel.battery,
            togglePause: { [weak self] in self?.paused.toggle(); menu.cancelTracking() }))
        view.frame.size = view.fittingSize
        header.view = view
        menu.addItem(header)
        menu.addItem(.separator())
        if let update = Updater.shared.available {
            let updater = Updater.shared
            let title = updater.installing ? "Installing Panel Hub \(update.version)…"
                : updater.canInstall ? "Install Panel Hub \(update.version) and Relaunch" : "Download Panel Hub \(update.version)…"
            menu.addItem(withTitle: title, action: updater.installing ? nil : #selector(installUpdate), keyEquivalent: "")
            if let problem = updater.installProblem { menu.addItem(withTitle: problem, action: nil, keyEquivalent: "").isEnabled = false }
            menu.addItem(.separator())
        }
        menu.addItem(withTitle: "Mapping…", action: #selector(openMapper), keyEquivalent: "m")
        if !element.present.isEmpty || elementSwitch {
            let e = menu.addItem(withTitle: "Element through Panel Hub", action: #selector(toggleElement), keyEquivalent: "")
            e.state = elementSwitch ? .on : .off
            e.toolTip = panel.connected ? "With the Micro plugged in, the Element always goes through Panel Hub."
                : "On: Panel Hub drives the Element instead of Tangent Hub. Relaunch Livegrade and Silverstack after switching."
        }
        let names = menu.addItem(withTitle: "Show Label on Screen", action: #selector(toggleOverlay), keyEquivalent: "")
        names.state = Overlay.enabled ? .on : .off
        names.toolTip = "A small label with what each control does and its value. Drag it where you want it."
        if Overlay.enabled { menu.addItem(withTitle: "Reset Label Position", action: #selector(resetOverlay), keyEquivalent: "") }
        if NSEvent.modifierFlags.contains(.option) {  // testing only: shown while Option is held
            menu.addItem(withTitle: "Light All LEDs", action: #selector(toggleAllLEDs), keyEquivalent: "").state = panel.allLEDs ? .on : .off
        }
        menu.addItem(.separator())
        if StreamDeckPlugin.needsInstall {
            menu.addItem(withTitle: StreamDeckPlugin.installed ? "Update Stream Deck Plugin" : "Install Stream Deck Plugin",
                         action: #selector(installStreamDeckPlugin), keyEquivalent: "")
        }
        menu.addItem(withTitle: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: "")
        menu.addItem(withTitle: "About Panel Hub", action: #selector(openAbout), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Panel Hub", action: #selector(quit), keyEquivalent: "q")
        for item in menu.items where item.action != nil { item.target = self }
    }

    @objc private func quit() { NSApp.terminate(nil) }
    @objc private func installStreamDeckPlugin() { StreamDeckPlugin.install() }
    @objc private func toggleOverlay() { Overlay.enabled.toggle() }
    @objc private func toggleElement() { elementSwitch.toggle() }
    @objc private func toggleAllLEDs() { panel.allLEDs.toggle() }
    @objc private func resetOverlay() { Overlay.shared.resetPosition(); Overlay.shared.show("Labels show here") }

    /// The preset the panel drives right now (keyboard-only apps included), for opening Mapping on it.
    private var currentProfileName: String {
        target()?.profile.app ?? activeLink.map(\.name).flatMap { profiles[$0] != nil ? $0 : nil } ?? profiles.keys.filter { !PresetStore.split($0).element }.sorted().first ?? ""
    }
    @objc private func openAbout() { About.show() }
    @MainActor @objc private func installUpdate() { Updater.shared.install() }
    @objc private func checkForUpdates() {
        Task { @MainActor in
            let updater = Updater.shared
            await updater.check()
            let alert = NSAlert()
            if let update = updater.available {
                alert.messageText = "Panel Hub \(update.version) is available"
                alert.informativeText = "You have \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?")."
                alert.addButton(withTitle: updater.canInstall ? "Install and Relaunch" : "Download")
                alert.addButton(withTitle: "Later")
            } else {
                alert.messageText = updater.result ?? "Up to date"
            }
            NSApp.activate(ignoringOtherApps: true)
            if alert.runModal() == .alertFirstButtonReturn { updater.install() }
        }
    }
    @objc private func openMapper() {
        let fromSelf = NSWorkspace.shared.frontmostApplication?.bundleIdentifier == Bundle.main.bundleIdentifier
        mapperWindow.show(store: store, app: fromSelf ? lastFrontProfile ?? currentProfileName : currentProfileName)
        mapperWindow.model?.onShift = { [weak self] on in self?.mapperShifted(on) }
        mapperWindow.model?.emulated = { [weak self] e in self?.emulate(e) }
        mapperWindow.model?.onEmulate = { [weak self] in  // switched off: same 20 s grace as a panel drop, so Resolve stays connected
            guard let self else { return }
            self.panelChanged(self.panel.connected || self.emulating)
        }
        mapperWindow.model?.connectedApps = hub.links.map(\.name)
        mapperWindow.model?.onPanel = { [weak self] in self?.syncMapperShift() }
        refreshElementDisplays()  // the drawing's displays
        syncMapperShift()
        refreshIcon()
    }
}

/// Top of the menu bar menu: panel and app status in two short lines, with a pause / resume button.
struct MenuHeader: View {
    let panel: Bool, paused: Bool, running: Bool
    let app: String?, mode: String?, preset: String?
    let others: [String]
    let battery: (charging: Bool, level: Int)?
    let togglePause: () -> Void

    private var dot: Color { paused ? .orange : !panel ? .gray : app != nil ? .green : .white }
    private var status: String {
        if paused { return "Paused: panel asleep" }  // asleep = released, so it also reads as not connected
        if !panel { return "No Micro Color Panel" }
        return app == nil ? "Panel ready, waiting for an app" : "Micro Color Panel"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 7) {
                Circle().fill(dot).frame(width: 8, height: 8)
                Text(status).font(.system(size: 13, weight: .semibold))
                if panel, !paused, battery != nil {
                    PanelStatus(connected: true, battery: battery).font(.system(size: 12))  // same icon as Mapping
                }
                Spacer(minLength: 12)
                Button(action: togglePause) {
                    Image(systemName: paused ? "play.fill" : "pause.fill").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .focusable(false)  // not highlighted when the menu opens
                .help(paused ? "Resume: wake the panel and take it back from Tangent Hub" : "Pause: put the panel to sleep and give Tangent apps back to Tangent Hub")
            }
            if let app, !paused, panel {
                Text([app, mode, preset.map { "\($0) preset" }].compactMap { $0 }.joined(separator: "  ·  "))
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .padding(.leading, 15)
            }
            if !others.isEmpty, !paused, panel {
                Text("Also connected: " + others.joined(separator: ", "))
                    .font(.system(size: 11)).foregroundStyle(.tertiary)
                    .padding(.leading, 15)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .frame(width: 270, alignment: .leading)
    }
}
