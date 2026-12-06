# Nearpane Continuous Notebook — 2026-12-06 owner revision

## Product contract

Nearpane contains one continuous notebook, not a collection of independently managed notes. The notebook and the to-do board are two separate, equal product modules. They have independent module identity, sidebar board, enable/disable state, ordering and repository content. The notebook does not contain checklist items, a checklist button, a task list, or a task management surface. Shared infrastructure is not shared product identity. The owner's latest ruling supersedes the previous inline-task design and conflicting code, fixtures and tests.

### Sidebar and main window: one natural document

- The sidebar and the main-window repository are two views of the same continuous notebook, not separate products, editors or data models. Both show the same ordered document and the same date divisions.
- The sidebar is a compact, directly writable view of the document. The main-window repository is the full-document reading and editing view; it is not an archive list of independent daily records.
- Date separators are part of the document flow. When a day has actual content, its natural date divider appears in both views. A date divider organizes the same document; it never creates a separate note, daily page, card or empty placeholder for a day with no content.
- Both views support natural text editing: direct input, paragraph editing, selection, copy/paste, undo/redo, continuous reading and scrolling. They share one authoritative text store and preserve editing state, with cursor and scroll positions synchronized appropriately when switching views.
- Keep the sidebar visually clean and low-chrome. It may show the document's date dividers, but it must not show search fields, date pickers, archive navigation or repository-management controls. Date dividers are document structure, not navigation controls.
- The main-window repository may provide full-text search and date navigation as surrounding navigation tools. Its document body must remain one natural continuous document, not a list of daily archive entries.
- Do not introduce daily note cards, separate per-day documents, a separate editor popover, a preview layer or a management panel in place of direct editing. The notebook remains one continuous document in both surfaces.

## Timeline semantics

- Preserve one continuous append-forward text document, organized internally by stored local calendar keys (YYYY-MM-DD), oldest first. A paragraph or internal text block captures its day key and time-zone identifier when written. Reopening, changing system time zone or travelling never recomputes historical placement.
- Creation time is immutable on edits; edit time is metadata, not the ordering key. Text blocks inside a day retain insertion order. Date rollover determines metadata for new writing and adds one natural date divider to the continuous document flow in both views; it never starts a separate note or page. Empty structural records must not be exposed as user-written content.
- Internal block IDs preserve editing, cursor and persistence identity and are never exposed as individually managed notes. Repository search traverses the complete notebook; date navigation scrolls to the selected day there. Opening the board returns to the latest writing position.
- Legacy text whose dates cannot be proven remains in original source order without an invented date. The repository may identify it as undated for navigation; both views keep the text in the same continuous document flow. Do not present file modification time as original creation time. Geometry-only instantiation of a disabled module must not commit migration.

## Storage and independent task data

Preserve the stable notebook identity, ordered date keys, captured time-zone metadata, paragraph identities, source text, creation/edit metadata, undated legacy text and the existing calculation draft and vocabulary data. The former Schema 3 combined note/task structure is a compatibility input, not a current product contract requiring inline tasks. Implement the smallest compatible data representation or migration that preserves the notebook and separates task ownership. Existing structured tasks must be retained in the independent to-do domain with their original identity, text, relative order, proven date metadata and completion state. Do not infer tasks from ordinary notebook text or discard original text. Preserve original bytes before any migration. Do not duplicate live ownership between the two modules or make enablement of one a dependency of the other. Exact schema numbering, package boundaries and the independent to-do board's detailed design are implementation decisions subject to the constitution.

Retain the existing durable persistence principles: text edits use a synchronized append-only write-ahead journal rather than rewriting all history on every keystroke; compact atomic primary and recovery snapshots on structural changes, startup replay or the existing bounded journal threshold. Replay valid entries before presenting data, including after an ungraceful termination, and preserve malformed journal bytes before compaction. Efficient lazy rendering and native text editing must preserve the same natural date dividers in both views without adding unnecessary block chrome or management controls to the sidebar.

**Stable 0.0.6 implementation (2026-12-06):** Native editing supplies the actual UTF-16 edit range and replacement text. Each accepted edit is queued immediately to one serial background writer; journal encoding, synchronization and the existing 1 MiB compaction run off the input thread. Saved state advances only after the matching write completes, and normal shutdown/profile release drains pending edits. Failed writes retain the complete in-memory text and recover through an ordered full snapshot; no text-length limit, manual-save requirement or delayed debounce replaces persistence.

Native undo and redo reconcile the final text with the notebook model before the next command or shutdown. When several editors share a window's undo history, only an editor whose characters actually changed may publish that completion; an untouched editor must not overwrite newer text from another surface.

The current snapshot is Schema 5 and incremental entries use the explicit v2 journal. Schema 1–4 and the v1 whole-body journal remain migration inputs, with original bytes preserved. A durable Schema 5 snapshot precedes the first v2 delta so an older app cannot silently treat newer incremental data as an older editable snapshot. Replay v1 then v2, skip entries already included in a checkpoint, and retire journals only after both primary and recovery snapshots are durable. Preserve malformed tails before writing a new checkpoint. Migration, interrupted writes and recovery-copy failure require targeted validation; implementation alone is not a crash-recovery acceptance claim.

## Migration and recovery

- Schema 1 legacy text/task content with no trustworthy per-item timestamp remains undated and retains its source order. Schema 2 records retain creation-time order, not edit-time order; when a preserved Schema 1 backup proves timestamps were generated during migration, mark those items undated. Any inferred date must be recorded honestly.
- Accept existing combined Schema 3 records as legacy input where present. Separate genuine task records without losing original text, IDs, relative order, completion states or proven dates; retain non-task text in the notebook. Preserve the exact original source bytes in versioned legacy backups; never overwrite a different backup.
- Validate and durably commit the relevant data before replacing the source, and make repeated migration idempotent. Keep calculation and vocabulary data. Keep primary and recovery documents separate. Failed persistence retains in-memory text and a recovery path; unreadable originals are not silently overwritten.
- The user's previously unused notebook does not justify dropping compatibility or inventing a migration requirement for nonexistent personal data.

## Release boundary

The notebook remains embedded in the Nearpane Host. Preserve existing explicit module preferences and the already chosen new-profile default of music and notebook enabled; screenshot remains optional. The file board and to-do board are distinct product modules, but their release version, download packaging and new-profile default activation are not fixed by this ruling. They can mature and ship separately. Splitting them does not authorize removing existing data, silently changing saved preferences or blocking the release of mature modules.

## Acceptance

Check the real empty document, first input, nonempty existing text, cross-day writing, restart and crash recovery, native input/IME, and the same content in both views. Verify that sidebar and main-window repository show the same continuous text and the same natural date dividers; only the repository has search and date-navigation controls. Confirm there are no independent daily notes, date cards, empty day placeholders, titles, suggestions, hints or task controls on the notebook. Verify independent enable/disable and reordering of the notebook and to-do board, including one enabled without the other, and non-lossy migration of any legacy task data. Verify actual persistence, editing, selection, copy/paste, undo/redo and cross-view continuity, not just the absence of UI labels in a model test. Previous inline-task, sidebar-date and daily-archive fixtures must be corrected; historical receipts retain their original scope. Documentation changes do not establish implementation or release qualification.
