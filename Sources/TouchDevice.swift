// Lettura del monitor touch via IOHIDManager (API pubblica Apple).
// Legge i report HID grezzi del digitizer, li decodifica con HIDDescriptor
// e consegna "frame" di contatti (dita) con coordinate normalizzate 0...1.

import Foundation
import IOKit
import IOKit.hid

struct Contact {
    var id: Int
    var x: Double   // 0...1 sullo spazio del sensore
    var y: Double   // 0...1 (0 = in alto)
}

protocol TouchDeviceDelegate: AnyObject {
    func touchFrame(_ contacts: [Contact])
    func touchStatus(_ text: String)
}

final class Log {
    static let url: URL = {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("TouchMac.log")
    }()
    static var verbose = false
    static func write(_ s: String) {
        let line = "\(Date()) \(s)\n"
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close()
        } else {
            try? line.data(using: .utf8)!.write(to: url)
        }
    }
}

private struct FingerLayout {
    var tip: HIDField?
    var confidence: HIDField?
    var id: HIDField?
    var x: HIDField?
    var y: HIDField?
}

private struct ReportLayout {
    var contactCount: HIDField?
    var fingers: [FingerLayout] = []
}

final class DeviceContext {
    let device: IOHIDDevice
    let descriptor: HIDDescriptor
    fileprivate var layouts: [UInt8: ReportLayout] = [:]
    let bufferSize: Int
    let buffer: UnsafeMutablePointer<UInt8>
    let name: String
    weak var owner: TouchDevice?
    var seized = false
    // assemblaggio frame (modalità "hybrid": un frame può arrivare in più report)
    var pending: [Contact] = []
    var expected = 0
    var loggedReports = 0

    init(device: IOHIDDevice, descriptor: HIDDescriptor, owner: TouchDevice) {
        self.device = device
        self.descriptor = descriptor
        self.owner = owner
        name = IOHIDDeviceGetProperty(device, "Product" as CFString) as? String ?? "Touch"
        let maxIn = (IOHIDDeviceGetProperty(device, "MaxInputReportSize" as CFString) as? NSNumber)?.intValue ?? 256
        bufferSize = max(maxIn, 64)
        buffer = .allocate(capacity: bufferSize)
        buildLayouts()
    }

    deinit { buffer.deallocate() }

    private func buildLayouts() {
        var byFinger: [Int: FingerLayout] = [:]
        var fingerReport: [Int: UInt8] = [:]
        for f in descriptor.fields where f.kind == .input {
            if f.usagePage == HIDUsage.pageDigitizer && f.usage == HIDUsage.contactCount {
                layouts[f.reportID, default: ReportLayout()].contactCount = f
                continue
            }
            guard f.collection >= 0 else { continue }
            var fl = byFinger[f.collection] ?? FingerLayout()
            switch (f.usagePage, f.usage) {
            case (HIDUsage.pageDigitizer, HIDUsage.tipSwitch): fl.tip = f
            case (HIDUsage.pageDigitizer, HIDUsage.confidence): fl.confidence = f
            case (HIDUsage.pageDigitizer, HIDUsage.contactID): fl.id = f
            case (HIDUsage.pageGenericDesktop, HIDUsage.x): if fl.x == nil { fl.x = f }
            case (HIDUsage.pageGenericDesktop, HIDUsage.y): if fl.y == nil { fl.y = f }
            default: break
            }
            byFinger[f.collection] = fl
            fingerReport[f.collection] = f.reportID
        }
        for idx in byFinger.keys.sorted() {
            guard let fl = byFinger[idx], fl.x != nil, fl.y != nil, let rid = fingerReport[idx] else { continue }
            layouts[rid, default: ReportLayout()].fingers.append(fl)
        }
    }

    var fingerSlots: Int { layouts.values.reduce(0) { $0 + $1.fingers.count } }

    /// Chiede al dispositivo di passare in modalità multi-touch (Input Mode = 2), se lo supporta.
    func enableMultiTouchMode() {
        guard let mode = descriptor.fields.first(where: {
            $0.kind == .feature && $0.usagePage == HIDUsage.pageDigitizer && $0.usage == HIDUsage.deviceMode
        }) else { return }
        let featBits = descriptor.fields.filter { $0.kind == .feature && $0.reportID == mode.reportID }
            .map { $0.bitOffset + $0.bitSize }.max() ?? (mode.bitOffset + mode.bitSize)
        let idByte = descriptor.usesReportIDs ? 1 : 0
        var len = idByte + (featBits + 7) / 8
        var buf = [UInt8](repeating: 0, count: max(len, 2))
        if descriptor.usesReportIDs { buf[0] = mode.reportID }
        var getLen = CFIndex(buf.count)
        _ = IOHIDDeviceGetReport(device, kIOHIDReportTypeFeature, CFIndex(mode.reportID), &buf, &getLen)
        len = max(len, Int(getLen))
        for i in 0..<mode.bitSize {
            let bit = idByte * 8 + mode.bitOffset + i
            if bit / 8 < buf.count {
                if (2 >> i) & 1 == 1 { buf[bit / 8] |= 1 << UInt8(bit % 8) } else { buf[bit / 8] &= ~(1 << UInt8(bit % 8)) }
            }
        }
        let r = IOHIDDeviceSetReport(device, kIOHIDReportTypeFeature, CFIndex(mode.reportID), buf, min(len, buf.count))
        Log.write("Input Mode=2 → \(r == kIOReturnSuccess ? "ok" : String(format: "errore 0x%08x", r))")
    }

