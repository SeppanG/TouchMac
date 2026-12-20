# Genera le icone di TouchMac (serve: pip install cairosvg pillow).
# Uso: python3 scripts/make_icons.py Resources
import cairosvg, os, sys
out = sys.argv[1]
def hand_shapes():
    # dita verso l'alto, punta in (0,0)
    return [
      '<rect x="-34" y="0" width="68" height="240" rx="34"/>',
      '<rect x="34" y="150" width="62" height="120" rx="31"/>',
      '<rect x="92" y="168" width="58" height="110" rx="29"/>',
      '<rect x="146" y="192" width="52" height="96" rx="26"/>',
      '<rect x="-40" y="190" width="238" height="210" rx="80"/>',
      '<rect x="-130" y="222" width="170" height="64" rx="32" transform="rotate(-38 -30 254)"/>',
    ]
def hand(stroke_col, fill_col, sw):
    s = hand_shapes()
    return (f'<g fill="none" stroke="{stroke_col}" stroke-width="{sw}" stroke-linejoin="round">' + ''.join(s) + '</g>'
            f'<g fill="{fill_col}">' + ''.join(s) + '</g>')

tx, ty = 468, 420
app = f'''<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">
<defs>
 <linearGradient id="bg" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#4F8DFB"/><stop offset="1" stop-color="#5B4BE0"/></linearGradient>
 <linearGradient id="scr" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#C9F6FF"/><stop offset="1" stop-color="#4CC3F5"/></linearGradient>
 <linearGradient id="skin" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#FFE7CF"/><stop offset="1" stop-color="#F6C89A"/></linearGradient>
 <clipPath id="sq"><rect x="100" y="100" width="824" height="824" rx="185"/></clipPath>
 <filter id="sh" x="-20%" y="-20%" width="140%" height="140%"><feDropShadow dx="0" dy="10" stdDeviation="14" flood-color="#000" flood-opacity="0.28"/></filter>
</defs>
<g filter="url(#sh)"><rect x="100" y="100" width="824" height="824" rx="185" fill="url(#bg)"/></g>
<g clip-path="url(#sq)">
 <rect x="472" y="640" width="80" height="80" fill="#1E2433"/>
 <rect x="372" y="708" width="280" height="34" rx="17" fill="#1E2433"/>
 <g filter="url(#sh)"><rect x="190" y="220" width="644" height="436" rx="40" fill="#1E2433"/></g>
 <rect x="220" y="250" width="584" height="376" rx="18" fill="url(#scr)"/>
 <rect x="250" y="285" width="190" height="22" rx="11" fill="#fff" opacity=".55"/>
 <rect x="250" y="325" width="130" height="22" rx="11" fill="#fff" opacity=".4"/>
 <circle cx="{tx}" cy="{ty}" r="46" fill="#fff" opacity=".55"/>
 <circle cx="{tx}" cy="{ty}" r="82" fill="none" stroke="#fff" stroke-width="10" opacity=".55"/>
 <circle cx="{tx}" cy="{ty}" r="122" fill="none" stroke="#fff" stroke-width="7" opacity=".3"/>
 <g transform="translate({tx} {ty}) rotate(-24)">
  <g filter="url(#sh)">{hand("#6B3A1E", "url(#skin)", 16)}</g>
  <rect x="-48" y="395" width="270" height="70" rx="16" fill="#FF8A3D" stroke="#6B3A1E" stroke-width="8"/>
  <rect x="-48" y="458" width="270" height="300" fill="#2F3B57"/>
  <path d="M -8 22 Q 0 8 8 22" fill="none" stroke="#fff" stroke-width="8" stroke-linecap="round" opacity=".7"/>
 </g>
</g>
</svg>'''

# icona barra dei menu: template nero con trasparenza
def menubar(size):
    k = size / 36
    s = hand_shapes()
    return f'''<svg xmlns="http://www.w3.org/2000/svg" width="{size}" height="{size}" viewBox="0 0 36 36">
<defs><mask id="m"><rect width="36" height="36" fill="#fff"/>
 <g transform="translate(15 12.5) rotate(-20) scale(0.044)" fill="#000" stroke="#000" stroke-width="80" stroke-linejoin="round">{''.join(s)}</g></mask></defs>
<g mask="url(#m)">
 <rect x="2.5" y="4" width="31" height="21" rx="3" fill="none" stroke="#000" stroke-width="2.6"/>
 <rect x="16" y="25" width="4" height="4" fill="#000"/>
 <rect x="11" y="28.5" width="14" height="2.6" rx="1.3" fill="#000"/>
 <circle cx="15" cy="12.5" r="5" fill="none" stroke="#000" stroke-width="1.6"/>
</g>
<g transform="translate(15 12.5) rotate(-20) scale(0.044)" fill="#000">{''.join(s)}</g>
</svg>'''

os.makedirs(f"{out}/TouchMac.iconset", exist_ok=True)
open(f"{out}/AppIcon.svg","w").write(app)
for sz, name in [(16,"16x16"),(32,"16x16@2x"),(32,"32x32"),(64,"32x32@2x"),(128,"128x128"),(256,"128x128@2x"),(256,"256x256"),(512,"256x256@2x"),(512,"512x512"),(1024,"512x512@2x")]:
    cairosvg.svg2png(bytestring=app.encode(), write_to=f"{out}/TouchMac.iconset/icon_{name}.png", output_width=sz, output_height=sz)
cairosvg.svg2png(bytestring=menubar(36).encode(), write_to=f"{out}/MenuBarIcon@2x.png", output_width=36, output_height=36)
from PIL import Image
Image.open(f"{out}/MenuBarIcon@2x.png").convert("RGBA").resize((18, 18), Image.LANCZOS).save(f"{out}/MenuBarIcon.png")
open(f"{out}/MenuBarIcon.svg","w").write(menubar(36))
