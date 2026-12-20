// Tastiera a schermo che si apre quando si tocca un campo di testo.

import Cocoa
import ApplicationServices

// MARK: - Accessibilità

enum AX {
    static let editableRoles: Set<String> = ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"]

    static func attr(_ el: AXUIElement, _ name: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(el, name as CFString, &v) == .success ? v : nil
    }

    static func focusedElement() -> AXUIElement? {
        let sys = AXUIElementCreateSystemWide()
        if let v = attr(sys, kAXFocusedUIElementAttribute) { return (v as! AXUIElement) }
        // Ripiego: chiedi all'app in primo piano (utile con Chrome/Electron).
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        if let v = attr(app, kAXFocusedUIElementAttribute) { return (v as! AXUIElement) }
        return nil
    }

    static func isEditable(_ el: AXUIElement) -> Bool {
        if let role = attr(el, kAXRoleAttribute) as? String {
            if editableRoles.contains(role) { return true }
            if role == "AXWebArea" || role == "AXButton" || role == "AXLink" { return false }
        }
        // Campi "contenteditable" del web e simili: valore modificabile + selezione di testo.
        var settable: DarwinBoolean = false
        AXUIElementIsAttributeSettable(el, kAXValueAttribute as CFString, &settable)
        return settable.boolValue && attr(el, kAXSelectedTextRangeAttribute) != nil
    }
}

// MARK: - Tastiera

final class KeyButton: NSButton {
    var onPress: (() -> Void)?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    @objc func fire() { onPress?() }
}

enum KeyKind {
    case char(String, shifted: String)
    case special(String, CGKeyCode)
    case shift, symbols, hide, space
}

struct KeyDef { let kind: KeyKind; let width: CGFloat }

final class KeyboardPanel: NSPanel {
    private var shift = false
    private var symbols = false
    private var charButtons: [(KeyButton, KeyDef)] = []
    private var shiftButtons: [KeyButton] = []

    private static func c(_ a: String, _ b: String, _ w: CGFloat = 1) -> KeyDef { KeyDef(kind: .char(a, shifted: b), width: w) }

    // Layout italiano semplificato. Con ⇧: maiuscole e simboli della riga sopra.
    private var letterRows: [[KeyDef]] { [
        [Self.c("1","!"),Self.c("2","\""),Self.c("3","£"),Self.c("4","$"),Self.c("5","%"),Self.c("6","&"),
         Self.c("7","/"),Self.c("8","("),Self.c("9",")"),Self.c("0","="),Self.c("'","?"),Self.c("ì","^"),
         KeyDef(kind: .special("⌫", 51), width: 1.5)],
        [KeyDef(kind: .special("⇥", 48), width: 1.2),
         Self.c("q","Q"),Self.c("w","W"),Self.c("e","E"),Self.c("r","R"),Self.c("t","T"),Self.c("y","Y"),
         Self.c("u","U"),Self.c("i","I"),Self.c("o","O"),Self.c("p","P"),Self.c("è","é"),Self.c("+","*")],
        [Self.c("a","A"),Self.c("s","S"),Self.c("d","D"),Self.c("f","F"),Self.c("g","G"),Self.c("h","H"),
         Self.c("j","J"),Self.c("k","K"),Self.c("l","L"),Self.c("ò","ç"),Self.c("à","°"),Self.c("ù","§"),
         KeyDef(kind: .special("⏎", 36), width: 1.5)],
        [KeyDef(kind: .shift, width: 1.5),
         Self.c("z","Z"),Self.c("x","X"),Self.c("c","C"),Self.c("v","V"),Self.c("b","B"),Self.c("n","N"),
         Self.c("m","M"),Self.c(",",";"),Self.c(".",":"),Self.c("-","_"),
         KeyDef(kind: .special("↑", 126), width: 1)],
        [KeyDef(kind: .symbols, width: 1.5), Self.c("@","#"),
         KeyDef(kind: .space, width: 6),
         KeyDef(kind: .special("←", 123), width: 1), KeyDef(kind: .special("↓", 125), width: 1),
         KeyDef(kind: .special("→", 124), width: 1), KeyDef(kind: .hide, width: 1.5)],
    ] }

