import GRDB

enum Schema {
    static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1") { db in
            try db.execute(sql: """
            CREATE TABLE account (
              id TEXT PRIMARY KEY,
              email TEXT NOT NULL UNIQUE,
              needs_login INTEGER NOT NULL DEFAULT 0
            );
            CREATE TABLE sync_state (
              account_id TEXT PRIMARY KEY REFERENCES account(id) ON DELETE CASCADE,
              history_id TEXT,
              full_start_history_id TEXT,
              full_phase TEXT,
              full_page_token TEXT,
              generation INTEGER NOT NULL DEFAULT 0
            );
            CREATE TABLE message (
              rowid INTEGER PRIMARY KEY,
              account_id TEXT NOT NULL REFERENCES account(id) ON DELETE CASCADE,
              id TEXT NOT NULL,
              thread_id TEXT NOT NULL,
              date REAL NOT NULL,
              subject TEXT NOT NULL,
              snippet TEXT NOT NULL,
              message_id_header TEXT NOT NULL,
              reference_ids TEXT NOT NULL,
              list_id TEXT NOT NULL,
              list_unsubscribe TEXT NOT NULL,
              body_text TEXT,
              body_html TEXT,
              generation INTEGER NOT NULL,
              UNIQUE (account_id, id)
            );
            CREATE INDEX message_thread ON message(account_id, thread_id, date);
            CREATE TABLE participant (
              account_id TEXT NOT NULL,
              message_id TEXT NOT NULL,
              role TEXT NOT NULL,
              position INTEGER NOT NULL,
              email TEXT NOT NULL,
              name TEXT NOT NULL,
              PRIMARY KEY (account_id, message_id, role, position),
              FOREIGN KEY (account_id, message_id) REFERENCES message(account_id, id) ON DELETE CASCADE
            );
            CREATE INDEX participant_email ON participant(account_id, email);
            CREATE TABLE attachment (
              account_id TEXT NOT NULL,
              message_id TEXT NOT NULL,
              part_id TEXT NOT NULL,
              filename TEXT NOT NULL,
              mime_type TEXT NOT NULL,
              size INTEGER NOT NULL,
              attachment_id TEXT,
              PRIMARY KEY (account_id, message_id, part_id),
              FOREIGN KEY (account_id, message_id) REFERENCES message(account_id, id) ON DELETE CASCADE
            );
            CREATE TABLE label (
              account_id TEXT NOT NULL REFERENCES account(id) ON DELETE CASCADE,
              id TEXT NOT NULL,
              name TEXT NOT NULL,
              is_system INTEGER NOT NULL,
              kind TEXT NOT NULL DEFAULT 'label',
              PRIMARY KEY (account_id, id)
            );
            -- Server state only.
            CREATE TABLE message_label (
              account_id TEXT NOT NULL,
              message_id TEXT NOT NULL,
              label_id TEXT NOT NULL,
              PRIMARY KEY (account_id, message_id, label_id),
              FOREIGN KEY (account_id, message_id) REFERENCES message(account_id, id) ON DELETE CASCADE
            );
            CREATE INDEX message_label_label ON message_label(label_id, account_id, message_id);
            -- Local changes not yet accepted by Gmail. Latest change per (message, label) wins.
            CREATE TABLE pending_label (
              seq INTEGER PRIMARY KEY AUTOINCREMENT,
              account_id TEXT NOT NULL,
              message_id TEXT NOT NULL,
              label_id TEXT NOT NULL,
              present INTEGER NOT NULL,
              UNIQUE (account_id, message_id, label_id),
              FOREIGN KEY (account_id, message_id) REFERENCES message(account_id, id) ON DELETE CASCADE
            );
            -- What the UI shows: server state plus pending changes. Sync never touches pending_label.
            CREATE VIEW effective_label AS
              SELECT ml.account_id, ml.message_id, ml.label_id FROM message_label ml
                WHERE NOT EXISTS (SELECT 1 FROM pending_label p WHERE p.account_id = ml.account_id
                  AND p.message_id = ml.message_id AND p.label_id = ml.label_id)
              UNION ALL
              SELECT account_id, message_id, label_id FROM pending_label WHERE present = 1;
            CREATE VIRTUAL TABLE message_fts USING fts5(content, tokenize = 'unicode61');
            CREATE TRIGGER message_fts_delete AFTER DELETE ON message BEGIN
              DELETE FROM message_fts WHERE rowid = old.rowid;
            END;
            """)
        }
        migrator.registerMigration("v2") { db in
            try db.execute(sql: """
            ALTER TABLE attachment ADD COLUMN content_id TEXT NOT NULL DEFAULT '';
            -- Changes Gmail refused for good. The UI returns to server state and shows them.
            CREATE TABLE push_failure (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              account_id TEXT NOT NULL REFERENCES account(id) ON DELETE CASCADE,
              message_id TEXT NOT NULL,
              reason TEXT NOT NULL
            );
            """)
        }
        migrator.registerMigration("v3") { db in
            // Colour and symbol of an account come from its slot, so they never move to another account.
            try db.execute(sql: """
            ALTER TABLE account ADD COLUMN slot INTEGER NOT NULL DEFAULT 0;
            UPDATE account SET slot = (SELECT COUNT(*) FROM account a WHERE a.rowid < account.rowid);
            """)
        }
        return migrator
    }
}
