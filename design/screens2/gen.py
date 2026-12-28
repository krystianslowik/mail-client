#!/usr/bin/env python3
"""Settings and the other screens, on the grid and shell of design/sidebar (B+C).
Run: python3 gen.py && node shoot.js"""
import os, sys, html as H
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'sidebar'))
import gen_sidebar as g
import gen_bc as b
from gen_sidebar import ico, acct, L, D, TINT

SECTIONS = ['Ogólne', 'Konta', 'Foldery i etykiety', 'Czytanie', 'Pisanie', 'AI i agent', 'Worker', 'Skróty', 'Dane lokalne']

# --- controls -------------------------------------------------------------------
def button(t, label, kind='normal', key=''):
    bg = dict(normal=t['f1'], main=t['main'], quiet='transparent')[kind]
    fg = t['onmain'] if kind == 'main' else t['ink']
    cap = f'<kbd style="font:500 11px inherit;border-radius:5px;background:{t["f1"]};padding:2px 6px">{key}</kbd>' if key else ''
    return (f'<span data-btn="{kind}" style="display:inline-flex;align-items:center;gap:8px;height:28px;flex:none;padding:0 12px;border-radius:8px;'
            f'background:{bg};color:{fg};font-weight:600;white-space:nowrap">{label}{cap}</span>')

def switch(t, on):
    return (f'<span role="switch" aria-checked="{str(on).lower()}" style="width:32px;height:18px;flex:none;border-radius:9px;position:relative;'
            f'background:{t["main"] if on else t["f1"]}"><i style="position:absolute;top:2px;{"right" if on else "left"}:2px;width:14px;height:14px;border-radius:50%;'
            f'background:{t["onmain"] if on else t["ink2"]}"></i></span>')

def seg(t, options, current):
    cells = ''.join(f'<span style="padding:0 12px;height:24px;display:flex;align-items:center;border-radius:6px;white-space:nowrap;'
                    f'{"background:" + t["cur"] + ";box-shadow:" + t["sh"] + ";font-weight:600" if o == current else "color:" + t["ink2"]}">{o}</span>' for o in options)
    return f'<span style="display:inline-flex;gap:2px;padding:2px;border-radius:8px;background:{t["f0"]};flex:none">{cells}</span>'

def field(t, value, width=240, placeholder=False):
    return (f'<span style="display:flex;align-items:center;justify-content:space-between;gap:8px;width:{width if isinstance(width, str) else str(width) + 'px'};height:28px;flex:none;box-sizing:border-box;padding:0 8px;'
            f'border-radius:8px;background:{t["f0"]};{"color:" + t["ink2"] if placeholder else ""};white-space:nowrap;overflow:hidden">{value}</span>')

def select(t, value, width=200):
    return field(t, f'<span>{value}</span>{ico("down", 12)}', width)

def note(t, text):
    return f'<p style="margin:0;font-size:12px;line-height:1.5;color:{t["ink2"]}">{text}</p>'

def group(t, title, rows, foot=''):
    head = f'<h2 style="margin:0 0 8px;font-size:12px;font-weight:600;color:{t["ink2"]}">{title}</h2>' if title else ''
    body = ''.join(f'<div data-line style="display:flex;align-items:center;gap:12px;min-height:48px;box-sizing:border-box;padding:8px 12px;'
                   f'{"border-top:1px solid " + t["line"] if i else ""}">{r}</div>' for i, r in enumerate(rows))
    return (f'<section style="flex:none">{head}<div style="border-radius:12px;border:1px solid {t["line"]}">{body}</div>'
            + (f'<div style="padding:8px 12px 0">{note(t, foot)}</div>' if foot else '') + '</section>')

def setting(t, label, control, sub=''):
    s = f'<span style="font-size:12px;color:{t["ink2"]};line-height:1.4">{sub}</span>' if sub else ''
    return f'<span style="flex:1;min-width:0;display:flex;flex-direction:column;gap:3px"><span>{label}</span>{s}</span>{control}'

def lead(t):
    dots = f'<i style="width:12px;height:12px;border-radius:50%;background:{t["f1"]}"></i>' * 3
    return (f'<span data-lead style="display:flex;align-items:center;gap:8px;flex:none;margin-right:8px">{dots}'
            f'<span aria-label="Pasek boczny" style="width:28px;height:28px;margin-left:8px;display:flex;align-items:center;justify-content:center;color:{t["ink2"]}">{ico("side")}</span></span>')

def card_head(t, title, right='', narrow=False):
    return (f'<div data-hdr style="display:flex;align-items:center;gap:8px;height:56px;flex:none;box-sizing:border-box;padding:0 16px 0 20px;border-bottom:1px solid {t["line"]}">{lead(t) if narrow else ""}'
            f'<span style="flex:1;min-width:0;font-size:15px;font-weight:600;white-space:nowrap;overflow:hidden;text-overflow:ellipsis">{title}</span>{right}</div>')

def page(t, title, content, right='', narrow=False):
    return (f'<div style="flex:1;min-width:0;display:flex;flex-direction:column">{card_head(t, title, right, narrow)}'
            f'<div data-scroll style="flex:1;min-height:0;overflow:hidden;padding:24px 20px"><div style="max-width:720px;margin:0 auto;display:flex;flex-direction:column;gap:24px">{content}</div></div></div>')

# --- shell ------------------------------------------------------------------------
def settings_side(t, section):
    """The sidebar while settings are open: the panel lists sections, the rail stays."""
    top = (f'<div style="display:flex;align-items:center;height:56px;flex:none"><div style="display:flex;gap:8px;margin-left:8px">'
           + f'<i style="width:12px;height:12px;border-radius:50%;background:{t["f1"]}"></i>' * 3 + '</div></div>')
    rail = f'<div style="width:48px;flex:none;display:flex;flex-direction:column;align-items:center;gap:4px;padding-top:8px">'
    for a in ['all', 'praca', 'prywatne', 'projekt']:
        rail += f'<span style="width:40px;height:40px;flex:none;display:flex;align-items:center;justify-content:center">{acct(a, 28, 8)}</span>'
    rail += (f'<span style="flex:1"></span><span aria-label="Ustawienia" style="width:40px;height:40px;margin-bottom:2px;border-radius:14px;background:{t["cur"]};box-shadow:{t["sh"]};'
             f'display:flex;align-items:center;justify-content:center">{ico("gear")}</span></div>')
    rows = ''.join(b.row(t, s, '', sel=s == section).replace('<span data-ax="L" style="width:16px;height:16px;flex:none;display:flex;align-items:center;justify-content:center"></span>', '')
                   for s in SECTIONS)
    panel = (f'<div style="width:{b.PANEL}px;flex:none;display:flex;flex-direction:column;box-sizing:border-box;padding:8px;gap:2px;border-radius:16px;background:{t["f0"]}">'
             f'<div style="display:flex;align-items:center;justify-content:space-between;height:40px;flex:none;padding:0 8px;margin-bottom:6px"><strong style="font-size:15px">Ustawienia</strong>'
             f'<kbd style="font:500 11px inherit;color:{t["ink2"]}">Esc</kbd></div>{rows}</div>')
    return (f'<aside style="width:{b.SIDEBAR}px;flex:none;box-sizing:border-box;display:flex;flex-direction:column;padding-right:8px;min-height:0">{top}'
            f'<div style="flex:1;min-height:0;display:flex;gap:4px">{rail}{panel}</div></aside>')

