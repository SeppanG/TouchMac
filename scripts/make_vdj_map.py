# Genera la tabella dei controlli VirtualDJ (JSON per TouchMac) e i file
# di definizione e mappa per VirtualDJ. Uso: python3 scripts/make_vdj_map.py
import json, os
out = os.path.join(os.path.dirname(__file__), "..", "Resources", "VirtualDJ")
os.makedirs(out, exist_ok=True)

C = []
def add(group, label, name, kind, number, action):
    C.append(dict(group=group, label=label, name=name, kind=kind, number=number, action=action))

for d, nb, cb in [(1, 36, 20), (2, 56, 30)]:
    g = f"Deck {d}"
    add(g, "Play / Pausa", f"D{d}_PLAY", "button", nb + 0, f"deck {d} play_pause")
    add(g, "Cue", f"D{d}_CUE", "button", nb + 1, f"deck {d} cue_stop")
    add(g, "Sync", f"D{d}_SYNC", "button", nb + 2, f"deck {d} sync")
    add(g, "Carica brano", f"D{d}_LOAD", "button", nb + 3, f"deck {d} load")
    for p in range(1, 9):
        add(g, f"Pad {p}", f"D{d}_PAD{p}", "button", nb + 3 + p, f"deck {d} pad {p}")
    add(g, "Volume", f"D{d}_VOLUME", "faderV", cb + 0, f"deck {d} volume")
    add(g, "EQ alti", f"D{d}_EQ_HIGH", "knob", cb + 1, f"deck {d} eq_high")
    add(g, "EQ medi", f"D{d}_EQ_MID", "knob", cb + 2, f"deck {d} eq_mid")
    add(g, "EQ bassi", f"D{d}_EQ_LOW", "knob", cb + 3, f"deck {d} eq_low")
    add(g, "Filtro", f"D{d}_FILTER", "knob", cb + 4, f"deck {d} filter")
    add(g, "Pitch", f"D{d}_PITCH", "faderV", cb + 5, f"deck {d} pitch_slider")
add("Mixer", "Crossfader", "CROSSFADER", "faderH", 40, "crossfader")
add("Mixer", "Volume master", "MASTER_VOLUME", "knob", 41, "master_volume")

json.dump(C, open(os.path.join(out, "preset.json"), "w"), ensure_ascii=False, indent=1)

dev = ['<?xml version="1.0" encoding="UTF-8"?>',
       '<device name="TOUCHMACDJ" author="TouchMac" description="TouchMac DJ (touch screen)" version="800" type="MIDI" decks="2" drivername="TouchMac DJ" macdrivername="TouchMac DJ">']
for c in C:
    if c["kind"] == "button":
        dev.append(f'  <button note="0x{c["number"]:02X}" name="{c["name"]}" channel="0" />')
    else:
        dev.append(f'  <slider cc="0x{c["number"]:02X}" name="{c["name"]}" channel="0" />')
dev.append('</device>')
open(os.path.join(out, "TOUCHMACDJ.xml"), "w").write("\n".join(dev) + "\n")

mp = ['<?xml version="1.0" encoding="UTF-8"?>',
      '<mapper device="TOUCHMACDJ" author="TouchMac" version="800">']
for c in C:
    mp.append(f'  <map value="{c["name"]}" action="{c["action"]}" />')
mp.append('</mapper>')
open(os.path.join(out, "TOUCHMACDJ - TouchMac.xml"), "w").write("\n".join(mp) + "\n")
print(len(C), "controlli")
