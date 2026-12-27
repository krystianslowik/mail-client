#!/usr/bin/env python3
"""Static boards for the sidebar study. Writes out/<name>.html (page) and out/<name>.dc.html (canvas board)."""
import os, html as H

L = dict(ink='rgba(14,15,16,.90)', ink2='rgba(14,15,16,.66)', line='rgba(14,15,16,.10)', f0='rgba(14,15,16,.05)',
         f1='rgba(14,15,16,.09)', page='#ffffff', panel='#FAF9F5', main='#202321', onmain='#FAF9F5',
         cur='rgba(255,255,255,.88)', sh='0 1px 3px rgba(0,0,0,.10)', scrim='rgba(0,0,0,.18)')
D = dict(ink='rgba(255,255,255,.88)', ink2='rgba(255,255,255,.70)', line='rgba(255,255,255,.11)', f0='rgba(250,251,255,.07)',
         f1='rgba(250,251,255,.13)', page='#1A1C1E', panel='#262927', main='#FAF9F5', onmain='#202321',
         cur='rgba(250,251,255,.18)', sh='0 0 0 .5px rgba(255,255,255,.10)', scrim='rgba(0,0,0,.45)')
# Window tint per account: light from/to, dark from/to. No blue.
FAM = dict(all=('#F4F1EA', '#E4DDD2', '#3A3631', '#211F1C'), praca=('#F7EED2', '#EBD592', '#3D3420', '#1E1A10'),
           prywatne=('#F7EEF3', '#DDB4D2', '#4A2A3A', '#1F1520'), projekt=('#E6EDE3', '#C4D3C0', '#2F3B33', '#171E1A'),
           klient=('#F8ECE6', '#E6BFAE', '#4A2E26', '#221613'), fundacja=('#EFEFE2', '#D3D4B0', '#35361F', '#1B1C10'))
TINT = dict(all='#606163', praca='#75602B', prywatne='#8E4A76', projekt='#466B50', klient='#96533C', fundacja='#66672F')
NAMES = dict(all='Wszystkie', praca='praca', prywatne='prywatne', projekt='projekt', klient='klient', fundacja='fundacja')

ICON = dict(
    clients='<circle cx="8" cy="5.5" r="2.7"/><path d="M2.8 13.5c.6-2.6 2.6-3.9 5.2-3.9s4.6 1.3 5.2 3.9"/>',
    internal='<path d="M3 13.5V3.2h6.5v10.3M9.5 7h3.5v6.5M2 13.5h12M5.2 5.8h2M5.2 8.4h2"/>',
    rest='<path d="M2.5 9.5 4.3 3h7.4l1.8 6.5v3.8h-11zM2.5 9.5h3.3l.9 1.6h2.6l.9-1.6h3.3"/>',
    bell='<path d="M4.2 11V7.2a3.8 3.8 0 0 1 7.6 0V11l1 1.2H3.2zM6.7 14h2.6"/>',
    news='<path d="M2.5 3.5h8.5v9.5H4a1.5 1.5 0 0 1-1.5-1.5zM11 6h2.5v5.5A1.5 1.5 0 0 1 12 13M4.7 6h4M4.7 8.4h4M4.7 10.8h2.5"/>',
    junk='<circle cx="8" cy="8" r="5.6"/><path d="M4.1 4.1l7.8 7.8"/>',
    folder='<path d="M2.2 4.2h4l1.4 1.6h6.2v6.8H2.2z"/>',
    clock='<circle cx="8" cy="8" r="5.6"/><path d="M8 4.8V8l2.3 1.4"/>',
    send='<path d="M2.5 7.4 13.5 2.6 9.8 13.4 7.6 9zM7.6 9l5.9-6.4"/>',
    draft='<path d="M3 13l.7-3L11 2.7l2.3 2.3L6 12.3zM9.7 4l2.3 2.3"/>',
    later='<path d="M2.5 4h11v8.5h-11zM2.5 4.5 8 9l5.5-4.5"/>',
    compose='<path d="M9 3H3v10h10V7M6.5 9.5l.4-2L12.3 2l1.7 1.7-5.4 5.4z"/>',
    search='<circle cx="7" cy="7" r="4.3"/><path d="M10.2 10.2 13.5 13.5"/>',
    rules='<path d="M3 4h7M13 4h0M3 8h2M8 8h5M3 12h7M13 12h0"/><circle cx="11.5" cy="4" r="1.5"/><circle cx="6.5" cy="8" r="1.5"/><circle cx="11.5" cy="12" r="1.5"/>',
    review='<path d="M2.8 2.8h10.4v10.4H2.8zM5.4 8.2l1.9 1.9 3.4-4"/>',
    gear='<circle cx="8" cy="8" r="2.2"/><path d="M8 1.8v2M8 12.2v2M1.8 8h2M12.2 8h2M3.6 3.6 5 5M11 11l1.4 1.4M3.6 12.4 5 11M11 5l1.4-1.4"/>',
    side='<path d="M2.5 3h11v10h-11zM6 3v10"/>', chev='<path d="M6 4l4 4-4 4"/>', down='<path d="M4 6l4 4 4-4"/>',
    plus='<path d="M8 3v10M3 8h10"/>', archive='<path d="M2.5 3.5h11V6h-11zM3.5 6v7h9V6M6.3 8.5h3.4"/>',
    all='<path d="M8 2.5 14 5.5 8 8.5 2 5.5zM2.5 8.5 8 11.3l5.5-2.8M2.5 11.2 8 14l5.5-2.8"/>',
    praca='<path d="M2.5 5.5h11v7.5h-11zM5.8 5.5V3.2h4.4v2.3M2.5 9h11"/>',
    prywatne='<path d="M2.5 7.5 8 3l5.5 4.5M4 6.8V13h8V6.8"/>',
    projekt='<path d="M8 2.2 13.5 5v6L8 13.8 2.5 11V5zM2.5 5 8 7.8 13.5 5M8 7.8v6"/>',
    klient='<circle cx="8" cy="8" r="5.6"/><circle cx="8" cy="8" r="2"/>',
    fundacja='<path d="M8 13.3 3 8.4a3 3 0 0 1 5-3.2 3 3 0 0 1 5 3.2z"/>',
    tag='<path d="M2.5 2.5h5l6 6-5 5-6-6zM5.2 5.2h.1"/>')

