import AppKit
import SwiftUI

/// On-screen label: a small pill with what the touched control does (no values: Thomas, 2 Dec 2026).
/// Never takes focus. Fades 1.5 s after the last touch, but stays while the mouse is over it.
/// Draggable; its spot is kept as a fraction of the screen and used on the front app's screen.
final class Overlay: NSObject, NSWindowDelegate {
    static let shared = Overlay()

    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "overlay") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "overlay"); if !newValue { shared.hide() } }
    }

    private final class Model: ObservableObject {
        @Published var title = ""
    }
    private let model = Model()
    private var panel: NSPanel?
    private var hovering = false
    private var fade: Timer?
    private var placing = false   // our own moves, not the user's drag

    func show(_ title: String) {
        guard Self.enabled else { return }
        let changed = model.title != title
        model.title = title
        let p = panel ?? makePanel()
        fitAndPlace(p, moveToFrontScreen: !p.isVisible)
        if changed { refit() }
        NSAnimationContext.runAnimationGroup { $0.duration = 0.05; p.animator().alphaValue = 1 }  // also stops a fade-out
        p.orderFrontRegardless()
        scheduleFade()
    }

    /// SwiftUI lays out the new text on the next run loop turn, so measure again then (else the old size clips it).
    private func refit() {
        DispatchQueue.main.async { [weak self] in
            guard let self, let p = self.panel, p.isVisible else { return }
            self.fitAndPlace(p, moveToFrontScreen: false)
        }
    }

    func resetPosition() {
        UserDefaults.standard.removeObject(forKey: "overlay.x")
        UserDefaults.standard.removeObject(forKey: "overlay.y")
        if let p = panel, p.isVisible { fitAndPlace(p, moveToFrontScreen: true) }
    }

    func hide() {
        fade?.invalidate(); fade = nil
        panel?.orderOut(nil)
    }

    // MARK: Window

    private func makePanel() -> NSPanel {
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 200, height: 40),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .statusBar
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.hidesOnDeactivate = false
        p.isMovableByWindowBackground = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        p.delegate = self
        p.contentView = NSHostingView(rootView: Pill(model: model) { [weak self] inside in
            guard let self else { return }
            self.hovering = inside
            if !inside { self.scheduleFade() }
        })
        panel = p
        return p
    }

    private func scheduleFade() {
        fade?.invalidate()
        fade = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: false) { [weak self] _ in
            guard let self, !self.hovering, let p = self.panel else { return }
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.35; p.animator().alphaValue = 0 }) {
                guard !self.hovering, p.alphaValue < 0.05 else { p.alphaValue = 1; return }
                self.hide()
            }
        }
    }

    /// Size to the text, keeping the pill's centre on its spot.
    private func fitAndPlace(_ p: NSPanel, moveToFrontScreen: Bool) {
        let size = p.contentView?.fittingSize ?? NSSize(width: 200, height: 40)
        let screen = moveToFrontScreen ? Self.frontAppScreen() : (p.screen ?? Self.frontAppScreen())
        let f = screen.visibleFrame
        let d = UserDefaults.standard
        let fx = d.object(forKey: "overlay.x") as? Double ?? 0.5, fy = d.object(forKey: "overlay.y") as? Double ?? 0.1
        var origin = NSPoint(x: f.minX + f.width * fx - size.width / 2, y: f.minY + f.height * fy - size.height / 2)
        origin.x = min(max(origin.x, f.minX), f.maxX - size.width)
        origin.y = min(max(origin.y, f.minY), f.maxY - size.height)
        placing = true
        p.setFrame(NSRect(origin: origin, size: size), display: true)
        placing = false
    }

    /// The user dragged it: remember the centre as a fraction of that screen.
    func windowDidMove(_ n: Notification) {
        guard !placing, let p = panel, let screen = p.screen else { return }
        let f = screen.visibleFrame
        UserDefaults.standard.set(Double((p.frame.midX - f.minX) / f.width), forKey: "overlay.x")
        UserDefaults.standard.set(Double((p.frame.midY - f.minY) / f.height), forKey: "overlay.y")
    }

    /// The screen holding the front app's frontmost window; the main screen if it has none.
    static func frontAppScreen() -> NSScreen {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]],
              let info = list.first(where: { ($0[kCGWindowOwnerPID as String] as? pid_t) == pid && ($0[kCGWindowLayer as String] as? Int) == 0 }),
              let b = info[kCGWindowBounds as String] as? NSDictionary,
              let r = CGRect(dictionaryRepresentation: b),
              let primary = NSScreen.screens.first else { return NSScreen.main ?? NSScreen.screens[0] }
        // Window bounds are top-left based on the primary screen; Cocoa is bottom-left.
        let centre = NSPoint(x: r.midX, y: primary.frame.maxY - r.midY)
        return NSScreen.screens.first { $0.frame.contains(centre) } ?? NSScreen.main ?? primary
    }

    private struct Pill: View {
        @ObservedObject var model: Model
        let hover: (Bool) -> Void

        var body: some View {
            Text(model.title).font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
            .lineLimit(1)
            .fixedSize()   // never truncate: the window grows to the text
            .padding(.horizontal, 22).padding(.vertical, 11)
            .background(Capsule().fill(Color(white: 0.08).opacity(0.92)))
            .overlay(Capsule().stroke(Color.white.opacity(0.12)))
            .padding(6)   // room for the shadow
            .onHover(perform: hover)
        }
    }
}
