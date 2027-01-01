#!/usr/bin/env python3
"""Calcola le zone toccabili (pulsanti, fader, manopole) di una skin di VirtualDJ.

Uso:  python3 -I vdj_skin_zones.py SKIN.xml|SKIN.zip [settings.xml] [-o zones.json] [--svg anteprima.svg --bg pro.png]
      (con uno zip: --entry Pro.xml sceglie il file dentro l'archivio)

Legge la skin XML (per esempio Pro.xml dentro VirtualDJ.app/Contents/Resources/skin.zip),
risolve classi/define con i loro segnaposto, le posizioni relative ("+a+b-c") e assolute,
e le condizioni di visibilità nello stato predefinito (2 deck, deck 1 a sinistra e 2 a destra,
brani caricati, non in riproduzione). Da settings.xml di VirtualDJ prende le variabili
della skin ($4decks, $colorscheme...) e lo stato dei pannelli (skinPanels).

Uscita: JSON con le zone nei pixel della skin (es. 1920x1080):
  {"skin": {...}, "zones": [{action, deck, kind, x, y, w, h, certain}], "summary": {...}}
kind: button | slider_v | slider_h | round. certain=false se qualche condizione non era valutabile.
Solo libreria standard. La skin non viene copiata: si legge dal Mac di chi usa TouchMac.
"""
import argparse, json, re, sys, zipfile
from pathlib import Path

# ---------------------------------------------------------------- parser XML tollerante
# La skin di VirtualDJ non è XML valido (attributi duplicati, "&&" non escapati): parser a regex.

class Node:
    __slots__ = ("tag", "attrs", "children", "line")
    def __init__(self, tag, attrs, line=0):
        self.tag, self.attrs, self.children, self.line = tag, attrs, [], line
    def copy(self):
        n = Node(self.tag, dict(self.attrs), self.line)
        n.children = [c.copy() for c in self.children]
        return n

ATTR_RE = re.compile(r'([A-Za-z_][\w:.\-]*)\s*=\s*(?:"([^"]*)"|\'([^\']*)\')')
TAG_RE = re.compile(r'<(/?)([A-Za-z_][\w:.\-]*)((?:\s+[^<>]*?)?)\s*(/?)>', re.S)

def unescape(s):
    return (s.replace("&lt;", "<").replace("&gt;", ">").replace("&quot;", '"')
             .replace("&apos;", "'").replace("&amp;", "&"))

def parse_xml(text):
    text = re.sub(r"<!--.*?-->", lambda m: "\n" * m.group(0).count("\n"), text, flags=re.S)
    text = re.sub(r"<\?.*?\?>", "", text, flags=re.S)
    root = Node("#root", {})
    stack = [root]
    for m in TAG_RE.finditer(text):
        closing, tag, body, selfclose = m.group(1), m.group(2), m.group(3) or "", m.group(4)
        line = text.count("\n", 0, m.start()) + 1
        if closing:
            # chiudi fino al tag corrispondente (tollerante con tag non chiusi)
            for i in range(len(stack) - 1, 0, -1):
                if stack[i].tag == tag:
                    del stack[i:]
                    break
            continue
        attrs = {}
        for a in ATTR_RE.finditer(body):
            k = a.group(1).lower()
            if k not in attrs:                      # attributo duplicato: vale il primo
                attrs[k] = unescape(a.group(2) if a.group(2) is not None else a.group(3))
        n = Node(tag.lower(), attrs, line)
        stack[-1].children.append(n)
        if not selfclose:
            stack.append(n)
    return root

# ---------------------------------------------------------------- stato di VirtualDJ