def shell(dark, inner, side=None, o=None, over=''):
    o = o or {}
    t = D if dark else L
    w, h = o.get('size', (1280, 800))
    fam = g.FAM[o.get('acc', 'praca')]
    grad = f'linear-gradient(145deg,{fam[2 if dark else 0]},{fam[3 if dark else 1]})'
    card = f'<main data-card style="flex:1;min-width:0;display:flex;background:{t["page"]};border-radius:10px;overflow:hidden;box-shadow:0 0 0 1px {t["line"]};position:relative">{inner}</main>'
    narrow = not b.layout(w)['column']
    return (f'<div style="position:relative;width:{w}px;height:{h}px;box-sizing:border-box;overflow:hidden;display:flex;padding:10px;background:{grad};'
            f'color:{t["ink"]};font-family:-apple-system,BlinkMacSystemFont,Inter,sans-serif;font-size:13px;line-height:1.2">'
            f'{"" if narrow else side}{card}{over}</div>')

def mail(dark, list_html, pane_html, o=None, over=''):
    o = {'acc': 'praca', **(o or {})}
    t = D if dark else L
    w = o.get('size', (1280, 800))[0]
    width = b.layout(w)['list']
    return shell(dark, f'<div style="width:{width}px;flex:none;display:flex;flex-direction:column;border-right:1px solid {t["line"]};min-height:0">{list_html}</div>'
                       f'<div style="flex:1;min-width:0;display:flex;flex-direction:column;min-height:0">{pane_html}</div>', b.side(t, o), o, over)

def inbox_list(t, o=None):
    html = g.listing(t, dict(acc='praca', **(o or {})), '100%')
    return html.replace('<section style="', '<section style="flex:1;min-height:0;').replace('border-right:1px solid ' + t['line'], 'border:0')

def thread_pane(t, why=False):
    html = g.pane(t, dict(acc='praca')).replace('<article style="flex:1;', '<article style="flex:1;min-height:0;')
    icon = f'<span aria-label="Dlaczego to tu jest" style="width:28px;height:28px;border-radius:8px;display:flex;align-items:center;justify-content:center;background:{t["f1"] if why else "transparent"};font-weight:600;color:{t["ink2"]}">?</span>'
    right = f'<span style="flex:1"></span>{icon}{button(t, "Odłóż")}{button(t, "Odpowiedz")}'
    return html.replace('</div><div style="padding:32px 40px', right + '</div><div style="padding:32px 40px', 1)

def scrim(t, dialog, top=False):
    align = 'flex-start;padding-top:120px' if top else 'center'
    return f'<div style="position:absolute;inset:0;background:{t["scrim"]};display:flex;justify-content:center;align-items:{align}">{dialog}</div>'

def dialog(t, content, width=640):
    return (f'<div role="dialog" style="width:{width}px;box-sizing:border-box;border-radius:16px;background:{t["panel"]};box-shadow:0 20px 48px rgba(0,0,0,.28);'
            f'padding:16px 20px;display:flex;flex-direction:column;gap:10px">{content}</div>')

def toast(t, text, action):
    return (f'<div style="position:absolute;left:{b.SIDEBAR + 20}px;bottom:20px;width:300px;height:48px;box-sizing:border-box;border-radius:12px;background:{t["panel"]};'
            f'box-shadow:0 8px 24px rgba(0,0,0,.22);display:flex;align-items:center;gap:8px;padding:0 10px 0 14px"><span style="flex:1;white-space:nowrap;overflow:hidden">{text}</span>{action}</div>')

def dot(color):
    return f'<i style="width:8px;height:8px;flex:none;border-radius:50%;background:{color}"></i>'

# --- settings ---------------------------------------------------------------------
def settings(dark, section, title, content, over='', o=None):
    t = D if dark else L
    if o and o.get('drawer'):
        over = (f'<div style="position:absolute;inset:0;background:{t["scrim"]}"></div><div style="position:absolute;left:0;top:0;bottom:0;display:flex;padding:10px 0 10px 10px;'
                f'background:linear-gradient(145deg,{g.FAM["praca"][2 if dark else 0]},{g.FAM["praca"][3 if dark else 1]});border-radius:0 16px 16px 0;box-shadow:0 0 40px rgba(0,0,0,.3)">{settings_side(t, section)}</div>')
    return shell(dark, page(t, title, content, narrow=bool(o and o.get('size', (1280, 800))[0] < 1029)), settings_side(t, section), o, over)

def s_accounts(dark, o=None):
    t = D if dark else L
    def account(a, name, mail_, state, action):
        return (f'{acct(a, 32, 10)}<span style="flex:1;min-width:0;display:flex;flex-direction:column;gap:3px"><strong>{name}</strong>'
                f'<span style="font-size:12px;color:{t["ink2"]}">{mail_} · {state}</span></span>{action}{button(t, "Edytuj", "quiet")}')
    swatches = ''.join(f'<i style="width:20px;height:20px;border-radius:6px;background:{TINT[a]};{"box-shadow:0 0 0 2px " + t["page"] + ",0 0 0 4px " + t["main"] if a == "praca" else ""}"></i>'
                       for a in ['praca', 'prywatne', 'projekt', 'klient', 'fundacja'])
    icons = ''.join(f'<span style="width:28px;height:28px;border-radius:8px;display:flex;align-items:center;justify-content:center;background:{t["f1"] if a == "praca" else "transparent"}">{ico(a)}</span>'
                    for a in ['praca', 'prywatne', 'projekt', 'klient', 'fundacja'])
    return settings(dark, 'Konta', 'Konta',
        group(t, '', [account('praca', 'praca', 'praca@example.com', 'zsynchronizowane 9:40', ''),
                      account('prywatne', 'prywatne', 'prywatne@example.com', 'wylogowane od wczoraj', button(t, 'Zaloguj')),
                      account('projekt', 'projekt', 'projekt@example.com', 'pobieram: 2 300 z ok. 18 000', '')])
        + group(t, 'praca', [setting(t, 'Nazwa na pasku', field(t, 'praca')),
                             setting(t, 'Kolor', f'<span style="display:flex;gap:10px">{swatches}</span>'),
                             setting(t, 'Symbol', f'<span style="display:flex;gap:4px">{icons}</span>'),
                             setting(t, 'Usuń z tego Maca', button(t, 'Usuń konto…'), 'W Gmailu nic się nie zmienia')])
        + f'<div>{button(t, "Dodaj konto")}</div>', o=o)

