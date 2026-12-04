import AppKit
import SwiftUI

/// Presses keys in the front app. Needs Panel Hub allowed in Privacy & Security > Accessibility.
enum KeySender {
    private static let source = CGEventSource(stateID: .hidSystemState)
    static let modifierMask: NSEvent.ModifierFlags = [.shift, .control, .option, .command]

    static var allowed: Bool { CGPreflightPostEventAccess() }

    /// Shows macOS's own prompt (once) and adds Panel Hub to the Accessibility list.
    static func askIfNeeded() { if !allowed { _ = CGRequestPostEventAccess() } }

    /// A held key repeats like on a keyboard, with the Mac's own delay and rate (Keyboard settings).
    /// Knob keys go down and up at once, so they never repeat.
    static func post(_ k: KeyPress) {
        send(k.shortcut, down: k.down)
        let code = k.shortcut.code
        repeating.removeValue(forKey: code)?.invalidate()
        guard k.down else { return }
        repeating[code] = Timer.scheduledTimer(withTimeInterval: NSEvent.keyRepeatDelay, repeats: false) { _ in
            repeating[code] = Timer.scheduledTimer(withTimeInterval: NSEvent.keyRepeatInterval, repeats: true) { _ in
                send(k.shortcut, down: true, autorepeat: true)
            }
        }
    }
    private static var repeating: [UInt16: Timer] = [:]

    /// Stop repeating, e.g. when the panel goes away with a button still held (its release never comes).
    static func stopRepeats() {
        repeating.values.forEach { $0.invalidate() }
        repeating = [:]
    }

    private static func send(_ s: Shortcut, down: Bool, autorepeat: Bool = false) {
        guard let e = CGEvent(keyboardEventSource: source, virtualKey: s.code, keyDown: down) else { return }
        e.flags = CGEventFlags(rawValue: UInt64(s.mods))  // NSEvent and CGEvent share these bits
        if autorepeat { e.setIntegerValueField(.keyboardEventAutorepeat, value: 1) }
        e.post(tap: .cghidEventTap)
    }
}

extension Shortcut {
    init(event e: NSEvent) {
        let mods = e.modifierFlags.intersection(KeySender.modifierMask)
        let symbols = [(NSEvent.ModifierFlags.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
            .filter { mods.contains($0.0) }.map(\.1).joined()
        let key = Self.names[e.keyCode] ?? (e.charactersIgnoringModifiers ?? "?").uppercased()
        self.init(code: e.keyCode, mods: mods.rawValue, label: symbols + key)
    }

    private static let names: [UInt16: String] = [
        123: "←", 124: "→", 125: "↓", 126: "↑", 36: "Return", 76: "Enter", 48: "Tab", 49: "Space", 51: "Delete",
        117: "Forward Delete", 53: "Esc", 115: "Home", 119: "End", 116: "Page Up", 121: "Page Down",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9",
        109: "F10", 103: "F11", 111: "F12", 105: "F13", 107: "F14", 113: "F15",
    ]
}

/// Click, then press the keys. Click again to cancel. The window's own Delete and Shift handling
/// stand aside while recording.
struct ShortcutField: View {
    let shortcut: Shortcut?
    let set: (Shortcut?) -> Void
    @State private var monitor: Any?
    static var recording = false

    var body: some View {
        HStack(spacing: 6) {
            Button { monitor == nil ? start() : stop() } label: {
                HStack {
                    Text(monitor != nil ? "Press the keys…" : shortcut?.label ?? "Click to record")
                        .foregroundStyle(monitor != nil ? Theme.accent : shortcut == nil ? Theme.text2 : .white)
                    Spacer()
                    Image(systemName: "keyboard").foregroundStyle(Theme.text2)
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 7).fill(Color.white.opacity(0.06)))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(monitor != nil ? Theme.accent : Theme.cardBorder))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if shortcut != nil {
                Button { set(nil) } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.text2) }
                    .buttonStyle(.plain).help("Remove this shortcut")
            }
        }
        .onDisappear { stop() }
    }

    private func start() {
        Self.recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            set(Shortcut(event: e))
            stop()
            KeySender.askIfNeeded()
            return nil
        }
    }

    private func stop() {
        if let m = monitor { NSEvent.removeMonitor(m) }
        monitor = nil
        Self.recording = false
    }
}