def ico(name, size=16, color='currentColor'):
    return (f'<svg aria-hidden="true" width="{size}" height="{size}" viewBox="0 0 16 16" fill="none" stroke="{color}" '
            f'stroke-width="1.35" stroke-linecap="round" stroke-linejoin="round" style="flex:none">{ICON[name]}</svg>')

SPLITS = [('Klienci', 'clients', 4), ('Internal', 'internal', 6), ('Reszta', 'rest', 3),
          ('Powiadomienia', 'bell', 12), ('Newslettery', 'news', 8), ('Śmieci', 'junk', 0)]
FOLDERS = [('Umowy', 0), ('Faktury', 2), ('Rekrutacja', 0)]
FIRMS = [('Norwid', 3), ('Borealis', 1), ('Lumen', 0), ('Kwadrat', 0)]
LABELS = [('prawne', 1), ('VIP', 0)]
QUIET = [('Odłożone', 'clock', 2), ('Zaplanowane', 'later', 1), ('Szkice', 'draft', 1), ('Wysłane', 'send', 0)]

def row(t, label, icon=None, n=0, sel=False, indent=0, lead='', h=32, weight=500, color=None, extra='', tail=''):
    bg = f'background:{t["cur"]};box-shadow:{t["sh"]};font-weight:600;' if sel else f'font-weight:{weight};'
    count = f'<span style="font-size:12px;color:{t["ink2"]};font-weight:500">{n}</span>' if n else ''
    lead = lead or (ico(icon) if icon else '')
    return (f'<div style="display:flex;align-items:center;gap:10px;height:{h}px;flex:none;box-sizing:border-box;'
            f'padding:0 10px 0 {10 + indent}px;border-radius:10px;color:{color or t["ink"]};{bg}{extra}">{lead}'
            f'<span style="flex:1;min-width:0;overflow:hidden;text-overflow:ellipsis;white-space:nowrap">{label}</span>{tail}{count}</div>')

def head(t, text, action='', open_=True):
    return (f'<div style="display:flex;align-items:center;gap:4px;height:24px;flex:none;padding:0 6px 0 10px;margin-top:8px;'
            f'font-size:12px;font-weight:600;color:{t["ink2"]}"><span style="flex:1">{text}</span>{action}'
            f'{ico("down" if open_ else "chev", 12)}</div>')

def acct(a, size, r):
    return (f'<span aria-hidden="true" style="width:{size}px;height:{size}px;border-radius:{r}px;flex:none;display:flex;'
            f'align-items:center;justify-content:center;background:{TINT[a]};color:#fff">{ico(a, int(size * .68))}</span>')

def mono(text, color, size=18, r=6, fg='#fff'):
    return (f'<span aria-hidden="true" style="width:{size}px;height:{size}px;border-radius:{r}px;flex:none;display:flex;'
            f'align-items:center;justify-content:center;background:{color};color:{fg};font-size:{max(10, size // 2)}px;font-weight:700">{text}</span>')

def firm(t, name, n, indent=0, sel=False):
    return row(t, name, n=n, sel=sel, indent=indent,
               lead=mono(name[0], t['f1'], 16, 5, t['ink']))

def tag(t, name, n, indent=0, h=30):
    return row(t, name, 'tag', n, indent=indent, h=h)