def s_folders(dark):
    t = D if dark else L
    def item(name, accounts, kind, count, nested=False):
        dots = ''.join(dot(TINT[a]) for a in accounts)
        return (f'<span style="width:16px;margin-left:{20 if nested else 0}px;display:flex">{ico("folder" if kind == "Folder" else "tag")}</span>'
                f'<span style="flex:1;min-width:0;white-space:nowrap;overflow:hidden;text-overflow:ellipsis">{name}</span>'
                f'<span style="width:48px;display:flex;gap:4px">{dots}</span><span style="width:56px;text-align:right;font-size:12px;color:{t["ink2"]}">{count}</span>{seg(t, ["Etykieta", "Folder"], kind)}')
    return settings(dark, 'Foldery i etykiety', 'Foldery i etykiety',
        note(t, 'Wątek ma najwyżej jeden folder, etykiet dowolnie wiele.')
        + group(t, '', [item('Umowy', ['praca', 'projekt'], 'Folder', 214), item('Faktury', ['praca', 'prywatne', 'projekt'], 'Folder', 96),
                        item('Rekrutacja', ['praca'], 'Folder', 41), item('engagements-fde', ['praca'], 'Etykieta', ''),
                        item('Norwid', ['praca'], 'Etykieta', 388, True), item('Borealis', ['praca', 'projekt'], 'Etykieta', 122, True),
                        item('prawne', ['praca'], 'Etykieta', 57), item('VIP', ['praca', 'prywatne'], 'Etykieta', 12)])
        + f'<div style="display:flex;gap:8px">{button(t, "Nowy folder")}{button(t, "Nowa etykieta")}</div>')

def s_general(dark):
    t = D if dark else L
    return settings(dark, 'Ogólne', 'Ogólne', group(t, '', [setting(t, 'Język', select(t, 'English'))]))

def s_reading(dark):
    t = D if dark else L
    return settings(dark, 'Czytanie', 'Czytanie',
        group(t, 'Treść', [setting(t, 'Otwieraj maile jako', seg(t, ['Auto', 'HTML', 'Tekst'], 'Auto'), 'Auto: zwykłe maile jako tekst'),
                           setting(t, 'Zdalne obrazki', seg(t, ['Blokuj', 'Pokazuj'], 'Blokuj'), 'Nadawca zobaczy otwarcie i adres IP')])
        + group(t, 'Lista', [setting(t, 'Oznacz jako przeczytane po', select(t, '1 sekundzie')),
                             setting(t, 'Po archiwizacji pokaż', seg(t, ['Następny', 'Poprzedni', 'Listę'], 'Następny'))]))

def s_writing(dark):
    t = D if dark else L
    sig = (f'<span style="flex:1;display:flex;flex-direction:column;gap:6px"><span style="display:flex;justify-content:space-between;align-items:center">Podpis {seg(t, ["praca", "prywatne", "projekt"], "praca")}</span>'
           f'<span style="min-height:72px;border-radius:8px;background:{t["f0"]};padding:8px;line-height:1.5">Pozdrawiam<br>K.</span></span>')
    return settings(dark, 'Pisanie', 'Pisanie',
        group(t, 'Wysyłka', [setting(t, 'Czas na cofnięcie', seg(t, ['0 s', '5 s', '10 s', '30 s'], '10 s')),
                             setting(t, 'Domyślne konto nadawcy', select(t, 'to, na które przyszedł mail', 240))])
        + group(t, 'Podpisy', [sig]) + group(t, 'Odpowiedź', [setting(t, 'Cytuj poprzednią wiadomość', switch(t, True))]))

def s_ai(dark):
    t = D if dark else L
    def per(a, ai, mcp):
        return f'{acct(a, 24, 7)}<span style="flex:1">{a}</span><span style="width:120px;display:flex;justify-content:center">{switch(t, ai)}</span><span style="width:120px;display:flex;justify-content:center">{switch(t, mcp)}</span>'
    header = f'<span style="flex:1;font-size:12px;color:{t["ink2"]}">Konto</span>' + ''.join(f'<span style="width:120px;text-align:center;font-size:12px;color:{t["ink2"]}">{x}</span>' for x in ['AI w regułach', 'Agent (MCP)'])
    def model(task, name, effort):
        return group(t, task, [setting(t, 'Model', select(t, name)), setting(t, 'Effort', seg(t, ['low', 'medium', 'high', 'xhigh', 'max'], effort))])
    return settings(dark, 'AI i agent', 'AI i agent',
        group(t, '', [header, per('praca', True, False), per('prywatne', False, False), per('projekt', True, True)],
              'AI wysyła treść maili do dostawcy modelu. Agent czyta i pisze szkice, nie wysyła.')
        + group(t, 'Dostawca', [setting(t, 'Dostawca', select(t, 'Anthropic')), setting(t, 'Klucz API', f'{field(t, "w Keychain", 200, True)}{button(t, "Zmień")}'),
                                setting(t, 'Limit miesięczny', field(t, '20 USD', 120))])
        + model('Reguły', 'Claude Haiku 5.5', 'low') + model('Szkice i streszczenia', 'Claude Opus 5.6', 'medium')
        + group(t, 'Serwer MCP', [setting(t, 'Działa', f'{dot(t["main"])}<span>1 klient</span>{button(t, "Dziennik", "quiet")}')]))

def s_worker(dark):
    t = D if dark else L
    return settings(dark, 'Worker', 'Worker',
        note(t, 'Budzi odłożone i wysyła zaplanowane, gdy Mac śpi.')
        + group(t, '', [setting(t, 'Adres', field(t, 'https://worker.dom.example', 280)), setting(t, 'Stan', f'{dot(t["main"])}<span>odpowiada, wersja 0.1</span>')])
        + group(t, 'Konta, do których worker ma dostęp', [setting(t, 'praca', switch(t, True), 'Własny token Gmail: czyta, etykietuje, wysyła'),
                                                          setting(t, 'prywatne', switch(t, False)), setting(t, 'projekt', switch(t, False))],
              'Wyłączenie unieważnia token.'))

