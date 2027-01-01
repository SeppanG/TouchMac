// Modalità DJ: zone sullo schermo touch che inviano MIDI, una per dito, tutte insieme.
//
// macOS ha un solo puntatore, quindi con i clic simulati non si possono tenere premuti
// due controlli insieme. In modalità DJ ogni dito che tocca una zona la "cattura" e invia
// MIDI alla sorgente virtuale "TouchMac DJ"; l'app (es. VirtualDJ) li mappa con "Learn".
// Le dita fuori dalle zone continuano a fare da mouse.

import Cocoa

struct DJZone: Codable {
    enum Kind: String, Codable, CaseIterable {
        case button, faderV, faderH, knob
        var label: String {
            switch self {
            case .button: return "Pulsante / pad"
            case .faderV: return "Fader verticale"
            case .faderH: return "Fader orizzontale"
            case .knob: return "Manopola (trascina su/giù)"
            }
        }
        var usesNote: Bool { self == .button }
    }
    var name: String
    var kind: Kind
    var x: Double, y: Double, w: Double, h: Double   // frazioni dello schermo touch, y dall'alto
    var channel: UInt8 = 1
    var number: UInt8                                 // nota (pulsanti) o CC (fader/manopole)
    // Zone create dalla skin di VirtualDJ: invece del MIDI usano mouse e tasti (senza licenza Pro).
    var action: String? = nil                         // azione VDJScript della skin, es. "deck 1 play_button"
    var keys: [String]? = nil                         // tasti VirtualDJ: [tieni] per i pulsanti, [su, giù] per fader/manopole

    var isSkinZone: Bool { action != nil }
    /// Il piatto (jog) nella skin di VirtualDJ: si gira attorno al centro.
    var isJog: Bool { action?.hasSuffix("get_rotation") ?? false }

    func contains(_ p: CGPoint) -> Bool {
        Double(p.x) >= x && Double(p.x) <= x + w && Double(p.y) >= y && Double(p.y) <= y + h
    }
    var midiLabel: String {
        if isSkinZone { return keys.map { "mouse · tasti " + $0.joined(separator: " / ") } ?? "solo mouse" }
        return (kind.usesNote ? "Nota \(number)" : "CC \(number)") + " · can. \(channel)"
    }
}

final class DJRouter {
    var enabled = UserDefaults.standard.bool(forKey: "djMode")
    private(set) var zones: [DJZone] = []
    let midi = MIDIOut()
    var onChange: (() -> Void)?        // per ridisegnare l'overlay (zone premute)

    private struct Capture {
        var zone: Int; var last: CGPoint
        var viaMouse = false          // zona della skin comandata col mouse (il primo dito)
        var stepAcc: Double = 0       // fader/manopole a tasti: percentuale accumulata
    }
    /// Frazioni dello schermo touch -> coordinate globali (per il mouse). La imposta l'AppDelegate.
    var toScreen: ((CGPoint) -> CGPoint)?
    private var mouseOwner: Int?              // id del dito che tiene il mouse
    private var freeFingersLastFrame = 0
    private var captured: [Int: Capture] = [:]
    private var freeIDs = Set<Int>()
    private var knobValues: [Int: Double] = [:]
    private(set) var pressed = Set<Int>()

