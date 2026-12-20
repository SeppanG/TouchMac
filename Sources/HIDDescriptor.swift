// Parser minimale dei descrittori HID (specifica USB HID 1.11).
// Serve a sapere in quale posizione (bit) di ogni report si trovano
// X, Y, tip switch e ID di ciascun dito di un digitizer multi-touch.

import Foundation

enum HIDUsage {
    static let pageGenericDesktop: UInt32 = 0x01
    static let pageDigitizer: UInt32 = 0x0D
    static let pageButton: UInt32 = 0x09
    // Generic Desktop
    static let x: UInt32 = 0x30
    static let y: UInt32 = 0x31
    // Digitizer
    static let touchScreen: UInt32 = 0x04
    static let deviceConfiguration: UInt32 = 0x0E
    static let finger: UInt32 = 0x22
    static let tipSwitch: UInt32 = 0x42
    static let inRange: UInt32 = 0x32
    static let confidence: UInt32 = 0x47
    static let contactID: UInt32 = 0x51
    static let deviceMode: UInt32 = 0x52   // "Input Mode": 2 = multi-touch
    static let contactCount: UInt32 = 0x54
    static let contactCountMax: UInt32 = 0x55
    static let scanTime: UInt32 = 0x56
}

struct HIDField {
    enum Kind { case input, output, feature }
    let kind: Kind
    let reportID: UInt8
    let bitOffset: Int       // dall'inizio dei dati (dopo il byte di report ID)
    let bitSize: Int
    let usagePage: UInt32
    let usage: UInt32
    let logicalMin: Int32
    let logicalMax: Int32
    let physicalMin: Int32
    let physicalMax: Int32
    let collection: Int      // indice dell'istanza di collection "Finger" più interna, -1 se nessuna
    let topUsagePage: UInt32 // usage della collection applicativa (es. Digitizer/Touch Screen)
    let topUsage: UInt32

    func value(in data: UnsafeBufferPointer<UInt8>) -> Int32 {
        var raw: UInt32 = 0
        for i in 0..<bitSize {
            let bit = bitOffset + i
            let byte = bit / 8
            guard byte < data.count else { break }
            if (data[byte] >> UInt8(bit % 8)) & 1 == 1 { raw |= (1 << UInt32(i)) }
        }
        if logicalMin < 0, bitSize < 32, raw & (1 << UInt32(bitSize - 1)) != 0 {
            raw |= ~((1 << UInt32(bitSize)) - 1)   // estensione del segno
        }
        return Int32(bitPattern: raw)
    }
}

struct HIDDescriptor {
    var fields: [HIDField] = []
    var usesReportIDs = false
    var fingerCollections = 0

