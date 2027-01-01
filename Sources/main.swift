// TouchMac: driver touch in spazio utente per monitor touch USB (HID multi-touch)
// su macOS. Codice originale, solo API pubbliche Apple (IOKit HID, CGEvent,
// Accessibilità), più due campi CGEvent non documentati per il pinch nativo.

import Cocoa
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, TouchDeviceDelegate, NSMenuDelegate {
    let device = TouchDevice()
    let gestures = GestureEngine()
    let keyboard = KeyboardController()
    let dj = DJRouter()
    var djOverlay: DJOverlayWindow?
    var djShowZones = UserDefaults.standard.object(forKey: "djShowZones") as? Bool ?? true
    var statusItem: NSStatusItem!
    var status = "Avvio…"
    var calibration: CalibrationWindow?
    var active = UserDefaults.standard.object(forKey: "active") as? Bool ?? true

    var touchDisplayID: CGDirectDisplayID? {
        get { (UserDefaults.standard.object(forKey: "touchDisplay") as? NSNumber)?.uint32Value }
        set { UserDefaults.standard.set(newValue.map { NSNumber(value: $0) }, forKey: "touchDisplay") }
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let img = Bundle.main.image(forResource: "MenuBarIcon") {
            img.isTemplate = true          // si adatta a tema chiaro/scuro
            img.size = NSSize(width: 18, height: 18)
            statusItem.button?.image = img
        } else {
            statusItem.button?.title = "☝︎"
        }
        keyboard.enabled = UserDefaults.standard.object(forKey: "autoKeyboard") as? Bool ?? true
        Log.verbose = UserDefaults.standard.bool(forKey: "verbose")

        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        let axOK = AXIsProcessTrustedWithOptions(opts)
        Log.write("Accessibilità: \(axOK ? "concessa" : "NON concessa")")

        refreshMapping()
        gestures.onTap = { [weak self] p in
            guard let self, let s = self.touchScreen() else { return }
            self.keyboard.tapped(at: p, screen: s)
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            self?.refreshMapping(); self?.rebuildMenu()
            if !(self?.djOverlay?.view.editing ?? false) { self?.djOverlay?.orderOut(nil); self?.djOverlay = nil; self?.refreshDJOverlay() }
        }
        dj.onChange = { [weak self] in self?.djOverlay?.view.needsDisplay = true }
        dj.toScreen = { [weak self] f in
            guard let id = self?.gestures.mapping?.displayID else { return f }
            let b = CGDisplayBounds(id)
            return CGPoint(x: b.minX + f.x * b.width, y: b.minY + f.y * b.height)
        }
        refreshDJOverlay()
        device.delegate = self
        if active { device.start() } else { status = "In pausa" }
        rebuildMenu()
    }

    // MARK: schermo e mappatura

    static func displayID(_ s: NSScreen) -> CGDirectDisplayID? {
        (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    /// Lo schermo touch: quello scelto nel menu, altrimenti il primo schermo esterno.
    func touchScreen() -> NSScreen? {
        if let id = touchDisplayID, let s = NSScreen.screens.first(where: { Self.displayID($0) == id }) { return s }
        return NSScreen.screens.first { s in Self.displayID(s).map { CGDisplayIsBuiltin($0) == 0 } ?? false }
            ?? NSScreen.screens.first
    }

    func refreshMapping() {
        guard let s = touchScreen(), let id = Self.displayID(s) else { gestures.mapping = nil; return }
        if let saved = Mapping.load(), saved.displayID == id, saved.calibrated {
            gestures.mapping = saved
        } else {
            gestures.mapping = .fullScreen(id)
        }
    }

    // MARK: TouchDeviceDelegate

    func touchFrame(_ contacts: [Contact]) {
        if let cal = calibration { cal.feed(contacts); return }
        guard active else { return }
        var free = contacts
        if dj.enabled && !(djOverlay?.view.editing ?? false), let m = gestures.mapping {
            let b = CGDisplayBounds(m.displayID)
            let fractions = contacts.map { c -> CGPoint in
                let p = m.apply(c.x, c.y)
                return CGPoint(x: (p.x - b.minX) / b.width, y: (p.y - b.minY) / b.height)
            }
            free = dj.route(contacts, fractions: fractions)
        }
        gestures.handle(free)
    }

    func touchStatus(_ text: String) {
        status = text
        Log.write(text)
        rebuildMenu()
    }

    // MARK: menu

    func rebuildMenu() {
        let m = NSMenu()
        m.delegate = self
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        let ver = NSMenuItem(title: "TouchMac \(version) (build \(build))", action: nil, keyEquivalent: "")
        ver.isEnabled = false
        m.addItem(ver)
        m.addItem(item("Informazioni su TouchMac", #selector(showAbout)))
        let st = NSMenuItem(title: status, action: nil, keyEquivalent: "")
        st.isEnabled = false
        m.addItem(st)
        m.addItem(.separator())
        m.addItem(item("Driver attivo", #selector(toggleActive), on: active))
        m.addItem(item("Calibra schermo (centramento)…", #selector(startCalibration)))
        m.addItem(item("Ripristina calibrazione", #selector(resetCalibration)))

        let screens = NSMenuItem(title: "Schermo touch", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        let current = touchScreen().flatMap(Self.displayID)
        for s in NSScreen.screens {
            guard let id = Self.displayID(s) else { continue }
            let it = item(s.localizedName, #selector(pickScreen(_:)), on: id == current)
            it.tag = Int(id)
            sub.addItem(it)
        }
        screens.submenu = sub
        m.addItem(screens)
        m.addItem(.separator())

        let g = gestures.settings
        let one = NSMenuItem(title: "Un dito che si muove", action: nil, keyEquivalent: "")
        let oneSub = NSMenu()
        oneSub.addItem(item("Trascina (come il mouse)", #selector(setDrag), on: g.oneFinger == .drag))
        oneSub.addItem(item("Scorre la pagina (come Windows)", #selector(setScroll), on: g.oneFinger == .scroll))
        one.submenu = oneSub
        m.addItem(one)
        let zoom = NSMenuItem(title: "Zoom con due dita", action: nil, keyEquivalent: "")
        let zoomSub = NSMenu()
        zoomSub.addItem(item("Gesto nativo (come trackpad)", #selector(setZoomNative), on: g.zoom == .native))
        zoomSub.addItem(item("Tasti ⌘+ / ⌘−", #selector(setZoomKeys), on: g.zoom == .keys))
        zoom.submenu = zoomSub
        m.addItem(zoom)
        let regol = NSMenuItem(title: "Regolazioni", action: nil, keyEquivalent: "")
        let regolSub = NSMenu()
        regolSub.addItem(choice("Sensibilità del tocco", "slop",
                                [("Alta (piccoli movimenti = trascina)", 6), ("Normale", 12), ("Bassa (tocchi più tolleranti)", 20), ("Molto bassa", 30)]))
        regolSub.addItem(choice("Velocità scorrimento", "scrollGain",
                                [("Lenta", 0.6), ("Normale", 1.0), ("Veloce", 1.6), ("Molto veloce", 2.5)]))
        regolSub.addItem(choice("Velocità zoom", "zoomGain",
                                [("Lenta", 1.0), ("Normale", 2.5), ("Veloce", 4.0), ("Molto veloce", 6.0)]))
        regolSub.addItem(choice("Tocco lungo (tasto destro)", "longPress",
                                [("Breve (0,4 s)", 0.4), ("Normale (0,6 s)", 0.6), ("Lungo (0,9 s)", 0.9), ("Molto lungo (1,2 s)", 1.2)]))
        regolSub.addItem(choice("Doppio tocco", "doubleTapTime",
                                [("Veloce (0,3 s)", 0.3), ("Normale (0,4 s)", 0.4), ("Lento (0,6 s)", 0.6)]))
        regolSub.addItem(.separator())
        regolSub.addItem(item("Ripristina impostazioni predefinite", #selector(resetDefaults)))
        regol.submenu = regolSub
        m.addItem(regol)
        m.addItem(item("Inerzia nello scorrimento", #selector(toggleInertia), on: g.inertia))
        m.addItem(.separator())
        let djItem = NSMenuItem(title: "Modalità DJ", action: nil, keyEquivalent: "")
        let djSub = NSMenu()
        djSub.addItem(item("Modalità DJ attiva", #selector(toggleDJ), on: dj.enabled))
        djSub.addItem(item((djOverlay?.view.editing ?? false) ? "Fine modifica zone" : "Modifica zone DJ…", #selector(editDJZones)))
        djSub.addItem(item("Mostra contorni delle zone", #selector(toggleDJShow), on: djShowZones))
        djSub.addItem(.separator())
        let prof = NSMenuItem(title: "Disposizione: \(dj.current)", action: nil, keyEquivalent: "")
        let profSub = NSMenu()
        for name in dj.profileNames {
            let it = item(name, #selector(selectDJProfile(_:)), on: name == dj.current)
            it.representedObject = name
            profSub.addItem(it)
        }
        profSub.addItem(.separator())
        profSub.addItem(item("Salva come nuova disposizione…", #selector(saveDJProfileAs)))
        profSub.addItem(item("Nuova disposizione vuota…", #selector(newDJProfile)))
        profSub.addItem(item("Rinomina questa disposizione…", #selector(renameDJProfile)))
        profSub.addItem(item("Esporta su file…", #selector(exportDJProfile)))
        profSub.addItem(item("Importa da file…", #selector(importDJProfile)))
        if dj.profileNames.count > 1 {
            profSub.addItem(.separator())
            profSub.addItem(item("Elimina questa disposizione…", #selector(deleteDJProfile)))
        }
        prof.submenu = profSub
        djSub.addItem(prof)
        djSub.addItem(.separator())
        let info = NSMenuItem(title: "\(dj.zones.count) zone · uscita MIDI \"TouchMac DJ\"" + (dj.midi.ready ? "" : " (errore)"),
                              action: nil, keyEquivalent: "")
        info.isEnabled = false
        djSub.addItem(info)
        djSub.addItem(item("Crea zone dalla skin di VirtualDJ…", #selector(buildSkinZones)))
        djSub.addItem(item("Installa mappa MIDI per VirtualDJ (con Pro)…", #selector(installVDJMap)))
        djSub.addItem(item("Cancella tutte le zone", #selector(clearDJZones)))
        djItem.submenu = djSub
        m.addItem(djItem)
        m.addItem(.separator())
        m.addItem(item("Tastiera automatica sui campi di testo", #selector(toggleKeyboard), on: keyboard.enabled))
        m.addItem(item("Mostra tastiera", #selector(showKeyboard)))
        m.addItem(.separator())
        if #available(macOS 13.0, *) {
            m.addItem(item("Avvia al login", #selector(toggleLogin), on: SMAppService.mainApp.status == .enabled))
        }
        m.addItem(item("Diagnostica dettagliata nel log", #selector(toggleVerbose), on: Log.verbose))
        m.addItem(item("Apri log", #selector(openLog)))
        let perms = NSMenuItem(title: "Permessi", action: nil, keyEquivalent: "")
        let permSub = NSMenu()
        permSub.addItem(item(AXIsProcessTrusted() ? "Accessibilità: OK" : "Concedi Accessibilità…", #selector(openAX)))
        permSub.addItem(item("Monitoraggio input…", #selector(openInputMonitoring)))
        perms.submenu = permSub
        m.addItem(perms)
        m.addItem(.separator())
        m.addItem(NSMenuItem(title: "Esci", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem.menu = m
    }

    /// Voce con sottomenu di scelte numeriche per una impostazione di GestureSettings.
    private func choice(_ title: String, _ key: String, _ options: [(String, Double)]) -> NSMenuItem {
        let current = gestures.settings[numeric: key]
        let parent = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for (name, value) in options {
            let it = item(name, #selector(setNumeric(_:)), on: abs(current - value) < 0.001)
            it.representedObject = [key: value]
            sub.addItem(it)
        }
        parent.submenu = sub
        return parent
    }

    private func item(_ title: String, _ sel: Selector, on: Bool = false) -> NSMenuItem {
        let it = NSMenuItem(title: title, action: sel, keyEquivalent: "")
        it.target = self
        it.state = on ? .on : .off
        return it
    }

    func menuWillOpen(_ menu: NSMenu) {}

    // MARK: azioni

    @objc func toggleActive() {
        active.toggle()
        UserDefaults.standard.set(active, forKey: "active")
        if active { device.start() } else { gestures.reset(); device.stop(); status = "In pausa" }
        rebuildMenu()
    }

    @objc func startCalibration() {
        guard let s = touchScreen(), let id = Self.displayID(s) else { return }
        gestures.reset()
        let w = CalibrationWindow(screen: s, displayID: id)
        w.onFinish = { [weak self] m in
            guard let self else { return }
            if let m { m.save(); self.gestures.mapping = m; self.touchStatus("Calibrazione salvata") }
            self.calibration = nil
        }
        calibration = w
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }

    @objc func resetCalibration() {
        UserDefaults.standard.removeObject(forKey: "mapping")
        refreshMapping()
        touchStatus("Calibrazione ripristinata")
    }

    @objc func pickScreen(_ it: NSMenuItem) {
        touchDisplayID = CGDirectDisplayID(it.tag)
        refreshMapping(); rebuildMenu()
    }

    private func updateSettings(_ f: (inout GestureSettings) -> Void) {
        f(&gestures.settings); gestures.settings.save(); rebuildMenu()
    }
    @objc func setDrag() { updateSettings { $0.oneFinger = .drag } }
    @objc func setScroll() { updateSettings { $0.oneFinger = .scroll } }
    @objc func setZoomNative() { updateSettings { $0.zoom = .native } }
    @objc func setZoomKeys() { updateSettings { $0.zoom = .keys } }
    @objc func setNumeric(_ it: NSMenuItem) {
        guard let kv = it.representedObject as? [String: Double], let first = kv.first else { return }
        updateSettings { $0[numeric: first.key] = first.value }
    }
    @objc func resetDefaults() {
        let d = UserDefaults.standard
        for k in GestureSettings.numericKeys + ["oneFinger", "zoom", "inertia"] { d.removeObject(forKey: k) }
        gestures.settings = GestureSettings()
        gestures.settings.save()
        keyboard.enabled = true
        d.set(true, forKey: "autoKeyboard")
        rebuildMenu()
        touchStatus("Impostazioni predefinite ripristinate")
    }
    @objc func toggleInertia() { updateSettings { $0.inertia.toggle() } }

    // MARK: modalità DJ

    func refreshDJOverlay() {
        let editing = djOverlay?.view.editing ?? false
        let visible = editing || (dj.enabled && djShowZones && !dj.zones.isEmpty)
        if visible {
            if djOverlay == nil, let s = touchScreen() {
                let w = DJOverlayWindow(screen: s, router: dj)
                w.view.onDone = { [weak self] in self?.finishDJEditing() }
                djOverlay = w
            }
            djOverlay?.orderFrontRegardless()
            djOverlay?.view.needsDisplay = true
        } else {
            djOverlay?.orderOut(nil)
            djOverlay = nil
        }
    }

    @objc func toggleDJ() {
        dj.enabled.toggle()
        if !dj.enabled { dj.releaseAll() }
        dj.save(); refreshDJOverlay(); rebuildMenu()
    }
    @objc func toggleDJShow() {
        djShowZones.toggle()
        UserDefaults.standard.set(djShowZones, forKey: "djShowZones")
        refreshDJOverlay(); rebuildMenu()
    }
    @objc func editDJZones() {
        if djOverlay?.view.editing ?? false { finishDJEditing(); return }
        if djOverlay == nil, let s = touchScreen() {
            let w = DJOverlayWindow(screen: s, router: dj)
            w.view.onDone = { [weak self] in self?.finishDJEditing() }
            djOverlay = w
        }
        dj.releaseAll()
        gestures.reset()
        djOverlay?.setEditing(true)
        rebuildMenu()
    }
    func finishDJEditing() {
        djOverlay?.setEditing(false)
        refreshDJOverlay(); rebuildMenu()
    }
    private func askName(_ title: String, _ initial: String) -> String? {
        let a = NSAlert()
        a.messageText = title
        let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        f.stringValue = initial
        a.accessoryView = f
        a.addButton(withTitle: "OK")
        a.addButton(withTitle: "Annulla")
        NSApp.activate(ignoringOtherApps: true)
        a.window.initialFirstResponder = f
        guard a.runModal() == .alertFirstButtonReturn else { return nil }
        let name = f.stringValue.trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? nil : name
    }
    private func djChanged() { djOverlay?.view.needsDisplay = true; refreshDJOverlay(); rebuildMenu() }

    @objc func selectDJProfile(_ it: NSMenuItem) {
        if let n = it.representedObject as? String { dj.selectProfile(n); djChanged() }
    }
    @objc func saveDJProfileAs() {
        guard let n = askName("Nome della nuova disposizione (es. la skin di VirtualDJ)", dj.current + " copia") else { return }
        dj.saveProfile(as: n); djChanged()
    }
    @objc func newDJProfile() {
        guard let n = askName("Nome della nuova disposizione vuota", "Nuova disposizione") else { return }
        dj.newEmptyProfile(n); djChanged()
    }
    @objc func renameDJProfile() {
        guard let n = askName("Nuovo nome della disposizione", dj.current) else { return }
        dj.renameProfile(to: n); djChanged()
    }
    @objc func deleteDJProfile() {
        let a = NSAlert()
        a.messageText = "Eliminare la disposizione \"\(dj.current)\"?"
        a.addButton(withTitle: "Elimina")
        a.addButton(withTitle: "Annulla")
        NSApp.activate(ignoringOtherApps: true)
        if a.runModal() == .alertFirstButtonReturn { dj.deleteCurrentProfile(); djChanged() }
    }
    @objc func exportDJProfile() {
        let p = NSSavePanel()
        p.nameFieldStringValue = dj.current + ".touchmac-zone.json"
        NSApp.activate(ignoringOtherApps: true)
        guard p.runModal() == .OK, let url = p.url else { return }
        do { try dj.exportProfile(to: url) } catch { touchStatus("Esportazione non riuscita: \(error.localizedDescription)") }
    }
    @objc func importDJProfile() {
        let p = NSOpenPanel()
        p.allowedFileTypes = ["json"]
        NSApp.activate(ignoringOtherApps: true)
        guard p.runModal() == .OK, let url = p.url else { return }
        do { let n = try dj.importProfile(from: url); touchStatus("Disposizione importata: \(n)"); djChanged() }
        catch { touchStatus("Importazione non riuscita: \(error.localizedDescription)") }
    }

    private var aboutWindow: AboutWindow?
    @objc func showAbout() {
        if aboutWindow == nil { aboutWindow = AboutWindow() }
        NSApp.activate(ignoringOtherApps: true)
        aboutWindow?.makeKeyAndOrderFront(nil)
    }

    @objc func installVDJMap() {
        let result = VDJPreset.install()
        Log.write("Mappa VirtualDJ: " + result.replacingOccurrences(of: "\n", with: "; "))
        let a = NSAlert()
        a.messageText = "Mappa VirtualDJ"
        a.informativeText = result + "\n\nRiavvia VirtualDJ, poi in Impostazioni › Controllers scegli \"TouchMac DJ\". "
            + "Collega ogni zona a un controllo con il suo menu › Controllo VirtualDJ."
        NSApp.activate(ignoringOtherApps: true)
        a.runModal()
    }
    @objc func buildSkinZones() {
        let a = NSAlert()
        NSApp.activate(ignoringOtherApps: true)
        do {
            let r = try VDJSkin.buildZones()
            dj.setSkinProfile(r.name, r.zones)
            let map = VDJSkin.installKeyboardMap(zones: r.zones)
            Log.write("Zone dalla skin: \(r.zones.count), con tasti \(r.withKeys). \(map)")
            if !dj.enabled { dj.enabled = true; dj.save() }
            djShowZones = true
            UserDefaults.standard.set(true, forKey: "djShowZones")
            a.messageText = "\(r.zones.count) zone create dalla skin"
            a.informativeText = "Disposizione: \(r.name). \(r.withKeys) controlli hanno anche un tasto.\n\n\(map)\n\n"
                + "In VirtualDJ: Impostazioni › Controllers › Tastiera, scegli la mappa \"TouchMac\". "
                + "VirtualDJ deve essere a schermo intero sul monitor touch.\n\n"
                + "Il primo dito usa il mouse, le altre dita i tasti. I contorni si nascondono dal menu Modalità DJ."
            dj.onChange?()
        } catch {
            a.messageText = "Zone dalla skin non create"
            a.informativeText = error.localizedDescription
        }
        a.runModal()
        refreshDJOverlay(); rebuildMenu()
    }
    @objc func clearDJZones() {
        let a = NSAlert()
        a.messageText = "Cancellare tutte le zone DJ?"
        a.addButton(withTitle: "Cancella")
        a.addButton(withTitle: "Annulla")
        NSApp.activate(ignoringOtherApps: true)
        if a.runModal() == .alertFirstButtonReturn { dj.removeAll(); refreshDJOverlay(); rebuildMenu() }
    }

    @objc func toggleKeyboard() {
        keyboard.enabled.toggle()
        UserDefaults.standard.set(keyboard.enabled, forKey: "autoKeyboard")
        rebuildMenu()
    }
    @objc func showKeyboard() { if let s = touchScreen() { keyboard.showNow(on: s) } }

    @objc func toggleLogin() {
        if #available(macOS 13.0, *) {
            do {
                if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
                else { try SMAppService.mainApp.register() }
            } catch { Log.write("Avvio al login: \(error)") }
            rebuildMenu()
        }
    }

    @objc func toggleVerbose() {
        Log.verbose.toggle()
        UserDefaults.standard.set(Log.verbose, forKey: "verbose")
        rebuildMenu()
    }
    @objc func openLog() {
        if !FileManager.default.fileExists(atPath: Log.url.path) { Log.write("log creato") }
        NSWorkspace.shared.open(Log.url)
    }
    @objc func openAX() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
    @objc func openInputMonitoring() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")!)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