    // Disposizioni di zone con nome (una per skin o vista dell'app DJ)
    private(set) var profiles: [String: [DJZone]] = [:]
    private(set) var current = "Predefinita"
    var profileNames: [String] { profiles.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending } }

    init() {
        let d = UserDefaults.standard
        if let data = d.data(forKey: "djProfiles"),
           let p = try? JSONDecoder().decode([String: [DJZone]].self, from: data), !p.isEmpty {
            profiles = p
            current = d.string(forKey: "djCurrentProfile").flatMap { p[$0] != nil ? $0 : nil } ?? profileNames[0]
        } else {
            // prima versione: le zone erano in "djZones", diventano la disposizione "Predefinita"
            var old: [DJZone] = []
            if let data = d.data(forKey: "djZones"), let z = try? JSONDecoder().decode([DJZone].self, from: data) { old = z }
            profiles = [current: old]
        }
        zones = profiles[current] ?? []
    }

    func save() {
        profiles[current] = zones
        let d = UserDefaults.standard
        d.set(try? JSONEncoder().encode(profiles), forKey: "djProfiles")
        d.set(current, forKey: "djCurrentProfile")
        d.set(enabled, forKey: "djMode")
    }

    func selectProfile(_ name: String) {
        guard let z = profiles[name] else { return }
        releaseAll()
        profiles[current] = zones
        current = name
        zones = z
        knobValues = [:]
        save()
    }

    /// Salva le zone attuali con un nuovo nome e passa a quella disposizione.
    func saveProfile(as name: String) {
        profiles[current] = zones
        profiles[name] = zones
        current = name
        save()
    }

    func newEmptyProfile(_ name: String) {
        releaseAll()
        profiles[current] = zones
        profiles[name] = []
        current = name
        zones = []
        save()
    }

    func renameProfile(to name: String) {
        guard name != current, profiles[name] == nil else { return }
        profiles[current] = nil
        current = name
        save()
    }

    func deleteCurrentProfile() {
        guard profiles.count > 1 else { return }
        releaseAll()
        profiles[current] = nil
        current = profileNames[0]
        zones = profiles[current] ?? []
        save()
    }

    func exportProfile(to url: URL) throws {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        struct File: Codable { let name: String; let zones: [DJZone] }
        try enc.encode(File(name: current, zones: zones)).write(to: url)
    }

    func importProfile(from url: URL) throws -> String {
        struct File: Codable { let name: String; let zones: [DJZone] }
        let f = try JSONDecoder().decode(File.self, from: Data(contentsOf: url))
        var name = f.name
        var n = 2
        while profiles[name] != nil { name = "\(f.name) (\(n))"; n += 1 }
        releaseAll()
        profiles[current] = zones
        profiles[name] = f.zones
        current = name
        zones = f.zones
        save()
        return name
    }

    /// Sposta/ridimensiona una zona (frazioni dello schermo). Salva solo se save è true.
    func setFrame(_ i: Int, _ r: CGRect, save doSave: Bool) {
        guard zones.indices.contains(i) else { return }
        zones[i].x = Double(max(0, min(1 - r.width, r.minX)))
        zones[i].y = Double(max(0, min(1 - r.height, r.minY)))
        zones[i].w = Double(min(1, r.width))
        zones[i].h = Double(min(1, r.height))
        if doSave { save() }
    }

    // MARK: modifica zone

    func nextNumber(for kind: DJZone.Kind) -> UInt8 {
        let used = Set(zones.filter { $0.kind.usesNote == kind.usesNote }.map(\.number))
        // i numeri bassi sono riservati ai controlli VirtualDJ predefiniti (preset.json)
        var n: UInt8 = kind.usesNote ? 80 : 60
        while used.contains(n) && n < 127 { n += 1 }
        return n
    }

    func add(kind: DJZone.Kind, rect: CGRect) {
        let count = zones.filter { $0.kind == kind }.count + 1
        let base = kind == .button ? "Pulsante" : (kind == .knob ? "Manopola" : "Fader")
        zones.append(DJZone(name: "\(base) \(count)", kind: kind, x: rect.minX, y: rect.minY,
                            w: rect.width, h: rect.height, number: nextNumber(for: kind)))
        save()
    }
    func add(preset c: VDJControl, rect: CGRect) {
        zones.append(DJZone(name: c.title, kind: c.zoneKind, x: rect.minX, y: rect.minY,
                            w: rect.width, h: rect.height, number: c.number))
        save()
    }
    /// Collega la zona a un controllo della mappa VirtualDJ di TouchMac.
    func assign(_ i: Int, _ c: VDJControl) {
        guard zones.indices.contains(i) else { return }
        zones[i].name = c.title
        zones[i].kind = c.zoneKind
        zones[i].number = c.number
        zones[i].channel = 1
        save()
    }
    func update(_ i: Int, _ f: (inout DJZone) -> Void) {
        guard zones.indices.contains(i) else { return }
        let oldKind = zones[i].kind
        f(&zones[i])
        if zones[i].kind.usesNote != oldKind.usesNote { zones[i].number = nextNumber(for: zones[i].kind) }
        save()
    }
    func remove(_ i: Int) { guard zones.indices.contains(i) else { return }; zones.remove(at: i); releaseAll(); save() }
    func removeAll() { zones = []; releaseAll(); save() }

    /// Invia un MIDI di prova della zona (utile per il "Learn" dell'app DJ).
    func test(_ i: Int) {
        guard zones.indices.contains(i) else { return }
        let z = zones[i]
        if z.kind.usesNote {
            midi.noteOn(z.channel, z.number)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self.midi.noteOff(z.channel, z.number) }
        } else {
            midi.cc(z.channel, z.number, 64)
        }
    }

    // MARK: instradamento delle dita

    /// Riceve tutte le dita (con i punti già in frazioni dello schermo touch) e
    /// restituisce quelle che non sono in una zona, da passare al motore dei gesti.
    func route(_ contacts: [Contact], fractions: [CGPoint]) -> [Contact] {
        guard enabled, !zones.isEmpty else { releaseAll(); return contacts }
        var free: [Contact] = []
        var seen = Set<Int>()
        var changed = false
        for (c, f) in zip(contacts, fractions) {
            seen.insert(c.id)
            if var cap = captured[c.id] {
                if zones.indices.contains(cap.zone), zones[cap.zone].isSkinZone {
                    skinMove(&cap, to: f)
                } else {
                    move(cap.zone, to: f, last: cap.last)
                }
                cap.last = f
                captured[c.id] = cap
                continue
            }
            // un dito nato fuori dalle zone resta un "mouse" anche se ci entra
            if !freeIDs.contains(c.id), let zi = zones.lastIndex(where: { $0.contains(f) }) {
                var cap = Capture(zone: zi, last: f)
                if zones[zi].isSkinZone {
                    skinPress(&cap, id: c.id, at: f)
                } else {
                    press(zi, at: f)
                }
                captured[c.id] = cap
                changed = true
                continue
            }
            freeIDs.insert(c.id)
            free.append(c)
        }
        for (id, cap) in captured where !seen.contains(id) {
            captured[id] = nil
            if zones.indices.contains(cap.zone), zones[cap.zone].isSkinZone {
                skinRelease(cap, id: id)
            } else {
                release(cap.zone)
            }
            changed = true
        }
        freeIDs.formIntersection(seen)
        freeFingersLastFrame = free.count
        if changed { onChange?() }
        return free
    }

    func releaseAll() {
        for (id, cap) in captured {
            if zones.indices.contains(cap.zone), zones[cap.zone].isSkinZone { skinRelease(cap, id: id) }
            else { release(cap.zone) }
        }
        captured = [:]
        freeIDs = []
        mouseOwner = nil
        onChange?()
    }

    // MARK: zone della skin: mouse per il primo dito, tasti per gli altri

    private func skinPress(_ cap: inout Capture, id: Int, at f: CGPoint) {
        let z = zones[cap.zone]
        pressed.insert(cap.zone)
        // il mouse è libero se nessun'altra zona lo tiene e nessun dito libero lo sta usando
        if mouseOwner == nil, freeFingersLastFrame == 0, let p = toScreen?(f) {
            mouseOwner = id
            cap.viaMouse = true
            Synth.button(.leftMouseDown, at: p)
            return
        }
        if z.kind == .button, let k = z.keys?.first, let code = VDJKeys.code(k) {
            Synth.keyEvent(code.key, down: true, flags: code.flags)
        } else if z.keys == nil {
            Log.write("Zona \(z.name): mouse occupato e nessun tasto assegnato")
        }
    }

    private func skinMove(_ cap: inout Capture, to f: CGPoint) {
        let z = zones[cap.zone]
        if cap.viaMouse {
            if z.kind != .button, let p = toScreen?(f) { Synth.button(.leftMouseDragged, at: p) }
            return
        }
        guard z.kind != .button, let k = z.keys, k.count == 2 else { return }
        // percentuale di movimento: tutta la lunghezza del fader = 100%; manopole: mezzo schermo = 100%
        if z.isJog, let c0 = toScreen?(CGPoint(x: z.x + z.w / 2, y: z.y + z.h / 2)),
           let p0 = toScreen?(cap.last), let p1 = toScreen?(f) {
            // angolo percorso attorno al centro del piatto, in giri (senso orario = avanti)
            var da = atan2(Double(p1.y - c0.y), Double(p1.x - c0.x)) - atan2(Double(p0.y - c0.y), Double(p0.x - c0.x))
            if da > .pi { da -= 2 * .pi } else if da < -.pi { da += 2 * .pi }
            cap.stepAcc += da / (2 * .pi) / VDJKeys.jogStep
            while cap.stepAcc >= 1, let c = VDJKeys.code(k[0]) { Synth.key(c.key, flags: c.flags); cap.stepAcc -= 1 }
            while cap.stepAcc <= -1, let c = VDJKeys.code(k[1]) { Synth.key(c.key, flags: c.flags); cap.stepAcc += 1 }
            return
        }
        let d: Double
        switch z.kind {
        case .faderV: d = -Double(f.y - cap.last.y) / max(z.h, 0.01) * 100
        case .faderH: d = Double(f.x - cap.last.x) / max(z.w, 0.01) * 100
        default: d = -Double(f.y - cap.last.y) * 200
        }
        cap.stepAcc += d
        let step = VDJKeys.stepPercent
        while cap.stepAcc >= step, let c = VDJKeys.code(k[0]) { Synth.key(c.key, flags: c.flags); cap.stepAcc -= step }
        while cap.stepAcc <= -step, let c = VDJKeys.code(k[1]) { Synth.key(c.key, flags: c.flags); cap.stepAcc += step }
    }

    private func skinRelease(_ cap: Capture, id: Int) {
        pressed.remove(cap.zone)
        guard zones.indices.contains(cap.zone) else { return }
        let z = zones[cap.zone]
        if cap.viaMouse {
            if let p = toScreen?(cap.last) { Synth.button(.leftMouseUp, at: p) }
            if mouseOwner == id { mouseOwner = nil }
        } else if z.kind == .button, let k = z.keys?.first, let code = VDJKeys.code(k) {
            Synth.keyEvent(code.key, down: false, flags: code.flags)
        }
    }

    /// Sostituisce (o crea) una disposizione con le zone lette dalla skin e la rende attiva.
    func setSkinProfile(_ name: String, _ list: [DJZone]) {
        releaseAll()
        profiles[current] = zones
        profiles[name] = list
        current = name
        zones = list
        save()
    }

    private func value(_ z: DJZone, _ f: CGPoint) -> UInt8 {
        let t: Double
        switch z.kind {
        case .faderV: t = 1 - (Double(f.y) - z.y) / z.h      // in alto = 127
        case .faderH: t = (Double(f.x) - z.x) / z.w
        default: t = 0.5
        }
        return UInt8(max(0, min(127, (t * 127).rounded())))
    }

    private func press(_ i: Int, at f: CGPoint) {
        guard zones.indices.contains(i) else { return }
        let z = zones[i]
        pressed.insert(i)
        switch z.kind {
        case .button: midi.noteOn(z.channel, z.number)
        case .faderV, .faderH: midi.cc(z.channel, z.number, value(z, f))
        case .knob: break
        }
    }

    private func move(_ i: Int, to f: CGPoint, last: CGPoint) {
        guard zones.indices.contains(i) else { return }
        let z = zones[i]
        switch z.kind {
        case .button: break
        case .faderV, .faderH: midi.cc(z.channel, z.number, value(z, f))
        case .knob:
            // trascinando per tutta l'altezza dello schermo si va da 0 a 127 due volte
            var v = knobValues[i] ?? 64
            v = max(0, min(127, v - Double(f.y - last.y) * 254))
            knobValues[i] = v
            midi.cc(z.channel, z.number, UInt8(v.rounded()))
        }
    }

    private func release(_ i: Int) {
        pressed.remove(i)
        guard zones.indices.contains(i) else { return }
        let z = zones[i]
        if z.kind == .button { midi.noteOff(z.channel, z.number) }
    }
}

