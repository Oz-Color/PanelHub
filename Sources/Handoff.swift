import Foundation

/// Swaps the real Tangent Hub for ours and back.
/// Taking over: stop the Hub's LaunchAgent, start the TangentHub placeholder (Pomfort apps only
/// connect when a process with that name runs). Giving back: stop the placeholder, restart the Hub.
/// The placeholder itself restarts the real Hub if Panel Hub dies without giving it back.
enum Handoff {
    static let label = "uk.co.tangentwave.hub"
    static let plist = "/Library/LaunchAgents/uk.co.tangentwave.hub.plist"
    static var domain: String { "gui/\(getuid())" }
    private static var placeholder: Process?

    static var tangentInstalled: Bool { FileManager.default.fileExists(atPath: plist) }

    static var realHubLoaded: Bool { launchctl(["print", "\(domain)/\(label)"]) == 0 }

    static func takeOver() {
        if realHubLoaded { launchctl(["bootout", "\(domain)/\(label)"]) }
        startPlaceholder()
    }

    static func giveBack() {
        placeholder?.terminate()
        placeholder = nil
        if tangentInstalled && !realHubLoaded { launchctl(["bootstrap", domain, plist]) }
    }

    private static func startPlaceholder() {
        guard placeholder?.isRunning != true,
              let path = Bundle.main.path(forAuxiliaryExecutable: "TangentHub") else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        // tells it how to restore the real Hub if we vanish
        p.arguments = tangentInstalled ? [domain, plist] : []
        try? p.run()
        placeholder = p
    }

    @discardableResult
    private static func launchctl(_ args: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return -1 }
        p.waitUntilExit()
        return p.terminationStatus
    }
}
