// Sorgente MIDI virtuale "TouchMac DJ" (CoreMIDI, API pubblica Apple).
// Le app musicali (VirtualDJ, ecc.) la vedono come un controller MIDI collegato.

import Foundation
import CoreMIDI

final class MIDIOut {
    private var client = MIDIClientRef()
    private var source = MIDIEndpointRef()
    private(set) var ready = false

    init(name: String = "TouchMac DJ") {
        guard MIDIClientCreate("TouchMac" as CFString, nil, nil, &client) == noErr,
              MIDISourceCreate(client, name as CFString, &source) == noErr else {
            Log.write("MIDI: impossibile creare la sorgente virtuale")
            return
        }
        ready = true
    }

    private func send(_ bytes: [UInt8]) {
        guard ready else { return }
        var list = MIDIPacketList()
        let packet = MIDIPacketListInit(&list)
        _ = MIDIPacketListAdd(&list, MemoryLayout<MIDIPacketList>.size, packet, 0, bytes.count, bytes)
        MIDIReceived(source, &list)
    }

    /// channel 1...16
    func noteOn(_ channel: UInt8, _ note: UInt8, _ velocity: UInt8 = 127) {
        send([0x90 | ((channel - 1) & 0x0F), note & 0x7F, velocity & 0x7F])
    }
    func noteOff(_ channel: UInt8, _ note: UInt8) {
        send([0x80 | ((channel - 1) & 0x0F), note & 0x7F, 0])
    }
    func cc(_ channel: UInt8, _ number: UInt8, _ value: UInt8) {
        send([0xB0 | ((channel - 1) & 0x0F), number & 0x7F, value & 0x7F])
    }
}
