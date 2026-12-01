import AppKit
import SwiftUI

/// About window: app icon, version, Oz Color logo and link, credits. Same as Thomas's other apps.
enum About {
    static let shop = URL(string: "https://shop.oz-color.fr/")!
    private static var window: NSWindow?

    static func show() {
        if window == nil {
            let w = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
            w.title = "About Panel Hub"
            w.isReleasedWhenClosed = false
            let content = NSHostingController(rootView: AboutView())
            w.contentViewController = content
            w.setContentSize(content.view.fittingSize)   // size first, so center() uses the real size
            w.center()
            DockPresence.track(w)
            window = w
        }
        DockPresence.show()
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(nil)  // no focus ring on the link when opening
    }
}

struct AboutView: View {
    @Environment(\.colorScheme) private var colorScheme
    private let info = Bundle.main.infoDictionary ?? [:]

    var body: some View {
        VStack(spacing: 4) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 64, height: 64)
            Text("Panel Hub").font(.title3).bold()
            Text("Version \(info["CFBundleShortVersionString"] as? String ?? "?")").font(.caption).foregroundStyle(.secondary)
            if let logo = Bundle.main.image(forResource: colorScheme == .dark ? "OzColor-white" : "OzColor-black") {
                Image(nsImage: logo).resizable().frame(width: 72, height: 72).padding(.top, 12)
            }
            Text("Made by Oz Color")
            Link("shop.oz-color.fr", destination: About.shop)
            Text("Lets a DaVinci Resolve Micro Color Panel drive apps that work with Tangent panels.").padding(.top, 12)
            Text("Not affiliated with Blackmagic Design, Tangent or Pomfort.")
            Text("Panel protocol notes: Bipedal/BMD-MicroColorPanel-Tools (CC0).").font(.caption).foregroundStyle(.secondary).padding(.top, 4)
            if let copyright = info["NSHumanReadableCopyright"] as? String {
                Text(copyright).font(.caption).foregroundStyle(.secondary).padding(.top, 12)
            }
        }
        .font(.callout)
        .multilineTextAlignment(.center)
        .padding(24)
        .frame(width: 320)
    }
}

/// Puts the app in the Dock and Cmd-Tab while one of its windows is open, and takes it out again
/// when the last one closes (from BackupMonitor).
enum DockPresence {
    static func show() {
        // An app that starts without a Dock icon can show a blank one once it gains it, so it is set by hand.
        if let icon = Bundle.main.url(forResource: "AppIcon", withExtension: "icns").flatMap(NSImage.init(contentsOf:)) {
            NSApp.applicationIconImage = icon
        }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    static func track(_ window: NSWindow) {
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { _ in
            DispatchQueue.main.async {
                if !NSApp.windows.contains(where: { $0.isVisible && $0.styleMask.contains(.titled) }) {
                    NSApp.setActivationPolicy(.accessory)
                }
            }
        }
    }
}

/// App menu shown while a window is open: gives the windows Cmd-W, and text fields Cmd-C, Cmd-V, Cmd-A.
enum MainMenu {
    static func install(about: Selector, mapping: Selector, updates: Selector, target: AnyObject) {
        let main = NSMenu()
        func submenu(_ title: String, _ items: [NSMenuItem]) {
            let menu = NSMenu(title: title)
            items.forEach(menu.addItem)
            main.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = menu
        }
        func item(_ title: String, _ action: Selector?, _ key: String, _ modifiers: NSEvent.ModifierFlags = .command,
                  target: AnyObject? = nil) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
            i.keyEquivalentModifierMask = modifiers
            i.target = target
            return i
        }
        submenu("Panel Hub", [
            item("About Panel Hub", about, "", target: target),
            item("Check for Updates…", updates, "", target: target),
            .separator(),
            item("Mapping…", mapping, "m", [.command, .shift], target: target),
            .separator(),
            item("Hide Panel Hub", #selector(NSApplication.hide), "h"),
            item("Quit Panel Hub", #selector(NSApplication.terminate), "q"),
        ])
        submenu("Edit", [
            item("Undo", Selector(("undo:")), "z"),
            item("Redo", Selector(("redo:")), "z", [.command, .shift]),
            .separator(),
            item("Cut", #selector(NSText.cut), "x"),
            item("Copy", #selector(NSText.copy), "c"),
            item("Paste", #selector(NSText.paste), "v"),
            item("Select All", #selector(NSText.selectAll), "a"),
        ])
        submenu("Window", [
            item("Close", #selector(NSWindow.performClose), "w"),
            item("Minimize", #selector(NSWindow.performMiniaturize), "m"),
        ])
        NSApp.mainMenu = main
    }
}
