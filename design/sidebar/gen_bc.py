#!/usr/bin/env python3
"""B+C on a measured grid. All numbers are points and are checked by measure.js."""
import os, math, html as H
import gen_sidebar as g
from gen_sidebar import ico, acct, L, D

PHI = (1 + 5 ** .5) / 2
INSET, RAIL, RAIL_GAP, GUTTER, HEADER = 10, 48, 4, 8, 56
ROW, ROW_R, ROW_GAP, TILE, SLOT, SLOT_R, PANEL_R, PAD = 28, 8, 2, 56, 40, 14, 16, 8
# panel : list : thread = 1 : phi : phi^2 at the reference width of 1280
FREE = 1280 - 2 * INSET - RAIL - RAIL_GAP - GUTTER
PANEL = round(FREE / (1 + PHI + PHI ** 2))
LIST = round(PANEL * PHI)
SIDEBAR = RAIL + RAIL_GAP + PANEL + GUTTER
MIN_CARD, MIN_LIST = 720, 320

def layout(width):
    column = width - 2 * INSET - SIDEBAR >= MIN_CARD
    card = width - INSET - (INSET + SIDEBAR if column else INSET)
    return dict(column=column, card=card, list=min(LIST, max(MIN_LIST, round(card / PHI ** 2))))

def row(t, label, lead, n=0, sel=False, indent=0, quiet=False):
    bg = f'background:{t["cur"]};box-shadow:{t["sh"]};font-weight:600;' if sel else 'font-weight:500;'
    count = f'<span data-ax="R" style="font-size:12px;font-weight:500;color:{t["ink2"]}">{n}</span>' if n else ''
    return (f'<div data-m="row" style="display:flex;align-items:center;gap:{PAD}px;height:{ROW}px;flex:none;box-sizing:border-box;padding:0 {PAD}px 0 {PAD + indent}px;'
            f'border-radius:{ROW_R}px;color:{t["ink2"] if quiet else t["ink"]};{bg}">'
            f'<span data-ax="{"T" if indent else "L"}" style="width:16px;height:16px;flex:none;display:flex;align-items:center;justify-content:center">{lead}</span>'
            f'<span data-text style="flex:1;min-width:0;overflow:hidden;text-overflow:ellipsis;white-space:nowrap">{label}</span>{count}</div>')

def head(t, text, closed=False, add=True):
    return (f'<div style="display:flex;align-items:center;gap:4px;height:{ROW}px;flex:none;margin-top:{PAD - ROW_GAP}px;padding:0 {PAD}px;font-size:12px;font-weight:600;color:{t["ink2"]}">'
            f'<span data-ax="L" style="flex:1">{text}</span>{ico("plus", 12) if add else ""}<span data-ax="R" style="display:flex">{ico("chev" if closed else "down", 12)}</span></div>')

def mark(t, name):
    return (f'<span style="width:16px;height:16px;border-radius:5px;background:{t["f1"]};color:{t["ink"]};display:flex;align-items:center;'
            f'justify-content:center;font-size:10px;font-weight:700">{name[0]}</span>')

def labels(t, firms, flat):
    out = row(t, 'engagements-fde', ico('down'))
    out += ''.join(row(t, n, mark(t, n), c, indent=16 + PAD) for n, c in firms[:5])
    out += ''.join(row(t, n, ico('tag'), c) for n, c in flat[:3])
    hidden = max(0, len(firms) - 5) + max(0, len(flat) - 3)
    return out + (row(t, f'Jeszcze {hidden}', ico('chev'), quiet=True) if hidden else '')

def button(t, name, label, fill=False):
    return (f'<span role="button" aria-label="{label}" style="width:28px;height:28px;border-radius:8px;display:flex;align-items:center;justify-content:center;'
            f'background:{t["f1"] if fill else "transparent"}">{ico(name)}</span>')