class State:
    def __init__(self, settings_path=None):
        self.vars = {"4decks": 0.0, "4mixer": 0.0, "waveformpos": 0.0, "cfassign": 0.0,
                     "colorscheme": 0.0, "4waveforms": 0.0, "spinner": 0.0}
        self.panels = {}            # nome pannello -> True/False da skinPanels
        self.settings = {}
        if settings_path and Path(settings_path).exists():
            s = Path(settings_path).read_text(encoding="utf-8", errors="replace")
            m = re.search(r"<VDJScriptGlobalVariables>(.*?)</VDJScriptGlobalVariables>", s, re.S)
            if m:
                for item in m.group(1).split(","):
                    parts = item.strip().split("=")
                    if len(parts) == 3 and parts[0].startswith("$") and parts[1] == "0":
                        try:
                            self.vars[parts[0][1:].lower()] = float(parts[2])
                        except ValueError:
                            pass
            m = re.search(r"<skinPanels>(.*?)</skinPanels>", s, re.S)
            if m:
                for item in m.group(1).split(","):
                    item = item.strip()
                    if item:
                        self.panels[item.lstrip("!").lower()] = not item.startswith("!")
            for k, v in re.findall(r"<(\w+)(?:\s[^>]*)?>([^<]*)</\1>", s):
                self.settings.setdefault(k.lower(), v.strip())
        self.panel_default = {}     # nome -> visible="yes/no" dalla skin

    def panel_visible(self, name):
        n = name.lower()
        if n in self.panels:
            return self.panels[n]
        return self.panel_default.get(n)

# ---------------------------------------------------------------- condizioni (VDJScript minimo)

def split_top(expr, sep):
    """Divide expr su sep al livello 0 (fuori da apici e parentesi)."""
    out, depth, quote, i, start = [], 0, None, 0, 0
    while i < len(expr):
        c = expr[i]
        if quote:
            if c == quote:
                quote = None
        elif c in "'`\"":
            quote = c
        elif c == "(":
            depth += 1
        elif c == ")":
            depth -= 1
        elif depth == 0 and expr.startswith(sep, i):
            out.append(expr[start:i]); i += len(sep); start = i; continue
        i += 1
    out.append(expr[start:])
    return out

def tri_and(a, b):
    if a is False or b is False: return False
    if a is None or b is None: return None
    return True

def tri_or(a, b):
    if a is True or b is True: return True
    if a is None or b is None: return None
    return False

def tri_not(a):
    return None if a is None else (not a)

class Cond:
    def __init__(self, state, deck):
        self.st, self.deck = state, deck
        self.unknown = set()

    def ev(self, expr):
        expr = expr.strip()
        if not expr:
            return True
        parts = split_top(expr, "?")
        if len(parts) > 1:
            c = self.ev(parts[0])
            rest = "?".join(parts[1:])
            branches = split_top(rest, ":")
            a = branches[0]; b = ":".join(branches[1:]) if len(branches) > 1 else "false"
            if c is True: return self.ev(a)
            if c is False: return self.ev(b)
            va, vb = self.ev(a), self.ev(b)
            return va if va == vb else None
        ors = split_top(expr, "||")
        if len(ors) > 1:
            r = False
            for o in ors: r = tri_or(r, self.ev(o))
            return r
        ands = split_top(expr, "&&")
        if len(ands) > 1:
            r = True
            for a in ands: r = tri_and(r, self.ev(a))
            return r
        if expr.startswith("(") and expr.endswith(")"):
            return self.ev(expr[1:-1])
        if expr.lower().startswith("not "):
            return tri_not(self.ev(expr[4:]))
        return self.pred(expr)

    def pred(self, expr):
        e = expr.strip()
        low = e.lower()
        words = re.findall(r"'[^']*'|`[^`]*`|\S+", e)
        w0 = words[0].lower() if words else ""
        args = [a.strip("'`").lower() for a in words[1:]]
        if low in ("true", "yes", "on", "1"): return True
        if low in ("false", "no", "off", "0"): return False
        if re.fullmatch(r"-?\d+(\.\d+)?", low): return float(low) != 0
        if w0 in ("var_equal", "var_not_equal", "var", "var_greater", "var_smaller"):
            name = args[0].lstrip("@").lstrip("$") if args else ""
            if name not in self.st.vars:
                self.unknown.add(e); return None
            v = self.st.vars[name]
            if w0 == "var": return v != 0
            try:
                ref = float(args[1]) if len(args) > 1 else 0.0
            except ValueError:
                self.unknown.add(e); return None
            return {"var_equal": v == ref, "var_not_equal": v != ref,
                    "var_greater": v > ref, "var_smaller": v < ref}[w0]
        if w0 == "skin_panel" and args:
            v = self.st.panel_visible(args[0])
            if v is None: self.unknown.add(e)
            return v
        if w0 == "is_mac": return True
        if w0 == "is_pc": return False
        if w0 in ("has_notch", "shift", "browser_zoom", "has_video_mix", "get_hastimecode",
                  "get_haslinein", "play", "is_recording", "is_broadcasting", "sampler_rec"):
            return False
        if w0 in ("loaded", "active"): return True
        if w0 == "deck" and len(args) >= 2 and args[1] in ("leftdeck", "rightdeck"):
            return (args[0] == "1" and args[1] == "leftdeck") or (args[0] == "2" and args[1] == "rightdeck")
        if w0 == "deck" and len(args) >= 1 and args[0] in ("left", "right", "1", "2", "3", "4"):
            self.unknown.add(e); return None
        if w0 == "leftdeck": return self.deck == "1"
        if w0 == "rightdeck": return self.deck == "2"
        if w0 == "setting" and len(args) >= 2:
            cur = self.st.settings.get(args[0].lower())
            if cur is not None and cur.lower() == args[1]:
                return True
            self.unknown.add(e); return None
        self.unknown.add(e)
        return None

