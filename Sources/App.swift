import AppKit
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
    private let hub = HubServer()
    private var mapper = Mapper()
    private let store = PresetStore()
    private let mapperWindow = MapperWindow()
    private var profiles: [String: Profile] { store.profiles }
    private var activeLink: AppLink?
    private var statusItem: NSStatusItem!
    private var paused = UserDefaults.standard.bool(forKey: "paused") {
        didSet {
            UserDefaults.standard.set(paused, forKey: "paused")
            panel.active = !paused  // paused: the panel sleeps (backlight and LEDs off) until resumed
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
        hub.onChange = { [weak self] in self?.linksChanged() }
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(appActivated(_:)), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        update()
        if CommandLine.arguments.contains("--mapping") { openMapper() }  // open -a "Panel Hub" --args --mapping
    }

    func applicationWillTerminate(_ n: Notification) {
        panel.release()
        hub.stop()
        Handoff.giveBack()
    }

    // MARK: State

    /// A panel that drops for a moment (Bluetooth, Mac sleep) keeps the Hub ours this long: restarting it
    /// disconnects Livegrade, which never reconnects by itself.
    static let dropGrace: TimeInterval = 20
    private var dropTimer: Timer?

    private func panelChanged(_ connected: Bool) {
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

    /// Take over from Tangent Hub only while the panel is plugged in (or just dropped) and we're not paused.
    private func update() {
        let wanted = (panel.connected || dropTimer != nil) && !paused
        if wanted && !hub.running {
            Handoff.takeOver()
            hub.start()
        } else if !wanted && hub.running {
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
        if let a = activeLink, !hub.links.contains(where: { $0 === a }) { activeLink = nil }
        if activeLink == nil { activeLink = frontmostLink() ?? hub.links.last }
        refreshIcon()
        refreshLEDs()  // e.g. the app changed mode
    }

    /// The real Hub follows the frontmost app; keep the last one when an unconnected app comes forward.
    @objc private func appActivated(_ n: Notification) {
        if let l = frontmostLink() { activeLink = l; refreshIcon() }
        refreshLEDs()
        // Mapping follows the app the panel drives; not when Panel Hub itself comes forward (you're editing).
        guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier != Bundle.main.bundleIdentifier else { return }
        lastFrontProfile = currentProfileName
        if mapperWindow.isVisible, let m = mapperWindow.model, m.app != lastFrontProfile, !lastFrontProfile!.isEmpty {
            m.app = lastFrontProfile!
        }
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

    private func route(_ e: PanelEvent) {
        if mapperWindow.isVisible { mapperWindow.model?.touched(e) }
        let t = paused ? nil : target()
        if t?.profile.app != lastTarget {  // another app's preset: let go of its keys, start clean
            mapper.releaseKeys()
            sendKeys()
            mapper = Mapper()
            lastTarget = t?.profile.app
        }
        guard let t else { panel.leds = 0; return }
        for msg in mapper.handle(e, profile: t.profile, mode: t.link?.mode, controls: t.link?.controls) { t.link?.send(msg) }
        // Keys land in the front app: no new presses when the preset is a Tangent app in the background
        if t.link != nil && t.link !== frontmostLink() { mapper.keyPresses.removeAll { $0.down } }
        sendKeys()
        panel.leds = mapper.leds(profile: t.profile, mode: t.link?.mode)
        showOverlay(e, t)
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
        let layout = t.profile.layout(mode: t.link?.mode)
        guard let a = (mapper.shiftHeld > 0 ? layout?.shift?[c.key] : nil) ?? layout?.controls[c.key],
              var title = MapperModel.label(a, controls: t.link?.controls) else { return }
        switch c {
        case .ballX, .ballY:  // X and Y alternate: show the wheel's name so the label stays steady
            if let id = a.tangentID, let w = t.link?.controls?.wheels.first(where: { $0.members.prefix(2).contains(id) }) { title = w.name }
        default: break
        }
        Overlay.shared.show(title)
    }

    private func sendKeys() {
        mapper.keyPresses.forEach(KeySender.post)
        mapper.keyPresses = []
        if !mapper.menuPresses.isEmpty, let app = lastTarget.flatMap({ profiles[$0] }).flatMap(AppMenus.running) {
            mapper.menuPresses.forEach { AppMenus.press($0, in: app) }
        }
        mapper.menuPresses = []
    }

    // MARK: Menu bar

    private func refreshIcon() {
        mapperWindow.model?.panelConnected = panel.connected
        mapperWindow.model?.battery = panel.battery
        guard let button = statusItem?.button else { return }
        let appOn = activeLink != nil && hub.running
        button.image = Self.icon(color: appOn ? .systemGreen : nil)
        button.alphaValue = panel.connected && !paused ? 1 : 0.4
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
        let names = menu.addItem(withTitle: "Show Label on Screen", action: #selector(toggleOverlay), keyEquivalent: "")
        names.state = Overlay.enabled ? .on : .off
        names.toolTip = "A small label with what each control does and its value. Drag it where you want it."
        if Overlay.enabled { menu.addItem(withTitle: "Reset Label Position", action: #selector(resetOverlay), keyEquivalent: "") }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: "")
        menu.addItem(withTitle: "About Panel Hub", action: #selector(openAbout), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Panel Hub", action: #selector(quit), keyEquivalent: "q")
        for item in menu.items where item.action != nil { item.target = self }
    }

    @objc private func quit() { NSApp.terminate(nil) }
    @objc private func toggleOverlay() { Overlay.enabled.toggle() }
    @objc private func resetOverlay() { Overlay.shared.resetPosition(); Overlay.shared.show("Labels show here") }

    /// The preset the panel drives right now (keyboard-only apps included), for opening Mapping on it.
    private var currentProfileName: String {
        target()?.profile.app ?? activeLink.map(\.name).flatMap { profiles[$0] != nil ? $0 : nil } ?? profiles.keys.sorted().first ?? ""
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
            if let battery {
                HStack(spacing: 3) {
                    Text("Battery \(battery.level)%")
                    if battery.charging { Image(systemName: "bolt.fill").foregroundStyle(.yellow).help("Charging or plugged in") }
                }
                .font(.system(size: 11)).foregroundStyle(.tertiary).padding(.leading, 15)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .frame(width: 270, alignment: .leading)
    }
}
