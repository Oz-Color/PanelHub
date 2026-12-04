import AppKit
import Network

/// Local control port for the Panel Hub Stream Deck plugin: newline-delimited JSON on 127.0.0.1:52746.
/// Each request {"id": n, "cmd": "...", ...} gets one reply {"id": n, "ok": true/false, ...}.
/// Commands are answered by `handle` (AppDelegate.remoteCommand). Runs on the main queue.
final class Remote {
    static let port: UInt16 = 52746  // Tangent Hub itself uses 64246, 64247, 64249 and 64250
    var handle: (([String: Any]) -> [String: Any])?
    private var listener: NWListener?
    private var retry: Timer?

    func start() {
        guard listener == nil else { return }
        let params = NWParameters.tcp
        params.requiredInterfaceType = .loopback
        params.allowLocalEndpointReuse = true
        guard let l = try? NWListener(using: params, on: NWEndpoint.Port(rawValue: Self.port)!) else { return scheduleRetry() }
        l.newConnectionHandler = { [weak self] c in self?.accept(c) }
        l.stateUpdateHandler = { [weak self] state in
            if case .failed(let e) = state {
                NSLog("Panel Hub: remote port not available: %@", "\(e)")
                self?.listener?.cancel(); self?.listener = nil
                self?.scheduleRetry()
            }
        }
        l.start(queue: .main)
        listener = l
    }

    private func scheduleRetry() {
        retry?.invalidate()
        retry = Timer.scheduledTimer(withTimeInterval: 2, repeats: false) { [weak self] _ in self?.start() }
    }

    private func accept(_ c: NWConnection) {
        c.stateUpdateHandler = { state in
            if case .failed = state { c.cancel() }
        }
        c.start(queue: .main)
        receive(c, buffer: Data())
    }

    private func receive(_ c: NWConnection, buffer: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, error in
            guard let self else { return }
            var buffer = buffer + (data ?? Data())
            while let nl = buffer.firstIndex(of: 0x0A) {
                let line = buffer[buffer.startIndex..<nl]
                buffer = Data(buffer[buffer.index(after: nl)...])
                guard let req = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else { continue }
                var reply = self.handle?(req) ?? ["ok": false, "error": "not ready"]
                reply["id"] = req["id"]
                if let out = try? JSONSerialization.data(withJSONObject: reply) {
                    c.send(content: out + Data([0x0A]), completion: .contentProcessed { _ in })
                }
            }
            if buffer.count > 1 << 20 { buffer.removeAll() }  // no newline in a megabyte: garbage
            if done || error != nil { c.cancel(); return }
            self.receive(c, buffer: buffer)
        }
    }
}

/// The bundled Stream Deck plugin: offered in the menu while Stream Deck is installed and doesn't have this version.
enum StreamDeckPlugin {
    static let uuid = "fr.oz-color.panelhub"
    static var bundled: URL? { Bundle.main.url(forResource: "PanelHub", withExtension: "streamDeckPlugin") }
    static var folder: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/com.elgato.StreamDeck/Plugins/\(uuid).sdPlugin")
    }
    static var streamDeckInstalled: Bool { NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.elgato.StreamDeck") != nil }
    static var installed: Bool { FileManager.default.fileExists(atPath: folder.path) }

    static func version(_ manifest: Data?) -> String? {
        manifest.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }?["Version"] as? String
    }
    /// Installed version differs from the one inside Panel Hub (read from the bundled zip would need unzip;
    /// the version is kept in Info.plist key PanelHubStreamDeckVersion by build.sh instead).
    static var needsInstall: Bool {
        guard streamDeckInstalled, bundled != nil else { return false }
        guard installed else { return true }
        let wanted = Bundle.main.infoDictionary?["PanelHubStreamDeckVersion"] as? String
        return wanted != nil && version(FileManager.default.contents(atPath: folder.appendingPathComponent("manifest.json").path)) != wanted
    }

    /// Stream Deck installs (or updates) a .streamDeckPlugin file when it's opened.
    static func install() {
        guard let url = bundled else { return }
        NSWorkspace.shared.open(url)
    }
}