# ---------------------------------------------------------------- espressioni numeriche

NUM_RE = re.compile(r"^[\d\s+\-*/().]+$")

def num(expr):
    """Valuta "a+b-c" (solo numeri e + - * /). None se non valutabile."""
    if expr is None:
        return None
    e = expr.strip().rstrip("%")
    if not e or not NUM_RE.match(e):
        return None
    try:
        return float(eval(e, {"__builtins__": {}}, {}))   # solo cifre e operatori: verificato dalla regex
    except Exception:
        return None

def coord(expr, parent):
    """Coordinata: relativa al genitore se inizia con + o -, altrimenti assoluta."""
    if expr is None:
        return None
    e = expr.strip()
    v = num(e)
    if v is None:
        return None
    return parent + v if e[:1] in "+-" else v

# ---------------------------------------------------------------- espansione delle classi

PH_RE = re.compile(r"\[([A-Za-z_][\w]*)\]")

def collect_defines(node, out):
    for c in node.children:
        if c.tag == "define" and "class" in c.attrs:
            out.setdefault(c.attrs["class"].lower(), c)
        collect_defines(c, out)

def substitute(node, values):
    def sub(s):
        return PH_RE.sub(lambda m: values.get(m.group(1).lower(), m.group(0)), s)
    for k, v in list(node.attrs.items()):
        if "[" in v:
            node.attrs[k] = sub(v)
    for c in node.children:
        substitute(c, values)

def expand(node, defines, depth=0):
    """Sostituisce ogni uso di class="..." con il contenuto della define (ricorsivo)."""
    out = []
    for c in node.children:
        if c.tag == "define":
            continue
        cls = c.attrs.get("class", "").lower()
        if cls and cls in defines and depth < 40:
            d = defines[cls]
            values = {}
            for ph in d.attrs.get("placeholders", "").split(","):
                ph = ph.strip().lstrip("*")
                if not ph:
                    continue
                k, _, default = ph.partition("=")
                values[k.strip().lower()] = default.strip()
            for k, v in c.attrs.items():
                values[k] = v
            n = Node(c.tag, {k: v for k, v in d.attrs.items() if k not in ("class", "placeholders")}, c.line)
            n.attrs.update({k: v for k, v in c.attrs.items() if k != "class"})
            n.attrs["_class"] = cls
            n.children = [x.copy() for x in d.children]
            # Un figlio dell'uso con lo stesso tag di un controllo della define lo completa
            # (es. <panel class="knob"><slider action="gain"/></panel>: la define dà forma e
            # dimensioni, l'uso dà l'azione).
            used = set()
            for uc in c.children:
                uc = uc.copy()
                target = None
                if uc.tag in ("slider", "button", "textzone"):
                    for i, dc in enumerate(n.children):
                        if i not in used and dc.tag == uc.tag:
                            target = i
                            break
                if target is None:
                    n.children.append(uc)
                else:
                    used.add(target)
                    n.children[target].attrs.update(uc.attrs)
                    n.children[target].children.extend(uc.children)
            substitute(n, values)
            c = n
        c.children = expand(c, defines, depth + 1)
        out.append(c)
    return out

# ---------------------------------------------------------------- impaginazione

