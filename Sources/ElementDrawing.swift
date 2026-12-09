import SwiftUI

// The Tangent Element in the mapping window, drawn from Thomas's photos (8 and 9 Dec 2026). Panels go anywhere
// (drag them), can be added (several of one kind: Bt 2...) and removed (right-click). Flat grey keys, dark knobs
// in wells, red trackballs in grey dishes, black displays showing what the real ones show. Controls use ElementMap.

extension ElementPanel: Codable {}

/// A panel in the drawing: its kind, unit number (which physical panel of that kind) and top-left corner.
struct PlacedPanel: Codable, Hashable {
    var kind: ElementPanel
    var unit: Int
    var x: CGFloat
    var y: CGFloat
    var id: String { "\(kind.key)\(unit)" }
    var name: String { ElementUnit(panel: kind, unit: unit).name }
}

enum ElementLayout {
    static let height: CGFloat = 720, gap: CGFloat = 36
    static func width(_ p: ElementPanel) -> CGFloat { [ElementPanel.bt: 360, .kb: 360, .tk: 1060, .mf: 700][p]! }
    /// The Tk's body starts lower: its display sits on a tab above it.
    static let tkTop: CGFloat = 120

    /// The panels in the drawing, where Thomas put them (UserDefaults "element.panels"). Default: one of each,
    /// in his desk order Bt, Kb, Tk, Mf.
    static var placed: [PlacedPanel] {
        get {
            if let d = UserDefaults.standard.data(forKey: "element.panels"),
               let p = try? JSONDecoder().decode([PlacedPanel].self, from: d), !p.isEmpty { return p }
            var x: CGFloat = 0
            return [ElementPanel.bt, .kb, .tk, .mf].map { k in
                defer { x += width(k) + gap }
                return PlacedPanel(kind: k, unit: 1, x: x, y: 0)
            }
        }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "element.panels") }
    }

    static func frame(_ p: PlacedPanel) -> CGRect { CGRect(x: p.x, y: p.y, width: width(p.kind), height: height) }

    /// Where a panel lands when dropped near `proposed`: its edges snap to the other panels' (side by side with a
    /// gap, or aligned) within `snap` points, else a 10-point grid; and it never overlaps another panel: if it would,
    /// it goes to the nearest free place among the snapped ones.
    static let snap: CGFloat = 45
    static func place(_ kind: ElementPanel, near proposed: CGPoint, among others: [PlacedPanel]) -> CGPoint {
        let w = width(kind), h = height
        var xs: [CGFloat] = [], ys: [CGFloat] = []
        for o in others {
            let f = frame(o)
            xs += [f.maxX + gap, f.minX - w - gap, f.minX, f.maxX - w]
            ys += [f.minY, f.maxY + gap, f.minY - h - gap, f.maxY - h]
        }
        func nearest(_ v: CGFloat, _ list: [CGFloat]) -> CGFloat {
            list.min { abs($0 - v) < abs($1 - v) }.flatMap { abs($0 - v) <= snap ? $0 : nil } ?? (v / 10).rounded() * 10
        }
        func free(_ p: CGPoint) -> Bool {
            let r = CGRect(x: p.x, y: p.y, width: w, height: h).insetBy(dx: 1, dy: 1)
            return !others.contains { frame($0).intersects(r) }
        }
        let snapped = CGPoint(x: nearest(proposed.x, xs), y: nearest(proposed.y, ys))
        if free(snapped) { return snapped }
        let candidates = (xs + [snapped.x]).flatMap { x in (ys + [snapped.y]).map { CGPoint(x: x, y: $0) } }.filter(free)
        func distance(_ p: CGPoint) -> CGFloat { hypot(p.x - proposed.x, p.y - proposed.y) }
        return candidates.min { distance($0) < distance($1) } ?? CGPoint(x: (bounds(others).maxX + gap), y: bounds(others).minY)
    }
    static func bounds(_ placed: [PlacedPanel]) -> CGRect {
        placed.map(frame).reduce(CGRect.null) { $0.union($1) }
    }

    /// Displays: display number and frame in the panel.
    static func displays(_ p: ElementPanel) -> [(Int, CGRect)] {
        switch p {
        case .bt, .kb: return [(0, CGRect(x: 30, y: 34, width: 300, height: 104))]
        case .tk: return [(0, CGRect(x: 365, y: 16, width: 330, height: 92))]
        case .mf: return [(0, CGRect(x: 40, y: 34, width: 300, height: 104)), (1, CGRect(x: 380, y: 34, width: 280, height: 104))]
        }
    }

    /// A key on a panel: n = its button number on that panel.
    struct Key { let n: Int; let kind: ElementPanel; let x: CGFloat; let y: CGFloat; var d: CGFloat = 62; var label = "" }

    static let gridX: [CGFloat] = [85, 180, 275]
    static let gridY: [CGFloat] = [215, 320, 425, 530]
    static let tkBalls: [CGFloat] = [190, 530, 870]
    static let tkBallY: CGFloat = 480
    static let mfBall = CGPoint(x: 540, y: 420)
    static let mfGridX: [CGFloat] = [105, 200, 295], mfGridY: [CGFloat] = [230, 325, 420, 515]

    static let keys: [Key] = {
        var k: [Key] = []
        for n in 0..<12 { k.append(Key(n: n, kind: .bt, x: gridX[n % 3], y: gridY[n / 3])) }
        k += [Key(n: 12, kind: .bt, x: 85, y: 650, d: 48, label: "A"), Key(n: 13, kind: .bt, x: 275, y: 650, d: 48, label: "B")]
        k += [Key(n: 12, kind: .kb, x: 85, y: 650, d: 48, label: "A"), Key(n: 13, kind: .kb, x: 275, y: 650, d: 48, label: "B")]
        // Tk: A, then a dot and a ring key per ball (staggered on the outer balls, as on the panel), B
        let top = tkTop + 125
        k += [Key(n: 0, kind: .tk, x: 75, y: top, d: 42, label: "A"), Key(n: 7, kind: .tk, x: 985, y: top, d: 42, label: "B")]
        let tkKeys: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [(205, top, 262, top + 26), (493, top, 567, top), (793, top + 26, 850, top)]
        for (b, (dx, dy, rx, ry)) in tkKeys.enumerated() {
            k += [Key(n: 1 + 2 * b, kind: .tk, x: dx, y: dy, d: 42, label: "●"),
                  Key(n: 2 + 2 * b, kind: .tk, x: rx, y: ry, d: 42, label: "◎")]
        }
        for n in 0..<12 { k.append(Key(n: n, kind: .mf, x: mfGridX[n % 3], y: mfGridY[n / 3])) }
        k += [Key(n: 19, kind: .mf, x: 495, y: 230, d: 46, label: "●"), Key(n: 20, kind: .mf, x: 580, y: 230, d: 46, label: "◎")]
        let bottom: [(Int, CGFloat, String)] = [(12, 105, "A"), (13, 215, "◀"), (14, 285, "■"), (15, 355, "▶"), (16, 470, "⏮"), (17, 540, "⏭"), (18, 640, "B")]
        for (n, x, l) in bottom { k.append(Key(n: n, kind: .mf, x: x, y: 640, d: 46, label: l)) }
        return k
    }()

    static func title(_ s: Spot) -> String {
        let c: Control
        switch s {
        case .knob(let i): c = .knob(i)
        case .ball(let i): c = .ballX(i)
        case .ring(let i): c = .ring(i)
        case .button(let i): c = .button(i)
        }
        guard let (p, unit, n) = ElementMap.source(c).map({ ($0.panel, $0.unit, $0.number) }) else { return "Control" }
        let panel = ElementUnit(panel: p, unit: unit).name
        let side = ["left", "middle", "right"]
        switch s {
        case .knob: return "\(panel) knob \(n + 1)"
        case .ball: return p == .mf ? "\(panel) ball" : "\(panel) \(side[n / 3]) ball"
        case .ring: return p == .mf ? "\(panel) ring" : "\(panel) \(side[n / 3]) ring"
        case .button:
            switch (p, n) {
            case (.tk, 0), (.bt, 12), (.kb, 12), (.mf, 12): return "\(panel) A key"
            case (.tk, 7), (.bt, 13), (.kb, 13), (.mf, 18): return "\(panel) B key"
            case (.tk, 1...6): return "\(panel) \(side[(n - 1) / 2]) \(n % 2 == 1 ? "dot" : "ring") key"
            case (.mf, 13): return "\(panel) play reverse"
            case (.mf, 14): return "\(panel) stop"
            case (.mf, 15): return "\(panel) play"
            case (.mf, 16): return "\(panel) previous"
            case (.mf, 17): return "\(panel) next"
            case (.mf, 19): return "\(panel) dot key"
            case (.mf, 20): return "\(panel) ring key"
            default: return "\(panel) key \(n + 1)"
            }
        }
    }

    /// Which panel of the drawing a spot is on, and its centre-top there (for the hover bubble), panel-local.
    static func anchor(_ s: Spot) -> (kind: ElementPanel, unit: Int, point: CGPoint)? {
        switch s {
        case .knob(let i):
            return (.kb, i / ElementMap.unitKnobs + 1, CGPoint(x: gridX[i % 12 % 3], y: gridY[i % 12 / 3] - 52))
        case .ball(let i), .ring(let i):
            let ring: CGFloat = { if case .ring = s { return 1 } else { return 0 } }()
            let w = i % ElementMap.unitBalls, unit = i / ElementMap.unitBalls + 1
            if w == 3 { return (.mf, unit, CGPoint(x: mfBall.x, y: mfBall.y - 85 - ring * 50)) }
            return (.tk, unit, CGPoint(x: tkBalls[w], y: tkBallY - 95 - ring * 60))
        case .button(let i):
            guard let (p, unit, n) = ElementMap.source(.button(i)).map({ ($0.panel, $0.unit, $0.number) }),
                  let k = keys.first(where: { $0.kind == p && $0.n == n }) else { return nil }
            return (p, unit, CGPoint(x: k.x, y: k.y - k.d / 2 - 18))
        }
    }
}

