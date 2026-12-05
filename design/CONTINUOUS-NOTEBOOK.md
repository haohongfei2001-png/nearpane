# Nearpane Continuous Notebook

## Product contract

Nearpane contains one notebook, not a collection of notes. Its content is an append-forward timeline: calendar days are natural separators, and paragraphs and checklist items are ordered blocks inside the same document. Internal block identifiers exist only to preserve editing, cursor, and persistence identity. They are not exposed as independently managed notes.

The sidebar is the always-ready writing surface. The main window is the full reader for the same document, with full-text search and date navigation. Both surfaces edit the same store.

## Timeline semantics

- Days are ordered by their stored local calendar key (YYYY-MM-DD), oldest first.
- A block captures its local day key and time-zone identifier when it is written. Reopening the app, changing the system time zone, or travelling never recomputes historical placement.
- A block's creation time is immutable when its body or completion state changes. Edit time is metadata only and never controls timeline order.
- Blocks inside a day retain insertion order. Tasks are blocks in that same sequence; completion changes only their state, never their location.
- A new local day gets a new day section automatically. Opening the notebook ensures a writable paragraph exists for the current day.
- Search traverses the complete timeline. Date navigation scrolls to the matching day. Opening the board returns to the latest writing position.
- Legacy material whose per-item creation date cannot be proven is kept in an explicitly undated section, in its original source order. It remains editable and its checklist state remains changeable. The file modification time is not presented as the historical creation date. When the notebook is only instantiated for panel geometry while disabled, migration remains in memory and is not written to disk; migration commits when the user opens the main reader or starts editing.

## Storage schema

Schema 3 stores:
- one stable notebook identity;
- ordered days, each with its immutable date key, original time-zone identifier, first-entry timestamp, and ordered blocks;
- undated blocks for legacy material without trustworthy item dates;
- the existing calculation draft and vocabulary records, unchanged in purpose and retained in the same document envelope.

A block stores a stable UUID, text, kind (note or task), immutable creation time, edit time, task completion state, date provenance, and the captured local day/time-zone metadata.

The sidebar and main reader use a LazyVStack so historical day sections are materialized as they enter the visible region rather than all being rendered at once. The text is divided into date and content blocks; it is never concatenated into one ever-growing text view.

Text edits use a synchronised append-only write-ahead journal containing the changed block, not a rewrite of the entire history on every keystroke. Structural changes, startup replay, or a 1 MiB journal threshold compact the current document into the atomic primary and recovery snapshots. A fresh process replays valid journal entries before presenting the document, including after an ungraceful termination. A malformed journal is preserved separately before compaction.

## Migration

- Schema 1 memo/task content has no trustworthy per-item timestamp. It is retained as undated content in original source order.
- Schema 2 records are ordered by creation time, never edit time. When a preserved schema-1 backup identifies records whose timestamps were generated from the file migration time, those items are marked undated; other records are grouped using the timestamp's local date and explicitly marked as inferred.
- The original source bytes are copied to the legacy backup before the schema-3 primary is written. Existing backups are never overwritten with different bytes.
- Schema 3 is the migration completion marker, making repeated opens idempotent.
- Calculation drafts and vocabulary entries remain in the same document and are not discarded.
- Primary and recovery documents remain separate. A failed save keeps the in-memory text and exposes an explicit retry; an unreadable primary is never silently overwritten during recovery.

## Release boundary

The notebook is embedded in the Nearpane Host. It is not a separately downloadable module. The public module catalog remains limited to independently distributed music and screenshot modules; the Host allowlist separately includes the embedded notebook. New profiles enable the notebook by default. Existing profiles retain their explicit module preferences.

## Upgrade and recovery

On upgrade, the existing `sidebar-notebook.json` is decoded as V1/V2 and converted to the V3 notebook in place only after validation. Before replacing the primary file, the exact original bytes are copied to a versioned legacy backup. The V3 primary and recovery snapshot are written atomically; a journal is replayed before the next editing session. A second launch sees V3 and does not import the legacy source again. If conversion or persistence fails, the source file is left intact and the recovery path remains available. Existing explicit module enable/disable preferences are retained; only a profile with no saved selection receives the new Stable defaults (music and notebook enabled; screenshot/file package remains optional).
