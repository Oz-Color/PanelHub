import AppKit
import UniformTypeIdentifiers

/// Presets on disk: Application Support/Panel Hub/Presets/<App>/<Preset>.json, one active per app.
/// Shared by the bridge (active preset of the front app) and the mapping window.
final class PresetStore: ObservableObject {
    @Published private(set) var presets: [String: [Profile]] = [:]   // per app, sorted by name
    @Published private(set) var active: [String: String] = [:]      // app -> preset name

    static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Panel Hub/Presets", isDirectory: true)
    }

    /// The active preset of each app: what the bridge uses.
    var profiles: [String: Profile] {
        Dictionary(uniqueKeysWithValues: presets.keys.compactMap { app in current(app).map { (app, $0) } })
    }

    func current(_ app: String) -> Profile? {
        let list = presets[app] ?? []
        return list.first { $0.name == active[app] } ?? list.first
    }

    func names(_ app: String) -> [String] { (presets[app] ?? []).compactMap(\.name) }

    // MARK: Loading

    func load() {
        var found: [String: [Profile]] = [:]
        let fm = FileManager.default
        for appDir in (try? fm.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: nil)) ?? [] where appDir.hasDirectoryPath {
            for url in (try? fm.contentsOfDirectory(at: appDir, includingPropertiesForKeys: nil)) ?? [] where url.pathExtension == "json" {
                do {
                    var p = try JSONDecoder().decode(Profile.self, from: Data(contentsOf: url))
                    p.name = url.deletingPathExtension().lastPathComponent
                    found[p.app, default: []].append(p)
                } catch {
                    NSLog("Panel Hub: skipped preset %@: %@", url.path, "\(error)")
                }
            }
        }
        presets = found.mapValues { $0.sorted { ($0.name ?? "").localizedStandardCompare($1.name ?? "") == .orderedAscending } }
        active = Dictionary(uniqueKeysWithValues: presets.keys.map { app in
            (app, UserDefaults.standard.string(forKey: "activePreset.\(app)") ?? presets[app]?.first?.name ?? "")
        })
    }

    /// First launch: bring over BlackTangent's profiles and settings, then add starters for apps with no preset.
    func prepare() {
        // Tangent Emulator (the name until 2026-12-01) kept its presets and Resolve pages here: move them once.
        let support = Self.folder.deletingLastPathComponent().deletingLastPathComponent()
        let old = support.appendingPathComponent("Tangent Emulator"), new = support.appendingPathComponent("Panel Hub")
        if !FileManager.default.fileExists(atPath: new.path) { try? FileManager.default.moveItem(at: old, to: new) }
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        load()
        migrateFromBlackTangent()
        load()  // so the starters below see the migrated presets and don't overwrite them
        for url in Bundle.main.urls(forResourcesWithExtension: "json", subdirectory: "Profiles") ?? [] {
            if let p = try? JSONDecoder().decode(Profile.self, from: Data(contentsOf: url)), presets[p.app] == nil {
                write(p, as: "Default")
            }
        }
        if presets[Profile.anyApp] == nil {
            write(Profile(app: Profile.anyApp, layouts: [Profile.defaultLayout: Layout()]), as: "Default")
        }
        load()
    }

    private func migrateFromBlackTangent() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: "migratedFromBlackTangent") else { return }
        defaults.set(true, forKey: "migratedFromBlackTangent")
        if let old = UserDefaults(suiteName: "fr.oz-color.blacktangent") {
            for (key, value) in old.dictionaryRepresentation()
            where key == "loginAsked" || key.hasPrefix("controlsPath.") {  // not "paused": a temporary state
                if defaults.object(forKey: key) == nil { defaults.set(value, forKey: key) }
            }
        }
        let oldFolder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("BlackTangent/Profiles")
        for url in (try? FileManager.default.contentsOfDirectory(at: oldFolder, includingPropertiesForKeys: nil)) ?? []
        where url.pathExtension == "json" {
            if let p = try? JSONDecoder().decode(Profile.self, from: Data(contentsOf: url)), presets[p.app] == nil {
                write(p, as: "Default")
            }
        }
    }

    // MARK: Editing

    /// Change the active preset of an app now and save it.
    func update(_ app: String, _ change: (inout Profile) -> Void) {
        guard var p = current(app), let name = p.name else { return }
        change(&p)
        p.name = name
        replace(p)
        write(p, as: name)
    }

    /// A keyboard-only app, matched by bundle ID; starts with one empty preset. Returns the app's preset name.
    @discardableResult
    func addApp(name: String, bundleID: String) -> String {
        if let existing = presets.values.joined().first(where: { $0.bundleID == bundleID }) { return existing.app }
        var app = name, n = 2
        while presets[app] != nil { app = "\(name) \(n)"; n += 1 }  // don't clash with a Tangent app's presets
        write(Profile(app: app, layouts: [Profile.defaultLayout: Layout()], bundleID: bundleID), as: "Default")
        load()
        return app
    }

    func select(_ app: String, _ name: String) {
        active[app] = name
        UserDefaults.standard.set(name, forKey: "activePreset.\(app)")
    }

    /// New preset: a copy of the current one, or empty.
    func create(_ app: String, named name: String, copy: Bool) {
        let name = uniqueName(app, name)
        var p = copy ? (current(app) ?? Profile(app: app, layouts: [:]))
            : Profile(app: app, layouts: [Profile.defaultLayout: Layout()], bundleID: current(app)?.bundleID)
        p.name = name
        write(p, as: name)
        load()
        select(app, name)
    }

    func rename(_ app: String, from old: String, to new: String) {
        guard var p = presets[app]?.first(where: { $0.name == old }), !new.isEmpty, new != old else { return }
        let new = uniqueName(app, new)
        p.name = new
        write(p, as: new)
        try? FileManager.default.removeItem(at: file(app, old))
        load()
        if active[app] == old { select(app, new) }
    }

    func delete(_ app: String, _ name: String) {
        guard (presets[app]?.count ?? 0) > 1 else { return }  // an app always keeps one preset
        try? FileManager.default.removeItem(at: file(app, name))
        load()
        if active[app] == name, let first = presets[app]?.first?.name { select(app, first) }
    }

    func export(_ app: String, _ name: String, to url: URL) throws {
        guard let p = presets[app]?.first(where: { $0.name == name }) else { return }
        try encode(p).write(to: url, options: .atomic)
    }

    /// Adds a preset from a file (its app is inside it) and makes it active. Returns its app.
    @discardableResult
    func importPreset(from url: URL) throws -> String {
        var p = try JSONDecoder().decode(Profile.self, from: Data(contentsOf: url))
        let name = uniqueName(p.app, url.deletingPathExtension().lastPathComponent)
        p.name = name
        write(p, as: name)
        load()
        select(p.app, name)
        return p.app
    }

    // MARK: Files

    /// A Tangent app with no preset yet starts from a copy of the app whose name starts its own
    /// ("Livegrade Frontier" from "Livegrade": same Pomfort driver, same controls file).
    func adopt(_ app: String) {
        guard !app.isEmpty, presets[app] == nil,
              let base = presets.keys.filter({ $0 != app && app.lowercased().hasPrefix($0.lowercased()) }).max(by: { $0.count < $1.count }),
              var p = current(base) else { return }
        p.app = app
        write(p, as: p.name ?? "Default")
        load()
    }

    private func replace(_ p: Profile) {
        guard var list = presets[p.app], let i = list.firstIndex(where: { $0.name == p.name }) else { return }
        list[i] = p
        presets[p.app] = list
    }

    private func uniqueName(_ app: String, _ wanted: String) -> String {
        let base = wanted.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespaces)
        let taken = Set(names(app))
        var name = base.isEmpty ? "Preset" : base, n = 2
        while taken.contains(name) { name = "\(base) \(n)"; n += 1 }
        return name
    }

    private func file(_ app: String, _ name: String) -> URL {
        Self.folder.appendingPathComponent(app, isDirectory: true).appendingPathComponent("\(name).json")
    }

    private func encode(_ p: Profile) throws -> Data {
        var copy = p
        copy.name = nil  // the file name is the preset name
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try enc.encode(copy)
    }

    private func write(_ p: Profile, as name: String) {
        let url = file(p.app, name)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try encode(p).write(to: url, options: .atomic)
        } catch {
            NSLog("Panel Hub: could not save %@: %@", url.path, "\(error)")
        }
    }
}
