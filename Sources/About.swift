import Cocoa

/// Finestra "Informazioni su TouchMac": icona, versione, autore e, in alto a destra, il simbolo comune delle app di SeppanG.
final class AboutWindow: NSWindow {
    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 340, height: 300),
                   styleMask: [.titled, .closable], backing: .buffered, defer: false)
        title = "Informazioni su TouchMac"
        isReleasedWhenClosed = false
        let v = NSView(frame: NSRect(x: 0, y: 0, width: 340, height: 300))
        contentView = v

        let icon = NSImageView(frame: NSRect(x: 106, y: 168, width: 128, height: 128))
        icon.image = NSApp.applicationIconImage
        v.addSubview(icon)

        // Simbolo in alto a destra
        let badge = NSImageView(frame: NSRect(x: 340 - 14 - 34, y: 300 - 14 - 34, width: 34, height: 34))
        badge.image = Bundle.main.image(forResource: "Simbolo")
        badge.toolTip = "Creato con Claude"
        v.addSubview(badge)

        let info = Bundle.main.infoDictionary ?? [:]
        let ver = info["CFBundleShortVersionString"] as? String ?? "?"
        let build = info["CFBundleVersion"] as? String ?? "?"
        func label(_ s: String, _ y: CGFloat, _ font: NSFont, _ color: NSColor = .labelColor) {
            let l = NSTextField(labelWithString: s)
            l.font = font; l.textColor = color; l.alignment = .center
            l.frame = NSRect(x: 10, y: y, width: 320, height: font.pointSize + 8)
            v.addSubview(l)
        }
        label("TouchMac", 138, .boldSystemFont(ofSize: 18))
        label("Versione \(ver) (build \(build))", 116, .systemFont(ofSize: 12), .secondaryLabelColor)
        label("Autore: SeppanG", 86, .systemFont(ofSize: 13))
        label("Creato con Claude", 66, .systemFont(ofSize: 12), .secondaryLabelColor)
        label("© 2026 SeppanG · licenza MIT", 40, .systemFont(ofSize: 11), .secondaryLabelColor)

        let link = NSButton(title: "github.com/SeppanG/TouchMac", target: self, action: #selector(openRepo))
        link.isBordered = false
        link.contentTintColor = .linkColor
        link.font = .systemFont(ofSize: 11)
        link.frame = NSRect(x: 10, y: 14, width: 320, height: 20)
        v.addSubview(link)
        center()
    }
    @objc private func openRepo() {
        if let u = URL(string: "https://github.com/SeppanG/TouchMac") { NSWorkspace.shared.open(u) }
    }
}