// MARK: - Overlay: mostra le zone e permette di disegnarle

final class DJOverlayWindow: NSPanel {
    let view: DJOverlayView
    init(screen: NSScreen, router: DJRouter) {
        view = DJOverlayView(router: router)
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        setFrame(screen.frame, display: false)
        level = .statusBar
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        view.frame = NSRect(origin: .zero, size: screen.frame.size)
        contentView = view
        setEditing(false)
    }
    required init?(coder: NSCoder) { fatalError("non usato") }

    override var canBecomeKey: Bool { view.editing }

    func setEditing(_ on: Bool) {
        view.editing = on
        ignoresMouseEvents = !on
        view.needsDisplay = true
        if on { NSApp.activate(ignoringOtherApps: true); makeKeyAndOrderFront(nil) } else { orderFrontRegardless() }
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { view.onDone?() } else { super.keyDown(with: event) }
    }
}

final class DJOverlayView: NSView {
    let router: DJRouter
    var editing = false
    var onDone: (() -> Void)?
    private var dragStart: NSPoint?
    private var dragNow: NSPoint?
    // spostamento / ridimensionamento di una zona esistente
    private enum EditMode { case move, resize }
    private var editZone: Int?
    private var editMode: EditMode = .move
    private var editStartPoint: NSPoint = .zero
    private var editStartRect: NSRect = .zero
    private var editMoved = false
    private let handle: CGFloat = 28     // angolo in basso a destra per ridimensionare (comodo col dito)

