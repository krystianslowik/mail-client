# Providers

One account is one server behind `MailProvider` (`Sources/MailCore/Providers/MailProvider.swift`).
Gmail (`Gmail/GmailProvider.swift`) is the first, Microsoft 365 and Outlook.com through Graph
(`Microsoft/GraphProvider.swift`) the second. IMAP with SMTP plugs in the same way. `Tests/MailCoreTests/ProviderTests.swift` has a small provider with folders and
changing ids.

## What to do

1. Write the provider in `MailCore`, conforming to `MailProvider`. It is `Sendable`, and sync, body
   loading and attachments call it at the same time: keep the connection in an actor.
2. Register it in `Providers.make` (`Providers/Providers.swift`). The app and `mailctl` use only that.
3. Add the account: `store.addAccount(id:email:kind:server:)`, with `id` the lower-cased address.
   Then the sign-in in `AppController.addAccount`, `FirstRunView` and `mailctl login`, and its texts
   in `Sources/MailUI/Languages/`. Today all three add Gmail only.
4. Secrets go to the Keychain through `TokenStore`, keyed by the account id (a second one, such as
   another SMTP password, under `id#smtp`; delete it where `AppController` removes an account).
   `ServerSettings` (stored in `account.settings`) holds hosts, ports and user names, never secrets.
5. No schema change. v11 has `account.kind`/`settings`, `mailbox`, `message_location`, `thread_ref`
   and `label.local`.

## IMAP

`IMAP/IMAPProvider.swift` (SwiftNIO and NIOSSL: TLS and STARTTLS on Linux and macOS). Folder roles are
in `mailbox.role`: SPECIAL-USE first, then what the owner chose at sign-in (`IMAPSetup`). A folder's
label id is `imap:` and its wire name. Cursor: UIDVALIDITY, UIDNEXT and HIGHESTMODSEQ per mailbox;
QRESYNC when offered, else UID and flags compared. Messages without a Message-ID are matched by a
hash of Date, From, Subject and size. Polled every minute; no IDLE. Without UIDPLUS a removed message
stays marked `\Deleted` (never a plain EXPUNGE) and is treated as gone.
Test against real servers with `scripts/imap-test.sh`.

## Capabilities

`ProviderKind.capabilities` is the most a kind can do. What one server lacks (no junk folder, say)
goes in `ServerSettings.missing` when the account is added. The window reads `Account.capabilities`;
the engine reads `MailProvider.capabilities`. Return the account's from the provider. `worker`,
`serverSignature`, `webLink` and `colleaguePhotos` are Gmail only. The worker itself takes
`WorkerMailProvider`, which only Gmail has; snooze and send later work on the Mac without it.

## Ids

`Message.id` is local and never changes. Where the server id changes on a move:

- `store.localID(accountID, at: location, messageID: header)` returns the id for a server place and
  notes the place. A message with the same `Message-ID` that is not yet in that mailbox is the same
  message, so a move or a new UIDVALIDITY keeps its id. So call it with the header for every UID
  you list.
- `store.locations(...)` and `removeLocations(...)` read and forget places. Deleting a message
  removes its places.
- A move is not a deletion. Look at every mailbox first, then remove stale places, then take
  `ChangeSet.deleted` from `store.unlocated(accountID)`, on every run. Do not take it from what
  `removeLocations` returned: places are forgotten at once, so a run that fails later would lose
  the deletion.
- For the same reason take `ChangeSet.added` from the saved cursor (UID from the stored `UIDNEXT`
  on, without those that had a place in another mailbox when the run began), not from "has no place
  yet". Otherwise a repeated run skips rules and notifications.
- UIDVALIDITY changed: list that mailbox again with `localID`, then remove the places with the old
  value.
- A message in two mailboxes is one message with two places. Give it the labels of both.
- A draft id (`RemoteDraft.id`) must be self-contained, e.g. `mailbox|uidvalidity|uid`: the local
  message and its places are gone before `deleteDraft` is called.

Graph asks for immutable ids (`Prefer: IdType="ImmutableId"`), so the Graph id is the local id and
no places are needed. A draft keeps its id when it is sent: look at `isDraft` before removing one.