struct ElementDrawing: View {
    @ObservedObject var model: MapperModel
    @State private var placed = ElementLayout.placed
    /// The panel being dragged, how far it's shown moved, and the panel it would swap places with.
    struct Drag { var from: PlacedPanel; var by: CGSize; var swap: PlacedPanel? }
    @State private var drag: Drag?
    static let canvas = "elementCanvas"

    var body: some View {
        let bounds = ElementLayout.bounds(placed)
        GeometryReader { geo in
            let s = min(geo.size.width / bounds.width, geo.size.height / bounds.height)
            ZStack(alignment: .topLeading) {
                ForEach(placed, id: \.id) { panel($0, bounds: bounds) }
                bubble(bounds)
            }
            .coordinateSpace(name: Self.canvas)  // drags are measured on the drawing, not on the moving panel
            .frame(width: bounds.width, height: bounds.height, alignment: .topLeading)
            .scaleEffect(s, anchor: .topLeading)
            .frame(width: bounds.width * s, height: bounds.height * s, alignment: .topLeading)
        }
        .aspectRatio(bounds.width / bounds.height, contentMode: .fit)
        .overlay(alignment: .topTrailing) { addMenu.offset(y: -6) }
    }

    /// Add a panel: the next unit of that kind (Bt 2, Bt 3...), to the right of the others.
    private var addMenu: some View {
        Menu {
            ForEach([ElementPanel.bt, .kb, .tk, .mf], id: \.self) { k in
                Button("Add \(k.name)") {
                    let b = ElementLayout.bounds(placed)
                    add(k, near: CGPoint(x: b.maxX + ElementLayout.gap, y: b.minY))
                }
            }
        } label: {
            Label("Add Panel", systemImage: "plus").font(.system(size: 12, weight: .medium))
        }
        .menuStyle(.borderlessButton).fixedSize().tint(Color.white.opacity(0.75)).focusable(false)
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 7).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(Theme.cardBorder))
        .help("Add an Element panel to the drawing. Panels of one kind are numbered by serial number.")
    }

    /// A new panel of that kind, the next free unit number (Bt 2, Bt 3...), placed near `point` without overlapping.
    private func add(_ k: ElementPanel, near point: CGPoint) {
        let taken = Set(placed.filter { $0.kind == k }.map(\.unit))
        let unit = (1...).first { !taken.contains($0) }!
        let at = ElementLayout.place(k, near: point, among: placed)
        save(placed + [PlacedPanel(kind: k, unit: unit, x: at.x, y: at.y)])
    }

    private func save(_ p: [PlacedPanel]) {
        ElementLayout.placed = p
        withAnimation(.easeInOut(duration: 0.2)) { placed = p }
        model.hovered = nil
    }

    /// Drag a panel by its body or display to move it: it snaps to the other panels as it goes and never overlaps
    /// one. With the pointer over another panel, the two swap places.
    private func move(_ p: PlacedPanel, bounds: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(Self.canvas))
            .onChanged { v in
                let pointer = CGPoint(x: v.location.x + bounds.minX, y: v.location.y + bounds.minY)
                model.hovered = nil
                if let q = placed.first(where: { $0 != p && ElementLayout.frame($0).contains(pointer) }) {
                    if drag?.swap != q {
                        withAnimation(.easeInOut(duration: 0.18)) { drag = Drag(from: p, by: CGSize(width: q.x - p.x, height: q.y - p.y), swap: q) }
                    }
                    return
                }
                let to = ElementLayout.place(p.kind, near: CGPoint(x: p.x + v.translation.width, y: p.y + v.translation.height),
                                             among: placed.filter { $0 != p })
                let by = CGSize(width: to.x - p.x, height: to.y - p.y)
                if drag?.swap != nil { withAnimation(.easeInOut(duration: 0.18)) { drag = Drag(from: p, by: by) } }
                else { drag = Drag(from: p, by: by) }
            }
            .onEnded { _ in
                guard let d = drag else { return }
                var next = placed.filter { $0 != p && $0 != d.swap }
                if let q = d.swap {  // swap: each takes the other's place, nudged only if the sizes differ and it would overlap
                    var moved = p, other = q
                    let at = ElementLayout.place(p.kind, near: CGPoint(x: q.x, y: q.y), among: next)
                    moved.x = at.x; moved.y = at.y
                    let back = ElementLayout.place(q.kind, near: CGPoint(x: p.x, y: p.y), among: next + [moved])
                    other.x = back.x; other.y = back.y
                    next += [moved, other]
                } else {
                    var moved = p
                    moved.x += d.by.width; moved.y += d.by.height
                    next.append(moved)
                }
                let order = placed.map(\.id)  // keep the list order (it's the drawing order)
                next.sort { (order.firstIndex(of: $0.id) ?? 0) < (order.firstIndex(of: $1.id) ?? 0) }
                ElementLayout.placed = next
                withAnimation(.easeInOut(duration: 0.15)) { placed = next; drag = nil }
            }
    }

    private func panel(_ placedPanel: PlacedPanel, bounds: CGRect) -> some View {
        let p = placedPanel.kind, unit = placedPanel.unit
        let w = ElementLayout.width(p)
        let top: CGFloat = p == .tk ? ElementLayout.tkTop : 0
        let shift: CGSize = {
            guard let d = drag else { return .zero }
            if d.from.id == placedPanel.id { return d.by }
            if d.swap?.id == placedPanel.id { return CGSize(width: d.from.x - placedPanel.x, height: d.from.y - placedPanel.y) }
            return .zero
        }()
        return ZStack(alignment: .topLeading) {
            Group {
                if p == .tk {  // the display tab above the Tk
                    UnevenRounded(top: 14, bottom: 0).fill(Self.bodyTop)
                        .frame(width: 370, height: top + 20).position(x: w / 2, y: (top + 20) / 2)
                }
                VStack(spacing: 0) {  // body: a lighter sloped band where the displays sit, then the flat deck
                    Self.bodyTop.frame(height: p == .tk ? 26 : 160)
                    Self.body
                }
                .clipShape(RoundedRectangle(cornerRadius: 20))
                .overlay(RoundedRectangle(cornerRadius: 20).stroke(Color.white.opacity(0.07), lineWidth: 2))
                .shadow(color: .black.opacity(0.6), radius: 24, y: 12)
                .frame(width: w, height: ElementLayout.height - top)
                .offset(y: top)
            }
            .contentShape(Rectangle())
            .gesture(move(placedPanel, bounds: bounds))
            .onDrop(of: [.plainText], isTargeted: nil) { _ in false }
            ForEach(ElementLayout.displays(p), id: \.0) { d, r in
                ElementScreen(lines: model.elementDisplays[MapperModel.displayKey(ElementUnit(panel: p, unit: unit), d)] ?? [],
                              name: d == 0 ? placedPanel.name : "")
                    .frame(width: r.width, height: r.height)
                    .position(x: r.midX, y: r.midY)
                    .gesture(move(placedPanel, bounds: bounds))
            }
            ForEach(ElementLayout.keys.filter { $0.kind == p }, id: \.n) { key($0, unit: unit) }
            if p == .kb { ForEach(0..<12, id: \.self) { knob($0, unit: unit) } }
            if p == .tk {
                ForEach(0..<3, id: \.self) { b in
                    ball((unit - 1) * ElementMap.unitBalls + b, center: CGPoint(x: ElementLayout.tkBalls[b], y: ElementLayout.tkBallY), dish: 300, size: 150)
                }
            }
            if p == .mf { ball((unit - 1) * ElementMap.unitBalls + 3, center: ElementLayout.mfBall, dish: 270, size: 136) }
        }
        .frame(width: w, height: ElementLayout.height, alignment: .topLeading)
        .contextMenu {
            Button("Duplicate \(placedPanel.name)") {
                add(p, near: CGPoint(x: placedPanel.x + w + ElementLayout.gap, y: placedPanel.y))
            }
            Button("Remove \(placedPanel.name) from the drawing") { save(placed.filter { $0 != placedPanel }) }
                .disabled(placed.count < 2)
        }
        .offset(x: placedPanel.x - bounds.minX + shift.width, y: placedPanel.y - bounds.minY + shift.height)
        .zIndex(drag?.from.id == placedPanel.id ? 1 : 0)
    }

    static let body = Color(white: 0.17), bodyTop = Color(white: 0.21)

    /// Keys are flat, light grey pads (the A / B and dot / ring keys darker grey); knobs are dark and stand in a
    /// black well, so the two never look alike (Thomas's photo, 9 Dec 2026).
    private func key(_ k: ElementLayout.Key, unit: Int) -> some View {
        let index = ElementMap.button(k.kind, unit: unit, k.n)
        let a = model.peek ? nil : model.assignment(.button(index))
        let on = model.selected == .button(index)
        let label = model.actionsShown ? model.label(a) : nil
        let pad = k.label.isEmpty
        return ZStack {
            interactive(.button(index),
                Circle()  // slightly domed: lighter towards the upper left, a soft shade at the rim
                    .fill(RadialGradient(colors: pad ? [Color(white: 0.56), Color(white: 0.45), Color(white: 0.36)]
                                                     : [Color(white: 0.4), Color(white: 0.3), Color(white: 0.23)],
                                         center: UnitPoint(x: 0.4, y: 0.32), startRadius: 1, endRadius: k.d * 0.62))
                    .overlay(Circle().stroke(on ? Theme.accent : a != nil ? Theme.accent.opacity(0.6) : Color.black.opacity(0.5),
                                             lineWidth: on ? 4 : a != nil ? 3 : 2))
                    .overlay(Text(k.label).font(.system(size: k.d * 0.34, weight: .semibold)).foregroundStyle(Color.white.opacity(0.9)))
                    .shadow(color: on ? Theme.accent.opacity(0.8) : .black.opacity(0.7), radius: on ? 12 : 5, y: on ? 0 : 4)
                    .frame(width: k.d, height: k.d)
                    .contentShape(Circle()))
            if let label {
                Text(label).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.accent)
                    .lineLimit(1).minimumScaleFactor(0.55).frame(width: 92)
                    .offset(y: k.d / 2 + 11).allowsHitTesting(false)
            }
        }
        .position(x: k.x, y: k.y)
    }

    private func knob(_ local: Int, unit: Int) -> some View {
        let i = (unit - 1) * ElementMap.unitKnobs + local
        let assigned = model.peek ? nil : model.label(model.assignment(.knob(i)))
        let on = model.selected == .knob(i)
        let x = ElementLayout.gridX[local % 3], y = ElementLayout.gridY[local / 3]
        return ZStack {
            Circle().fill(Color.black.opacity(0.85))  // the well the knob stands in
                .frame(width: 80, height: 80)
                .position(x: x, y: y)
            Circle()  // flat-topped knob, as on the Micro drawing: plain cap, thin rim
                .fill(Color(white: 0.2))
                .overlay(Circle().inset(by: 5).fill(Color(white: 0.24)))
                .overlay(Circle().stroke(on ? Theme.accent : assigned != nil ? Theme.accent.opacity(0.6) : Color.white.opacity(0.14),
                                         lineWidth: on ? 5 : assigned != nil ? 2.5 : 1.5))
                .shadow(color: on ? Theme.accent.opacity(0.8) : .black.opacity(0.5), radius: on ? 14 : 4, y: on ? 0 : 3)
                .frame(width: 56, height: 56)
                .position(x: x, y: y)
            if model.actionsShown, let assigned {
                Text(assigned).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.accent)
                    .lineLimit(1).minimumScaleFactor(0.55).frame(width: 92)
                    .position(x: x, y: y + 52)
            }
            interactive(.knob(i), Color.clear.contentShape(Rectangle()).frame(width: 90, height: 100))
                .position(x: x, y: y + 8)
        }
    }

    private func ball(_ i: Int, center c: CGPoint, dish: CGFloat, size: CGFloat) -> some View {
        let ringOn = model.selected == .ring(i), ballOn = model.selected == .ball(i)
        let ringLabel = model.peek ? nil : model.label(model.assignment(.ring(i)))
        return ZStack {
            interactive(.ring(i),
                Circle()  // grey dish: the ring you turn
                    .fill(RadialGradient(colors: [Color(white: 0.36), Color(white: 0.27)], center: .center, startRadius: size / 2, endRadius: dish / 2))
                    .overlay(Circle().stroke(ringOn ? Theme.accent : Color.black.opacity(0.35), lineWidth: ringOn ? 6 : 2))
                    .shadow(color: ringOn ? Theme.accent.opacity(0.7) : .black.opacity(0.6), radius: ringOn ? 18 : 10, y: ringOn ? 0 : 6)
                    .frame(width: dish, height: dish)
                    .contentShape(Circle()))
            Circle().fill(Color(white: 0.1)).frame(width: size + 26, height: size + 26).allowsHitTesting(false)
            interactive(.ball(i),
                Circle()  // red trackball
                    .fill(RadialGradient(colors: [Color(red: 1, green: 0.45, blue: 0.45), Color(red: 0.75, green: 0.05, blue: 0.1),
                                                  Color(red: 0.25, green: 0, blue: 0.02)],
                                         center: UnitPoint(x: 0.38, y: 0.32), startRadius: 3, endRadius: size * 0.62))
                    .overlay(Ellipse().fill(Color.white.opacity(0.3)).frame(width: size * 0.24, height: size * 0.14).offset(x: -size * 0.16, y: -size * 0.22))
                    .overlay(Circle().stroke(ballOn ? Theme.accent : Color.black.opacity(0.4), lineWidth: ballOn ? 6 : 1))
                    .shadow(color: ballOn ? Theme.accent.opacity(0.8) : .clear, radius: 16)
                    .frame(width: size, height: size)
                    .contentShape(Circle()))
            VStack(spacing: 2) {
                Text(model.peek ? "" : model.wheel(i) ?? "").font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.accent)
                if model.actionsShown, let ringLabel {
                    Text("Ring: \(ringLabel)").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.accent.opacity(0.8))
                }
            }
            .offset(y: dish / 2 + 20).allowsHitTesting(false)
        }
        .position(c)
    }

    /// Click to select, hover to see what it does, drag onto another control of the same kind to swap.
    private func interactive<V: View>(_ spot: Spot, _ view: V) -> some View {
        view
            .onTapGesture { model.selected = spot }
            .onHover { inside in
                if inside { model.hovered = spot } else if model.hovered == spot { model.hovered = nil }
            }
            .onDrag { NSItemProvider(object: spot.text as NSString) }
            .onDrop(of: [.plainText], isTargeted: nil) { providers in
                guard let p = providers.first else { return false }
                _ = p.loadObject(ofClass: NSString.self) { obj, _ in
                    guard let text = obj as? String, let from = Spot(text: text) else { return }
                    DispatchQueue.main.async { model.move(from: from, to: spot) }
                }
                return true
            }
    }

    @ViewBuilder private func bubble(_ bounds: CGRect) -> some View {
        if let h = model.hovered, let a = ElementLayout.anchor(h),
           let p = placed.first(where: { $0.kind == a.kind && $0.unit == a.unit }) {
            Text(model.summary(h)).font(.system(size: 15, weight: .medium)).foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 9).fill(Color.black.opacity(0.88)))
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(Theme.accent.opacity(0.6)))
                .fixedSize()
                .position(x: p.x - bounds.minX + a.point.x, y: p.y - bounds.minY + a.point.y)
                .allowsHitTesting(false)
                .zIndex(2)
        }
    }
}