    init(router: DJRouter) { self.router = router; super.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError("non usato") }
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func rect(_ z: DJZone) -> NSRect {
        NSRect(x: z.x * bounds.width, y: z.y * bounds.height, width: z.w * bounds.width, height: z.h * bounds.height)
    }
    private func fraction(_ p: NSPoint) -> CGPoint { CGPoint(x: p.x / bounds.width, y: p.y / bounds.height) }

    override func draw(_ dirty: NSRect) {
        if editing {
            NSColor(white: 0, alpha: 0.25).setFill()
            bounds.fill()
            let help = "Disposizione \"\(router.current)\": trascina sul vuoto per disegnare una zona, trascina una zona per spostarla, "
                + "l'angolo in basso a destra per ridimensionarla, tocca una zona per il suo menu. Esc per finire."
            let a: [NSAttributedString.Key: Any] = [.foregroundColor: NSColor.white, .font: NSFont.boldSystemFont(ofSize: 18),
                                                    .backgroundColor: NSColor(white: 0, alpha: 0.6)]
            NSAttributedString(string: "  " + help + "  ", attributes: a).draw(at: NSPoint(x: 20, y: 20))
        }
        for (i, z) in router.zones.enumerated() {
            let r = rect(z)
            let on = router.pressed.contains(i)
            (on ? NSColor.systemOrange.withAlphaComponent(0.45) : NSColor.systemTeal.withAlphaComponent(editing ? 0.25 : 0.08)).setFill()
            NSBezierPath(roundedRect: r, xRadius: 6, yRadius: 6).fill()
            (on ? NSColor.systemOrange : NSColor.systemTeal.withAlphaComponent(editing ? 1 : 0.6)).setStroke()
            let path = NSBezierPath(roundedRect: r.insetBy(dx: 1, dy: 1), xRadius: 6, yRadius: 6)
            path.lineWidth = 2
            path.stroke()
            if editing {
                // maniglia per ridimensionare
                NSColor.white.withAlphaComponent(0.8).setFill()
                let hp = NSBezierPath()
                hp.move(to: NSPoint(x: r.maxX - 2, y: r.maxY - 18))
                hp.line(to: NSPoint(x: r.maxX - 2, y: r.maxY - 2))
                hp.line(to: NSPoint(x: r.maxX - 18, y: r.maxY - 2))
                hp.close()
                hp.fill()
                let a: [NSAttributedString.Key: Any] = [.foregroundColor: NSColor.white, .font: NSFont.systemFont(ofSize: 12)]
                NSAttributedString(string: "\(z.name)\n\(z.midiLabel)", attributes: a)
                    .draw(in: r.insetBy(dx: 6, dy: 4))
            }
        }
        if let s = dragStart, let n = dragNow {
            NSColor.systemYellow.setStroke()
            let p = NSBezierPath(rect: NSRect(x: min(s.x, n.x), y: min(s.y, n.y), width: abs(n.x - s.x), height: abs(n.y - s.y)))
            p.lineWidth = 2
            p.setLineDash([6, 4], count: 2, phase: 0)
            p.stroke()
        }
    }

