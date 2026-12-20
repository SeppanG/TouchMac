// Motore dei gesti: trasforma i frame di contatti in azioni macOS.
//
//  1 dito: tocco = clic, doppio tocco = doppio clic, tocco lungo = clic destro,
//          trascinamento = trascina col mouse (oppure scorre, in modalità "Windows").
//  2 dita: scorrimento verticale/orizzontale con inerzia, pinch = zoom,
//          tocco con 2 dita = clic destro.
//  3 dita: swipe sinistra/destra = cambia scrivania, su = Mission Control, giù = Exposé app.

import Cocoa

struct GestureSettings {
    enum OneFinger: String { case drag, scroll }
    enum Zoom: String { case native, keys }
    var oneFinger: OneFinger = .drag
    var zoom: Zoom = .native
    var longPress: Double = 0.6         // secondi per il tasto destro
    var slop: Double = 12               // punti: oltre questo un tocco diventa trascinamento (sensibilità)
    var doubleTapTime: Double = 0.4     // secondi tra due tocchi per il doppio clic
    var inertia = true
    var zoomGain: Double = 2.5          // velocità zoom
    var scrollGain: Double = 1.0        // velocità scorrimento

    /// Impostazioni numeriche regolabili dal menu (chiave UserDefaults → valore)
    static let numericKeys = ["longPress", "slop", "doubleTapTime", "zoomGain", "scrollGain"]

    subscript(numeric key: String) -> Double {
        get {
            switch key {
            case "longPress": return longPress
            case "slop": return slop
            case "doubleTapTime": return doubleTapTime
            case "zoomGain": return zoomGain
            case "scrollGain": return scrollGain
            default: return 0
            }
        }
        set {
            switch key {
            case "longPress": longPress = newValue
            case "slop": slop = newValue
            case "doubleTapTime": doubleTapTime = newValue
            case "zoomGain": zoomGain = newValue
            case "scrollGain": scrollGain = newValue
            default: break
            }
        }
    }

    static func load() -> GestureSettings {
        var s = GestureSettings()
        let d = UserDefaults.standard
        if let v = d.string(forKey: "oneFinger"), let o = OneFinger(rawValue: v) { s.oneFinger = o }
        if let v = d.string(forKey: "zoom"), let z = Zoom(rawValue: v) { s.zoom = z }
        if d.object(forKey: "inertia") != nil { s.inertia = d.bool(forKey: "inertia") }
        for k in numericKeys where d.object(forKey: k) != nil { s[numeric: k] = d.double(forKey: k) }
        return s
    }
    func save() {
        let d = UserDefaults.standard
        d.set(oneFinger.rawValue, forKey: "oneFinger")
        d.set(zoom.rawValue, forKey: "zoom")
        d.set(inertia, forKey: "inertia")
        for k in Self.numericKeys { d.set(self[numeric: k], forKey: k) }
    }
}

final class GestureEngine {
    var settings = GestureSettings.load()
    var mapping: Mapping?
    /// Chiamato dopo un tocco singolo (per la tastiera automatica). Punto in coordinate CG.
    var onTap: ((CGPoint) -> Void)?

    private enum State {
        case idle
        case one(start: CGPoint, time: Date, moved: Bool, longFired: Bool)
        case two(mode: TwoMode)
        case three(fired: Bool)
        case waitLift      // gesto finito: ignora finché tutte le dita sono sollevate
    }
    private enum TwoMode { case undecided, scroll, pinch }

    private var state: State = .idle
    private var last: CGPoint = .zero
    private var longTimer: Timer?
    private var lastTap: (p: CGPoint, t: Date, clicks: Int64)?

    // multi-dito
    private var startCentroid: CGPoint = .zero
    private var prevCentroid: CGPoint = .zero
    private var startDist: CGFloat = 0
    private var prevDist: CGFloat = 0
    private var multiStart = Date()
    private var maxFingers = 0
    private var zoomAccum: CGFloat = 1

    // inerzia
    private var velocity = CGVector.zero
    private var prevFrameTime = Date()
    private var momentumTimer: Timer?

    func reset() {
        longTimer?.invalidate()
        if case .one(_, _, true, _) = state, settings.oneFinger == .drag { Synth.button(.leftMouseUp, at: last) }
        state = .idle
    }