/// One Element display: 5 lines of 33 characters, white on black, highlighted characters (high bit) inverted.
/// Shows what the real display shows; the panel's name, dimmed, while it shows nothing.
struct ElementScreen: View {
    let lines: [[UInt8]]
    let name: String

    var body: some View {
        GeometryReader { g in
            let font = Font.system(size: g.size.width / CGFloat(ElementReport.width) / 0.6, weight: .regular, design: .monospaced)
            ZStack {
                RoundedRectangle(cornerRadius: 6).fill(Color.black)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.white.opacity(0.08)))
                if lines.allSatisfy({ $0.allSatisfy { $0 == 0x20 } }) {
                    Text(name).font(.system(size: 18, weight: .semibold)).foregroundStyle(Color.white.opacity(0.25))
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(0..<ElementReport.lines, id: \.self) { n in
                            Text(Self.text(n < lines.count ? lines[n] : [])).font(font).lineLimit(1).fixedSize()
                                .frame(maxHeight: .infinity)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
    }

    static func text(_ bytes: [UInt8]) -> AttributedString {
        let padded = Array(bytes.prefix(ElementReport.width)) + [UInt8](repeating: 0x20, count: max(0, ElementReport.width - bytes.count))
        var out = AttributedString()
        for b in padded {
            let c = b & 0x7F
            var ch = AttributedString(String(Character(Unicode.Scalar(c >= 0x20 && c < 0x7F ? c : 0x20))))
            if b & 0x80 != 0 { ch.foregroundColor = .black; ch.backgroundColor = Color(white: 0.85) }
            else { ch.foregroundColor = Color(white: 0.88) }
            out += ch
        }
        return out
    }
}

/// A rectangle with rounded top corners only (macOS 13 has no UnevenRoundedRectangle).
struct UnevenRounded: Shape {
    let top: CGFloat, bottom: CGFloat
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.minY + top))
        p.addQuadCurve(to: CGPoint(x: r.minX + top, y: r.minY), control: CGPoint(x: r.minX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX - top, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY + top), control: CGPoint(x: r.maxX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        p.closeSubpath()
        return p
    }
}
