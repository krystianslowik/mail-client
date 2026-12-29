"""Context menu mocks: two directions, five targets, light and dark. `python3 gen.py` writes prototype.html."""
ICONS = {
    "reply": "M9 6 4 11l5 5M4 11h9a7 7 0 0 1 7 7", "replyAll": "M8 6 3 11l5 5M12 6l-5 5 5 5M7 11h7a7 7 0 0 1 7 7",
    "forward": "M15 6l5 5-5 5M20 11h-9a7 7 0 0 0-7 7", "archive": "M3 5h18v4H3zM5 9v10h14V9M10 13h4",
    "clock": "M12 3a9 9 0 1 0 0 18 9 9 0 0 0 0-18M12 7v5l3 2", "bell": "M6 16V10a6 6 0 0 1 12 0v6l2 2H4zM10 21h4",
    "folder": "M3 6h6l2 2h10v11H3z", "tag": "M3 3h8l10 10-8 8L3 11zM7.5 7.5h.01", "star": "M12 3l2.7 5.6 6.1.8-4.5 4.2 1.1 6-5.4-2.9-5.4 2.9 1.1-6-4.5-4.2 6.1-.8z",
    "mail": "M3 5h18v14H3zM3 6l9 7 9-7", "trash": "M4 7h16M9 7V4h6v3M6 7l1 13h10l1-13", "spam": "M8 3h8l5 5v8l-5 5H8l-5-5V8zM12 8v5M12 16h.01",
    "open": "M6 9l6 6 6-6", "pencil": "M4 20l4-1L19 8l-3-3L5 16z", "rule": "M4 7h10M18 7h2M4 17h4M12 17h8M16 5v4M10 15v4",
    "text": "M4 6h16M4 12h16M4 18h10", "copy": "M8 8h12v12H8zM16 8V4H4v12h4", "off": "M5 5l14 14M12 3a9 9 0 1 0 0 18 9 9 0 0 0 0-18",
}

def item(icon, title, key="", sub=False, danger=False, hover=False, new=False):
    return dict(icon=icon, title=title, key=key, sub=sub, danger=danger, hover=hover, new=new)

REPLY = [item("reply", "Reply", "R"), item("replyAll", "Reply all", "A"), item("forward", "Forward", "F")]
MENUS = [
    ("Thread", "Marta Zielinska · Contract: two fixes", ["archive", "clock", "mail", "trash"], [
        REPLY,
        [item("archive", "Archive", "E", hover=True), item("clock", "Snooze", "H", sub=True), item("bell", "Remind me", "W", sub=True),
         item("folder", "Move to", "V", sub=True), item("tag", "Labels", "L", sub=True), item("star", "Star", "*"), item("mail", "Mark as unread", "U")],
        [item("spam", "Report spam", "!"), item("trash", "Move to trash", "#", danger=True)]]),
    ("Selection", "3 marked rows", ["archive", "clock", "mail", "trash"], [
        [item("archive", "Archive 3", "E", hover=True), item("clock", "Snooze 3", "H", sub=True), item("folder", "Move to", "V", sub=True),
         item("tag", "Labels", "L", sub=True), item("star", "Star", "*"), item("mail", "Mark as read", "U")],
        [item("spam", "Report spam", "!"), item("trash", "Move 3 to trash", "#", danger=True)]]),
    ("Bundle", "GitHub · acme/web · 5 threads", [], [
        [item("open", "Open bundle", "␣", hover=True)],
        [item("archive", "Archive all 5", "E"), item("mail", "Mark all read", "U"), item("clock", "Snooze all", "H", sub=True)],
        [item("off", "Stop bundling this sender", "B"), item("trash", "Move all to trash", "#", danger=True)]]),
    ("Sidebar label", "Norwid", [], [
        [item("open", "Open", hover=True), item("mail", "Mark all read")],
        [item("folder", "Use as a folder"), item("rule", "New rule for this label…")],
        [item("pencil", "Rename…", new=True), item("trash", "Delete label…", danger=True, new=True)]]),
    ("Message", "One message in the thread", [], [
        REPLY,
        [item("text", "Show as text", hover=True), item("copy", "Copy address")],
        [item("off", "Unsubscribe")]]),
]

def svg(name):
    return f'<svg viewBox="0 0 24 24"><path d="{ICONS[name]}"/></svg>'

