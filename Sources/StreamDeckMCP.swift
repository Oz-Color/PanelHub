import Foundation
import Network

/// Stream Deck's MCP Deck (Stream Deck 7.4+, "Enable MCP Deck" in its preferences): the actions put on it, listed and fired
/// over Stream Deck's own socket. Newline-delimited JSON, as Elgato's MCP bridge (@elgato/mcp-server) speaks it.
enum StreamDeckMCP {
    struct Action: Equatable { let id: String; let name: String }
    static let socket = "/tmp/elgato-mcp-streamdeck.sock"
    private static let queue = DispatchQueue(label: "panelhub.streamdeck")

    /// The MCP Deck's actions, on the main queue; empty if Stream Deck or its MCP Deck isn't on.
    static func list(_ done: @escaping ([Action]) -> Void) {
        call("get_executable_actions", [:]) { r in
            var seen: [String: Int] = [:]
            done((r?["actions"] as? [[String: Any]] ?? []).compactMap { a in
                guard let id = a["id"] as? String else { return nil }
                let base = a["title"] as? String ?? (a["description"] as? [String: Any])?["name"] as? String ?? "Action"
                seen[base, default: 0] += 1  // two "Website" actions: "Website", "Website 2"
                return Action(id: id, name: seen[base]! > 1 ? "\(base) \(seen[base]!)" : base)
            })
        }
    }

    /// Fires the action a Micro button holds (id and name). Off or missing: nothing happens.
    static func execute(_ a: Assignment) {
        guard let id = a.id else { return }
        call("execute_action", ["id": id]) { r in
            guard r?["status"] as? String != "ok", let name = a.name else { return }
            // shortcut: if Stream Deck gave the action a new ID (a restart, the action moved), fire the one with the same name
            list { all in
                if let same = all.first(where: { $0.name == name }), same.id != id { call("execute_action", ["id": same.id]) { _ in } }
            }
        }
    }

    /// One tool call; done gets its "result" on the main queue, or nil (no Stream Deck, an error, no reply in 3 s).
    private static func call(_ tool: String, _ args: [String: Any], _ done: @escaping ([String: Any]?) -> Void) {
        let c = NWConnection(to: .unix(path: socket), using: .tcp)
        var finished = false  // only touched on `queue`
        let finish: ([String: Any]?) -> Void = { r in
            guard !finished else { return }
            finished = true
            c.cancel()
            DispatchQueue.main.async { done(r) }
        }
        c.stateUpdateHandler = { state in
            switch state {
            case .ready:
                let req: [String: Any] = ["id": UUID().uuidString, "method": "call_tool", "toolName": tool, "arguments": args]
                guard let data = try? JSONSerialization.data(withJSONObject: req) else { return finish(nil) }
                c.send(content: data + Data([0x0A]), completion: .contentProcessed { _ in })
                receive(c, Data(), finish)
            case .failed, .waiting: finish(nil)
            default: break
            }
        }
        c.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 3) { finish(nil) }
    }

    private static func receive(_ c: NWConnection, _ buffer: Data, _ finish: @escaping ([String: Any]?) -> Void) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { data, _, done, error in
            let buffer = buffer + (data ?? Data())
            if let nl = buffer.firstIndex(of: 0x0A) {
                let reply = (try? JSONSerialization.jsonObject(with: buffer[..<nl])) as? [String: Any]
                return finish(reply?["result"] as? [String: Any])
            }
            if done || error != nil || buffer.count > 4 << 20 { return finish(nil) }
            receive(c, buffer, finish)
        }
    }
}
