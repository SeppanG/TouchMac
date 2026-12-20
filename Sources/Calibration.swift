// Mappatura sensore → schermo e calibrazione ("centramento") a 4 punti.

import Cocoa

/// Trasformazione affine: X = a*x + b*y + c ; Y = d*x + e*y + f
/// (x,y normalizzati dal sensore; X,Y in coordinate globali CG, origine in alto a sinistra).
struct Mapping: Codable {
    var displayID: UInt32
    var a = 1.0, b = 0.0, c = 0.0, d = 0.0, e = 1.0, f = 0.0
    var calibrated = false

    /// Mappatura di base: il sensore copre tutto lo schermo.
    static func fullScreen(_ id: CGDirectDisplayID) -> Mapping {
        let r = CGDisplayBounds(id)
        return Mapping(displayID: id, a: r.width, b: 0, c: r.minX, d: 0, e: r.height, f: r.minY, calibrated: false)
    }

    func apply(_ x: Double, _ y: Double) -> CGPoint {
        let p = CGPoint(x: a * x + b * y + c, y: d * x + e * y + f)
        // resta dentro lo schermo touch
        let r = CGDisplayBounds(displayID)
        return CGPoint(x: min(max(p.x, r.minX), r.maxX - 1), y: min(max(p.y, r.minY), r.maxY - 1))
    }

    /// Minimi quadrati su N≥3 coppie (sensore → schermo).
    static func fit(displayID: UInt32, raw: [CGPoint], target: [CGPoint]) -> Mapping? {
        guard raw.count >= 3, raw.count == target.count else { return nil }
        // Normali: M^T M p = M^T t, con righe M = [x y 1]
        var m = [[Double]](repeating: [0, 0, 0], count: 3)
        var tx = [0.0, 0.0, 0.0], ty = [0.0, 0.0, 0.0]
        for (r, t) in zip(raw, target) {
            let v = [Double(r.x), Double(r.y), 1.0]
            for i in 0..<3 {
                for j in 0..<3 { m[i][j] += v[i] * v[j] }
                tx[i] += v[i] * Double(t.x)
                ty[i] += v[i] * Double(t.y)
            }
        }
        guard let px = solve3(m, tx), let py = solve3(m, ty) else { return nil }
        return Mapping(displayID: displayID, a: px[0], b: px[1], c: px[2], d: py[0], e: py[1], f: py[2], calibrated: true)
    }

    private static func solve3(_ m: [[Double]], _ v: [Double]) -> [Double]? {
        func det(_ q: [[Double]]) -> Double {
            q[0][0] * (q[1][1] * q[2][2] - q[1][2] * q[2][1])
                - q[0][1] * (q[1][0] * q[2][2] - q[1][2] * q[2][0])
                + q[0][2] * (q[1][0] * q[2][1] - q[1][1] * q[2][0])
        }
        let D = det(m)
        guard abs(D) > 1e-12 else { return nil }
        return (0..<3).map { col in
            var q = m
            for row in 0..<3 { q[row][col] = v[row] }
            return det(q) / D
        }
    }

    // salvataggio
    static func load() -> Mapping? {
        guard let data = UserDefaults.standard.data(forKey: "mapping") else { return nil }
        return try? JSONDecoder().decode(Mapping.self, from: data)
    }
    func save() { UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: "mapping") }
}

/// Finestra a schermo intero sul monitor touch che mostra i bersagli da toccare.
final class CalibrationWindow: NSWindow {
    private let fractions: [CGPoint] = [CGPoint(x: 0.1, y: 0.1), CGPoint(x: 0.9, y: 0.1),
                                        CGPoint(x: 0.9, y: 0.9), CGPoint(x: 0.1, y: 0.9),
                                        CGPoint(x: 0.5, y: 0.5)]
    private var raw: [CGPoint] = []
    private var samples: [CGPoint] = []
    private let displayID: CGDirectDisplayID
    private let targetView = TargetView()
    var onFinish: ((Mapping?) -> Void)?

    init(screen: NSScreen, displayID: CGDirectDisplayID) {
        self.displayID = displayID
        super.init(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        setFrame(screen.frame, display: false)
        level = .screenSaver
        backgroundColor = NSColor(white: 0.08, alpha: 1)
        isOpaque = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        targetView.frame = NSRect(origin: .zero, size: screen.frame.size)
        contentView = targetView
        refreshTarget()
    }

    required init?(coder: NSCoder) { fatalError("non usato") }

    private func refreshTarget() {
        targetView.target = raw.count < fractions.count ? fractions[raw.count] : nil
        targetView.message = "Calibrazione: tocca il centro del bersaglio (\(raw.count + 1) di \(fractions.count)). Esc per annullare."
        targetView.needsDisplay = true
    }

    /// Riceve i frame grezzi del sensore mentre la calibrazione è aperta.
    func feed(_ contacts: [Contact]) {
        if let c = contacts.first {
            samples.append(CGPoint(x: c.x, y: c.y))
        } else if !samples.isEmpty {
            // dito sollevato: usa la media degli ultimi campioni (più stabili)
            let tail = samples.suffix(8)
            let avg = CGPoint(x: tail.map(\.x).reduce(0, +) / CGFloat(tail.count),
                              y: tail.map(\.y).reduce(0, +) / CGFloat(tail.count))
            samples = []
            raw.append(avg)
            if raw.count == fractions.count { finish() } else { refreshTarget() }
        }
    }

    private func finish() {
        let b = CGDisplayBounds(displayID)
        let targets = fractions.map { CGPoint(x: b.minX + $0.x * b.width, y: b.minY + $0.y * b.height) }
        let m = Mapping.fit(displayID: displayID, raw: raw, target: targets)
        orderOut(nil)
        onFinish?(m)
    }

    func cancel() { orderOut(nil); onFinish?(nil) }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { cancel() } else { super.keyDown(with: event) }
    }
    override var canBecomeKey: Bool { true }
}

private final class TargetView: NSView {
    var target: CGPoint?
    var message = ""
    override var isFlipped: Bool { true }   // y dall'alto, come le frazioni

    override func draw(_ dirty: NSRect) {
        NSColor(white: 0.08, alpha: 1).setFill()
        bounds.fill()
        let attrs: [NSAttributedString.Key: Any] = [.foregroundColor: NSColor.white, .font: NSFont.systemFont(ofSize: 22)]
        let s = NSAttributedString(string: message, attributes: attrs)
        s.draw(at: NSPoint(x: (bounds.width - s.size().width) / 2, y: bounds.height * 0.3))
        guard let t = target else { return }
        let p = NSPoint(x: t.x * bounds.width, y: t.y * bounds.height)
        NSColor.systemRed.setStroke()
        let path = NSBezierPath()
        path.lineWidth = 2
        path.move(to: NSPoint(x: p.x - 30, y: p.y)); path.line(to: NSPoint(x: p.x + 30, y: p.y))
        path.move(to: NSPoint(x: p.x, y: p.y - 30)); path.line(to: NSPoint(x: p.x, y: p.y + 30))
        path.appendOval(in: NSRect(x: p.x - 14, y: p.y - 14, width: 28, height: 28))
        path.stroke()
    }
}