    func handleReport(id: UInt32, bytes: UnsafeMutablePointer<UInt8>, length: Int) {
        let rid = UInt8(truncatingIfNeeded: id)
        if Log.verbose && loggedReports < 400 {
            loggedReports += 1
            let hex = (0..<length).map { String(format: "%02x", bytes[$0]) }.joined(separator: " ")
            Log.write("report \(rid): \(hex)")
        }
        guard let layout = layouts[rid] else { return }
        let skip = descriptor.usesReportIDs ? 1 : 0
        guard length > skip else { return }
        let data = UnsafeBufferPointer(start: bytes + skip, count: length - skip)

        var count = -1
        if let cc = layout.contactCount { count = Int(cc.value(in: data)) }
        if count > 0 || layout.contactCount == nil {
            pending = []
            expected = count > 0 ? count : layout.fingers.count
        } else if count == 0 && expected == 0 {
            // frame vuoto: tutte le dita sollevate
            owner?.emit([])
            return
        }

        for fl in layout.fingers {
            if layout.contactCount != nil && pending.count >= expected { break }
            guard let fx = fl.x, let fy = fl.y else { continue }
            let tip = fl.tip.map { $0.value(in: data) != 0 } ?? true
            let conf = fl.confidence.map { $0.value(in: data) != 0 } ?? true
            let cid = fl.id.map { Int($0.value(in: data)) } ?? Int(fx.collection)
            if tip && conf {
                let nx = Self.norm(fx, data), ny = Self.norm(fy, data)
                pending.append(Contact(id: cid, x: nx, y: ny))
            } else {
                // slot usato da un dito sollevato: conta per il frame
                pending.append(Contact(id: -1 - cid, x: -1, y: -1))
            }
        }

        if pending.count >= expected {
            owner?.emit(pending.filter { $0.id >= 0 })
            pending = []
            expected = 0
        }
    }

    private static func norm(_ f: HIDField, _ data: UnsafeBufferPointer<UInt8>) -> Double {
        let v = Double(f.value(in: data))
        let lo = Double(f.logicalMin), hi = Double(f.logicalMax)
        guard hi > lo else { return 0 }
        return min(max((v - lo) / (hi - lo), 0), 1)
    }
}

final class TouchDevice {
    weak var delegate: TouchDeviceDelegate?
    private let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    private(set) var contexts: [DeviceContext] = []
    var seize = true

    func start() {
        if #available(macOS 10.15, *) {
            if IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) != kIOHIDAccessTypeGranted {
                _ = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
            }
        }
        let matching: [[String: Any]] = [
            ["DeviceUsagePage": Int(HIDUsage.pageDigitizer), "DeviceUsage": Int(HIDUsage.touchScreen)],
        ]
        IOHIDManagerSetDeviceMatchingMultiple(manager, matching as CFArray)
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { ctx, _, _, device in
            guard let ctx else { return }
            Unmanaged<TouchDevice>.fromOpaque(ctx).takeUnretainedValue().attach(device)
        }, ctx)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { ctx, _, _, device in
            guard let ctx else { return }
            Unmanaged<TouchDevice>.fromOpaque(ctx).takeUnretainedValue().detach(device)
        }, ctx)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        let r = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        if r != kIOReturnSuccess {
            delegate?.touchStatus("Accesso HID negato (\(String(format: "0x%08x", r))): concedi \"Monitoraggio input\"")
        }
        // Dopo una pausa il manager non richiama il callback per i dispositivi già collegati.
        if let set = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> {
            for d in set { attach(d) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, self.contexts.isEmpty else { return }
            self.delegate?.touchStatus("Nessun monitor touch trovato")
        }
    }

    func stop() {
        for c in contexts { IOHIDDeviceClose(c.device, IOOptionBits(kIOHIDOptionsTypeNone)) }
        contexts = []
        IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
    }

    private func attach(_ device: IOHIDDevice) {
        guard !contexts.contains(where: { $0.device === device }) else { return }
        guard let data = IOHIDDeviceGetProperty(device, "ReportDescriptor" as CFString) as? Data else {
            Log.write("Dispositivo senza descrittore, ignorato"); return
        }
        let desc = HIDDescriptor(bytes: [UInt8](data))
        let c = DeviceContext(device: device, descriptor: desc, owner: self)
        Log.write("Trovato \(c.name): dita=\(c.fingerSlots)\n" + desc.summary())
        guard c.fingerSlots > 0 else {
            delegate?.touchStatus("\(c.name): nessun dato multi-touch nel descrittore (vedi log)")
            return
        }
        // "Seize": il sistema smette di muovere il cursore da solo con questo dispositivo.
        if seize && IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeSeizeDevice)) == kIOReturnSuccess {
            c.seized = true
        } else {
            let r = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))
            if r != kIOReturnSuccess {
                delegate?.touchStatus("\(c.name): impossibile aprire (\(String(format: "0x%08x", r))). UPDD attivo?")
                return
            }
        }
        c.enableMultiTouchMode()
        let ctx = Unmanaged.passUnretained(c).toOpaque()
        IOHIDDeviceRegisterInputReportCallback(device, c.buffer, c.bufferSize, { ctx, _, _, _, reportID, report, length in
            guard let ctx else { return }
            Unmanaged<DeviceContext>.fromOpaque(ctx).takeUnretainedValue()
                .handleReport(id: reportID, bytes: report, length: Int(length))
        }, ctx)
        contexts.append(c)
        delegate?.touchStatus("\(c.name): \(c.fingerSlots) dita" + (c.seized ? "" : " (senza esclusiva)"))
    }

    private func detach(_ device: IOHIDDevice) {
        contexts.removeAll { $0.device === device }
        delegate?.touchStatus(contexts.isEmpty ? "Monitor touch scollegato" : "Collegato")
        emit([])
    }

    fileprivate func emit(_ contacts: [Contact]) { delegate?.touchFrame(contacts) }
}
