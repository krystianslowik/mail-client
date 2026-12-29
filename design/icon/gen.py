# Three directions for the app icon, on the macOS grid: 1024 canvas, 824 squircle.
import math, pathlib

def squircle(cx, cy, r, n=5):
    pts = []
    for i in range(360):
        t = math.radians(i)
        c, s = math.cos(t), math.sin(t)
        pts.append(f"{cx + r * math.copysign(abs(c) ** (2 / n), c):.1f},{cy + r * math.copysign(abs(s) ** (2 / n), s):.1f}")
    return "M" + " L".join(pts) + " Z"

BASE = squircle(512, 512, 412)

def tile(fill_top, fill_bottom, inner):
    return f'''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024">
<defs><linearGradient id="g" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="{fill_top}"/><stop offset="1" stop-color="{fill_bottom}"/></linearGradient>
<filter id="s" x="-20%" y="-20%" width="140%" height="150%"><feDropShadow dx="0" dy="12" stdDeviation="16" flood-opacity=".22"/></filter></defs>
<path d="{BASE}" fill="url(#g)" filter="url(#s)"/>{inner}</svg>'''

icons = {
    # One stroke: the flap of an envelope.
    "a-flap": tile("#3a3835", "#1f1e1c",
        '<path d="M262 392 L512 590 L762 392" fill="none" stroke="#f4f1ea" stroke-width="68" stroke-linecap="round" stroke-linejoin="round"/>'),
    # The split inbox: three rows, the first one is what matters.
    "b-split": tile("#faf8f3", "#e9e4da",
        '<rect x="262" y="318" width="500" height="132" rx="46" fill="#24221f"/>'
        '<rect x="262" y="486" width="500" height="92" rx="34" fill="#b9b3a7"/>'
        '<rect x="262" y="614" width="500" height="92" rx="34" fill="#d3cec3"/>'),
    # A sheet folded into an envelope, amber seal.
    "c-fold": tile("#3a3835", "#1f1e1c",
        '<rect x="232" y="318" width="560" height="388" rx="62" fill="#f4f1ea"/>'
        '<path d="M250 350 L512 548 L774 350" fill="none" stroke="#c9c2b4" stroke-width="26" stroke-linecap="round" stroke-linejoin="round"/>'
        '<circle cx="512" cy="548" r="58" fill="#b06a12"/>'),
}
here = pathlib.Path(__file__).parent
for name, svg in icons.items():
    (here / f"{name}.svg").write_text(svg)