## Labels and folders

Everything the window shows is a label. A message carries `INBOX`, `SENT`, `DRAFT`, `TRASH`,
`SPAM`, `UNREAD` (no `\Seen`), `STARRED` (`\Flagged`), and the ids of your other folders.

- `labels()` returns the other folders with `kind: .folder` and the mailbox path or folder id as id.
  Do not list the system ones under other names.
- `apply(PendingChange)` turns labels into server actions: removing `INBOX` alone is archive; adding
  `TRASH` or `SPAM`, or a folder id, is a move; `UNREAD` and `STARRED` are flags. Return the server
  labels the message then has. After a move, forget the old place and note the new one with
  `store.setLocation(accountID, messageID, at:)` (`COPYUID`), not with `localID`.
- IMAP has no labels: they are local only. `createLabel(name, kind: .label)` returns
  `MailLabel.local(name, kind: kind)`; `.folder` creates a mailbox. The store keeps local labels
  through every sync, and the engine never passes them to `apply`. Do not return them from
  `labels()` or `currentLabels`. Graph categories may replace this (then set `.serverLabels`).

## Threading

Ask the store: `store.threadID(accountID, messageID:, references:, inReplyTo:, fallback: localID)`.
It joins by `Message-ID`, `References` and `In-Reply-To` only, and merges two threads when the parent
arrives after its answers. Never join by subject. So do not rely on Graph's `conversationId` alone.
Set `Message.references` to the `References` header, or to `In-Reply-To` when there is none.

## Sync

- A full sync reads `startCursor()`, then lists `.recent` (90 days, with bodies) and `.all` (spam and
  trash included), then calls `changes(since:)`. Messages that neither listing returns are deleted.
  Page tokens are yours and are stored: an interrupted sync resumes. `.trash` and `.spam` alone are
  only for old Gmail databases.
- The cursor is an opaque string, for example JSON with `UIDNEXT` and `HIGHESTMODSEQ`, or the delta
  links, of every mailbox. It is stored only after the changes are. `ChangeSet.mailboxCursors` can
  also set `mailbox.cursor` in the same step (save the mailbox first with `saveMailbox`, and do not
  write a new cursor with it). Throw `ProviderError.historyExpired` when a cursor is no longer valid.
- `messages` and `currentLabels` leave out what is gone.
- `search` returns local ids, so resolve found UIDs with `localID`. `SearchQuery` has the parsed
  terms; `.gmail` is the Gmail form.

## Errors

`ProviderError.notFound`, `.badRequest` (refused for good), `.http`. A wrong password or withdrawn
consent is `AuthError.reauthorizationRequired`. Any other error keeps the queue for the next run.

## Drafts and send

`OutgoingMessage.data()` is the RFC 5322 message. For SMTP use `data(includingBcc: false)` with
`recipients` as the envelope.

- With `.serverDrafts`, `send(draftID:)` sends that draft. IMAP: submit by SMTP, save to Sent (unless
  the server does that), remove the draft. Without it `draftID` is nil.
- Throw `.notSent` only when nothing was transmitted (no connection, login failed): it is tried again.
- After any other failure the engine asks `sendStatus`. Answer `.notSent` only with certainty. An
  SMTP submission that got no reply is `.unknown`, even if the draft is still there: a second copy is
  worse than a question to the owner.

## Graph

- `.all` is the first delta round of each folder; `mailbox.cursor` holds the delta link. The engine's
  cursor is only the time of the last round, which tells new mail from changed mail.
- A move shows as `@removed` in one folder. Nothing goes into `ChangeSet.deleted`; `currentLabels`
  asks for each message and leaves out what is gone.
- Drafts are made from MIME (which keeps the threading headers) and replaced, not edited. Files that
  would push the request over 4 MB are added one by one, large ones through an upload session.
- Sent mail and drafts have no `internetMessageHeaders`: References and In-Reply-To come from the
  MAPI properties 0x1039 and 0x1042.
- Links are followed to `graph.microsoft.com` only. Upload links go to Outlook and get no token.
- `SENT` is also given by the sender, so it survives filing and the bin. What is in Sent Items or
  Drafts is not moved by filing, only by trash; undo returns it.