def labels(t, firms, flat, h=30, open_=True):
    # engagements-fde is one nested label group, not a separate kind of thing
    out = row(t, 'engagements-fde', h=h, lead=ico('down' if open_ else 'chev', 16),
              n=0 if open_ else sum(n for _, n in firms))
    if open_:
        out += ''.join(firm(t, name, n, 16).replace('height:32px', f'height:{h}px') for name, n in firms)
    return out + ''.join(tag(t, name, n, h=h) for name, n in flat)

def automation(t, h=30):
    return row(t, 'Reguły', 'rules', h=h) + row(t, 'Do przejrzenia', 'review', 2, h=h)

def lights(t):
    return ('<div aria-hidden="true" style="display:flex;gap:8px;padding:0 4px">'
            + f'<i style="width:12px;height:12px;border-radius:50%;background:{t["f1"]}"></i>' * 3 + '</div>')

def top(t, actions=False):
    extra = ''
    if actions:
        extra = (icon_btn(t, 'search', label='Polecenia ⌘K')
                 + f'<span role="button" aria-label="Nowa wiadomość (C)" style="width:28px;height:28px;border-radius:9px;display:flex;align-items:center;justify-content:center;background:{t["f1"]}">{ico("compose")}</span>')
    return (f'<div style="display:flex;align-items:center;justify-content:space-between;height:30px;flex:none;color:{t["ink2"]}">'
            f'{lights(t)}<span style="display:flex;align-items:center;gap:2px">{extra}<span style="width:28px;height:28px;display:flex;align-items:center;justify-content:center">{ico("side")}</span></span></div>')

def icon_btn(t, name, badge=0, label=''):
    dot = (f'<b style="position:absolute;right:-1px;top:-1px;min-width:14px;height:14px;padding:0 3px;box-sizing:border-box;border-radius:7px;'
           f'background:{t["main"]};color:{t["onmain"]};font-size:9px;line-height:14px;text-align:center">{badge}</b>') if badge else ''
    return (f'<span role="button" aria-label="{label}" style="position:relative;width:32px;height:32px;border-radius:10px;display:flex;'
            f'align-items:center;justify-content:center;color:{t["ink2"]}">{ico(name)}{dot}</span>')

def switcher(t, accounts, current, warn=None):
    tiles = ''
    for a in accounts:
        on = a == current
        inner = acct(a, 22, 7)
        dot = (f'<b aria-label="wymaga logowania" style="position:absolute;right:2px;top:2px;width:8px;height:8px;border-radius:50%;'
               f'background:{t["main"]}"></b>') if a == warn else ''
        tiles += (f'<span aria-label="Konto {NAMES[a]}" style="position:relative;flex:1;min-width:0;height:34px;border-radius:11px;display:flex;'
                  f'align-items:center;justify-content:center;background:{t["cur"] if on else t["f0"]};'
                  f'box-shadow:{t["sh"] if on else "none"}">{inner}{dot}</span>')
    return f'<div style="display:flex;gap:4px;flex:none">{tiles}</div>'

def account_title(t, name, sub):
    return (f'<div style="display:flex;flex-direction:column;gap:2px;flex:none;padding:8px 10px 2px">'
            f'<strong style="font-size:15px;font-weight:600">{name}</strong>'
            f'<span style="font-size:12px;color:{t["ink2"]};white-space:nowrap;overflow:hidden;text-overflow:ellipsis">{sub}</span></div>')

# --- A: account spaces ---------------------------------------------------------
def side_a(t, o):
    cur = o.get('acc', 'praca')
    accounts = o.get('accounts', ['all', 'praca', 'prywatne', 'projekt'])
    closed = o.get('closed', {'Pozostałe'})
    body = ''
    for name, icon, n in SPLITS:
        body += row(t, name, icon, n, h=28, sel=(name == 'Klienci' and not o.get('nosel')),
                    color=t['ink2'] if name in ('Powiadomienia', 'Newslettery', 'Śmieci') else None)
    body += head(t, 'Foldery', ico('plus', 12), 'Foldery' not in closed)
    if 'Foldery' not in closed:
        for name, n in o.get('folders', FOLDERS):
            drop = name == o.get('drop')
            body += row(t, name, 'folder', n, h=28,
                        extra=f'box-shadow:inset 0 0 0 2px {t["main"]};background:{t["f1"]};' if drop else '')
    body += head(t, 'Etykiety', ico('plus', 12), 'Etykiety' not in closed)
    if 'Etykiety' not in closed:
        body += labels(t, o.get('firms', FIRMS), o.get('labels', LABELS), h=28)
    body += head(t, 'Pozostałe', '', 'Pozostałe' not in closed)
    if 'Pozostałe' not in closed:
        for name, icon, n in QUIET:
            body += row(t, name, icon, n, h=28, color=t['ink2'])
    foot = (f'<div style="display:flex;flex-direction:column;gap:1px;flex:none;padding:6px 0 0;border-top:1px solid {t["line"]}">'
            + automation(t, 28) + '</div>')
    status = o.get('status')
    if status:
        foot = (f'<div style="display:flex;align-items:center;gap:8px;flex:none;border-radius:12px;background:{t["f0"]};padding:8px 8px 8px 12px;font-size:12px;line-height:1.35">'
                f'<span style="flex:1;min-width:0">{status[0]}</span>'
                + (f'<span style="flex:none;height:28px;display:flex;align-items:center;padding:0 12px;border-radius:8px;background:{t["panel"]};box-shadow:{t["sh"]};font-weight:600">{status[1]}</span>' if status[1] else '')
                + '</div>') + foot
    sub = o.get('sub', 'k.kowalska@firma.example' if cur == 'praca' else 'wszystkie konta razem')
    return (f'<aside style="width:240px;flex:none;box-sizing:border-box;display:flex;flex-direction:column;gap:6px;padding:4px 10px 0 2px;min-height:0;height:100%">'
            + top(t, True) + switcher(t, accounts, cur, o.get('warn')) + account_title(t, o.get('title', NAMES[cur].capitalize()), sub)
            + f'<div style="flex:1;min-height:0;overflow:hidden;display:flex;flex-direction:column;gap:1px;-webkit-mask-image:linear-gradient(#000 calc(100% - 24px),transparent)">{body}</div>'
            + foot + '</aside>')

