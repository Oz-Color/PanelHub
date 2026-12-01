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
        didSet { UserDefaults.standard.set(paused, forKey: "paused"); update() }
    }

    func applicationDidFinishLaunching(_ n: Notification) {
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

        panel.onConnect = { [weak self] _ in self?.update() }
        panel.onEvent = { [weak self] e in self?.route(e) }
        hub.onChange = { [weak self] in self?.linksChanged() }
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(appActivated(_:)), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        update()
    }

    func applicationWillTerminate(_ n: Notification) {
        panel.release()
        hub.stop()
        Handoff.giveBack()
    }

    // MARK: State

    /// Take over from Tangent Hub only while the panel is plugged in and we're not paused.
    private func update() {
        let wanted = panel.connected && !paused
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
        mapperWindow.model?.refreshControls()
        if let a = activeLink, !hub.links.contains(where: { $0 === a }) { activeLink = nil }
        if activeLink == nil { activeLink = frontmostLink() ?? hub.links.last }
        refreshIcon()
    }

    /// The real Hub follows the frontmost app; keep the last one when an unconnected app comes forward.
    @objc private func appActivated(_ n: Notification) {
        if let l = frontmostLink() { activeLink = l; mapper = Mapper(); refreshIcon() }
    }

    private func frontmostLink() -> AppLink? {
        guard let name = NSWorkspace.shared.frontmostApplication?.localizedName?.lowercased() else { return nil }
        // shortcut: matched by name (no PID on a TCP peer); fine while app names start with their Tangent name
        return hub.links.last { !$0.name.isEmpty && name.hasPrefix($0.name.lowercased()) }
    }

    private func route(_ e: PanelEvent) {
        if mapperWindow.isVisible { mapperWindow.model?.touched(e) }
        guard let link = activeLink, let profile = profiles[link.name] else { return }
        for msg in mapper.handle(e, profile: profile, mode: link.mode, controls: link.controls) { link.send(msg) }
    }

    // MARK: Menu bar

    private func refreshIcon() {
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
        var lines = [panel.connected ? "Micro Color Panel connected" : "No Micro Color Panel"]
        if paused { lines.append("Paused: Tangent Hub has the panels") }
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
        // Compact status header, with Quit as a power icon in its corner.
        let header = NSMenuItem()
        let mode = activeLink?.mode.flatMap { activeLink?.controls?.modes[$0] }
        let view = NSHostingView(rootView: MenuHeader(
            panel: panel.connected, paused: paused, running: hub.running,
            app: activeLink?.name, mode: mode, preset: activeLink.flatMap { store.current($0.name)?.name },
            others: hub.links.filter { $0 !== activeLink && !$0.name.isEmpty }.map(\.name),
            quit: { NSApp.terminate(nil) }))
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
        if hub.links.contains(where: { $0.name == "DaVinci Resolve" }) {
            menu.addItem(withTitle: learning ?? "Learn Resolve Actions", action: learning == nil ? #selector(learnResolve) : nil, keyEquivalent: "")
        }
        let pause = menu.addItem(withTitle: "Pause", action: #selector(togglePause), keyEquivalent: "")
        pause.state = paused ? .on : .off
        pause.toolTip = "Give the panels back to Tangent Hub"
        let login = menu.addItem(withTitle: "Open at Login", action: #selector(toggleLogin), keyEquivalent: "")
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(.separator())
        menu.addItem(withTitle: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: "")
        menu.addItem(withTitle: "About Panel Hub", action: #selector(openAbout), keyEquivalent: "")
        for item in menu.items where item.action != nil { item.target = self }
    }

    @objc private func togglePause() { paused.toggle() }

    /// Status of a running "Learn Resolve Actions", shown in its menu item; nil when idle.
    private var learning: String?
    @objc private func learnResolve() {
        guard let link = hub.links.first(where: { $0.name == "DaVinci Resolve" }) else { return }
        learning = "Learning Resolve actions…"
        ResolveLearner.run(link, progress: { [weak self] in self?.learning = $0 }) { [weak self] catalog in
            self?.mapper = Mapper()  // the learner moved Resolve's pages
            self?.mapperWindow.model?.refreshControls()  // show the new actions straight away
            self?.learning = nil
            let alert = NSAlert()
            alert.messageText = catalog.map { "Learned \($0.pages.count) Resolve pages" } ?? "Couldn't learn Resolve's pages"
            alert.informativeText = catalog == nil
                ? "Set Resolve's control panel to Tangent Element, open the Color page, and try again."
                : "Their knobs and buttons can now be picked by name in Mapping."
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }
    private var currentProfileName: String {
        activeLink.map(\.name).flatMap { profiles[$0] != nil ? $0 : nil } ?? profiles.keys.sorted().first ?? ""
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
    @objc private func openMapper() { mapperWindow.show(store: store, app: currentProfileName) }
    @objc private func toggleLogin() {
        if SMAppService.mainApp.status == .enabled { try? SMAppService.mainApp.unregister() }
        else { try? SMAppService.mainApp.register() }
    }
}

/// Top of the menu bar menu: panel and app status in two short lines, Quit as a power icon.
struct MenuHeader: View {
    let panel: Bool, paused: Bool, running: Bool
    let app: String?, mode: String?, preset: String?
    let others: [String]
    let quit: () -> Void

    private var dot: Color { !panel ? .gray : paused ? .orange : app != nil ? .green : .white }
    private var status: String {
        if !panel { return "No Micro Color Panel" }
        if paused { return "Paused: Tangent Hub has the panels" }
        return app == nil ? "Panel ready, waiting for an app" : "Micro Color Panel"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 7) {
                Circle().fill(dot).frame(width: 8, height: 8)
                Text(status).font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 12)
                Button(action: quit) {
                    Image(systemName: "power").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Quit Panel Hub")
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