KEYS = [('Ruch', [('Następny / poprzedni', 'J / K'), ('Otwórz', 'Enter'), ('Wróć', 'Esc'), ('Pasek boczny', '['), ('Polecenia', '⌘K'), ('Szukaj', '/'), ('Synchronizuj', '⌘R')]),
        ('Wątek', [('Archiwizuj', 'E'), ('Folder', 'V'), ('Etykiety', 'L'), ('Zaznacz', 'X'), ('Rozwiń', 'O'), ('Cofnij', 'Z'), ('Odłóż', 'H')]),
        ('Pisanie', [('Nowa wiadomość', 'C'), ('Odpowiedz', 'R'), ('Odpowiedz wszystkim', 'A'), ('Przekaż', 'F'), ('Wyślij', '⌘↩'), ('Wyślij później', '⌘⇧↩')])]

def s_keys(dark):
    t = D if dark else L
    cols = ''.join(f'<div style="flex:1;min-width:0">' + group(t, title, [setting(t, n, f'<kbd style="font:600 11px inherit;background:{t["f1"]};border-radius:5px;padding:3px 7px">{k}</kbd>') for n, k in keys]) + '</div>'
                   for title, keys in KEYS)
    return settings(dark, 'Skróty', 'Skróty', f'<div style="display:flex;gap:16px">{cols}</div>')

def s_data(dark):
    t = D if dark else L
    return settings(dark, 'Dane lokalne', 'Dane lokalne',
        group(t, '', [setting(t, 'Baza na tym Macu', f'<span>1,4 GB</span>{button(t, "Pokaż w Finderze", "quiet")}', 'Szyfruje ją tylko FileVault'),
                      setting(t, 'Trzymaj treść maili', select(t, 'z ostatnich 90 dni'), 'Starsze pobierane przy otwarciu'),
                      setting(t, 'Pobierz wszystko od nowa', button(t, 'Zbuduj bazę…'))]))

# --- first run ----------------------------------------------------------------------
def centered(t, content):
    return f'<div style="flex:1;display:flex;align-items:center;justify-content:center"><div style="width:400px;display:flex;flex-direction:column;gap:16px;align-items:flex-start">{content}</div></div>'

def bare(dark, content, over=''):
    t = D if dark else L
    lights = f'<div style="position:absolute;left:28px;top:32px;display:flex;gap:8px">' + f'<i style="width:12px;height:12px;border-radius:50%;background:{t["f1"]}"></i>' * 3 + '</div>'
    return shell(dark, centered(t, content), '', dict(acc='all', size=(1280, 800)), lights + over).replace('<main data-card style="', '<main data-card style="padding:0;')

def h1(text):
    return f'<h1 style="margin:0;font-size:24px;font-weight:600;letter-spacing:-.015em">{text}</h1>'

def f_empty(dark):
    t = D if dark else L
    return bare(dark, h1('Dodaj konto Gmail') + note(t, 'Logowanie otworzy się w przeglądarce.')
                + button(t, 'Zaloguj przez Google', 'main', '↩'))

def f_waiting(dark):
    t = D if dark else L
    return bare(dark, h1('Czekam na przeglądarkę') + note(t, 'Dokończ logowanie w przeglądarce.')
                + f'<div style="display:flex;gap:8px">{button(t, "Otwórz ponownie")}{button(t, "Anuluj", "quiet", "Esc")}</div>')

def f_failed(dark):
    t = D if dark else L
    return bare(dark, h1('Google odmówiło dostępu') + note(t, 'access_denied: dodaj ten adres do testerów aplikacji w Google Cloud.')
                + f'<div style="display:flex;gap:8px">{button(t, "Spróbuj ponownie", "main")}{button(t, "Skopiuj szczegóły", "quiet")}</div>')

def f_sync(dark):
    t = D if dark else L
    bar = f'<div style="width:400px;height:6px;border-radius:3px;background:{t["f1"]}"><div style="width:13%;height:6px;border-radius:3px;background:{t["main"]}"></div></div>'
    return bare(dark, h1('Pobieram pocztę') + bar + note(t, '2 300 z ok. 18 000') + button(t, 'Otwórz skrzynkę', 'normal', '↩'))

# --- rules --------------------------------------------------------------------------
RULES = [('Faktury do folderu', 'załącznik PDF, temat ~ faktura', True, 41), ('Norwid: etykieta', 'domena norwid.example', True, 388),
         ('Newslettery poza inbox', 'nagłówek List-Unsubscribe', True, 912), ('Internal', 'wszyscy z firma.example', True, 604),
         ('Rekrutacja (AI)', 'AI: to aplikacja o pracę?', False, 0), ('Brak odpowiedzi 3 dni', 'czas', False, 0)]

def rules_list(t, selected=1):
    rows = ''
    for i, (name, when, on, hits) in enumerate(RULES):
        rows += (f'<div data-rule style="display:flex;align-items:center;gap:10px;height:56px;flex:none;border-radius:8px;padding:0 10px;background:{t["f1"] if i == selected else "transparent"}">'
                 f'<span style="width:16px;font-size:12px;color:{t["ink2"]}">{i + 1}</span><span style="flex:1;min-width:0;display:flex;flex-direction:column;gap:4px">'
                 f'<span style="font-weight:600;white-space:nowrap;overflow:hidden;text-overflow:ellipsis">{name}</span><span style="font-size:12px;color:{t["ink2"]};white-space:nowrap;overflow:hidden;text-overflow:ellipsis">{when}</span></span>{switch(t, on)}</div>')
    return card_head(t, 'Reguły', button(t, 'Nowa')) + f'<div style="padding:10px;display:flex;flex-direction:column;gap:2px">{rows}</div><div style="padding:0 20px">{note(t, "Działają od góry.")}</div>'

def cond(t, kind, op, value):
    return select(t, kind, 140) + select(t, op, 110) + f'<span style="flex:1;min-width:0;display:flex">{field(t, value, 200)}</span><span style="color:{t["ink2"]}">✕</span>'