    func handle(_ contacts: [Contact]) {
        guard let mapping else { return }
        let pts = contacts.map { mapping.apply($0.x, $0.y) }
        let now = Date()
        if !pts.isEmpty { stopMomentum() }

        switch state {
        case .idle:
            if pts.count == 1 { beginOne(pts[0], now) }
            else if pts.count >= 2 { beginMulti(pts, now) }

        case .one(let start, let t, let moved, let longFired):
            if pts.isEmpty {
                endOne(start: start, moved: moved, longFired: longFired)
                state = .idle
            } else if pts.count >= 2 && !moved {
                longTimer?.invalidate()
                beginMulti(pts, now)
            } else {
                let p = pts[0]
                var isMoved = moved
                if !moved && hypot(p.x - start.x, p.y - start.y) > CGFloat(settings.slop) && !longFired {
                    isMoved = true
                    longTimer?.invalidate()
                    if settings.oneFinger == .drag {
                        Synth.button(.leftMouseDown, at: start)
                    } else {
                        Synth.scroll(dx: 0, dy: 0, phase: .began)
                    }
                    prevFrameTime = now
                }
                if isMoved {
                    if settings.oneFinger == .drag {
                        Synth.button(.leftMouseDragged, at: p)
                    } else {
                        scrollStep(dx: p.x - last.x, dy: p.y - last.y, now: now)
                    }
                } else if !longFired {
                    Synth.move(to: p)
                }
                last = p
                state = .one(start: start, time: t, moved: isMoved, longFired: longFired)
            }

        case .two(let mode):
            if pts.count < 2 {
                endTwo(mode: mode, now: now)
                state = pts.isEmpty ? .idle : .waitLift
                return
            }
            if pts.count >= 3 {
                if mode != .undecided { endTwo(mode: mode, now: now) }
                maxFingers = max(maxFingers, pts.count)
                startCentroid = centroid(pts)
                state = mode == .undecided ? .three(fired: false) : .waitLift
                return
            }
            let c = centroid(pts), d = dist(pts)
            var m = mode
            if m == .undecided {
                if abs(d - startDist) > 25 {
                    m = .pinch
                    zoomAccum = 1
                    if settings.zoom == .native { Synth.magnify(0, phase: .began, at: c) }
                } else if hypot(c.x - startCentroid.x, c.y - startCentroid.y) > 10 {
                    m = .scroll
                    Synth.scroll(dx: 0, dy: 0, phase: .began)
                    prevFrameTime = now
                }
            }
            switch m {
            case .scroll: scrollStep(dx: c.x - prevCentroid.x, dy: c.y - prevCentroid.y, now: now)
            case .pinch: pinchStep(d, at: c)
            case .undecided: break
            }
            prevCentroid = c
            prevDist = d
            state = .two(mode: m)

        case .three(let fired):
            maxFingers = max(maxFingers, pts.count)
            if pts.isEmpty { state = .idle; return }
            guard !fired, pts.count >= 3 else { return }
            let c = centroid(pts)
            let dx = c.x - startCentroid.x, dy = c.y - startCentroid.y
            if max(abs(dx), abs(dy)) > 80 {
                if abs(dx) > abs(dy) {
                    Synth.key(dx < 0 ? 124 : 123, flags: .maskControl)   // dita a sinistra → scrivania a destra
                } else {
                    Synth.key(dy < 0 ? 126 : 125, flags: .maskControl)   // su: Mission Control, giù: Exposé
                }
                state = .three(fired: true)
            }

        case .waitLift:
            if pts.isEmpty { state = .idle }
        }
    }

    // MARK: 1 dito

    private func beginOne(_ p: CGPoint, _ now: Date) {
        last = p
        state = .one(start: p, time: now, moved: false, longFired: false)
        Synth.move(to: p)
        longTimer?.invalidate()
        longTimer = Timer.scheduledTimer(withTimeInterval: settings.longPress, repeats: false) { [weak self] _ in
            guard let self, case .one(let s, let t, false, false) = self.state else { return }
            Synth.rightClick(at: s)
            self.state = .one(start: s, time: t, moved: false, longFired: true)
        }
    }

