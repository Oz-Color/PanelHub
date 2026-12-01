import Foundation

/// Resolve's pages, learned from Resolve's own Element displays: raw display lines per page, split into
/// labels when read (so a better split needs no new learning run).
struct ResolveCatalog: Codable {
    struct Page: Codable, Equatable {
        var name: String
        var path: [Int]              // [main page index, page button]
        var knobLines: [String]      // Kb display lines 1...4, raw
        var buttonLines: [String]    // Bt display lines 1...4, raw
        var knobs: [String] { knobLines.flatMap(ResolveNav.columns) }      // Kb knob 0...11
        var buttons: [String] { buttonLines.flatMap(ResolveNav.columns) }  // Bt button 0...11
    }
    var pages: [Page] = []

    static var file: URL { PresetStore.folder.deletingLastPathComponent().appendingPathComponent("Resolve pages.json") }

    static func load() -> ResolveCatalog? {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(ResolveCatalog.self, from: $0) }
    }

    func save() {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? enc.encode(self).write(to: Self.file, options: .atomic)
    }
}

/// Something you can put on a control in Resolve, by name. The bridge switches to `page` first.
struct ResolveAction {
    let name: String
    let panel: String
    let number: Int?        // nil: "Open page" (just the page switch)
    let page: [Int]?
    let movement: Bool

    /// Actions that don't depend on a page (found by experiment, see CLAUDE.md), plus every page's.
    static func all(_ catalog: ResolveCatalog?) -> [ResolveAction] {
        let tk: [(Int, String)] = [(1, "Reset Lift colour"), (2, "Reset Lift"), (3, "Reset Gamma colour"), (4, "Reset Gamma"),
                                   (5, "Reset Gain colour"), (6, "Reset Gain"), (7, "Bypass")]
        let mf: [(Int, String)] = [(0, "Prev Frame"), (1, "Next Frame"), (2, "Undo"), (3, "First Frame"), (4, "Last Frame"),
                                   (5, "Redo"), (6, "Prev Keyframe"), (7, "Next Keyframe"), (8, "Loop"), (9, "Add Keyframe"),
                                   (10, "Static Keyframe"), (11, "Save"), (13, "Play Reverse"), (14, "Stop"),
                                   (15, "Play Forward"), (16, "Prev Clip"), (17, "Next Clip")]
        // Mf Menu B (page [1]); Menu A is the mf list above.
        let mfB: [(Int, String)] = [(0, "Add Serial Node"), (1, "Add Parallel Node"), (2, "Add Layer Node"),
                                    (3, "Enable/Disable All Nodes"), (4, "Enable/Disable Node"), (5, "Delete Node"),
                                    (6, "Grab Still"), (7, "Play Still"), (8, "Unmix"),
                                    (9, "Prev Node"), (10, "Next Node"), (11, "Base Mem")]
        var out = tk.map { ResolveAction(name: $0.1, panel: "tk", number: $0.0, page: nil, movement: false) }
            + mf.map { ResolveAction(name: $0.1, panel: "mf", number: $0.0, page: nil, movement: false) }
            + mfB.map { ResolveAction(name: $0.1, panel: "mf", number: $0.0, page: [1], movement: false) }
            + [("Lift", 0), ("Gamma", 3), ("Gain", 6)].flatMap { name, n in [
                ResolveAction(name: "\(name) wheel left/right", panel: "tk", number: n, page: nil, movement: true),
                ResolveAction(name: "\(name) wheel up/down", panel: "tk", number: n + 1, page: nil, movement: true),
                ResolveAction(name: "\(name) ring", panel: "tk", number: n + 2, page: nil, movement: true)] }
            + [ResolveAction(name: "Transport wheel", panel: "mf", number: 2, page: nil, movement: true)]
        guard let pages = catalog?.pages else { return out }
        for p in pages {
            out.append(ResolveAction(name: "Open page · \(p.name)", panel: "bt", number: nil, page: p.path, movement: false))
            for (n, label) in p.knobs.enumerated() where !label.isEmpty {
                out.append(ResolveAction(name: "\(p.name) · \(label)", panel: "kb", number: n, page: p.path, movement: true))
            }
            // A page that leaves the Bt showing its main page's buttons (HSL Q) has no buttons of its own.
            let main = Set(pages.filter { $0.path[0] == p.path[0] }.map(\.name))
            let own = p.buttons.filter { !$0.isEmpty }
            guard !own.isEmpty, !Set(own).isSubset(of: main) else { continue }
            for (n, label) in p.buttons.enumerated() where !label.isEmpty && !label.hasSuffix(">") {  // ">" = page links
                out.append(ResolveAction(name: "\(p.name) · \(label)", panel: "bt", number: n, page: p.path, movement: false))
            }
        }
        return out
    }
}

/// Walks Resolve's pages: home, each main page, each page button, reading the Kb and Bt displays.
/// Only presses Home, Next main page and the main pages' own buttons (which open pages), so the grade
/// isn't touched. Takes about half a second per press.
enum ResolveLearner {
    static func run(_ link: AppLink, progress: @escaping (String) -> Void, done: @escaping (ResolveCatalog?) -> Void) {
        Task { @MainActor in
            let bt = Hub.panelID("bt")!, kb = Hub.panelID("kb")!
            func lines(_ panel: UInt32) -> [String] { (1...4).map { link.displays["\(panel) 0 \($0)"] ?? "" } }
            func press(_ n: Int) async {
                for f in ResolveNav.press(n) { link.send(f) }
                try? await Task.sleep(nanoseconds: 500_000_000)  // let Resolve redraw its displays
            }

            await press(ResolveNav.home)
            var mains: [[String]] = []
            for _ in 0..<6 {  // main pages until they repeat
                let l = lines(bt).flatMap(ResolveNav.columns)
                if l.allSatisfy(\.isEmpty) || mains.contains(l) { break }
                mains.append(l)
                await press(ResolveNav.nextMain)
            }
            guard mains.first?.contains("Primary") == true else {
                progress("Resolve didn't show its main page")
                return done(nil)
            }
            var catalog = ResolveCatalog()
            for (m, main) in mains.enumerated() {
                for (slot, name) in main.enumerated() where !name.isEmpty {
                    progress("Reading \(name)…")
                    await press(ResolveNav.home)
                    for _ in 0..<m { await press(ResolveNav.nextMain) }
                    await press(slot)
                    catalog.pages.append(.init(name: name, path: [m, slot], knobLines: lines(kb), buttonLines: lines(bt)))
                }
            }
            await press(ResolveNav.home)
            catalog.save()
            progress("Learned \(catalog.pages.count) pages")
            done(catalog)
        }
    }
}