    // MARK: mouse (in modifica)

    override func mouseDown(with e: NSEvent) {
        guard editing else { return }
        let p = convert(e.locationInWindow, from: nil)
        if let i = router.zones.lastIndex(where: { rect($0).insetBy(dx: -6, dy: -6).contains(p) }) {
            let r = rect(router.zones[i])
            editZone = i
            editMode = (p.x > r.maxX - handle && p.y > r.maxY - handle) ? .resize : .move
            editStartPoint = p
            editStartRect = r
            editMoved = false
            return
        }
        dragStart = p; dragNow = p
    }
    override func mouseDragged(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        if let i = editZone {
            let dx = p.x - editStartPoint.x, dy = p.y - editStartPoint.y
            if !editMoved && hypot(dx, dy) < 5 { return }
            editMoved = true
            var r = editStartRect
            switch editMode {
            case .move: r.origin.x += dx; r.origin.y += dy
            case .resize: r.size.width = max(20, r.width + dx); r.size.height = max(20, r.height + dy)
            }
            router.setFrame(i, CGRect(x: r.minX / bounds.width, y: r.minY / bounds.height,
                                      width: r.width / bounds.width, height: r.height / bounds.height), save: false)
            needsDisplay = true
            return
        }
        guard dragStart != nil else { return }
        dragNow = p
        needsDisplay = true
    }
    override func mouseUp(with e: NSEvent) {
        if let i = editZone {
            editZone = nil
            if editMoved {
                router.save()
            } else {
                // tocco senza trascinare: menu della zona
                zoneMenu(i).popUp(positioning: nil, at: convert(e.locationInWindow, from: nil), in: self)
            }
            needsDisplay = true
            return
        }
        guard let s = dragStart, let n = dragNow else { return }
        dragStart = nil; dragNow = nil
        let r = NSRect(x: min(s.x, n.x), y: min(s.y, n.y), width: abs(n.x - s.x), height: abs(n.y - s.y))
        needsDisplay = true
        guard r.width > 15, r.height > 15 else { return }
        let fr = CGRect(origin: fraction(r.origin), size: CGSize(width: r.width / bounds.width, height: r.height / bounds.height))
        let m = NSMenu(title: "Tipo di zona")
        m.addItem(withTitle: "Nuova zona:", action: nil, keyEquivalent: "").isEnabled = false
        for k in DJZone.Kind.allCases {
            let it = ClosureMenuItem(title: k.label) { [weak self] in
                self?.router.add(kind: k, rect: fr); self?.needsDisplay = true
            }
            m.addItem(it)
        }
        m.addItem(.separator())
        m.addItem(presetMenu(title: "Controllo VirtualDJ") { [weak self] c in
            self?.router.add(preset: c, rect: fr); self?.needsDisplay = true
        })
        m.popUp(positioning: nil, at: NSPoint(x: r.midX, y: r.midY), in: self)
    }