def rule_editor(t, ai=False, long=False, narrow=False):
    title = 'Rekrutacja (AI)' if ai else RULES[1][0] if long else 'Norwid: etykieta'
    if narrow:
        title = f'<span style="color:{t["ink2"]};font-weight:500">‹ Reguły&nbsp;&nbsp;</span>{title}'
    head = card_head(t, title, button(t, 'Anuluj', 'quiet') + button(t, 'Włącz regułę' if ai else 'Zapisz', 'main', '⌘↩'), narrow)
    accounts = ''.join(chip(t, dot(TINT[a]) + a) for a in (['praca', 'projekt'] if ai else ['praca']))
    when = group(t, 'Kiedy', [setting(t, 'Wyzwalacz', select(t, 'przychodzi wiadomość', 200)),
                              setting(t, 'Konta', f'<span style="display:flex;gap:6px">{accounts}{button(t, "+", "quiet")}</span>')])
    add = lambda label: f'<span style="display:flex">{button(t, "+ " + label, "quiet")}</span>'
    if ai:
        ifs = group(t, 'Jeśli', [f'<span style="flex:1;display:flex;flex-direction:column;gap:8px"><span style="display:flex;justify-content:space-between;align-items:center">Pytanie do AI {seg(t, ["tak / nie", "wybór z listy"], "tak / nie")}</span>'
                                 f'<span style="border-radius:8px;background:{t["f0"]};padding:8px;line-height:1.5">Czy ktoś zgłasza się do pracy u nas albo przesyła CV?</span></span>',
                                 setting(t, 'Gdy niepewne', '<span>do przejrzenia</span>')], 'Tylko konta z AI: praca, projekt')
    else:
        rows = [cond(t, 'domena nadawcy', 'to', 'kancelaria-nowak-i-wspolnicy.example' if long else 'norwid.example'),
                cond(t, 'temat', 'zawiera', 'aneks do umowy ramowej') if long else cond(t, 'do mnie', 'jest', 'DO lub DW'), add('Warunek')]
        ifs = group(t, 'Jeśli spełnione wszystkie', rows)
    label = 'Rekrutacja' if ai else 'engagements-fde/Kancelaria Nowak i Wspólnicy' if long else 'engagements-fde/Norwid'
    then = group(t, 'To', [select(t, 'dodaj etykietę', 160) + f'<span style="flex:1">{field(t, label, 260)}</span>',
                           select(t, 'przenieś do folderu', 160) + f'<span style="flex:1">{field(t, "Rekrutacja", 260) if ai else field(t, "Umowy i aneksy 2026", 260) if long else field(t, "bez zmian", 260, True)}</span>',
                           add('Akcja')])
    tag = '+ Norwid'
    hits = [('Marta Zielińska', 'Umowa z Norwidem: dwie poprawki', tag), ('Piotr Sowa', 'Harmonogram po uwagach bezpieczeństwa', tag)]
    if long:
        hits = [('sekretariat@kancelaria-nowak-i-wspolnicy.example', 'Aneks nr 14 do umowy ramowej o świadczenie usług doradczych z 2024 roku', '+ etykieta')]
    if ai:
        hits = [('Jan Kowal', 'Aplikacja na stanowisko FDE', 'tak'), ('rekruter@agencja.example', 'Mamy kandydatów dla was', 'niepewne'), ('Ola Kurek', 'Faktura za grudzień', 'nie')]
    lines = [f'<span style="width:150px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;font-weight:600">{w}</span><span style="flex:1;min-width:0;white-space:nowrap;overflow:hidden;text-overflow:ellipsis">{s}</span><span style="font-size:12px;color:{t["ink2"]}">{r}</span>' for w, s, r in hits]
    count = 'Próba: 6 z 200 pasuje, 2 niepewne' if ai else 'Próba: pasuje 3' if long else 'Próba: pasuje 388'
    old = '' if ai else f'<div style="display:flex;justify-content:space-between">{button(t, "Zastosuj do " + ("3" if long else "388") + " starych", "quiet")}{button(t, "Usuń regułę", "quiet")}</div>'
    test = group(t, count, lines) + old
    return head + f'<div data-scroll style="flex:1;min-height:0;overflow:hidden;padding:16px 20px;display:flex;flex-direction:column;gap:14px">{when}{ifs}{then}{test}</div>'

def rules(dark, ai=False, size=(1280, 800), long=False):
    t = D if dark else L
    if size[0] < 1029:
        return shell(dark, f'<div style="flex:1;min-width:0;display:flex;flex-direction:column">{rule_editor(t, ai, narrow=True)}</div>', '', dict(acc='praca', size=size))
    if long:
        short = RULES[1]
        RULES[1] = ('Umowy i aneksy do umów ramowych od kancelarii zewnętrznych 2026', 'domena kancelaria-nowak-i-wspolnicy.example', True, 3)
        out = mail(dark, rules_list(t, 1), rule_editor(t, long=True), dict(g.WORST, nav='rules', size=size))
        RULES[1] = short
        return out
    return mail(dark, rules_list(t, 4 if ai else 1), rule_editor(t, ai), dict(nav='rules', firms=g.FIRMS))

SPLIT_ROWS = [('Śmieci', 'junk'), ('Newslettery', 'news'), ('Powiadomienia', 'bell'), ('Klienci', 'clients'), ('Internal', 'internal'), ('Reszta', 'rest')]

def split_editor(dark):
    t = D if dark else L
    rows = ''.join(f'<div data-rule style="display:flex;align-items:center;gap:10px;height:40px;flex:none;border-radius:8px;padding:0 10px;background:{t["f1"] if n == "Klienci" else "transparent"}">'
                   f'<span style="width:16px;font-size:12px;color:{t["ink2"]}">{i + 1}</span>{ico(icon)}<span style="font-weight:{600 if n == "Klienci" else 500}">{n}</span></div>' for i, (n, icon) in enumerate(SPLIT_ROWS))
    left = card_head(t, 'Splity', button(t, 'Nowy')) + f'<div style="padding:10px;display:flex;flex-direction:column;gap:2px">{rows}</div><div style="padding:0 20px">{note(t, "Wątek trafia do pierwszego, który pasuje.")}</div>'
    icons = ''.join(f'<span style="width:28px;height:28px;border-radius:8px;display:flex;align-items:center;justify-content:center;background:{t["f1"] if i == "clients" else "transparent"}">{ico(i)}</span>' for i in ['clients', 'internal', 'rest', 'bell', 'news', 'junk'])
    who = group(t, '', [setting(t, 'Nazwa', field(t, 'Klienci')), setting(t, 'Symbol', f'<span style="display:flex;gap:4px">{icons}</span>'),
                        setting(t, 'Na górze paska', switch(t, True))])
    ifs = group(t, 'Pokazuj, gdy spełniony dowolny', [cond(t, 'etykieta', 'w', 'engagements-fde'), cond(t, 'domena nadawcy', 'to', 'borealis.example'), f'<span style="display:flex">{button(t, "+ Warunek", "quiet")}</span>'])
    right = (card_head(t, 'Klienci', button(t, 'Anuluj', 'quiet') + button(t, 'Zapisz', 'main', '⌘↩'))
             + f'<div data-scroll style="flex:1;min-height:0;overflow:hidden;padding:16px 20px;display:flex;flex-direction:column;gap:14px">{who}{ifs}{note(t, "Teraz pasuje 214 wątków. Split niczego nie przenosi.")}<div style="display:flex">{button(t, "Usuń split", "quiet")}</div></div>')
    return mail(dark, left, right)