def side(t, o):
    built = o.get('built')  # only what the app can already do
    cur = o.get('acc', 'praca')
    # The head shares the band of the list header, so both are centred 28 pt below the card's top.
    top = (f'<div data-m="head" style="display:flex;align-items:center;height:{HEADER}px;flex:none;color:{t["ink2"]};gap:2px">'
           f'<div data-m="lights" aria-hidden="true" style="display:flex;gap:8px;margin-left:8px">' + f'<i style="width:12px;height:12px;border-radius:50%;background:{t["f1"]}"></i>' * 3 + '</div>'
           '<span style="flex:1"></span>'
           + ('' if built else button(t, 'search', 'Polecenia ⌘K') + button(t, 'compose', 'Nowa wiadomość (C)', True))
           + button(t, 'side', 'Pasek boczny ([)') + '</div>')
    rail = f'<div style="width:{RAIL}px;flex:none;display:flex;flex-direction:column;align-items:center;gap:4px;padding-top:{PAD}px">'
    for a in o.get('accounts', ['all', 'praca', 'prywatne', 'projekt']):
        on = a == cur
        dot = f'<b aria-label="wymaga logowania" style="position:absolute;right:2px;top:2px;width:8px;height:8px;border-radius:50%;background:{t["main"]}"></b>' if a == o.get('warn') else ''
        rail += (f'<span data-m="slot" aria-label="Konto {g.NAMES[a]}" style="position:relative;width:{SLOT}px;height:{SLOT}px;flex:none;border-radius:{SLOT_R}px;display:flex;align-items:center;justify-content:center;'
                 f'background:{t["cur"] if on else "transparent"};box-shadow:{t["sh"] if on else "none"}">{acct(a, 28, SLOT_R - 6)}{dot}</span>')
    rail += (f'<span aria-label="Dodaj konto" style="width:{SLOT}px;height:{SLOT}px;flex:none;display:flex;align-items:center;justify-content:center;color:{t["ink2"]}">{ico("plus")}</span>'
             '<span style="flex:1"></span>')
    if not built:  # centred on the last footer row
        rail += f'<span data-m="gear" aria-label="Ustawienia" style="width:{SLOT}px;height:{SLOT}px;flex:none;margin-bottom:{PAD + ROW // 2 - SLOT // 2}px;display:flex;align-items:center;justify-content:center;color:{t["ink2"]}">{ico("gear")}</span>'
    rail += '</div>'

    title = (f'<div data-m="title" style="display:flex;flex-direction:column;justify-content:center;gap:2px;height:{SLOT}px;flex:none;padding:0 {PAD}px;margin-bottom:{PAD - ROW_GAP}px">'
             f'<strong data-ax="L" style="font-size:15px;font-weight:600">{o.get("title", g.NAMES[cur].capitalize())}</strong>'
             f'<span data-text style="font-size:12px;color:{t["ink2"]};white-space:nowrap;overflow:hidden;text-overflow:ellipsis">{o.get("sub", "k.kowalska@firma.example")}</span></div>')
    body = ''
    if built:
        for name, icon, n in [('Odebrane', 'rest', 3), ('Szkice', 'draft', 0), ('Wysłane', 'send', 0)]:
            body += row(t, name, ico(icon), n, sel=name == 'Odebrane')
    else:
        cells = ''
        for name, icon, n in g.SPLITS[:3]:
            on = name == 'Klienci' and not o.get('nav')
            cells += (f'<div data-m="tile" style="flex:1;min-width:0;height:{TILE}px;display:flex;flex-direction:column;justify-content:space-between;box-sizing:border-box;border-radius:{PANEL_R - PAD}px;padding:{PAD}px;'
                      f'background:{t["cur"] if on else t["f0"]};box-shadow:{t["sh"] if on else "none"}">'
                      f'<div style="display:flex;justify-content:space-between;align-items:center;height:18px"><span data-ax="{"L" if name == "Klienci" else ""}" style="display:flex">{ico(icon)}</span>'
                      f'<b data-ax="{"R" if name == "Reszta" else ""}" style="font-size:15px;font-weight:600">{n or ""}</b></div>'
                      f'<span data-text style="font-size:12px;line-height:16px;font-weight:{600 if on else 500};white-space:nowrap;overflow:hidden">{name}</span></div>')
        body += f'<div style="display:flex;gap:4px;flex:none;margin-bottom:{PAD - ROW_GAP}px">{cells}</div>'
        body += ''.join(row(t, name, ico(icon), n, quiet=True) for name, icon, n in g.SPLITS[3:])
    body += head(t, 'Etykiety') + labels(t, o.get('firms', g.FIRMS), o.get('labels', g.LABELS))
    body += head(t, 'Foldery') + ''.join(row(t, n, ico('folder'), c) for n, c in o.get('folders', g.FOLDERS))
    if not built:
        body += head(t, 'Pozostałe', closed=True, add=False)

    foot = ''
    if o.get('status'):
        text, action = o['status']
        foot += (f'<div style="display:flex;align-items:center;gap:{PAD}px;flex:none;border-radius:{PANEL_R - PAD}px;background:{t["panel"]};padding:{PAD}px;font-size:12px;line-height:16px;margin-bottom:{PAD}px">'
                 f'<span style="flex:1;min-width:0">{text}</span><span style="flex:none;height:28px;display:flex;align-items:center;padding:0 12px;border-radius:8px;background:{t["f1"]};font-weight:600">{action}</span></div>')
    if not built:
        foot += (f'<div style="display:flex;flex-direction:column;gap:{ROW_GAP}px;flex:none;padding-top:{PAD}px;border-top:1px solid {t["line"]}">'
                 + row(t, 'Reguły', ico('rules'), sel=o.get('nav') == 'rules') + row(t, 'Do przejrzenia', ico('review'), 2, sel=o.get('nav') == 'review') + '</div>')
    fade = '-webkit-mask-image:linear-gradient(#000 calc(100% - 24px),transparent);' if o.get('overflow') else ''
    panel = (f'<div data-m="panel" style="width:{PANEL}px;flex:none;display:flex;flex-direction:column;box-sizing:border-box;padding:{PAD}px;border-radius:{PANEL_R}px;background:{t["f0"]}">'
             + title + f'<div data-m="scroll" data-fade="{1 if fade else 0}" style="flex:1;min-height:0;overflow:hidden;display:flex;flex-direction:column;gap:{ROW_GAP}px;{fade}">{body}</div>' + foot + '</div>')
    return (f'<aside data-m="aside" style="width:{SIDEBAR}px;flex:none;box-sizing:border-box;display:flex;flex-direction:column;padding-right:{GUTTER}px;min-height:0;height:100%">'
            + top + f'<div style="flex:1;min-height:0;display:flex;gap:{RAIL_GAP}px">{rail}{panel}</div></aside>')