    /// Sottomenu con i controlli della mappa VirtualDJ, divisi per gruppo (Deck 1, Deck 2, Mixer).
    private func presetMenu(title: String, current: UInt8? = nil, currentIsNote: Bool = false,
                            _ pick: @escaping (VDJControl) -> Void) -> NSMenuItem {
        let parent = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let sub = NSMenu()
        var groups: [String: NSMenu] = [:]
        for c in VDJPreset.controls {
            if groups[c.group] == nil {
                let g = NSMenuItem(title: c.group, action: nil, keyEquivalent: "")
                let gm = NSMenu()
                g.submenu = gm
                sub.addItem(g)
                groups[c.group] = gm
            }
            let it = ClosureMenuItem(title: c.label) { pick(c) }
            if let cur = current, cur == c.number, currentIsNote == c.zoneKind.usesNote { it.state = .on }
            groups[c.group]?.addItem(it)
        }
        if VDJPreset.controls.isEmpty {
            sub.addItem(withTitle: "(mappa non trovata)", action: nil, keyEquivalent: "").isEnabled = false
        }
        parent.submenu = sub
        return parent
    }

    override func rightMouseDown(with e: NSEvent) {
        guard editing else { return }
        let p = convert(e.locationInWindow, from: nil)
        if let i = router.zones.lastIndex(where: { rect($0).contains(p) }) {
            zoneMenu(i).popUp(positioning: nil, at: p, in: self)
        }
    }

