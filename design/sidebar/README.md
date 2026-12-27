# Sidebar: three directions

Status: waiting for a choice. Nothing is built.

- A, account spaces: account tiles on top tint the whole window; one list below (splits, folders, companies, rest).
- B, rail and panel: accounts in a narrow rail, their content in a panel next to it.
- C, work first: splits as tiles, companies and folders below, account card at the bottom.

In all three: labels are one section (`engagements-fde` is a nested group inside it), rules and the review queue
are named rows, mailbox and account are different controls (only one row looks selected), folders and labels look
different, each account has its own tint (no blue) and symbol.

Only direction A has the extra states (`SA*`): all accounts, worst case, closed sections, drag onto a folder,
login needed, first sync, 760x520 drawer.

B+C (`SBC*`): account rail from B, work-first panel from C. Three work splits are tiles, the other splits are rows.
The panel shows five companies and three flat labels, then "Jeszcze N".

Drawn here but not working in the app yet: compose, splits, rules, review queue, snooze, send later.

    python3 gen_sidebar.py && node render.js
