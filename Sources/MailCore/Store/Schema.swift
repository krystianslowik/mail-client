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
        migrator.registerMigration("v4") { db in
            // Lists and counts read these instead of grouping the whole mailbox every time.
            try db.execute(sql: """
            -- Threads with at least one message outside spam and trash.
            CREATE TABLE thread (
              account_id TEXT NOT NULL REFERENCES account(id) ON DELETE CASCADE,
              thread_id TEXT NOT NULL,
              latest REAL NOT NULL,
              latest_id TEXT NOT NULL,
              total INTEGER NOT NULL,
              PRIMARY KEY (account_id, thread_id)
            ) WITHOUT ROWID;
            CREATE INDEX thread_latest ON thread(account_id, latest DESC);
            -- Labels on any message of such a thread.
            CREATE TABLE thread_label (
              account_id TEXT NOT NULL,
              thread_id TEXT NOT NULL,
              label_id TEXT NOT NULL,
              latest REAL NOT NULL,
              PRIMARY KEY (account_id, thread_id, label_id),
              FOREIGN KEY (account_id, thread_id) REFERENCES thread(account_id, thread_id) ON DELETE CASCADE
            ) WITHOUT ROWID;
            CREATE INDEX thread_label_latest ON thread_label(account_id, label_id, latest DESC);

            -- Unread threads per label, including INBOX, so counting costs nothing.
            CREATE TABLE label_unread (
              account_id TEXT NOT NULL REFERENCES account(id) ON DELETE CASCADE,
              label_id TEXT NOT NULL,
              total INTEGER NOT NULL,
              PRIMARY KEY (account_id, label_id)
            ) WITHOUT ROWID;

            -- An outer upsert or OR REPLACE overrides OR IGNORE here, hence NOT EXISTS below.
            -- Threads touched by the running write. Recomputed once, before it commits.
            CREATE TABLE thread_dirty (
              account_id TEXT NOT NULL,
              thread_id TEXT NOT NULL,
              PRIMARY KEY (account_id, thread_id)
            ) WITHOUT ROWID;
            CREATE TRIGGER dirty_message_insert AFTER INSERT ON message BEGIN
              INSERT INTO thread_dirty SELECT new.account_id, new.thread_id
                WHERE NOT EXISTS (SELECT 1 FROM thread_dirty WHERE account_id = new.account_id AND thread_id = new.thread_id);
            END;
            CREATE TRIGGER dirty_message_update AFTER UPDATE OF thread_id, date ON message BEGIN
              INSERT INTO thread_dirty SELECT old.account_id, old.thread_id
                WHERE NOT EXISTS (SELECT 1 FROM thread_dirty WHERE account_id = old.account_id AND thread_id = old.thread_id);
              INSERT INTO thread_dirty SELECT new.account_id, new.thread_id
                WHERE NOT EXISTS (SELECT 1 FROM thread_dirty WHERE account_id = new.account_id AND thread_id = new.thread_id);
            END;
            CREATE TRIGGER dirty_message_delete AFTER DELETE ON message BEGIN
              INSERT INTO thread_dirty SELECT old.account_id, old.thread_id
                WHERE NOT EXISTS (SELECT 1 FROM thread_dirty WHERE account_id = old.account_id AND thread_id = old.thread_id);
            END;
            """)
            for (table, event, row) in [
                ("message_label", "INSERT", "new"), ("message_label", "DELETE", "old"),
                ("pending_label", "INSERT", "new"), ("pending_label", "UPDATE", "new"),
                ("pending_label", "DELETE", "old"),
            ] {
                try db.execute(sql: """
                    CREATE TRIGGER dirty_\(table)_\(event) AFTER \(event) ON \(table) BEGIN
                      INSERT INTO thread_dirty SELECT account_id, thread_id FROM message m
                        WHERE account_id = \(row).account_id AND id = \(row).message_id AND NOT EXISTS (SELECT 1
                        FROM thread_dirty d WHERE d.account_id = m.account_id AND d.thread_id = m.thread_id);
                    END
                    """)
            }
            try db.execute(sql: "INSERT INTO thread_dirty SELECT DISTINCT account_id, thread_id FROM message")
            try ThreadIndex.flush(db)
        }
        migrator.registerMigration("v5") { db in
            try db.execute(sql: """
            ALTER TABLE message ADD COLUMN auto_submitted TEXT NOT NULL DEFAULT '';
            ALTER TABLE message ADD COLUMN precedence TEXT NOT NULL DEFAULT '';
            -- Mail being written. Local content wins over Gmail while version > synced_version.
            CREATE TABLE draft (
              id TEXT PRIMARY KEY,
              account_id TEXT NOT NULL REFERENCES account(id) ON DELETE CASCADE,
              thread_id TEXT,
              recipients TEXT NOT NULL,
              subject TEXT NOT NULL,
              body TEXT NOT NULL,
              quote TEXT NOT NULL,
              in_reply_to TEXT NOT NULL,
              reference_ids TEXT NOT NULL,
              rfc_message_id TEXT NOT NULL,
              gmail_draft_id TEXT,
              gmail_message_id TEXT,
              state TEXT NOT NULL DEFAULT 'editing',
              send_at REAL,
              claimed_at REAL,
              error TEXT,
              version INTEGER NOT NULL DEFAULT 1,
              synced_version INTEGER NOT NULL DEFAULT 0,
              updated REAL NOT NULL
            );
            CREATE TABLE draft_attachment (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              draft_id TEXT NOT NULL REFERENCES draft(id) ON DELETE CASCADE,
              filename TEXT NOT NULL,
              mime_type TEXT NOT NULL,
              data BLOB NOT NULL
            );
            -- Discarded drafts that Gmail still has.
            CREATE TABLE draft_deletion (
              account_id TEXT NOT NULL REFERENCES account(id) ON DELETE CASCADE,
              gmail_draft_id TEXT NOT NULL,
              PRIMARY KEY (account_id, gmail_draft_id)
            );
            """)
        }
        migrator.registerMigration("v6") { db in
            // How the owner wants an account shown and signed. Empty and NULL mean the default.
            try db.execute(sql: """
            ALTER TABLE account ADD COLUMN name TEXT NOT NULL DEFAULT '';
            ALTER TABLE account ADD COLUMN color INTEGER;
            ALTER TABLE account ADD COLUMN symbol INTEGER;
            ALTER TABLE account ADD COLUMN signature TEXT NOT NULL DEFAULT '';
            """)
        }
        migrator.registerMigration("v7") { db in
            // The message whose attachments a forward still waits for. Such a draft cannot be sent.
            try db.execute(sql: "ALTER TABLE draft ADD COLUMN awaiting TEXT")
        }
        migrator.registerMigration("v8") { db in
            try db.execute(sql: """
            CREATE TABLE rule (id TEXT PRIMARY KEY, position INTEGER NOT NULL, body TEXT NOT NULL);
            CREATE TABLE split (id TEXT PRIMARY KEY, position INTEGER NOT NULL, body TEXT NOT NULL);
            CREATE TABLE resort (id INTEGER PRIMARY KEY AUTOINCREMENT);
            -- Messages that arrived, for the rules. A row stays when done, so a replayed history does nothing.
            CREATE TABLE rule_queue (
              account_id TEXT NOT NULL REFERENCES account(id) ON DELETE CASCADE,
              message_id TEXT NOT NULL,
              done INTEGER NOT NULL DEFAULT 0,
              PRIMARY KEY (account_id, message_id)
            ) WITHOUT ROWID;
            CREATE INDEX rule_queue_open ON rule_queue(account_id) WHERE done = 0;
            CREATE TABLE change_log (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              account_id TEXT NOT NULL REFERENCES account(id) ON DELETE CASCADE,
              thread_id TEXT NOT NULL,
              date REAL NOT NULL,
              source TEXT NOT NULL,
              rule_id TEXT,
              batch TEXT NOT NULL,
              body TEXT NOT NULL
            );
            CREATE INDEX change_log_thread ON change_log(account_id, thread_id);
            -- NULL outside the inbox, so the index holds the inbox only; '' when no split takes the thread.
            ALTER TABLE thread ADD COLUMN split TEXT;
            CREATE INDEX thread_split ON thread(account_id, split, latest DESC) WHERE split IS NOT NULL;
            -- Set while a full sync replaces an expired history: mail newer than this goes to the rules.
            ALTER TABLE sync_state ADD COLUMN rules_since REAL;
            -- A model may read the mail of an account only when its owner says so.
            ALTER TABLE account ADD COLUMN ai INTEGER NOT NULL DEFAULT 0;
            CREATE TABLE setting (key TEXT PRIMARY KEY, value TEXT NOT NULL);
            -- An agent on this Mac may read and draft in an account only when its owner says so.
            ALTER TABLE account ADD COLUMN agent INTEGER NOT NULL DEFAULT 0;
            CREATE TABLE agent_log (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              date REAL NOT NULL,
              tool TEXT NOT NULL,
              account_id TEXT NOT NULL,
              target TEXT NOT NULL
            );
            CREATE TABLE ai_queue (
              account_id TEXT NOT NULL REFERENCES account(id) ON DELETE CASCADE,
              message_id TEXT NOT NULL,
              attempts INTEGER NOT NULL DEFAULT 0,
              done INTEGER NOT NULL DEFAULT 0,
              PRIMARY KEY (account_id, message_id)
            ) WITHOUT ROWID;
            CREATE TABLE ai_verdict (
              account_id TEXT NOT NULL REFERENCES account(id) ON DELETE CASCADE,
              message_id TEXT NOT NULL,
              question TEXT NOT NULL,
              model TEXT NOT NULL,
              answer TEXT NOT NULL,
              PRIMARY KEY (account_id, message_id, question, model)
            ) WITHOUT ROWID;
            CREATE TABLE ai_review (
              account_id TEXT NOT NULL REFERENCES account(id) ON DELETE CASCADE,
              thread_id TEXT NOT NULL,
              message_id TEXT NOT NULL,
              rule_id TEXT NOT NULL,
              PRIMARY KEY (account_id, message_id, rule_id)
            ) WITHOUT ROWID;
            CREATE TABLE ai_usage (month TEXT PRIMARY KEY, microusd INTEGER NOT NULL);
            CREATE TABLE snooze (
              account_id TEXT NOT NULL REFERENCES account(id) ON DELETE CASCADE,
              thread_id TEXT NOT NULL,
              wake_at REAL NOT NULL,
              worker_job TEXT,
              PRIMARY KEY (account_id, thread_id)
            ) WITHOUT ROWID;
            -- A job the worker has, and this Mac does not send or wake behind its back.
            ALTER TABLE draft ADD COLUMN worker_job TEXT;
            ALTER TABLE account ADD COLUMN worker INTEGER NOT NULL DEFAULT 0;
            CREATE TABLE worker_cancel (account_id TEXT NOT NULL, job_id TEXT NOT NULL, PRIMARY KEY (account_id, job_id));
            CREATE TRIGGER draft_dropped AFTER DELETE ON draft WHEN old.worker_job IS NOT NULL BEGIN
              INSERT OR IGNORE INTO worker_cancel (account_id, job_id) VALUES (old.account_id, old.worker_job);
            END;
            -- Whatever ends a snooze here, the worker must hear of it.
            CREATE TRIGGER snooze_dropped AFTER DELETE ON snooze WHEN old.worker_job IS NOT NULL BEGIN
              INSERT OR IGNORE INTO worker_cancel (account_id, job_id) VALUES (old.account_id, old.worker_job);
            END;
            """)
        }
        migrator.registerMigration("v9") { db in
            // Full syncs used to leave spam and trash out of the listing; 0 asks for them once.
            try db.execute(sql: """
            ALTER TABLE sync_state ADD COLUMN bins_listed INTEGER NOT NULL DEFAULT 0;
            UPDATE sync_state SET full_page_token = NULL;
            -- Binned messages no longer lend their labels to the thread.
            INSERT INTO thread_dirty
              SELECT DISTINCT m.account_id, m.thread_id FROM (
                SELECT account_id, message_id FROM message_label WHERE label_id IN ('SPAM', 'TRASH')
                UNION SELECT account_id, message_id FROM pending_label WHERE label_id IN ('SPAM', 'TRASH')
              ) b CROSS JOIN message m ON m.account_id = b.account_id AND m.id = b.message_id
              WHERE NOT EXISTS (SELECT 1 FROM thread_dirty d WHERE d.account_id = m.account_id AND d.thread_id = m.thread_id);
            """)
            try ThreadIndex.flush(db)
        }
        migrator.registerMigration("v10") { db in
            // 0: the stored parts may be incomplete, and whoever needs them all asks again.
            try db.execute(sql: """
            ALTER TABLE message ADD COLUMN parts_complete INTEGER NOT NULL DEFAULT 0;
            ALTER TABLE message ADD COLUMN calendar_method TEXT NOT NULL DEFAULT '';
            """)
        }
        // What accounts that are not Gmail need. Gmail leaves the new tables empty.
        migrator.registerMigration("v11") { db in
            try db.execute(sql: """
            ALTER TABLE account ADD COLUMN kind TEXT NOT NULL DEFAULT 'gmail';
            -- JSON of ServerSettings. No secrets.
            ALTER TABLE account ADD COLUMN settings TEXT NOT NULL DEFAULT '';
            ALTER TABLE label ADD COLUMN local INTEGER NOT NULL DEFAULT 0;
            -- A folder of the server. `id` is its path (IMAP) or its id (Graph).
            CREATE TABLE mailbox (
              account_id TEXT NOT NULL REFERENCES account(id) ON DELETE CASCADE,
              id TEXT NOT NULL,
              name TEXT NOT NULL,
              role TEXT NOT NULL DEFAULT '',
              delimiter TEXT NOT NULL DEFAULT '',
              uid_validity INTEGER NOT NULL DEFAULT 0,
              uid_next INTEGER NOT NULL DEFAULT 0,
              highest_modseq INTEGER NOT NULL DEFAULT 0,
              cursor TEXT,
              page_token TEXT,
              PRIMARY KEY (account_id, id)
            ) WITHOUT ROWID;
            -- Where the server has a message. One message may be in several places. No foreign key
            -- to message: a place is noted before the message itself is stored.
            CREATE TABLE message_location (
              account_id TEXT NOT NULL REFERENCES account(id) ON DELETE CASCADE,
              message_id TEXT NOT NULL,
              mailbox_id TEXT NOT NULL,
              uid_validity INTEGER NOT NULL DEFAULT 0,
              uid INTEGER NOT NULL DEFAULT 0,
              remote_id TEXT NOT NULL DEFAULT '',
              change_key TEXT NOT NULL DEFAULT '',
              flags TEXT NOT NULL DEFAULT '',
              rfc_id TEXT NOT NULL DEFAULT '',
              generation INTEGER NOT NULL DEFAULT 0,
              PRIMARY KEY (account_id, mailbox_id, uid_validity, uid, remote_id)
            ) WITHOUT ROWID;
            CREATE INDEX message_location_message ON message_location(account_id, message_id);
            CREATE INDEX message_location_rfc ON message_location(account_id, rfc_id) WHERE rfc_id <> '';
            CREATE TRIGGER message_location_delete AFTER DELETE ON message BEGIN
              DELETE FROM message_location WHERE account_id = old.account_id AND message_id = old.id;
            END;
            CREATE INDEX message_header ON message(account_id, message_id_header) WHERE message_id_header <> '';
            -- Which thread each Message-ID seen or referred to belongs to.
            CREATE TABLE thread_ref (
              account_id TEXT NOT NULL REFERENCES account(id) ON DELETE CASCADE,
              rfc_id TEXT NOT NULL,
              thread_id TEXT NOT NULL,
              PRIMARY KEY (account_id, rfc_id)
            ) WITHOUT ROWID;
            CREATE INDEX thread_ref_thread ON thread_ref(account_id, thread_id);
            """)
        }
        // "Remind me if nobody replies". Local only: no server or worker hears of it.
        migrator.registerMigration("v12") { db in
            try db.execute(sql: """
            -- The wait chosen for a message not sent yet: a FollowUpDelay code, and whom of To (empty: any).
            ALTER TABLE draft ADD COLUMN follow_up TEXT NOT NULL DEFAULT '';
            ALTER TABLE draft ADD COLUMN follow_up_from TEXT NOT NULL DEFAULT '';
            CREATE TABLE follow_up (
              account_id TEXT NOT NULL REFERENCES account(id) ON DELETE CASCADE,
              id TEXT NOT NULL,
              -- Empty until the sent copy of a new message has synced.
              thread_id TEXT NOT NULL DEFAULT '',
              rfc_id TEXT NOT NULL DEFAULT '',
              subject TEXT NOT NULL DEFAULT '',
              since REAL NOT NULL,
              due REAL NOT NULL,
              -- Lower-cased addresses, one per line. Only they can end the wait by answering.
              awaited TEXT NOT NULL,
              fired_at REAL,
              PRIMARY KEY (account_id, id)
            ) WITHOUT ROWID;
            CREATE INDEX follow_up_thread ON follow_up(account_id, thread_id);
            """)
        }
        // "Loose ends": what is not finished. Derived from the mail, except what the owner closed.
        migrator.registerMigration("v13") { db in
            try db.execute(sql: """
            CREATE TABLE loose_end (
              account_id TEXT NOT NULL REFERENCES account(id) ON DELETE CASCADE,
              thread_id TEXT NOT NULL,
              kind TEXT NOT NULL,
              since REAL NOT NULL,
              due REAL,
              amount TEXT,
              PRIMARY KEY (account_id, thread_id)
            ) WITHOUT ROWID;
            -- Closed until a message newer than `latest`. whole = 0: a day to keep stays open.
            CREATE TABLE loose_end_closed (
              account_id TEXT NOT NULL REFERENCES account(id) ON DELETE CASCADE,
              thread_id TEXT NOT NULL,
              latest REAL NOT NULL,
              whole INTEGER NOT NULL,
              PRIMARY KEY (account_id, thread_id)
            ) WITHOUT ROWID;
            CREATE TABLE due_told (
              account_id TEXT NOT NULL REFERENCES account(id) ON DELETE CASCADE,
              thread_id TEXT NOT NULL,
              due REAL NOT NULL,
              PRIMARY KEY (account_id, thread_id, due)
            ) WITHOUT ROWID;
            -- Addresses the owner has sent from: an account may have several.
            CREATE TABLE own_address (
              account_id TEXT NOT NULL REFERENCES account(id) ON DELETE CASCADE,
              email TEXT NOT NULL,
              PRIMARY KEY (account_id, email)
            ) WITHOUT ROWID;
            CREATE INDEX own_address_email ON own_address(email);
            INSERT OR IGNORE INTO own_address
              SELECT l.account_id, p.email FROM message_label l CROSS JOIN participant p
                ON p.account_id = l.account_id AND p.message_id = l.message_id AND p.role = 'from'
              WHERE l.label_id = 'SENT' AND p.email <> '';
            -- A body that comes later may say more than the first words did.
            CREATE TRIGGER dirty_message_body AFTER UPDATE OF body_text, body_html ON message
              WHEN old.body_text IS NOT new.body_text OR old.body_html IS NOT new.body_html BEGIN
              INSERT INTO thread_dirty SELECT new.account_id, new.thread_id
                WHERE NOT EXISTS (SELECT 1 FROM thread_dirty WHERE account_id = new.account_id AND thread_id = new.thread_id);
            END;
            INSERT INTO thread_dirty SELECT account_id, thread_id FROM thread t
              WHERE latest > CAST(strftime('%s', 'now') AS REAL) - 120 * 86400
                AND NOT EXISTS (SELECT 1 FROM thread_dirty d WHERE d.account_id = t.account_id AND d.thread_id = t.thread_id);
            """)
            try ThreadIndex.flush(db)
        }
        // Which companies take part in a thread. Derived from the mail.
        migrator.registerMigration("v14") { db in
            try db.execute(sql: """
            CREATE TABLE thread_company (
              account_id TEXT NOT NULL REFERENCES account(id) ON DELETE CASCADE,
              thread_id TEXT NOT NULL,
              domain TEXT NOT NULL,
              latest REAL NOT NULL,
              -- Somebody there wrote, not a machine.
              person INTEGER NOT NULL,
              -- The owner wrote to them.
              sent INTEGER NOT NULL,
              PRIMARY KEY (account_id, thread_id, domain)
            ) WITHOUT ROWID;
            CREATE INDEX thread_company_domain ON thread_company(domain, latest DESC);
            CREATE INDEX thread_company_latest ON thread_company(latest, domain, account_id);
            CREATE INDEX thread_company_person ON thread_company(domain) WHERE person = 1;
            CREATE INDEX thread_company_sent ON thread_company(domain) WHERE sent = 1;
            """)
            try db.execute(sql: """
            -- What the model read in a message. NULL body: it failed.
            CREATE TABLE loose_end_read (
              account_id TEXT NOT NULL,
              message_id TEXT NOT NULL,
              body TEXT,
              attempts INTEGER NOT NULL DEFAULT 0,
              PRIMARY KEY (account_id, message_id),
              FOREIGN KEY (account_id, message_id) REFERENCES message(account_id, id) ON DELETE CASCADE
            ) WITHOUT ROWID;
            ALTER TABLE loose_end ADD COLUMN action TEXT NOT NULL DEFAULT '';
            """)
            for row in try Row.fetchAll(db, sql: "SELECT account_id, thread_id FROM thread") {
                try CompanyIndex.update(db, ThreadKey(row["account_id"], row["thread_id"]))
            }
        }
        // A reply leaves from the address the mail came to. Empty: the account's own.
        migrator.registerMigration("v15") { db in
            try db.execute(sql: "ALTER TABLE draft ADD COLUMN sender TEXT NOT NULL DEFAULT ''")
        }
        // Promises are looked for too, in mail that is here already. What the model read is asked again.
        migrator.registerMigration("v16") { db in
            try db.execute(sql: """
            DELETE FROM loose_end_read;
            INSERT INTO thread_dirty SELECT account_id, thread_id FROM thread t
              WHERE latest > CAST(strftime('%s', 'now') AS REAL) - 120 * 86400
                AND NOT EXISTS (SELECT 1 FROM thread_dirty d WHERE d.account_id = t.account_id AND d.thread_id = t.thread_id);
            """)
            try ThreadIndex.flush(db)
        }
        // Answers written ahead, one per thread, for its mail of `since`.
        migrator.registerMigration("v17") { db in
            try db.execute(sql: """
            CREATE TABLE reply_proposal (
              account_id TEXT NOT NULL REFERENCES account(id) ON DELETE CASCADE,
              thread_id TEXT NOT NULL,
              since REAL NOT NULL,
              body TEXT NOT NULL,
              attempts INTEGER NOT NULL DEFAULT 0,
              PRIMARY KEY (account_id, thread_id)
            ) WITHOUT ROWID;
            """)
        }
        // A full listing had dropped the names of files from the search text.
        migrator.registerMigration("v18") { db in
            try db.execute(sql: """
            -- From what each thread was last judged, so that reading a mail does not read its words again.
            CREATE TABLE loose_judged (
              account_id TEXT NOT NULL REFERENCES account(id) ON DELETE CASCADE,
              thread_id TEXT NOT NULL,
              version INTEGER NOT NULL,
              mark TEXT NOT NULL,
              PRIMARY KEY (account_id, thread_id)
            ) WITHOUT ROWID;
            -- When a thread was put back in the inbox: tidying by age counts from then.
            CREATE TABLE inbox_return (
              account_id TEXT NOT NULL REFERENCES account(id) ON DELETE CASCADE,
              thread_id TEXT NOT NULL,
              at REAL NOT NULL,
              PRIMARY KEY (account_id, thread_id)
            ) WITHOUT ROWID;
            """)
            try db.execute(sql: "CREATE TABLE written_ahead (draft_id TEXT PRIMARY KEY, body TEXT NOT NULL) WITHOUT ROWID")
            try db.execute(sql: """
            CREATE TABLE binned_from (
              account_id TEXT NOT NULL,
              message_id TEXT NOT NULL,
              mailbox_id TEXT NOT NULL,
              PRIMARY KEY (account_id, message_id),
              FOREIGN KEY (account_id, message_id) REFERENCES message(account_id, id) ON DELETE CASCADE
            ) WITHOUT ROWID;
            """)
            for row in try Int64.fetchAll(db, sql: """
                SELECT DISTINCT m.rowid FROM attachment a CROSS JOIN message m ON m.account_id = a.account_id AND m.id = a.message_id
                WHERE a.filename <> ''
                """) { try MailStore.index(db, row) }
        }
        return migrator
    }
}
