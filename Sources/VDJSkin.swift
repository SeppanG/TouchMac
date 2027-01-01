// Zone automatiche dalla skin di VirtualDJ.
//
// TouchMac legge la skin in uso (per esempio Default:Pro, dentro VirtualDJ.app) con
// scripts/vdj_skin_zones.py e crea una zona sopra ogni pulsante, fader e manopola.
// Senza licenza Pro VirtualDJ non accetta controller MIDI personalizzati, quindi queste zone
// usano il mouse (per il primo dito) e delle scorciatoie da tastiera (per le altre dita).
// Le scorciatoie stanno in una mappa tastiera nuova, "KEYBOARD - TouchMac.xml", che copia
// quella dell'utente e aggiunge i tasti di TouchMac: la mappa dell'utente non viene toccata.

import Cocoa

enum VDJKeys {
    /// Ogni tasto-passo sposta fader e manopole di questa percentuale.
    static let stepPercent = 2.0
    /// Ogni tasto-passo gira il piatto di questa frazione di giro.
    static let jogStep = 0.01

    /// Tasti che nessuna tastiera del Mac ha e che la mappa dell'utente non usa.
    static let base: [(name: String, code: CGKeyCode)] = [
        ("F13", 105), ("F14", 107), ("F15", 113), ("F16", 106), ("F17", 64), ("F18", 79), ("F19", 80), ("F20", 90),
        ("NUM0", 82), ("NUM1", 83), ("NUM2", 84), ("NUM3", 85), ("NUM4", 86),
        ("NUM5", 87), ("NUM6", 88), ("NUM7", 89), ("NUM8", 91), ("NUM9", 92),
    ]
    static let upPrefix = "CTRL+ALT+"
    static let downPrefix = "CTRL+ALT+SHIFT+"

    static func code(_ name: String) -> (key: CGKeyCode, flags: CGEventFlags)? {
        var flags: CGEventFlags = []
        var rest = name
        let mods: [(String, CGEventFlags)] = [("CTRL+", .maskControl), ("ALT+", .maskAlternate), ("SHIFT+", .maskShift)]
        for (p, f) in mods {
            if rest.hasPrefix(p) { flags.insert(f); rest.removeFirst(p.count) }
        }
        guard let k = base.first(where: { $0.name == rest }) else { return nil }
        if rest.hasPrefix("NUM") { flags.insert(.maskNumericPad) }
        return (k.code, flags)
    }
}

/// Una zona come la scrive vdj_skin_zones.py.
struct SkinZoneJSON: Codable {
    let action: String
    let deck: String
    let kind: String
    let x: Double, y: Double, w: Double, h: Double
    let certain: Bool
}
struct SkinJSON: Codable {
    struct Skin: Codable { let name: String; let width: Double; let height: Double }
    let skin: Skin
    let zones: [SkinZoneJSON]
}

enum VDJSkin {
    static var vdjFolder: URL? {
        let fm = FileManager.default
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.appendingPathComponent("VirtualDJ")
        let docs = fm.homeDirectoryForCurrentUser.appendingPathComponent("Documents/VirtualDJ")
        return [support, docs].compactMap { $0 }.first { fm.fileExists(atPath: $0.appendingPathComponent("settings.xml").path) }
    }

    /// Legge settings.xml anche se contiene caratteri non UTF-8 o è in UTF-16.
    static func readText(_ url: URL) -> String {
        guard let d = try? Data(contentsOf: url) else { return "" }
        if d.starts(with: [0xFF, 0xFE]) || d.starts(with: [0xFE, 0xFF]) { return String(data: d, encoding: .utf16) ?? "" }
        return String(decoding: d, as: UTF8.self)
    }

