# Nearpane feedback service

This is Nearpane's single feedback receiver and private-Issue delivery service.
It adopts the existing durable outbox implementation from Riftlet commit
`4223a9dc80bd982e4b95305a1bd1e8f15ce7393c`. The upstream service files were
read back from GitHub and matched the local Git blob identities before adoption.
The receiver, D1 schema, quota, retention and deletion machinery remain shared;
there is no parallel Nearpane feedback database or second client outbox.

## Implemented protocol and migration behavior

- Schema 2 requires `product: "Nearpane"` and a closed `component` value, in
  addition to the existing report ID, kind, text, version, time and optional
  closed diagnostic vocabulary. Unknown fields or products are rejected.
- Released schema 1 payloads remain accepted with **identical canonical bytes**.
  The existing `payload_hash`, report ID and capability secret remain valid.
  A retry never rewrites an old report into schema 2.
- The fixed `product=Nearpane` / `component=...` prefix used by existing clients
  identifies their module. Legacy Riftlet reports enter the successor center
  under the screenshot module. User text is not interpreted as an instruction.
- New private Issues use the Nearpane title, marker, User-Agent and fixed
  product/kind/component labels. Reconciliation recognizes both old and new
  exact report markers, including deletion records whose bodies were scrubbed.
  Lost responses never authorize a second POST. Multiple matching Issues remain
  unresolved rather than being silently selected or recreated.
- Both receiver hostnames can use the **same D1 database** during migration.
  Submission, status and deletion use the same per-report credentials and
  tombstones on either hostname. No report data, Keychain namespace or client
  storage directory is moved.

The native app still sends the already supported schema 1 envelope to the
existing receiver URL. The new receiver handles it as Nearpane without requiring
users to resend feedback. Its UI now offers separate screenshot, file, music,
notebook and task categories. The new service URL must be activated before it
replaces the compatibility URL in `ProductFeedbackController.endpoint`.

## Deployment boundary

The files are prepared source, **not evidence of a production migration**. No
Worker, live D1 row, private repository or real feedback was changed by this
commit. The three Wrangler configurations are inactive templates and contain
no credentials. The retained database name is an existing resource identity,
not a second product; the database ID must remain unchanged.

The concrete migration uses the existing resources:

1. Rename private repository ID `1437354611` from `Riftlet-Feedback` to
   `Nearpane-Feedback`, preserving its Issues and node IDs. Keep it private and
   keep feedback text out of Actions or automated instruction execution. Verify
   that the delivery-only credential still has access to this same repository;
   the old service record's token-expiry date is not proof of current access.
2. Create the fixed labels `product:nearpane`, `kind:problem`, `kind:suggestion`
   and `component:<value>` for the vocabulary in `contract.mjs`. Only the
   delivery worker holds a GitHub credential; the app and receiver never do.
3. Deploy the Nearpane receiver and the compatibility receiver using the same
   existing D1 ID `4167f4a2-5dfd-422d-86ca-077176fc8600` and existing protected
   HMAC secret. Enable acceptance in the deployment configurations. Do not
   create a new database, reset the schema, edit saved payload hashes or reset
   uncertain/attempting records to pending.
4. Stop the old delivery cron and deploy the Nearpane delivery worker against
   that D1 database and the renamed private repository. Enable delivery there;
   leave one active delivery schedule. The durable per-record claim remains
   the defense against overlap during the handover.
5. Validate only explicitly authorized synthetic service data end to end:
   durable receipt, one private Issue, original-ID retry/status, cancellation
   and deletion. Retain old-route status/delete for existing clients and frozen
   outboxes. Switch the native endpoint only after the canonical route works.

Permanent deletion of an already delivered private Issue still requires a
maintainer to remove it and confirm the exact original record before advancing
its receipt to `deleted`. Closing an Issue or an ambiguous HTTP failure is not
deletion. Existing retention and content-free tombstone behavior is unchanged.

## Verification

```sh
node --experimental-sqlite --test services/feedback/*.test.mjs
```

Tests were run with Node 24.22.3 and its `node:sqlite` module. The diagnostic-vocabulary test
reads the exact model from the ordinary prepared dependency cache. For an
offline checkout without that cache, `NEARPANE_FEEDBACK_MODELS` may point at
the source file; its SHA-256 must match `Dependencies/domains.lock.json` or the
test fails. No test performs an external network request.

The 30 service tests pass with real SQLite transactions and mocked GitHub HTTP.
They cover both schemas, old-record hashes, structured module identity,
compatibility routes, old Issue reconciliation, deletion races, quota,
retention, redirect handling and duplicate prevention. Native client tests cover
preview consent, frozen reports, draft persistence and module metadata. Actual
Workers/D1/GitHub end-to-end migration remains to be performed at deployment.
