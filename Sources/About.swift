import Cocoa

/// Finestra "Informazioni su TouchMac": logo SeppanG con il simbolo di Claude in alto a destra, icona, versione, autore.
final class AboutWindow: NSWindow {
    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 360, height: 340),
                   styleMask: [.titled, .closable], backing: .buffered, defer: false)
        title = "Informazioni su TouchMac"
        isReleasedWhenClosed = false
        let v = NSView(frame: NSRect(x: 0, y: 0, width: 360, height: 340))
        contentView = v

        // Logo SeppanG in alto e, nel suo angolo in alto a destra, il simbolo di Claude
        let logo = NSImageView(frame: NSRect(x: 14, y: 233, width: 332, height: 93))
        logo.image = Bundle.main.image(forResource: "Logo")
        logo.imageScaling = .scaleProportionallyUpOrDown
        logo.wantsLayer = true
        logo.layer?.cornerRadius = 10
        logo.layer?.masksToBounds = true
        logo.layer?.backgroundColor = NSColor.black.cgColor
        v.addSubview(logo)

        let badge = NSImageView(frame: NSRect(x: 315, y: 295, width: 26, height: 26))
        badge.image = Bundle.main.image(forResource: "Simbolo")
        badge.toolTip = "Creato con Claude"
        v.addSubview(badge)

        let icon = NSImageView(frame: NSRect(x: 142, y: 148, width: 76, height: 76))
        icon.image = NSApp.applicationIconImage
        v.addSubview(icon)

        let info = Bundle.main.infoDictionary ?? [:]
        let ver = info["CFBundleShortVersionString"] as? String ?? "?"
        let build = info["CFBundleVersion"] as? String ?? "?"
        func label(_ s: String, _ y: CGFloat, _ font: NSFont, _ color: NSColor = .labelColor) {
            let l = NSTextField(labelWithString: s)
            l.font = font; l.textColor = color; l.alignment = .center
            l.frame = NSRect(x: 10, y: y, width: 340, height: font.pointSize + 8)
            v.addSubview(l)
        }
        label("TouchMac", 120, .boldSystemFont(ofSize: 18))
        label("Versione \(ver) (build \(build))", 100, .systemFont(ofSize: 12), .secondaryLabelColor)
        label("Autore: SeppanG", 76, .systemFont(ofSize: 13))
        label("Creato con Claude", 62, .systemFont(ofSize: 12), .secondaryLabelColor)
        label("© 2026 SeppanG · licenza MIT", 40, .systemFont(ofSize: 11), .secondaryLabelColor)
        label("Non affiliata ad Anthropic. Claude è un marchio di Anthropic.", 22, .systemFont(ofSize: 9), .tertiaryLabelColor)

        let link = NSButton(title: "github.com/SeppanG/TouchMac", target: self, action: #selector(openRepo))
        link.isBordered = false
        link.contentTintColor = .linkColor
        link.font = .systemFont(ofSize: 11)
        link.frame = NSRect(x: 10, y: 2, width: 340, height: 20)
        v.addSubview(link)
        center()
    }
    @objc private func openRepo() {
        if let u = URL(string: "https://github.com/SeppanG/TouchMac") { NSWorkspace.shared.open(u) }
    }
}