CONTAINERS = {"group", "panel", "deck", "splitpanel", "window", "skin", "#root"}
CLICKABLE = {"button", "slider", "textzone"}

class Walker:
    def __init__(self, state):
        self.st = state
        self.zones, self.skipped, self.unknown = [], 0, {}
        self.seen = set()

    def first_child(self, node, tag, cond):
        for c in node.children:
            if c.tag == tag:
                cv = cond.ev(c.attrs.get("condition", "")) if "condition" in c.attrs else True
                if cv is not False:
                    return c, cv
        return None, True

    def visible(self, node, cond):
        a = node.attrs
        r = True
        if "condition" in a: r = tri_and(r, cond.ev(a["condition"]))
        if "visibility" in a: r = tri_and(r, cond.ev(a["visibility"]))
        if "novisibility" in a: r = tri_and(r, tri_not(cond.ev(a["novisibility"])))
        if node.tag == "panel" and "name" in a:
            pv = self.st.panel_visible(a["name"])
            if pv is None and a.get("visible"):
                pv = a["visible"].lower() not in ("no", "false", "0")
            if pv is not None:
                r = tri_and(r, pv)
        if a.get("visible", "").lower() == "no" and node.tag != "panel":
            r = False
        return r

    def geometry(self, node, px, py, cond):
        pos, pc = self.first_child(node, "pos", cond)
        x_expr = (pos.attrs.get("x") if pos is not None else None) or node.attrs.get("x")
        y_expr = (pos.attrs.get("y") if pos is not None else None) or node.attrs.get("y")
        x = coord(x_expr, px) if x_expr is not None else px
        y = coord(y_expr, py) if y_expr is not None else py
        size, _ = self.first_child(node, "size", cond)
        w_expr = (size.attrs.get("width") if size is not None else None) or node.attrs.get("width")
        h_expr = (size.attrs.get("height") if size is not None else None) or node.attrs.get("height")
        w, h = num(w_expr), num(h_expr)
        return x, y, w, h, pc

    def walk(self, node, px, py, deck, certain):
        for c in node.children:
            if c.tag in ("define", "pos", "size", "off", "on", "over", "down", "selected",
                         "text", "icon", "fader", "fill", "mouserect", "font", "copyright",
                         "background", "customicons", "nbdecks", "line", "visual", "dropzone"):
                continue
            d = c.attrs.get("deck", deck)
            if d and not re.fullmatch(r"[1-4]|left|right|master", d):
                d = deck
            cond = Cond(self.st, d)
            vis = self.visible(c, cond)
            if vis is False:
                continue
            x, y, w, h, pc = self.geometry(c, px, py, cond)
            cert = certain and vis is not None and pc is not None
            for u in cond.unknown:
                self.unknown[u] = self.unknown.get(u, 0) + 1
            if x is None or y is None:
                self.skipped += 1
                continue
            if c.tag in CLICKABLE:
                self.add_zone(c, x, y, w, h, d, cert, cond)
            if c.tag in CONTAINERS or c.tag not in CLICKABLE:
                self.walk(c, x, y, d, cert)

    def add_zone(self, c, x, y, w, h, deck, cert, cond):
        action = c.attrs.get("action", "").strip()
        if not action or action.startswith("["):
            return
        mr, _ = self.first_child(c, "mouserect", cond)
        if mr is not None:
            mx, my = coord(mr.attrs.get("x", "+0"), x), coord(mr.attrs.get("y", "+0"), y)
            mw, mh = num(mr.attrs.get("width")), num(mr.attrs.get("height"))
            if None not in (mx, my, mw, mh):
                x, y, w, h = mx, my, mw, mh
        if w is None or h is None or w <= 0 or h <= 0:
            self.skipped += 1
            return
        kind = "button"
        if c.tag == "slider":
            o = c.attrs.get("orientation", "").lower()
            kind = {"vertical": "slider_v", "horizontal": "slider_h",
                    "round": "round", "circular": "round", "angle": "round"}.get(o)
            if kind is None:
                kind = "slider_v" if h > w * 1.5 else "slider_h" if w > h * 1.5 else "round"
        key = (action, deck, round(x), round(y), round(w), round(h))
        if key in self.seen:
            return
        self.seen.add(key)
        self.zones.append({"action": action, "deck": deck or "", "kind": kind,
                           "x": round(x), "y": round(y), "w": round(w), "h": round(h),
                           "certain": bool(cert), "line": c.line, "class": c.attrs.get("_class", "")})