# --- B: rail + panel -----------------------------------------------------------
def side_b(t, o):
    cur = o.get('acc', 'praca')
    rail = f'<div style="width:52px;flex:none;display:flex;flex-direction:column;align-items:center;gap:8px;padding-top:44px">'
    for a in ['all', 'praca', 'prywatne', 'projekt']:
        on = a == cur
        rail += (f'<span aria-label="Konto {NAMES[a]}" style="width:40px;height:40px;border-radius:13px;display:flex;align-items:center;justify-content:center;'
                 f'background:{t["cur"] if on else "transparent"};box-shadow:{t["sh"] if on else "none"}">{acct(a, 28, 9)}</span>')
    rail += (f'<span style="width:40px;height:32px;display:flex;align-items:center;justify-content:center;color:{t["ink2"]}">{ico("plus")}</span>'
             '<span style="flex:1"></span>' + icon_btn(t, 'gear', label='Ustawienia') + '</div>')
    panel = (f'<div style="width:204px;flex:none;box-sizing:border-box;display:flex;flex-direction:column;gap:2px;padding:4px 6px 0;min-height:0;'
             f'background:{t["f0"]};border-radius:14px;overflow:hidden;margin-top:34px">')
    panel += account_title(t, NAMES[cur].capitalize(), 'k.kowalska@firma.example')
    panel += (f'<div style="display:flex;gap:4px;flex:none;margin:4px 0 6px">'
              f'<span style="flex:1;height:32px;border-radius:10px;background:{t["panel"]};box-shadow:{t["sh"]};display:flex;align-items:center;justify-content:center;gap:8px;font-weight:600">{ico("compose")}Napisz</span>'
              f'<span style="width:32px;height:32px;border-radius:10px;background:{t["panel"]};box-shadow:{t["sh"]};display:flex;align-items:center;justify-content:center">{ico("search")}</span></div>')
    for name, icon, n in SPLITS:
        panel += row(t, name, icon, n, sel=name == 'Klienci', h=27)
    panel += head(t, 'Foldery', ico('plus', 12))
    for name, n in FOLDERS:
        panel += row(t, name, 'folder', n, h=27)
    panel += head(t, 'Etykiety', ico('plus', 12))
    panel += labels(t, FIRMS, LABELS, h=27)
    panel += head(t, 'Pozostałe', '', False) + '<span style="flex:1"></span>' + automation(t, 27) + '<span style="height:6px;flex:none"></span></div>'
    return (f'<aside style="width:262px;flex:none;box-sizing:border-box;display:flex;gap:4px;padding:0 6px 0 0;min-height:0;height:100%;position:relative">'
            f'<div style="position:absolute;left:4px;top:8px">{lights(t)}</div>' + rail + panel + '</aside>')