    static func setting(_ key: String, in xml: String) -> String? {
        // <skin>Default:Pro</skin> (anche con attributi o spazi)
        guard let r = xml.range(of: "<\(key)(\\s[^>]*)?>\\s*([^<]+?)\\s*</\(key)>", options: [.regularExpression, .caseInsensitive]) else { return nil }
        let m = String(xml[r])
        guard let a = m.firstIndex(of: ">"), let b = m.range(of: "</", options: .backwards) else { return nil }
        let v = m[m.index(after: a)..<b.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
        return v.isEmpty ? nil : v
    }

    /// Lo zip e il file XML della skin in uso. "Default:Pro" = skin.zip dentro l'app, file Pro.xml.
    static func currentSkin(settings xml: String, vdj: URL) -> (zip: URL, entry: String, name: String)? {
        guard let skin = setting("skin", in: xml), !skin.isEmpty else { return nil }
        let parts = skin.split(separator: ":", maxSplits: 1).map(String.init)
        let pack = parts[0], entry = (parts.count > 1 ? parts[1] : parts[0]) + ".xml"
        let fm = FileManager.default
        if pack == "Default" {
            let apps = ["/Applications/VirtualDJ.app"] + (NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.atomixproductions.virtualdj").map { [$0.path] } ?? [])
            for a in apps {
                let z = URL(fileURLWithPath: a).appendingPathComponent("Contents/Resources/skin.zip")
                if fm.fileExists(atPath: z.path) { return (z, entry, skin) }
            }
        }
        let z = vdj.appendingPathComponent("Skins/\(pack).zip")
        return fm.fileExists(atPath: z.path) ? (z, entry, skin) : nil
    }

    /// Esegue lo script e restituisce le zone in frazioni dello schermo, con i tasti assegnati.
    static func buildZones() throws -> (name: String, zones: [DJZone], withKeys: Int) {
        guard let vdj = vdjFolder else { throw msg("Cartella di VirtualDJ non trovata. Apri VirtualDJ almeno una volta.") }
        let settingsURL = vdj.appendingPathComponent("settings.xml")
        let xml = readText(settingsURL)
        guard let skin = currentSkin(settings: xml, vdj: vdj) else {
            Log.write("Skin: settings.xml \(xml.count) caratteri, valore skin = \(setting("skin", in: xml) ?? "nessuno")")
            throw msg("Non trovo la skin in uso nelle impostazioni di VirtualDJ (\(setting("skin", in: xml) ?? "valore mancante")).")
        }
        guard let script = Bundle.main.url(forResource: "vdj_skin_zones", withExtension: "py") else { throw msg("Script mancante nell'app.") }
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("touchmac-skin-zones.json")
        try? FileManager.default.removeItem(at: out)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        p.arguments = ["-I", script.path, skin.zip.path, settingsURL.path, "--entry", skin.entry, "-o", out.path]
        let err = Pipe()
        p.standardError = err
        p.standardOutput = Pipe()
        try p.run()
        p.waitUntilExit()
        guard p.terminationStatus == 0, let data = try? Data(contentsOf: out) else {
            let e = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            throw msg("Lettura della skin non riuscita (serve Python 3, che arriva con gli Strumenti da riga di comando di Xcode).\n" + e.suffix(400))
        }
        let s = try JSONDecoder().decode(SkinJSON.self, from: data)
        var zones: [DJZone] = []
        for z in s.zones where z.w >= 8 && z.h >= 8 {
            let kinds: [String: DJZone.Kind] = ["slider_v": .faderV, "slider_h": .faderH, "round": .knob]
            let kind = kinds[z.kind] ?? .button
            let deck = ["left": "1", "right": "2"][z.deck] ?? z.deck
            let action = (["1", "2", "3", "4"].contains(deck) && !z.action.lowercased().hasPrefix("deck ")) ? "deck \(deck) \(z.action)" : z.action
            zones.append(DJZone(name: action, kind: kind, x: z.x / s.skin.width, y: z.y / s.skin.height,
                                w: z.w / s.skin.width, h: z.h / s.skin.height, number: 0, action: action))
        }
        let n = assignKeys(&zones)
        return ("VirtualDJ \(skin.name) (automatica)", zones, n)
    }

    /// Dà i tasti ai controlli più usati: i pulsanti li tengono premuti, fader e manopole a passi.
    static func assignKeys(_ zones: inout [DJZone]) -> Int {
        func core(_ a: String) -> String {
            var s = a.lowercased()
            if s.hasPrefix("deck "), let r = s.dropFirst(5).firstIndex(of: " ") { s = String(s[s.index(after: r)...]) }
            return s
        }
        func deckOf(_ a: String) -> String {
            let w = a.lowercased().split(separator: " ")
            return w.count > 1 && w[0] == "deck" ? String(w[1]) : ""
        }
        let buttonOrder = ["play_button", "play_pause", "cue_button", "cue_stop", "sync",
                           "pad 1", "pad 2", "pad 3", "pad 4", "pad 5", "pad 6", "pad 7", "pad 8", "pfl"]
        let sliderOrder = ["level", "volume", "pitch", "pitch_slider", "filter", "eq_low", "eq_mid", "eq_high", "gain",
                           "crossfader", "get_rotation", "master_volume", "headphone_volume"]
        func pick(_ order: [String], buttons: Bool) -> [Int] {
            var out: [Int] = []
            var taken = Set<String>()
            for a in order {
                for d in ["1", "2", ""] {
                    // se ci sono più zone con la stessa azione (es. il piatto e il suo centro) vale la più grande
                    if let i = zones.indices.filter({ i in
                        zones[i].isSkinZone && (zones[i].kind == .button) == buttons &&
                        core(zones[i].action!) == a && deckOf(zones[i].action!) == d
                    }).max(by: { zones[$0].w * zones[$0].h < zones[$1].w * zones[$1].h }), !taken.contains("\(d)|\(a)") {
                        taken.insert("\(d)|\(a)"); out.append(i)
                    }
                }
            }
            return out
        }
        var count = 0
        for (k, i) in zip(VDJKeys.base, pick(buttonOrder, buttons: true)) { zones[i].keys = [k.name]; count += 1 }
        for (k, i) in zip(VDJKeys.base, pick(sliderOrder, buttons: false)) {
            zones[i].keys = [VDJKeys.upPrefix + k.name, VDJKeys.downPrefix + k.name]; count += 1
        }
        return count
    }

    /// Crea "KEYBOARD - TouchMac.xml": la mappa tastiera in uso più i tasti di TouchMac.
    static func installKeyboardMap(zones: [DJZone]) -> String {
        guard let vdj = vdjFolder else { return "Cartella di VirtualDJ non trovata." }
        let fm = FileManager.default
        let dir = vdj.appendingPathComponent("Mappers")
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = dir.appendingPathComponent("KEYBOARD - TouchMac.xml")
        if let old = try? String(contentsOf: dest, encoding: .utf8), !old.contains("author=\"TouchMac\"") {
            return "Esiste già una mappa tastiera \"TouchMac\" non creata da TouchMac: non l'ho toccata."
        }
        // mappa dell'utente in uso (se c'è), da copiare
        let settings = readText(vdj.appendingPathComponent("settings.xml"))
        var userMaps: [String] = []
        var baseName = "nessuna (solo i tasti di TouchMac)"
        if let r = settings.range(of: #"<controller name="KEYBOARD" mapper="([^"]*)""#, options: .regularExpression) {
            let m = String(settings[r]).components(separatedBy: "mapper=\"")[1].dropLast()
            let text = readText(dir.appendingPathComponent("\(m).xml"))
            if !text.isEmpty {
                // se è già attiva la mappa TouchMac, si tengono i tasti dell'utente che contiene (non quelli di TouchMac)
                baseName = m == "KEYBOARD - TouchMac" ? "i tuoi tasti già copiati" : String(m)
                userMaps = text.components(separatedBy: "\n").filter { $0.contains("<map ") && !$0.contains("name=\"TouchMac") }
                    .map { $0.trimmingCharacters(in: .whitespaces) }
            }
        }
        var ours: [(String, String, String)] = []   // tasto, azione, nome
        for z in zones where z.isSkinZone {
            guard let keys = z.keys, let a = z.action else { continue }
            if z.kind == .button { ours.append((keys[0], a, "TouchMac")) }
            else if keys.count == 2, z.isJog {
                // piatto: ogni passo è una frazione di giro (jogwheel +1.0 = un giro intero)
                let j = VDJKeys.jogStep
                let deck = a.components(separatedBy: " get_rotation").first ?? a
                ours.append((keys[0], "\(deck) jogwheel +\(j)", "TouchMac jog +"))
                ours.append((keys[1], "\(deck) jogwheel -\(j)", "TouchMac jog -"))
            } else if keys.count == 2 {
                let pct = Int(VDJKeys.stepPercent)
                ours.append((keys[0], "\(a) +\(pct)%", "TouchMac +"))
                ours.append((keys[1], "\(a) -\(pct)%", "TouchMac -"))
            }
        }
        let ourValues = Set(ours.map { $0.0 })
        // le voci dell'utente con gli stessi tasti (improbabile: F13-F20 e tastierino) lasciano il posto alle nostre
        let kept = userMaps.filter { line in !ourValues.contains { line.contains("value=\"\($0)\"") } }
        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: "\"", with: "&quot;")
        }
        var lines = ["<?xml version=\"1.0\" encoding=\"UTF-8\"?>",
                     "<mapper device=\"KEYBOARD\" author=\"TouchMac\" version=\"850\">"]
        lines += kept.map { "\t" + $0 }
        lines += ours.map { "\t<map value=\"\(esc($0.0))\" action=\"\(esc($0.1))\" name=\"\(esc($0.2))\" />" }
        lines.append("</mapper>")
        do {
            try lines.joined(separator: "\n").appending("\n").write(to: dest, atomically: true, encoding: .utf8)
            return "Mappa tastiera \"TouchMac\" creata: \(kept.count) tasti copiati dalla tua mappa (\(baseName)) e \(ours.count) tasti di TouchMac."
        } catch {
            return "Non riesco a scrivere la mappa tastiera: \(error.localizedDescription)"
        }
    }

    private static func msg(_ s: String) -> NSError { NSError(domain: "TouchMac", code: 1, userInfo: [NSLocalizedDescriptionKey: s]) }
}
