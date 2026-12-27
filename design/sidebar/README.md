# Sidebar: three directions

Status: B+C chosen. The first build (`SBCFirst`) is in the app; screenshots in `design/app/`.

- A, account spaces: account tiles on top tint the whole window; one list below (splits, folders, companies, rest).
- B, rail and panel: accounts in a narrow rail, their content in a panel next to it.
- C, work first: splits as tiles, companies and folders below, account card at the bottom.

In all three: labels are one section (`engagements-fde` is a nested group inside it), rules and the review queue
are named rows, mailbox and account are different controls (only one row looks selected), folders and labels look
different, each account has its own tint (no blue) and symbol.

Only direction A has the extra states (`SA*`): all accounts, worst case, closed sections, drag onto a folder,
login needed, first sync, 760x520 drawer.

## B+C (`SBC*`): measured spec

Account rail from B, work-first panel from C. All values in points.

| What | Value |
| --- | --- |
| panel : list : thread | 1 : 1.618 : 2.618 at 1280 wide: 229, 371, 600. Wider windows grow only the thread (text 720 max) |
| sidebar | 289 = rail 48 + 4 + panel 229 + 8; window inset 10 |
| sidebar as a column | only when the card keeps 720, so from 1029 wide; below that `[` opens a drawer |
| list when narrower | card / 2.618, never under 320 |
| head band | 56, shared with the list header: window buttons, icons and list title centred at y=38; panel top at y=66 |
| edges inside the panel | 16 (icons, titles, headings, tiles), 40 (row text, nested mark), right 16 (counts, chevrons) |
| rows | 28 high, corner 8 (= half - 6 = panel 16 - inset 8), 2 apart |
| tiles | 56 high, corner 8, 4 apart, only Klienci, Internal, Reszta |
| account slots | 40, corner 14, mark 28 with corner 8, first one centred on the account title, gear on the last row |
| spacing | 2, 4, 8, 16. The golden ratio sets the three columns and nothing else |

Secondary text on the panel: 4.57:1 light, 5.63:1 dark (worst account tint). Tiles carry primary text only.

The first build shows `SBCFirst`: no tiles, rules, review queue or compose until they work.

For the build: the real window buttons sit about 14 from the top, so they have to be moved to y=38, and CI
screenshots do not draw them; log their frames. Text widths here are Inter, the app uses SF.

    python3 gen_sidebar.py && python3 gen_bc.py && node render.js && node measure.js

Drawn here but not working in the app yet: compose, splits, rules, review queue, snooze, send later.