    init(bytes: [UInt8]) {
        struct Globals {
            var usagePage: UInt32 = 0, logMin: Int32 = 0, logMax: Int32 = 0
            var phyMin: Int32 = 0, phyMax: Int32 = 0
            var size = 0, count = 0, reportID: UInt8 = 0
        }
        var g = Globals()
        var stack: [Globals] = []
        var usages: [UInt32] = []
        var usageMin: UInt32? = nil
        var usageMax: UInt32? = nil
        // offset corrente in bit per (tipo, reportID)
        var offsets: [String: Int] = [:]
        // pila delle collection: (usagePage, usage, indice finger o -1)
        var collStack: [(UInt32, UInt32, Int)] = []

        func fullUsage(_ u: UInt32, _ hasPage: Bool) -> UInt32 { hasPage ? u : (g.usagePage << 16) | u }
        var usageHasPage: [Bool] = []

        var i = 0
        while i < bytes.count {
            let prefix = bytes[i]
            if prefix == 0xFE { // long item: salta
                guard i + 2 < bytes.count else { break }
                i += 3 + Int(bytes[i + 1]); continue
            }
            let sizeCode = Int(prefix & 0x03)
            let size = sizeCode == 3 ? 4 : sizeCode
            let type = (prefix >> 2) & 0x03
            let tag = (prefix >> 4) & 0x0F
            guard i + size < bytes.count + 0, i + 1 + size <= bytes.count else { break }
            var u: UInt32 = 0
            for k in 0..<size { u |= UInt32(bytes[i + 1 + k]) << (8 * UInt32(k)) }
            var s: Int32 = Int32(bitPattern: u)
            if size == 1 { s = Int32(Int8(bitPattern: UInt8(u & 0xFF))) }
            if size == 2 { s = Int32(Int16(bitPattern: UInt16(u & 0xFFFF))) }
            i += 1 + size

            switch type {
            case 0: // Main
                switch tag {
                case 0x8, 0x9, 0xB: // Input, Output, Feature
                    let kind: HIDField.Kind = tag == 0x8 ? .input : (tag == 0x9 ? .output : .feature)
                    let key = "\(tag)-\(g.reportID)"
                    var off = offsets[key] ?? 0
                    let isConstant = u & 0x01 != 0
                    let isVariable = u & 0x02 != 0
                    var list: [UInt32] = []
                    for (n, us) in usages.enumerated() { list.append(fullUsage(us, usageHasPage[n])) }
                    if list.isEmpty, let a = usageMin, let b = usageMax, b >= a, b - a < 1024 {
                        for us in a...b { list.append(fullUsage(us, us > 0xFFFF)) }
                    }
                    let finger = collStack.last(where: { $0.2 >= 0 })?.2 ?? -1
                    let top = collStack.first.map { ($0.0, $0.1) } ?? (0, 0)
                    for n in 0..<g.count {
                        if !isConstant && isVariable && !list.isEmpty {
                            let full = list[min(n, list.count - 1)]
                            fields.append(HIDField(kind: kind, reportID: g.reportID, bitOffset: off, bitSize: g.size,
                                                   usagePage: full >> 16, usage: full & 0xFFFF,
                                                   logicalMin: g.logMin, logicalMax: g.logMax,
                                                   physicalMin: g.phyMin, physicalMax: g.phyMax,
                                                   collection: finger, topUsagePage: top.0, topUsage: top.1))
                        }
                        off += g.size
                    }
                    offsets[key] = off
                case 0xA: // Collection
                    let us = usages.first.map { fullUsage($0, usageHasPage[0]) } ?? 0
                    var fingerIdx = -1
                    if us >> 16 == HIDUsage.pageDigitizer && us & 0xFFFF == HIDUsage.finger {
                        fingerIdx = fingerCollections; fingerCollections += 1
                    }
                    collStack.append((us >> 16, us & 0xFFFF, fingerIdx))
                case 0xC: // End Collection
                    _ = collStack.popLast()
                default: break
                }
                usages = []; usageHasPage = []; usageMin = nil; usageMax = nil
            case 1: // Global
                switch tag {
                case 0x0: g.usagePage = u
                case 0x1: g.logMin = s
                case 0x2: g.logMax = (g.logMin >= 0 && size < 4) ? Int32(u) : s
                case 0x3: g.phyMin = s
                case 0x4: g.phyMax = (g.phyMin >= 0 && size < 4) ? Int32(u) : s
                case 0x7: g.size = Int(u)
                case 0x8: g.reportID = UInt8(truncatingIfNeeded: u); usesReportIDs = true
                case 0x9: g.count = Int(u)
                case 0xA: stack.append(g)
                case 0xB: if let p = stack.popLast() { g = p }
                default: break
                }
            case 2: // Local
                switch tag {
                case 0x0: usages.append(u); usageHasPage.append(size == 4)
                case 0x1: usageMin = u
                case 0x2: usageMax = u
                default: break
                }
            default: break
            }
        }
    }

    var isMultiTouchScreen: Bool {
        fingerCollections > 0 && fields.contains { $0.topUsagePage == HIDUsage.pageDigitizer && $0.topUsage == HIDUsage.touchScreen }
    }

    func summary() -> String {
        var out = "reportIDs=\(usesReportIDs) fingers=\(fingerCollections)\n"
        for f in fields {
            out += "\(f.kind) id=\(f.reportID) off=\(f.bitOffset) size=\(f.bitSize) page=0x\(String(f.usagePage, radix: 16)) usage=0x\(String(f.usage, radix: 16)) log=\(f.logicalMin)...\(f.logicalMax) finger=\(f.collection) top=0x\(String(f.topUsagePage, radix: 16)):0x\(String(f.topUsage, radix: 16))\n"
        }
        return out
    }
}