def menu(direction, label, quick, groups):
    rows = []
    if direction == "b" and quick:
        rows.append('<div class="quick">' + "".join(f"<span>{svg(q)}</span>" for q in quick) + "</div><hr>")
    if label == "Selection":
        rows.append('<div class="head">3 selected</div>')
    for index, group in enumerate(groups):
        if index:
            rows.append("<hr>")
        for i in group:
            cls = " ".join(c for c in ("row", "hover" if i["hover"] else "", "danger" if i["danger"] else "") if c)
            icon = svg(i["icon"]) if direction == "b" else ""
            new = '<em>new</em>' if i["new"] else ""
            tail = f'<kbd>{i["key"]}</kbd>' if direction == "b" and i["key"] else ""
            if i["sub"]:
                tail += '<b>›</b>'
            rows.append(f'<div class="{cls}">{icon}<i>{i["title"]}{new}</i>{tail}</div>')
    return f'<div class="menu {direction}">' + "".join(rows) + "</div>"

CSS = """
*{box-sizing:border-box;margin:0;padding:0}
body{font:13px/1 Inter,-apple-system,'Segoe UI',system-ui,sans-serif;width:1280px;padding:32px}
body{--bg:#eeebe3;--ink:rgba(14,15,16,.90);--ink2:rgba(14,15,16,.60);--line:rgba(14,15,16,.10);--menu:rgba(252,251,248,.97);--f1:rgba(14,15,16,.08);--red:#9e4336;background:var(--bg);color:var(--ink)}
body.dark{--bg:#2b2825;--ink:rgba(255,255,255,.88);--ink2:rgba(255,255,255,.60);--line:rgba(255,255,255,.11);--menu:rgba(38,41,39,.98);--f1:rgba(250,251,255,.13);--red:#e08a7c}
h1{font-size:18px;margin-bottom:6px}p{color:var(--ink2);margin-bottom:24px;line-height:1.5}
.board{display:flex;gap:18px;align-items:flex-start}.col{width:229px}
.col h2{font-size:12px;margin-bottom:4px}.col small{display:block;color:var(--ink2);height:30px;line-height:1.3}
.menu{width:229px;background:var(--menu);border:1px solid var(--line);box-shadow:0 12px 32px rgba(0,0,0,.22);padding:5px}
.menu.a{border-radius:7px}.menu.b{border-radius:14px;padding:6px}
.row{display:flex;align-items:center;gap:9px;height:24px;padding:0 9px;border-radius:5px}
.b .row{height:28px;border-radius:8px}
.row i{font-style:normal;flex:1;white-space:nowrap}.row b{font-weight:400;color:var(--ink2);font-size:15px}
.a .row.hover{background:#2f6fde;color:#fff}.a .row.hover b{color:#fff}
.b .row.hover{background:var(--f1)}.b .row.danger,.b .row.danger svg{color:var(--red)}
.head{color:var(--ink2);font-size:11px;font-weight:600;padding:5px 9px 6px}
hr{border:0;border-top:1px solid var(--line);margin:5px 9px}
svg{flex:none;width:15px;height:15px;fill:none;stroke:currentColor;stroke-width:1.7;stroke-linecap:round;stroke-linejoin:round;color:var(--ink2)}
kbd{font:500 10px ui-monospace,SFMono-Regular,Menlo,monospace;color:var(--ink2);background:var(--f1);border-radius:4px;min-width:17px;height:17px;display:inline-flex;align-items:center;justify-content:center;padding:0 4px}
.quick{display:grid;grid-template-columns:repeat(4,1fr);gap:4px}.quick span{height:34px;border-radius:9px;background:var(--f1);display:flex;align-items:center;justify-content:center}
.quick svg{color:var(--ink);width:17px;height:17px}
em{font-style:normal;font-size:9px;border:1px solid var(--line);border-radius:4px;padding:1px 3px;margin-left:6px;color:var(--ink2)}
"""
TITLES = {
    "a": ("A · System menu", "NSMenu as macOS draws it, without shortcuts, as Apple advises. Native keyboard and VoiceOver; the highlight follows the Mac's accent colour (blue by default)."),
    "b": ("B · Own menu", "The app's own panel: icons, keycaps, four quick actions on top, neutral highlight. More code, and keyboard and VoiceOver must be rebuilt."),
}

def page(direction, dark):
    title, note = TITLES[direction]
    cols = "".join(f'<div class="col"><h2>{name}</h2><small>{what}</small>{menu(direction, name, quick, groups)}</div>'
                   for name, what, quick, groups in MENUS)
    return f'<!doctype html><meta charset="utf-8"><style>{CSS}</style><body class="{"dark" if dark else ""}"><h1>{title}</h1><p>{note}</p><div class="board">{cols}</div>'

if __name__ == "__main__":
    import pathlib
    here = pathlib.Path(__file__).parent
    (here / "screens").mkdir(exist_ok=True)
    for direction in "ab":
        for mode in ("light", "dark"):
            (here / f"{direction}-{mode}.html").write_text(page(direction, mode == "dark"))