# --- C: work first ---------------------------------------------------------------
def side_c(t, o):
    cur = o.get('acc', 'praca')
    body = top(t)
    body += (f'<div style="display:flex;gap:6px;flex:none">'
             f'<span style="flex:1;height:34px;border-radius:11px;background:{t["f1"]};display:flex;align-items:center;gap:8px;padding:0 10px;color:{t["ink2"]}">{ico("search")}<span style="white-space:nowrap">Polecenia</span><span style="flex:1"></span><kbd style="font-size:11px;font-weight:600">⌘K</kbd></span>'
             f'<span style="width:34px;height:34px;border-radius:11px;background:{t["panel"]};box-shadow:{t["sh"]};display:flex;align-items:center;justify-content:center">{ico("compose")}</span></div>')
    cells = ''
    for name, icon, n in SPLITS:
        on = name == 'Klienci'
        cells += (f'<div style="display:flex;flex-direction:column;justify-content:space-between;height:50px;box-sizing:border-box;border-radius:12px;padding:6px 10px;'
                  f'background:{t["cur"] if on else t["f0"]};box-shadow:{t["sh"] if on else "none"}">'
                  f'<div style="display:flex;justify-content:space-between;align-items:center">{ico(icon)}<b style="font-size:15px;font-weight:600">{n or ""}</b></div>'
                  f'<span style="font-size:12px;font-weight:{600 if on else 500};white-space:nowrap;overflow:hidden;text-overflow:ellipsis">{name}</span></div>')
    body += f'<div style="display:grid;grid-template-columns:1fr 1fr;gap:6px;flex:none;margin-top:4px">{cells}</div>'
    body += head(t, 'Etykiety', ico('plus', 12))
    body += labels(t, FIRMS, LABELS, h=26)
    body += head(t, 'Foldery', ico('plus', 12))
    chips = ''.join(f'<span style="display:flex;align-items:center;gap:6px;height:28px;border-radius:8px;background:{t["f0"]};padding:0 9px;font-size:12px;font-weight:500">{ico("folder", 14)}{name}{f" <b>{n}</b>" if n else ""}</span>' for name, n in FOLDERS)
    body += f'<div style="display:flex;flex-wrap:wrap;gap:4px;flex:none">{chips}</div><span style="flex:1"></span>'
    body += (f'<div style="display:flex;justify-content:space-between;flex:none">'
             + ''.join(icon_btn(t, icon, label=name) for name, icon, n in QUIET) + '</div>')
    body += f'<div style="display:flex;flex-direction:column;gap:1px;flex:none">{automation(t, 28)}</div>'
    body += (f'<div style="display:flex;align-items:center;gap:10px;height:48px;flex:none;border-radius:14px;background:{t["cur"]};box-shadow:{t["sh"]};padding:0 10px">'
             f'{acct(cur, 28, 9)}<span style="flex:1;min-width:0;display:flex;flex-direction:column"><strong style="font-size:13px;font-weight:600">{NAMES[cur].capitalize()}</strong>'
             f'<span style="font-size:11px;color:{t["ink2"]};white-space:nowrap;overflow:hidden;text-overflow:ellipsis">k.kowalska@firma.example</span></span>{ico("down", 14)}</div>')
    return (f'<aside style="width:240px;flex:none;box-sizing:border-box;display:flex;flex-direction:column;gap:6px;padding:4px 10px 0 2px;min-height:0;height:100%">{body}</aside>')