    private func endOne(start: CGPoint, moved: Bool, longFired: Bool) {
        longTimer?.invalidate()
        if moved {
            if settings.oneFinger == .drag {
                Synth.button(.leftMouseUp, at: last)
            } else {
                endScroll()
            }
            return
        }
        guard !longFired else { return }
        var clicks: Int64 = 1
        if let lt = lastTap, Date().timeIntervalSince(lt.t) < settings.doubleTapTime,
           hypot(lt.p.x - start.x, lt.p.y - start.y) < CGFloat(settings.slop * 2.5) {
            clicks = min(lt.clicks + 1, 3)
        }
        let p = clicks > 1 ? lastTap!.p : start   // i clic multipli nello stesso punto
        Synth.click(at: p, clicks: clicks)
        lastTap = (p, Date(), clicks)
        onTap?(p)
    }

    // MARK: più dita

    private func beginMulti(_ pts: [CGPoint], _ now: Date) {
        if case .one(_, _, true, _) = state, settings.oneFinger == .drag { Synth.button(.leftMouseUp, at: last) }
        multiStart = now
        maxFingers = pts.count
        startCentroid = centroid(pts); prevCentroid = startCentroid
        startDist = dist(pts); prevDist = startDist
        Synth.move(to: startCentroid)   // scorrimento e zoom vanno alla finestra sotto le dita
        state = pts.count >= 3 ? .three(fired: false) : .two(mode: .undecided)
    }

    private func endTwo(mode: TwoMode, now: Date) {
        switch mode {
        case .undecided:
            if now.timeIntervalSince(multiStart) < 0.35 && maxFingers == 2 { Synth.rightClick(at: startCentroid) }
        case .scroll: endScroll()
        case .pinch: if settings.zoom == .native { Synth.magnify(0, phase: .ended, at: prevCentroid) }
        }
    }

    private func pinchStep(_ d: CGFloat, at c: CGPoint) {
        guard prevDist > 0 else { return }
        let ratio = d / prevDist
        switch settings.zoom {
        case .native:
            Synth.magnify(Double(ratio - 1) * settings.zoomGain, phase: .changed, at: c)
        case .keys:
            zoomAccum *= ratio
            if zoomAccum > 1.25 { Synth.zoomKey(zoomIn: true); zoomAccum = 1 }
            if zoomAccum < 0.8 { Synth.zoomKey(zoomIn: false); zoomAccum = 1 }
        }
    }

    // MARK: scorrimento con inerzia

    private func scrollStep(dx: CGFloat, dy: CGFloat, now: Date) {
        let dt = max(now.timeIntervalSince(prevFrameTime), 0.001)
        prevFrameTime = now
        // velocità smussata (punti/secondo)
        velocity = CGVector(dx: velocity.dx * 0.6 + dx / dt * 0.4, dy: velocity.dy * 0.6 + dy / dt * 0.4)
        Synth.scroll(dx: Double(dx) * settings.scrollGain, dy: Double(dy) * settings.scrollGain, phase: .changed)
    }

    private func endScroll() {
        Synth.scroll(dx: 0, dy: 0, phase: .ended)
        let fresh = Date().timeIntervalSince(prevFrameTime) < 0.08
        guard settings.inertia, fresh, hypot(velocity.dx, velocity.dy) > 300 else { velocity = .zero; return }
        var first = true
        momentumTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] t in
            guard let self else { t.invalidate(); return }
            self.velocity = CGVector(dx: self.velocity.dx * 0.95, dy: self.velocity.dy * 0.95)
            let dx = self.velocity.dx / 60, dy = self.velocity.dy / 60
            if hypot(dx, dy) < 0.5 { self.stopMomentum(); return }
            Synth.scroll(dx: Double(dx) * self.settings.scrollGain, dy: Double(dy) * self.settings.scrollGain,
                         phase: nil, momentum: first ? .began : .changed)
            first = false
        }
    }

    private func stopMomentum() {
        guard let t = momentumTimer else { return }
        t.invalidate()
        momentumTimer = nil
        velocity = .zero
        Synth.scroll(dx: 0, dy: 0, phase: nil, momentum: .ended)
    }

    // MARK: utilità

    private func centroid(_ p: [CGPoint]) -> CGPoint {
        CGPoint(x: p.map(\.x).reduce(0, +) / CGFloat(p.count), y: p.map(\.y).reduce(0, +) / CGFloat(p.count))
    }
    private func dist(_ p: [CGPoint]) -> CGFloat {
        guard p.count >= 2 else { return 0 }
        return hypot(p[0].x - p[1].x, p[0].y - p[1].y)
    }
}