def review(dark):
    t = D if dark else L
    items = [('Jan Kowal', 'Aplikacja na stanowisko FDE', True), ('rekruter@agencja.example', 'Mamy kandydatów dla was', False)]
    rows = ''.join(f'<div style="display:flex;flex-direction:column;gap:4px;height:72px;justify-content:center;flex:none;border-radius:14px;padding:0 12px;background:{t["f1"] if i == 1 else "transparent"}">'
                   f'<strong>{w}</strong><span style="font-size:12px;color:{t["ink2"]};white-space:nowrap;overflow:hidden;text-overflow:ellipsis">{s}</span></div>' for i, (w, s, _) in enumerate(items))
    left = card_head(t, 'Do przejrzenia') + f'<div style="padding:10px;display:flex;flex-direction:column;gap:4px">{rows}</div>'
    ask = group(t, 'Rekrutacja (AI) nie jest pewna', [setting(t, 'Czy ktoś zgłasza się do pracy u nas albo przesyła CV?', button(t, 'Nie', 'normal', 'N') + button(t, 'Tak', 'normal', 'T'),
                                                             '„Tak”: etykieta i folder Rekrutacja')])
    body = (f'<h1 style="margin:0;font-size:20px;font-weight:600">Mamy kandydatów dla was</h1><span style="font-size:12px;color:{t["ink2"]}">rekruter@agencja.example · konto praca</span>'
            f'<p style="margin:0;font-size:15px;line-height:1.65">Dzień dobry, mamy trzy profile inżynierów integracji. Czy mogę przesłać szczegóły?</p>')
    right = card_head(t, 'Wątek', button(t, 'Zmień regułę', 'quiet')) + f'<div style="padding:24px 40px;display:flex;flex-direction:column;gap:16px">{ask}{body}</div>'
    return mail(dark, left, right, dict(nav='review'))

def why(dark):
    t = D if dark else L
    pop = (f'<div style="position:absolute;right:110px;top:62px;width:360px;box-sizing:border-box;border-radius:14px;background:{t["panel"]};box-shadow:0 16px 40px rgba(0,0,0,.25);padding:14px 16px;display:flex;flex-direction:column;gap:10px">'
           f'<strong>Dlaczego to tu jest</strong>'
           f'<span style="font-size:12px;line-height:1.6">9:40 · reguła „Norwid: etykieta” dodała <b>engagements-fde/Norwid</b><br><span style="color:{t["ink2"]}">bo: domena nadawcy to norwid.example</span></span>'
           f'<span style="font-size:12px;line-height:1.6">9:41 · ty: przeniesione do folderu <b>Umowy</b></span>'
           f'<div style="display:flex;gap:8px;justify-content:flex-end">{button(t, "Otwórz regułę", "quiet")}{button(t, "Cofnij regułę")}</div></div>')
    return mail(dark, inbox_list(t), thread_pane(t, why=True), over=pop)

# --- writing ------------------------------------------------------------------------
def line_field(t, label, value):
    return (f'<div style="display:flex;align-items:center;gap:10px;height:36px;border-bottom:1px solid {t["line"]}"><span style="width:48px;font-size:12px;color:{t["ink2"]}">{label}</span>'
            f'<span style="flex:1;min-width:0;white-space:nowrap;overflow:hidden">{value}</span></div>')

def chip(t, text):
    return f'<span style="display:inline-flex;align-items:center;gap:6px;height:24px;padding:0 8px;border-radius:7px;background:{t["f1"]};font-size:12px">{text}</span>'

def w_compose(dark, size=(1280, 800)):
    t = D if dark else L
    if size[0] < 1029:
        body = (line_field(t, 'Od', seg(t, ['praca', 'prywatne', 'projekt'], 'praca')) + line_field(t, 'Do', chip(t, 'marta@example.com ✕'))
                + line_field(t, 'Temat', 'Umowa, wersja 3') + '<div style="flex:1;min-height:0;line-height:1.65;font-size:15px;padding-top:4px">Cześć Marta,<br><br>w załączniku wersja z 60 dniami wypowiedzenia.</div>'
                + f'<div style="display:flex;gap:8px;align-items:center">{button(t, "Załącz", "quiet")}{button(t, "Wyślij później", "quiet")}<span style="flex:1;text-align:right;font-size:12px;color:{t["ink2"]}">zapisane</span>{button(t, "Wyślij", "main", "⌘↩")}</div>')
        inner = card_head(t, 'Nowa wiadomość', button(t, 'Zamknij', 'quiet'), True) + f'<div style="flex:1;min-height:0;display:flex;flex-direction:column;gap:10px;padding:10px 20px 14px">{body}</div>'
        return shell(dark, f'<div style="flex:1;min-width:0;display:flex;flex-direction:column">{inner}</div>', '', dict(acc='praca', size=size))
    body = ('<strong style="font-size:15px">Nowa wiadomość</strong>' + line_field(t, 'Od', seg(t, ['praca', 'prywatne', 'projekt'], 'praca'))
            + line_field(t, 'Do', chip(t, 'marta@example.com ✕')) + line_field(t, 'DW', '') + line_field(t, 'Temat', 'Umowa, wersja 3')
            + f'<div style="min-height:{180 if size[1] > 600 else 80}px;line-height:1.65;font-size:15px;padding-top:4px">Cześć Marta,<br><br>w załączniku wersja z 60 dniami wypowiedzenia.<br><br>Pozdrawiam<br>K.</div>'
            + f'<div>{chip(t, ico("folder", 12) + "umowa-v3.pdf · 180 KB ✕")}</div>'
            + f'<div style="display:flex;gap:8px;align-items:center">{button(t, "Załącz", "quiet")}{button(t, "Wyślij później", "quiet", "⌘⇧↩")}<span style="flex:1;font-size:12px;color:{t["ink2"]};text-align:center">zapisane 9:41</span>{button(t, "Zamknij", "quiet", "Esc")}{button(t, "Wyślij", "main", "⌘↩")}</div>')
    return mail(dark, inbox_list(t), thread_pane(t), dict(size=size), over=scrim(t, dialog(t, body)))