def window(dark, o):
    t = D if dark else L
    w, h = o.get('size', (1280, 800))
    fam = g.FAM[o.get('acc', 'praca')]
    grad = f'linear-gradient(145deg,{fam[2 if dark else 0]},{fam[3 if dark else 1]})'
    lay = layout(w)
    card = f'<main data-m="card" style="flex:1;min-width:0;display:flex;background:{t["page"]};border-radius:10px;overflow:hidden;box-shadow:0 0 0 1px {t["line"]}">'
    # the thread stops growing at a readable measure
    reading = g.pane(t, o).replace('padding:32px 40px;', 'padding:32px 40px;width:100%;max-width:720px;box-sizing:border-box;margin:0 auto;')
    content = card + g.listing(t, o, f'{lay["list"]}px').replace('<section style="', '<section data-m="list" style="flex:none;') + reading + '</main>'
    over = ''
    if o.get('drawer') and not lay['column']:
        inner = content
        over = (f'<div style="position:absolute;inset:0;background:{t["scrim"]}"></div>'
                f'<div style="position:absolute;left:0;top:0;bottom:0;padding:{INSET}px 0 {INSET}px {INSET}px;background:{grad};box-shadow:0 0 40px rgba(0,0,0,.3);border-radius:0 {PANEL_R}px {PANEL_R}px 0">{side(t, o)}</div>')
    else:
        inner = (side(t, o) if lay['column'] else '') + content
    return (f'<div style="position:relative;width:{w}px;height:{h}px;box-sizing:border-box;overflow:hidden;display:flex;padding:{INSET}px;background:{grad};'
            f'color:{t["ink"]};font-family:-apple-system,BlinkMacSystemFont,Inter,sans-serif;font-size:13px;line-height:1.2">{inner}{over}</div>')

STATES = [('', 'B+C', {}),
          ('First', 'B+C: pierwszy build, tylko to, co działa', dict(built=True)),
          ('All', 'B+C: Wszystkie, foldery scalone po nazwie', dict(acc='all', title='Wszystkie', sub='3 konta razem')),
          ('Worst', 'B+C: 5 kont i długie nazwy', dict(g.WORST, overflow=True)),
          ('Login', 'B+C: jedno konto wymaga logowania', dict(warn='prywatne', status=('Konto prywatne wylogowane', 'Zaloguj'), overflow=True)),
          ('Small', 'B+C: 760×520, szuflada', dict(drawer=True, size=(760, 520), overflow=True)),
          ('W900', 'B+C: okno 900, pasek schowany', dict(size=(900, 800))),
          ('W1040', 'B+C: okno 1040, pierwszy rozmiar z paskiem', dict(size=(1040, 800))),
          ('W1600', 'B+C: okno 1600, rośnie tylko wątek', dict(size=(1600, 800)))]

if __name__ == '__main__':
    os.makedirs('out', exist_ok=True)
    for name, title, o in STATES:
        for dark in (False, True):
            if name.startswith('W1') or name == 'W900':
                if dark: continue
            fn = f'SBC{name}{"Dark" if dark else ""}'
            body, (w, h) = window(dark, o), o.get('size', (1280, 800))
            open(f'out/{fn}.html', 'w').write(g.PAGE.format(t=H.escape(title), b=body))
            open(f'out/{fn}.dc.html', 'w').write(g.DC.format(t=H.escape(title), b=body, w=w, h=h))
    print('panel', PANEL, 'list', LIST, 'thread', 1280 - 2 * INSET - SIDEBAR - LIST, 'sidebar', SIDEBAR,
          'column from', 2 * INSET + SIDEBAR + MIN_CARD)