# --- B+C: account rail from B, work-first panel from C ------------------------------
def side_bc(t, o):
    cur = o.get('acc', 'praca')
    accounts = o.get('accounts', ['all', 'praca', 'prywatne', 'projekt'])
    head_row = (f'<div style="display:flex;align-items:center;height:30px;flex:none;gap:2px;color:{t["ink2"]};padding-right:6px">'
                f'{lights(t)}<span style="flex:1"></span>' + icon_btn(t, 'search', label='Polecenia ⌘K')
                + f'<span role="button" aria-label="Nowa wiadomość (C)" style="width:28px;height:28px;border-radius:9px;display:flex;align-items:center;justify-content:center;background:{t["f1"]}">{ico("compose")}</span>'
                + f'<span style="width:28px;height:28px;display:flex;align-items:center;justify-content:center">{ico("side")}</span></div>')
    rail = '<div style="width:44px;flex:none;display:flex;flex-direction:column;align-items:center;gap:6px">'
    for a in accounts:
        on = a == cur
        dot = (f'<b aria-label="wymaga logowania" style="position:absolute;right:1px;top:1px;width:8px;height:8px;border-radius:50%;background:{t["main"]}"></b>') if a == o.get('warn') else ''
        rail += (f'<span aria-label="Konto {NAMES[a]}" style="position:relative;width:38px;height:38px;border-radius:12px;display:flex;align-items:center;justify-content:center;'
                 f'background:{t["cur"] if on else "transparent"};box-shadow:{t["sh"] if on else "none"}">{acct(a, 26, 8)}{dot}</span>')
    rail += (f'<span aria-label="Dodaj konto" style="width:38px;height:32px;display:flex;align-items:center;justify-content:center;color:{t["ink2"]}">{ico("plus")}</span>'
             '<span style="flex:1"></span>' + icon_btn(t, 'gear', label='Ustawienia') + '</div>')

    cells = ''
    for name, icon, n in SPLITS[:3]:
        on = name == 'Klienci'
        cells += (f'<div style="flex:1;min-width:0;display:flex;flex-direction:column;gap:6px;box-sizing:border-box;border-radius:12px;padding:8px;'
                  f'background:{t["cur"] if on else t["f0"]};box-shadow:{t["sh"] if on else "none"}">'
                  f'<div style="display:flex;justify-content:space-between;align-items:center">{ico(icon)}<b style="font-size:15px;font-weight:600">{n or ""}</b></div>'
                  f'<span style="font-size:12px;font-weight:{600 if on else 500};white-space:nowrap">{name}</span></div>')
    body = f'<div style="display:flex;gap:4px;flex:none;margin-bottom:3px">{cells}</div>'
    for name, icon, n in SPLITS[3:]:
        body += row(t, name, icon, n, h=27, color=t['ink2'])
    body += head(t, 'Etykiety', ico('plus', 12))
    firms, flat = o.get('firms', FIRMS), o.get('labels', LABELS)
    # past a few, the rest folds away so that folders stay on screen
    body += labels(t, firms[:5], flat[:3], h=27)
    hidden = max(0, len(firms) - 5) + max(0, len(flat) - 3)
    if hidden:
        body += row(t, f'Jeszcze {hidden}', h=27, lead=ico('chev'), color=t['ink2'])
    body += head(t, 'Foldery', ico('plus', 12))
    for name, n in o.get('folders', FOLDERS):
        body += row(t, name, 'folder', n, h=27)
    body += head(t, 'Pozostałe', '', False)

    foot = (f'<div style="display:flex;flex-direction:column;gap:1px;flex:none;padding:6px 0 8px;border-top:1px solid {t["line"]}">'
            + automation(t, 28) + '</div>')
    status = o.get('status')
    if status:
        foot = (f'<div style="display:flex;align-items:center;gap:8px;flex:none;border-radius:12px;background:{t["panel"]};padding:8px 8px 8px 12px;font-size:12px;line-height:1.35">'
                f'<span style="flex:1;min-width:0">{status[0]}</span>'
                f'<span style="flex:none;height:28px;display:flex;align-items:center;padding:0 12px;border-radius:8px;background:{t["f1"]};font-weight:600">{status[1]}</span></div>') + foot
    title = o.get('title', NAMES[cur].capitalize())
    sub = o.get('sub', 'k.kowalska@firma.example')
    panel = (f'<div style="flex:1;min-width:0;display:flex;flex-direction:column;gap:6px;box-sizing:border-box;padding:0 8px;border-radius:14px;background:{t["f0"]}">'
             + account_title(t, title, sub).replace('padding:8px 10px 2px', 'padding:10px 8px 0')
             + f'<div style="flex:1;min-height:0;overflow:hidden;display:flex;flex-direction:column;gap:1px;-webkit-mask-image:linear-gradient(#000 calc(100% - 24px),transparent)">{body}</div>'
             + foot + '</div>')
    return (f'<aside style="width:272px;flex:none;box-sizing:border-box;display:flex;flex-direction:column;gap:6px;padding:4px 8px 0 0;min-height:0;height:100%">'
            + head_row + f'<div style="flex:1;min-height:0;display:flex;gap:4px">{rail}{panel}</div></aside>')

# --- the rest of the window, the same in every variant ----------------------------
MAILS = [('MZ', 'Marta, Ja', 3, 'Umowa z Norwidem: dwie poprawki przed podpisem', 'Prawnicy Norwida odesłali umowę. Zostały dwie rzeczy.', '9:42', True),
         ('TW', 'Tomek Wilk', 0, 'Borealis: okno wdrożeniowe w przyszłym tygodniu', 'Proponuję wtorek po 18:00, potrzebuję potwierdzenia.', '8:15', True),
         ('HB', 'Helena, Ja', 2, 'Webhook zwraca 401 po rotacji klucza', 'Podpis liczymy tak jak w dokumentacji.', '7:58', True),
         ('PS', 'Piotr, Joanna', 7, 'Norwid: harmonogram po uwagach bezpieczeństwa', 'Testy penetracyjne przesunęły się o tydzień.', 'wczoraj', False),
         ('OK', 'Ola Kurek', 0, 'Lumen: faktura za grudzień', 'W załączniku faktura, termin 14 dni.', 'wczoraj', False),
         ('IM', 'Igor Maj', 0, 'Kwadrat: notatki po spotkaniu', 'Spisałem trzy decyzje i jedno otwarte pytanie.', 'pt.', False),
         ('JL', 'Joanna Lis', 0, 'Borealis: dostęp do sandboxa', 'Konto testowe jest już aktywne.', 'czw.', False)]

MAIL_ACC = ['praca', 'praca', 'projekt', 'praca', 'prywatne', 'projekt', 'praca']