    private var symbolRows: [[KeyDef]] { [
        [Self.c("1","1"),Self.c("2","2"),Self.c("3","3"),Self.c("4","4"),Self.c("5","5"),Self.c("6","6"),
         Self.c("7","7"),Self.c("8","8"),Self.c("9","9"),Self.c("0","0"),KeyDef(kind: .special("⌫", 51), width: 1.5)],
        [Self.c("[","{"),Self.c("]","}"),Self.c("#","#"),Self.c("€","€"),Self.c("<",">"),Self.c("\\","|"),
         Self.c("~","~"),Self.c("`","`"),Self.c("=","="),Self.c("*","*")],
        [Self.c("!","!"),Self.c("?","?"),Self.c("\"","\""),Self.c("(","("),Self.c(")",")"),Self.c("/","/"),
         Self.c("&","&"),Self.c("%","%"),Self.c("$","$"),KeyDef(kind: .special("⏎", 36), width: 1.5)],
        [Self.c("_","_"),Self.c(":",":"),Self.c(";",";"),Self.c(",",","),Self.c(".","."),Self.c("@","@"),
         Self.c("+","+"),Self.c("-","-"),Self.c("^","^")],
        [KeyDef(kind: .symbols, width: 1.5), KeyDef(kind: .space, width: 6),
         KeyDef(kind: .special("←", 123), width: 1), KeyDef(kind: .special("→", 124), width: 1),
         KeyDef(kind: .hide, width: 1.5)],
    ] }

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 900, height: 320),
                   styleMask: [.nonactivatingPanel, .borderless],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .statusBar
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        rebuild()
    }

    required init?(coder: NSCoder) { fatalError("non usato") }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    private func rebuild() {
        let size = frame.size
        let root = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        root.material = .hudWindow
        root.state = .active
        root.wantsLayer = true
        root.layer?.cornerRadius = 14
        root.layer?.masksToBounds = true
        contentView = root
        charButtons = []
        shiftButtons = []

        let rows = symbols ? symbolRows : letterRows
        let pad: CGFloat = 8, gap: CGFloat = 6
        let rowH = (size.height - pad * 2 - gap * CGFloat(rows.count - 1)) / CGFloat(rows.count)
        for (r, row) in rows.enumerated() {
            let units = row.reduce(0) { $0 + $1.width }
            let unitW = (size.width - pad * 2 - gap * CGFloat(row.count - 1)) / units
            var x = pad
            let y = size.height - pad - rowH * CGFloat(r + 1) - gap * CGFloat(r)
            for def in row {
                let w = unitW * def.width
                let b = KeyButton(frame: NSRect(x: x, y: y, width: w, height: rowH))
                b.bezelStyle = .regularSquare
                b.font = .systemFont(ofSize: rowH * 0.38)
                b.target = b
                b.action = #selector(KeyButton.fire)
                configure(b, def)
                root.addSubview(b)
                x += w + gap
            }
        }
        refreshLabels()
    }

    private func configure(_ b: KeyButton, _ def: KeyDef) {
        switch def.kind {
        case .char(let a, let s):
            charButtons.append((b, def))
            b.onPress = { [weak self] in
                guard let self else { return }
                Synth.type(self.shift ? s : a)
                if self.shift { self.shift = false; self.refreshLabels() }
            }
        case .special(let label, let code):
            b.title = label
            b.onPress = { Synth.key(code) }
        case .space:
            b.title = "spazio"
            b.onPress = { Synth.type(" ") }
        case .shift:
            b.title = "⇧"
            shiftButtons.append(b)
            b.onPress = { [weak self] in self?.shift.toggle(); self?.refreshLabels() }
        case .symbols:
            b.title = symbols ? "ABC" : "123"
            b.onPress = { [weak self] in
                guard let self else { return }
                self.symbols.toggle(); self.shift = false; self.rebuild()
            }
        case .hide:
            b.title = "⌨︎↓"
            b.onPress = { [weak self] in self?.orderOut(nil) }
        }
    }

    private func refreshLabels() {
        for (b, def) in charButtons {
            if case .char(let a, let s) = def.kind { b.title = shift ? s : a }
        }
        for b in shiftButtons { b.state = shift ? .on : .off; b.title = shift ? "⇪" : "⇧" }
    }

    /// Mostra la tastiera sullo schermo dato, in basso o in alto per non coprire il campo toccato.
    func show(on screen: NSScreen, avoiding point: NSPoint) {
        let vf = screen.visibleFrame
        let w = min(vf.width * 0.75, 1150)
        let h = min(vf.height * 0.38, 360)
        let x = vf.midX - w / 2
        let pointInLowerPart = point.y < vf.minY + h + 40
        let y = pointInLowerPart ? vf.maxY - h - 10 : vf.minY + 10
        let newFrame = NSRect(x: x, y: y, width: w, height: h)
        if frame.size != newFrame.size {
            setFrame(newFrame, display: false)
            rebuild()
        } else {
            setFrameOrigin(newFrame.origin)
        }
        orderFrontRegardless()
    }
}


// MARK: - Controllo apertura automatica

final class KeyboardController {
    let panel = KeyboardPanel()
    var enabled = true
    private var pending: DispatchWorkItem?

    /// Dopo un tocco (coordinate CG) controlla se il focus è su un campo di testo.
    func tapped(at cg: CGPoint, screen: NSScreen) {
        guard enabled else { return }
        let primaryH = NSScreen.screens.first?.frame.height ?? 0
        let p = NSPoint(x: cg.x, y: primaryH - cg.y)     // CG → Cocoa
        if panel.isVisible && panel.frame.contains(p) { return }
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if let el = AX.focusedElement(), AX.isEditable(el) {
                self.panel.show(on: screen, avoiding: p)
            } else {
                self.panel.orderOut(nil)
            }
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: work)
    }

    func showNow(on screen: NSScreen) {
        panel.show(on: screen, avoiding: NSPoint(x: screen.frame.midX, y: screen.frame.maxY))
    }
}
