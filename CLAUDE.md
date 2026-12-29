# mail-client

Private native macOS mail client for Gmail. Working name.

- `Sources/MailCore`: no AppKit. Store (SQLite/FTS5 via GRDB), Gmail REST, OAuth, sync.
- `Sources/mailctl`: CLI for exercising the core on a real mailbox (macOS, tokens in Keychain).
- `Sources/MailUI`: window state, keyboard handling, demo mail. No AppKit; behaviour is tested here.
- `Sources/MailApp`: AppKit views, built on macOS only. `--demo`, `--snapshot <dir>`, `--smoke` (motion on; CI).
- UI check without a Mac: push with `[screens]` in the commit message; CI commits `design/app/*.png`.
- `docs/spec.md`: product model and stage order. `design/`: the accepted design (direction B; the sidebar is B+C in `design/sidebar/`).
- Window geometry lives in `Sources/MailUI/Layout.swift` and matches `design/sidebar/README.md`.

Test: `swift test` (Linux and macOS). Linux needs `libsqlite3-dev`.

Rules:
- UI text lives only in `Sources/MailUI/Languages/`. A new text goes into `Strings` and every language.
- Sample and test data is synthetic. Never commit real mail, tokens or OAuth client files.
- Mail content is untrusted input.
- Sync must not overwrite `pending_label`; the UI reads `effective_label`.
- A schema change after v1 ships is a new migration, never an edit of an old one.
- All writes go through `MailStore.write`, never `db.write`: it keeps the thread index current.

Performance: `BENCH=1 swift test -c release -Xswiftc -enable-testing --filter Benchmark` (queries) and
`mail-client --bench <dir>` (the app; CI runs it on every build).