    private func zoneMenu(_ i: Int) -> NSMenu {
        let z = router.zones[i]
        let m = NSMenu()
        m.addItem(withTitle: "\(z.name) · \(z.midiLabel)", action: nil, keyEquivalent: "").isEnabled = false
        m.addItem(ClosureMenuItem(title: "Invia MIDI di prova (per il Learn)") { [weak self] in self?.router.test(i) })
        m.addItem(presetMenu(title: "Controllo VirtualDJ", current: z.number, currentIsNote: z.kind.usesNote) { [weak self] c in
            self?.router.assign(i, c); self?.needsDisplay = true
        })
        let kinds = NSMenuItem(title: "Tipo", action: nil, keyEquivalent: "")
        let ks = NSMenu()
        for k in DJZone.Kind.allCases {
            let it = ClosureMenuItem(title: k.label) { [weak self] in self?.router.update(i) { $0.kind = k }; self?.needsDisplay = true }
            it.state = z.kind == k ? .on : .off
            ks.addItem(it)
        }
        kinds.submenu = ks
        m.addItem(kinds)
        let ch = NSMenuItem(title: "Canale MIDI", action: nil, keyEquivalent: "")
        let cs = NSMenu()
        for c in UInt8(1)...UInt8(16) {
            let it = ClosureMenuItem(title: "\(c)") { [weak self] in self?.router.update(i) { $0.channel = c }; self?.needsDisplay = true }
            it.state = z.channel == c ? .on : .off
            cs.addItem(it)
        }
        ch.submenu = cs
        m.addItem(ch)
        m.addItem(ClosureMenuItem(title: "Rinomina…") { [weak self] in self?.rename(i) })
        m.addItem(.separator())
        m.addItem(ClosureMenuItem(title: "Elimina zona") { [weak self] in self?.router.remove(i); self?.needsDisplay = true })
        return m
    }

    private func rename(_ i: Int) {
        let alert = NSAlert()
        alert.messageText = "Nome della zona"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.stringValue = router.zones[i].name
        alert.accessoryView = field
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Annulla")
        if alert.runModal() == .alertFirstButtonReturn, !field.stringValue.isEmpty {
            router.update(i) { $0.name = field.stringValue }
            needsDisplay = true
        }
    }
}

/// Voce di menu che esegue una closure.
final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void
    init(title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
    }
    required init(coder: NSCoder) { fatalError("non usato") }
    @objc private func run() { handler() }
}

// MARK: - Mappa VirtualDJ predefinita

/// Un controllo della mappa VirtualDJ di TouchMac (Resources/VirtualDJ/preset.json).
struct VDJControl: Codable {
    let group: String
    let label: String
    let name: String
    let kind: String
    let number: UInt8
    let action: String
    var title: String { "\(group) · \(label)" }
    var zoneKind: DJZone.Kind { DJZone.Kind(rawValue: kind) ?? .button }
}

enum VDJPreset {
    static let folder = Bundle.main.resourceURL?.appendingPathComponent("VirtualDJ")

    static let controls: [VDJControl] = {
        guard let url = folder?.appendingPathComponent("preset.json"),
              let data = try? Data(contentsOf: url),
              let list = try? JSONDecoder().decode([VDJControl].self, from: data) else { return [] }
        return list
    }()

    /// Copia definizione e mappa nella cartella di VirtualDJ.
    /// Non sovrascrive file con lo stesso nome che non siano stati creati da TouchMac.
    static func install() -> String {
        let fm = FileManager.default
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? fm.homeDirectoryForCurrentUser.appendingPathComponent("Documents")
        // VirtualDJ 8 su Mac usa ~/Library/Application Support/VirtualDJ; le versioni vecchie ~/Documents/VirtualDJ
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.appendingPathComponent("VirtualDJ")
        let candidates = [support, docs.appendingPathComponent("VirtualDJ")].compactMap { $0 }
        guard let vdj = candidates.first(where: { fm.fileExists(atPath: $0.path) }) else {
            return "Cartella di VirtualDJ non trovata. Apri VirtualDJ almeno una volta e riprova."
        }
        guard let src = folder else { return "File della mappa non trovati nell'app." }
        var report: [String] = []
        for (file, sub) in [("TOUCHMACDJ.xml", "Devices"), ("TOUCHMACDJ - TouchMac.xml", "Mappers")] {
            let dir = vdj.appendingPathComponent(sub)
            let dest = dir.appendingPathComponent(file)
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            if let old = try? String(contentsOf: dest, encoding: .utf8), !old.contains("author=\"TouchMac\"") {
                report.append("\(sub)/\(file): esiste già un file diverso, non toccato")
                continue
            }
            do {
                if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
                try fm.copyItem(at: src.appendingPathComponent(file), to: dest)
                report.append("\(sub)/\(file): installato")
            } catch {
                report.append("\(sub)/\(file): errore \(error.localizedDescription)")
            }
        }
        return report.joined(separator: "\n")
    }
}