def listing(t, o, width):
    cur = o.get('acc', 'praca')
    rows = ''
    for i, (ini, who, n, subj, snip, time, unread) in enumerate(MAILS):
        badge = f'<span style="font-size:11px;font-weight:600;color:{t["ink2"]};background:{t["f1"]};border-radius:6px;padding:0 6px;line-height:16px">{n}</span>' if n else ''
        rows += (f'<div style="display:flex;gap:12px;flex:none;border-radius:14px;padding:12px 12px 12px 8px;background:{t["f1"] if i == 0 else "transparent"}">'
                 f'<i style="width:6px;height:6px;margin-top:13px;border-radius:50%;flex:none;background:{t["ink"] if unread else "transparent"}"></i>{mono(ini[0], TINT[MAIL_ACC[i] if cur == 'all' else cur], 32, 10)}'
                 f'<span style="flex:1;min-width:0;display:flex;flex-direction:column;gap:4px">'
                 f'<span style="display:flex;gap:8px;align-items:baseline;white-space:nowrap"><span style="font-weight:{700 if unread else 500}">{who}</span>{badge}<span style="flex:1"></span><span style="font-size:12px;color:{t["ink2"]}">{time}</span></span>'
                 f'<span style="white-space:nowrap;overflow:hidden;text-overflow:ellipsis;font-weight:{700 if unread else 400}">{subj}</span>'
                 f'<span style="white-space:nowrap;overflow:hidden;text-overflow:ellipsis;font-size:12px;color:{t["ink2"]}">{snip}</span></span></div>')
    return (f'<section style="width:{width};min-width:0;display:flex;flex-direction:column;border-right:1px solid {t["line"]}">'
            f'<div style="display:flex;align-items:center;height:56px;flex:none;padding:0 20px;border-bottom:1px solid {t["line"]};font-size:15px;font-weight:600">{o.get("listTitle", "Klienci")}</div>'
            f'<div style="flex:1;min-height:0;overflow:hidden;padding:10px;display:flex;flex-direction:column;gap:4px">{rows}</div></section>')

def pane(t, o):
    acc = o.get("acc", "praca")
    who = "praca" if acc == "all" else acc
    def btn(label, icon):
        return f'<span style="display:flex;align-items:center;gap:6px;height:28px;border-radius:8px;background:{t["f1"]};padding:0 12px;font-weight:600">{ico(icon, 14)}{label}</span>'
    return (f'<article style="flex:1;min-width:0;display:flex;flex-direction:column">'
            f'<div style="display:flex;gap:6px;align-items:center;height:56px;flex:none;padding:0 16px;border-bottom:1px solid {t["line"]}">{btn("Archiwizuj", "archive")}{btn("Folder", "folder")}{btn("Etykiety", "tag")}</div>'
            f'<div style="padding:32px 40px;display:flex;flex-direction:column;gap:14px">'
            f'<h1 style="margin:0;font-size:20px;font-weight:600;line-height:1.25">Umowa z Norwidem: dwie poprawki przed podpisem</h1>'
            f'<span style="font-size:12px;color:{t["ink2"]}">3 wiadomości · Marta Zielińska, Ja · konto {NAMES[who]}</span>'
            f'<div style="display:flex;gap:12px;padding-top:16px;border-top:1px solid {t["line"]}">{mono("M", TINT[who], 32, 10)}<span style="display:flex;flex-direction:column;gap:3px"><strong>Marta Zielińska</strong><span style="font-size:12px;color:{t["ink2"]}">do mnie · 9:42</span></span></div>'
            f'<div style="padding-left:44px;font-size:15px;line-height:1.65"><p style="margin:0 0 12px">Cześć, prawnicy Norwida odesłali umowę. Termin wypowiedzenia chcą skrócić z 90 do 30 dni.</p><p style="margin:0">Dasz znać do środy? W czwartek rano mamy podpis.</p></div></div></article>')

def window(side, dark, o):
    t = D if dark else L
    w, h = o.get('size', (1280, 800))
    g = FAM[o.get('acc', 'praca')]
    grad = f'linear-gradient(145deg,{g[2 if dark else 0]},{g[3 if dark else 1]})'
    card = f'<main style="flex:1;min-width:0;display:flex;background:{t["page"]};border-radius:10px;overflow:hidden;box-shadow:0 0 0 1px {t["line"]}">'
    over = ''
    if o.get('drawer'):
        inner = card + listing(t, o, '320px') + pane(t, o) + '</main>'
        over = (f'<div style="position:absolute;inset:0;background:{t["scrim"]}"></div>'
                f'<div style="position:absolute;left:0;top:0;bottom:0;width:{o.get("drawerW", 250)}px;box-sizing:border-box;padding:8px 0 10px 8px;background:{grad};box-shadow:0 0 40px rgba(0,0,0,.3);border-radius:0 16px 16px 0">{side(t, o)}</div>')
    else:
        inner = side(t, o) + card + listing(t, o, '340px') + pane(t, o) + '</main>'
    if o.get('drop'):
        over = (f'<div style="position:absolute;left:150px;top:{o.get("dropY", 430)}px;width:240px;box-sizing:border-box;border-radius:12px;background:{t["panel"]};'
                f'box-shadow:0 12px 32px rgba(0,0,0,.25);padding:10px 12px;display:flex;flex-direction:column;gap:3px;transform:rotate(-2deg)">'
                f'<strong style="font-size:12px">Marta, Ja</strong><span style="font-size:12px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis">Umowa z Norwidem: dwie poprawki</span></div>')
    pad = 10 if not o.get('drawer') else 10
    return (f'<div style="position:relative;width:{w}px;height:{h}px;box-sizing:border-box;overflow:hidden;display:flex;padding:{pad}px;background:{grad};'
            f'color:{t["ink"]};font-family:-apple-system,BlinkMacSystemFont,Inter,sans-serif;font-size:13px;line-height:1.2">{inner}{over}</div>')

