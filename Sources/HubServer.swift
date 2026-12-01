import Foundation
import Network

/// One app connected to our stand-in Hub.
final class AppLink {
    let connection: NWConnection
    var name = ""                 // from ApplicationDefinition, e.g. "Livegrade"
    var controlsPath = ""
    var controls: AppControls?
    var mode: UInt32?
    var values: [UInt32: Float] = [:]   // last value the app reported per parameter
    var displays: [String: String] = [:]  // "panel display line" -> text, written by unmanaged apps (Resolve)
    let since = Date()
    fileprivate var reader = HubReader()

    init(_ c: NWConnection) { connection = c }

    func send(_ data: Data) {
        connection.send(content: data, completion: .contentProcessed { _ in })
    }
}

/// TCP server on the Tangent Hub port, loopback only. Everything runs on the main queue.
final class HubServer {
    var onChange: (() -> Void)?
    private(set) var links: [AppLink] = []
    private var listener: NWListener?
    private var retry: Timer?

    var running: Bool { listener != nil }

    func start() {
        guard listener == nil else { return }
        let params = NWParameters.tcp
        params.requiredInterfaceType = .loopback
        // Needed: when the real Hub quits, Livegrade leaves its old connection half-closed (CLOSE_WAIT)
        // and the port can't be bound again until Livegrade quits. Safe because start() only runs
        // after Handoff.takeOver() has stopped the real Hub.
        params.allowLocalEndpointReuse = true
        guard let l = try? NWListener(using: params, on: NWEndpoint.Port(rawValue: Hub.port)!) else { return scheduleRetry() }
        l.newConnectionHandler = { [weak self] c in self?.accept(c) }
        l.stateUpdateHandler = { [weak self] state in
            if case .failed(let e) = state {
                // usually the real Hub still holding the port for a moment after bootout
                NSLog("Panel Hub: Hub port not available: %@", "\(e)")
                self?.listener?.cancel(); self?.listener = nil
                self?.scheduleRetry()
            }
        }
        l.start(queue: .main)
        listener = l
    }

    func stop() {
        retry?.invalidate(); retry = nil
        listener?.cancel(); listener = nil
        for l in links { l.connection.cancel() }
        links = []
        onChange?()
    }

    private func scheduleRetry() {
        retry?.invalidate()
        retry = Timer.scheduledTimer(withTimeInterval: 1, repeats: false) { [weak self] _ in self?.start() }
    }

    private func accept(_ c: NWConnection) {
        let link = AppLink(c)
        links.append(link)
        c.stateUpdateHandler = { [weak self, weak link] state in
            guard let self, let link else { return }
            switch state {
            case .ready:
                link.send(Hub.hello())
                self.receive(link)
            case .failed, .cancelled:
                self.links.removeAll { $0 === link }
                self.onChange?()
            default: break
            }
        }
        c.start(queue: .main)
    }

    private func receive(_ link: AppLink) {
        link.connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self, weak link] data, _, done, error in
            guard let self, let link else { return }
            if let data, !data.isEmpty {
                for m in link.reader.feed(data) { self.handle(m, from: link) }
            }
            if done || error != nil { link.connection.cancel(); return }
            self.receive(link)
        }
    }

    private func handle(_ m: AppMessage, from link: AppLink) {
        switch m {
        case .definition(let name, let path):
            link.name = name
            link.controlsPath = path
            link.controls = AppControls.load(folder: path)
            if !path.isEmpty { UserDefaults.standard.set(path, forKey: "controlsPath.\(name)") }  // for the mapping window
            // Unmanaged apps (Resolve) fill a panel's displays when asked; it also seems to be how they learn
            // which panels are really there (the real Hub only asks for connected ones).
            for p in Hub.panels { link.send(Hub.frame(Hub.displayRefresh, [.u32(p.id)])) }
            onChange?()
        case .mode(let id):
            link.mode = id
            onChange?()
        case .value(let id, let v):
            link.values[id] = v
        case .panelStatesRequest:
            for p in Hub.panels { link.send(Hub.frame(Hub.panelConnectionState, [.u32(p.id), .u32(1)])) }
        case .displayWrite(let panel, let display, let line, let text):
            let key = "\(panel) \(display) \(line)"
            guard link.displays[key] != text else { break }
            link.displays[key] = text
            writeDisplayLog(link, changed: key)
        case .other:
            break
        }
    }

    /// What the app shows on each Element display, in ~/Library/Logs/Panel Hub/<app> displays.txt.
    /// Tells us what Resolve assigns to each knob and button.
    private func writeDisplayLog(_ link: AppLink, changed: String) {
        let names = Dictionary(uniqueKeysWithValues: Hub.elementTypes.map { ($0.value << 16 | 1, $0.key) })
        let lines = link.displays.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.map { key -> String in
            let parts = key.split(separator: " ").compactMap { UInt32($0) }
            let panel = parts.first.flatMap { names[$0] } ?? "?"
            return "\(panel) display \(parts[1]) line \(parts[2]): |\(link.displays[key]!)|"  // raw, spacing matters for columns
        }
        let folder = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0].appendingPathComponent("Logs/Panel Hub")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? lines.joined(separator: "\n").write(to: folder.appendingPathComponent("\(link.name) displays.txt"), atomically: true, encoding: .utf8)
        // History of changes, to see what each button press made the app show.
        // shortcut: grows without limit; fine while mapping Resolve's panels, remove or cap after that.
        let parts = changed.split(separator: " ").compactMap { UInt32($0) }
        let entry = "\(Date()) \(parts.first.flatMap { names[$0] } ?? "?") display \(parts[1]) line \(parts[2]): "
            + link.displays[changed]!.trimmingCharacters(in: .whitespaces) + "\n"
        let url = folder.appendingPathComponent("\(link.name) display history.txt")
        if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(Data(entry.utf8)); try? h.close() }
        else { try? entry.write(to: url, atomically: true, encoding: .utf8) }
    }
}