# ---------------------------------------------------------------- main

def collect_panel_defaults(node, st):
    for c in node.children:
        if c.tag == "panel" and "name" in c.attrs and "visible" in c.attrs:
            st.panel_default.setdefault(c.attrs["name"].lower(), c.attrs["visible"].lower() not in ("no", "false", "0"))
        collect_panel_defaults(c, st)

def svg(zones, W, H, bg=None):
    colors = {"button": "#ff3b30", "slider_v": "#34c759", "slider_h": "#0a84ff", "round": "#ffcc00"}
    out = [f'<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" '
           f'width="{W}" height="{H}" viewBox="0 0 {W} {H}">']
    if bg:
        out.append(f'<image href="{bg}" xlink:href="{bg}" x="0" y="0" width="{W}" height="{H}" preserveAspectRatio="none"/>')
    for z in zones:
        col = colors.get(z["kind"], "#fff")
        dash = "" if z["certain"] else ' stroke-dasharray="4,3"'
        t = f'{z["deck"]}:{z["action"]}'.replace("&", "&amp;").replace("<", "&lt;").replace('"', "'")
        out.append(f'<rect x="{z["x"]}" y="{z["y"]}" width="{z["w"]}" height="{z["h"]}" fill="{col}" '
                   f'fill-opacity="0.15" stroke="{col}" stroke-width="1.5"{dash}><title>{t}</title></rect>')
    out.append("</svg>")
    return "\n".join(out)

def read_skin(path, entry=None):
    p = Path(path)
    if p.suffix.lower() == ".zip":
        with zipfile.ZipFile(p) as z:
            names = [n for n in z.namelist() if n.lower().endswith(".xml")]
            if entry:
                names = [n for n in names if Path(n).name.lower() == entry.lower()] or names
            if not names:
                sys.exit("Nessuna skin XML nello zip")
            return z.read(names[0]).decode("utf-8", errors="replace"), Path(names[0]).name
    return p.read_text(encoding="utf-8", errors="replace"), p.name

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("skin")
    ap.add_argument("settings", nargs="?")
    ap.add_argument("-o", "--out", default="zones.json")
    ap.add_argument("--entry", help="file XML dentro lo zip (es. Pro.xml)")
    ap.add_argument("--svg")
    ap.add_argument("--bg")
    a = ap.parse_args()

    text, fname = read_skin(a.skin, a.entry)
    root = parse_xml(text)
    skin = next((c for c in root.children if c.tag == "skin"), None)
    if skin is None:
        sys.exit("Nessun tag <skin> nel file")
    W, H = num(skin.attrs.get("width")) or 1920, num(skin.attrs.get("height")) or 1080
    st = State(a.settings)
    defines = {}
    collect_defines(skin, defines)
    skin.children = expand(skin, defines)
    collect_panel_defaults(skin, st)
    wk = Walker(st)
    wk.walk(skin, 0.0, 0.0, "", True)
    zones = [z for z in wk.zones if z["x"] < W and z["y"] < H and z["x"] + z["w"] > 0 and z["y"] + z["h"] > 0]
    kinds = {}
    for z in zones:
        kinds[z["kind"]] = kinds.get(z["kind"], 0) + 1
    result = {
        "skin": {"name": skin.attrs.get("name", ""), "width": W, "height": H, "file": fname},
        "zones": zones,
        "summary": {"zones": len(zones), "by_kind": kinds,
                    "uncertain": sum(1 for z in zones if not z["certain"]),
                    "skipped_unresolved_geometry": wk.skipped,
                    "unknown_conditions": dict(sorted(wk.unknown.items(), key=lambda kv: -kv[1])[:40])},
    }
    Path(a.out).write_text(json.dumps(result, ensure_ascii=False, indent=1), encoding="utf-8")
    if a.svg:
        Path(a.svg).write_text(svg(zones, int(W), int(H), a.bg), encoding="utf-8")
    s = result["summary"]
    print(f"{s['zones']} zone {s['by_kind']}, incerte {s['uncertain']}, saltate {s['skipped_unresolved_geometry']}")

if __name__ == "__main__":
    main()