MANY = [(n, i % 7 * 3) for i, n in enumerate(['audyt-bezpieczeństwa-2026-kwartał-czwarty', 'prawne', 'VIP', 'rekrutacja-zdalna'] + [f'temat-{k:02d}' for k in range(1, 29)])]
WORST = dict(labels=MANY, accounts=['all', 'praca', 'prywatne', 'projekt', 'klient', 'fundacja'], acc='klient',
             title='Klient', sub='konsultacje.zewnetrzne@bardzo-dluga-nazwa.example',
             folders=[('Umowy i aneksy do umów ramowych 2026', 128), ('Faktury', 2), ('Rekrutacja', 0), ('Podatki', 0), ('Zarząd', 1)],
             firms=[('Stowarzyszenie Przyjaciół Kolei Wąskotorowej', 1204), ('Norwid', 3), ('Borealis', 1), ('Lumen', 0), ('Kwadrat', 0), ('Orzeł', 0), ('Morena', 4), ('Sosna', 0)])

VARIANTS = dict(A=('Przestrzenie kont', side_a), B=('Szyna kont i panel', side_b), C=('Praca na wierzchu', side_c))
BOARDS = []
for key, (title, side) in VARIANTS.items():
    for dark in (False, True):
        BOARDS.append((f'S{key}{"Dark" if dark else ""}', f'{key}. {title}, {"ciemny" if dark else "jasny"}', side, dark, {}))
for name, title, o in [
        ('All', 'A: wszystkie konta, neutralne tło', dict(acc='all')),
        ('Worst', 'A: najgorszy przypadek, 5 kont i długie nazwy', WORST),
        ('Closed', 'A: zwinięte sekcje', dict(acc='prywatne', closed={'Etykiety', 'Pozostałe'}, sub='k.kowalska@poczta.example', title='Prywatne')),
        ('Drop', 'A: przeciąganie wątku na folder', dict(drop='Faktury', dropY=470)),
        ('Login', 'A: jedno konto wymaga logowania', dict(warn='prywatne', status=('Konto prywatne wylogowane', 'Zaloguj'))),
        ('Sync', 'A: pierwsza synchronizacja', dict(acc='projekt', title='Projekt', sub='k@projekt.example', status=('Synchronizuję: 2 300. Szukanie jeszcze niepełne.', None))),
        ('Small', 'A: 760×520, pasek jako szuflada ([)', dict(drawer=True, size=(760, 520)))]:
    for dark in (False, True):
        BOARDS.append((f'SA{name}{"Dark" if dark else ""}', title + (', ciemny' if dark else ', jasny'), side_a, dark, o))

for name, title, o in [
        ('', 'B+C. Szyna kont i praca na wierzchu', {}),
        ('Worst', 'B+C: 5 kont i długie nazwy', WORST),
        ('Login', 'B+C: jedno konto wymaga logowania', dict(warn='prywatne', status=('Prywatne wylogowane', 'Zaloguj'))),
        ('Small', 'B+C: 760×520, szuflada', dict(drawer=True, drawerW=290, size=(760, 520)))]:
    for dark in (False, True):
        BOARDS.append((f'SBC{name}{"Dark" if dark else ""}', title + (', ciemny' if dark else ', jasny'), side_bc, dark, o))

PAGE = '<!doctype html><html lang="pl"><head><meta charset="utf-8"><title>{t}</title><style>body{{margin:0}}</style></head><body>{b}</body></html>'
DC = '''<!doctype html>
<html lang="pl">
<head>
<meta charset="utf-8">
<title>{t}</title>
<script src="./support.js"></script>
</head>
<body>
<x-dc>
<helmet>
<link rel="stylesheet" href="https://fonts.googleapis.com/css2?family=Inter:wght@400..700&amp;display=swap">
<style>body{{margin:0}}</style>
</helmet>
{b}
</x-dc>
<script type="text/x-dc" data-dc-script data-props='{{"$preview":{{"width":{w},"height":{h}}}}}'>
class Component extends DCLogic {{}}
</script>
</body>
</html>
'''

if __name__ == '__main__':
    os.makedirs('out', exist_ok=True)
    for name, title, side, dark, o in BOARDS:
        body = window(side, dark, o)
        w, h = o.get('size', (1280, 800))
        open(f'out/{name}.html', 'w').write(PAGE.format(t=H.escape(title), b=body))
        open(f'out/{name}.dc.html', 'w').write(DC.format(t=H.escape(title), b=body, w=w, h=h))
    print(len(BOARDS), 'boards')