def reply_pane(t, state, acc='praca'):
    head = card_head(t, 'Umowa z Norwidem: dwie poprawki', button(t, 'Archiwizuj') + button(t, 'Folder'))
    original = (f'<div style="font-size:15px;line-height:1.65">Cześć, prawnicy Norwida odesłali umowę. Termin wypowiedzenia chcą skrócić z 90 do 30 dni. Dasz znać do środy?</div>')
    text = 'Cześć Marta,<br><br>30 dni to za mało, proponuję 60. Kary zostawiamy.'
    banner = ''
    if state == 'agent':
        text += f'<br><br><span style="background:{t["f1"]};border-radius:4px;padding:1px 3px">Mogę to potwierdzić na czwartkowym spotkaniu.</span>'
        banner = f'{dot(t["main"])}<span style="flex:1">Agent dopisał zdanie</span>{button(t, "Cofnij", "quiet")}{button(t, "Zostaw")}'
    if state == 'conflict':
        banner = f'{dot(t["main"])}<span style="flex:1">Agent chciał zmienić ten akapit</span>{button(t, "Zobacz")}'
    bar = f'<div style="display:flex;align-items:center;gap:8px;min-height:28px;font-size:12px">{banner}</div>' if banner else ''
    box = (f'<div style="border-radius:14px;border:1px solid {t["line"]};padding:12px 14px;display:flex;flex-direction:column;gap:10px">'
           f'<span style="font-size:12px;color:{t["ink2"]}">Do: Marta Zielińska · od: {acc}</span><div style="font-size:15px;line-height:1.65;min-height:110px">{text}</div>{bar}'
           f'<div style="display:flex;gap:8px;align-items:center">{button(t, "Załącz", "quiet")}{button(t, "Wyślij później", "quiet", "⌘⇧↩")}<span style="flex:1;text-align:right;font-size:12px;color:{t["ink2"]}">zapisane</span>{button(t, "Wyślij", "main", "⌘↩")}</div></div>')
    return head + f'<div style="padding:24px 40px;display:flex;flex-direction:column;gap:16px;min-height:0;overflow:hidden">{original}{box}</div>'

def w_reply(dark, state):
    t = D if dark else L
    return mail(dark, inbox_list(t), reply_pane(t, state))

def w_undo(dark):
    t = D if dark else L
    return mail(dark, inbox_list(t), thread_pane(t), over=toast(t, 'Wysyłam za 7 s', button(t, 'Cofnij', 'normal', 'Z')))

def w_failed(dark):
    t = D if dark else L
    return mail(dark, inbox_list(t), thread_pane(t), over=toast(t, 'Gmail odrzucił. Szkic zapisany.', button(t, 'Ponów')))

# --- snooze and send later ----------------------------------------------------------
def picker(t, title, foot=''):
    opts = [('Później dzisiaj', '18:00'), ('Jutro', 'wt. 29 gru, 8:00'), ('W weekend', 'sob. 2 sty, 9:00'), ('Za tydzień', 'pon. 4 sty, 8:00'), ('Inny termin…', '')]
    rows = ''.join(f'<div style="display:flex;align-items:center;gap:10px;height:32px;border-radius:8px;padding:0 8px;background:{t["f1"] if i == 1 else "transparent"}">'
                   f'<span style="flex:1">{n}</span><span style="font-size:12px;color:{t["ink2"]}">{w}</span><kbd style="font:600 11px inherit;width:18px;text-align:center;border-radius:5px;background:{t["f1"]}">{i + 1}</kbd></div>' for i, (n, w) in enumerate(opts))
    return dialog(t, f'<strong style="font-size:15px">{title}</strong><div>{rows}</div>' + (note(t, foot) if foot else ''), 320)

def t_snooze(dark):
    t = D if dark else L
    return mail(dark, inbox_list(t), thread_pane(t), over=scrim(t, picker(t, 'Odłóż do'), True))

def t_later(dark):
    t = D if dark else L
    return mail(dark, inbox_list(t), reply_pane(t, '', 'projekt'), over=scrim(t, picker(t, 'Wyślij później', 'projekt bez workera: wyjdzie tylko przy włączonej aplikacji'), True))

def t_list(dark):
    t = D if dark else L
    def item(who, subj, when, sel=False):
        return (f'<div style="display:flex;flex-direction:column;gap:4px;justify-content:center;height:80px;flex:none;border-radius:14px;padding:0 12px;background:{t["f1"] if sel else "transparent"}">'
                f'<span style="display:flex;justify-content:space-between"><strong style="font-weight:600">{who}</strong><span style="font-size:12px;font-weight:600">{when}</span></span>'
                f'<span style="white-space:nowrap;overflow:hidden;text-overflow:ellipsis">{subj}</span></div>')
    left = card_head(t, 'Zaplanowane', seg(t, ['Odłożone', 'Zaplanowane'], 'Zaplanowane')) + '<div style="padding:10px;display:flex;flex-direction:column;gap:4px">' + item('Do: Marta Zielińska', 'Re: Umowa z Norwidem', 'jutro 8:00', True) + item('Do: Ola Kurek', 'Potwierdzenie przelewu', 'pon. 8:00') + '</div>'
    right = card_head(t, 'Re: Umowa z Norwidem', button(t, 'Edytuj') + button(t, 'Zmień termin') + button(t, 'Wyślij teraz')) + f'<div style="padding:32px 40px;font-size:15px;line-height:1.65">Cześć Marta,<br><br>30 dni to za mało, proponuję 60.</div>'
    return mail(dark, left, right)

# --- inbox with splits, empty, offline ------------------------------------------------
def i_splits(dark):
    t = D if dark else L
    return mail(dark, inbox_list(t), thread_pane(t))

def i_empty(dark):
    t = D if dark else L
    left = card_head(t, 'Klienci') + f'<div style="flex:1;display:flex;align-items:center;justify-content:center;flex-direction:column;gap:8px"><strong style="font-size:15px">Pusto</strong>{note(t, "Internal: 6 · Reszta: 3")}</div>'
    right = f'<div style="height:56px;flex:none;border-bottom:1px solid {t["line"]}"></div><div style="flex:1"></div>'
    count = g.SPLITS[0]
    g.SPLITS[0] = (count[0], count[1], 0)
    out = mail(dark, left, right)
    g.SPLITS[0] = count
    return out

def i_offline(dark):
    t = D if dark else L
    return mail(dark, inbox_list(t), thread_pane(t), dict(status=('Brak sieci. 3 zmiany czekają.', 'Ponów')))

def n_folder(dark):
    t = D if dark else L
    body = ('<strong style="font-size:15px">Nowy folder</strong>' + field(t, 'Kancelaria', 360) + seg(t, ['Etykieta', 'Folder'], 'Folder')
            + note(t, 'Na kontach:') + f'<div style="display:flex;gap:6px">{chip(t, dot(TINT["praca"]) + "praca ✓")}{chip(t, dot(TINT["projekt"]) + "projekt")}</div>'
            + f'<div style="display:flex;gap:8px;justify-content:flex-end">{button(t, "Anuluj", "quiet", "Esc")}{button(t, "Utwórz", "main", "↩")}</div>')
    return mail(dark, inbox_list(t), thread_pane(t), over=scrim(t, dialog(t, body, 400)))

def i_search(dark):
    t = D if dark else L
    bar = f'<div data-hdr style="display:flex;align-items:center;gap:8px;height:56px;flex:none;box-sizing:border-box;padding:0 10px;border-bottom:1px solid {t["line"]}"><span style="flex:1;min-width:0;display:flex">{field(t, "norwid umowa|", "100%")}</span>{button(t, "Zamknij", "quiet", "Esc")}</div>'
    hits = [('Marta Zielińska', 'Umowa z Norwidem: dwie poprawki', '9:42', 'Umowy'), ('Piotr Sowa', 'Norwid: harmonogram po uwagach', 'wczoraj', 'Odebrane'), ('Ja', 'Umowa ramowa Norwid, wersja 1', '12 lis', 'Zarchiwizowane')]
    rows = ''.join(f'<div style="display:flex;flex-direction:column;gap:4px;justify-content:center;height:80px;flex:none;border-radius:14px;padding:0 12px;background:{t["f1"] if i == 0 else "transparent"}">'
                   f'<span style="display:flex;justify-content:space-between"><strong style="font-weight:600">{w}</strong><span style="font-size:12px;color:{t["ink2"]}">{when}</span></span>'
                   f'<span style="white-space:nowrap;overflow:hidden;text-overflow:ellipsis">{subj}</span><span style="font-size:12px;color:{t["ink2"]}">{where}</span></div>' for i, (w, subj, when, where) in enumerate(hits))
    foot = f'<div style="padding:8px 20px">{note(t, "Treść tylko z 90 dni")}{button(t, "Szukaj też w Gmailu", "quiet", "⌘↩")}</div>'
    return mail(dark, bar + f'<div style="padding:10px;display:flex;flex-direction:column;gap:4px">{rows}</div>' + foot, thread_pane(t))

SMALL = (760, 520)

# name, title (with the stage that brings it), builder, dark too
BOARDS = [
    ('UOgolne', 'Ustawienia: Ogólne', s_general, False),
    ('UKonta', 'Ustawienia: Konta (dodanie i logowanie działa dziś)', s_accounts, True),
    ('UFoldery', 'Ustawienia: Foldery i etykiety (rodzaj działa dziś)', s_folders, False),
    ('UCzytanie', 'Ustawienia: Czytanie', s_reading, False),
    ('UPisanie', 'Ustawienia: Pisanie (etap 5)', s_writing, False),
    ('UAI', 'Ustawienia: AI i agent (etapy 4 i 5)', s_ai, False),
    ('UWorker', 'Ustawienia: Worker (etap 6)', s_worker, False),
    ('USkroty', 'Ustawienia: Skróty', s_keys, False),
    ('UDane', 'Ustawienia: Dane lokalne', s_data, False),
    ('FPusto', 'Pierwsze uruchomienie', f_empty, True),
    ('FCzekam', 'Logowanie w przeglądarce', f_waiting, False),
    ('FBlad', 'Logowanie odrzucone', f_failed, False),
    ('FSync', 'Pierwsza synchronizacja (działa dziś jako pasek w panelu)', f_sync, False),
    ('RSplit', 'Splity: edycja (etap 3)', split_editor, False),
    ('RLista', 'Reguły: lista, edytor, próba (etap 3)', rules, True),
    ('RAI', 'Reguła z warunkiem AI (etap 4)', lambda d: rules(d, True), False),
    ('RPrzeglad', 'Do przejrzenia (etap 4)', review, False),
    ('RDlaczego', 'Dlaczego to tu jest (etap 3)', why, False),
    ('PNowa', 'Nowa wiadomość (etap 5)', w_compose, True),
    ('PAgent', 'Odpowiedź, agent edytuje szkic (etap 5)', lambda d: w_reply(d, 'agent'), False),
    ('PKonflikt', 'Konflikt z agentem (etap 5)', lambda d: w_reply(d, 'conflict'), False),
    ('PCofnij', 'Cofnij wysyłkę (etap 5)', w_undo, False),
    ('PBlad', 'Nie wysłano (etap 5)', w_failed, False),
    ('OOdloz', 'Odłóż (etap 6)', t_snooze, False),
    ('OPozniej', 'Wyślij później, bez workera (etap 6)', t_later, False),
    ('OLista', 'Zaplanowane (etap 6)', t_list, False),
    ('ISplity', 'Inbox ze splitami (etap 3)', i_splits, True),
    ('IPusto', 'Pusty split (etap 3)', i_empty, False),
    ('IOffline', 'Brak sieci', i_offline, False),
    ('ISzukaj', 'Szukanie (działa dziś bez „też w Gmailu”)', i_search, False),
    ('UNowyFolder', 'Nowy folder lub etykieta', n_folder, False),
    ('MUstawienia', '760×520: ustawienia', lambda d: s_accounts(d, dict(size=SMALL)), False),
    ('MUstawieniaPanel', '760×520: ustawienia, panel jako szuflada', lambda d: s_accounts(d, dict(size=SMALL, drawer=True)), False),
    ('MRegula', '760×520: reguła (etap 3)', lambda d: rules(d, False, SMALL), False),
    ('MNowa', '760×520: nowa wiadomość (etap 5)', lambda d: w_compose(d, SMALL), False),
    ('XReguly', 'Najgorszy przypadek: długie nazwy, 5 kont (etap 3)', lambda d: rules(d, long=True), False),
]

if __name__ == '__main__':
    os.chdir(os.path.dirname(os.path.abspath(__file__)))
    os.makedirs('out', exist_ok=True)
    count = 0
    for name, title, build, both in BOARDS:
        for dark in ([False, True] if both else [False]):
            fn = name + ('Dark' if dark else '')
            body = build(dark)
            size = SMALL if name.startswith('M') else (1280, 800)
            open(f'out/{fn}.html', 'w').write(g.PAGE.format(t=H.escape(title), b=body))
            open(f'out/{fn}.dc.html', 'w').write(g.DC.format(t=H.escape(title), b=body, w=size[0], h=size[1]))
            count += 1
    print(count, 'boards')
