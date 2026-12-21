# Private production: operator runbook

The human operator runs [#169](https://github.com/joelmoss/codaset/issues/169). Require **two
consecutive successful full imports and every check below** before daily use or #170. A failed
reset restarts the pair. Keep GitHub and Shortcut authoritative. Never test failures in production.

## 1. Prepare the existing Hatchbox app

Keep `https://codaset.app` through Cloudflare → Caddy → Puma. Pass WebSocket upgrades and bypass
edge caching for dynamic requests, including `/` (it varies by session). Exclude query strings,
authorization, cookies and private bodies from proxy logs and tracing. Use production-only stores,
not development databases, Redis, files or `.env.local`. No staging copy or scheduled import.

| Hatchbox setting | Value or source |
| --- | --- |
| Web × 1 | Existing Puma service (`bundle exec puma -C config/puma.rb`), web and `/api/v1` |
| Worker × 1 | `bin/jobs -C config/sidekiq.yml`, queues `default` and `mailers` |
| All processes including tasks | `RAILS_ENV=production`, `DATABASE_URL` for PostgreSQL 18+ (UUIDv7, primary and Solid Cache; use session connections for advisory locks and temporary tables), same dedicated `REDIS_URL` for Sidekiq, Cable and sync |
| Rails secrets | Hatchbox `RAILS_MASTER_KEY` for `config/credentials.yml.enc`. Retain `secret_key_base`, `sidekiq_web.username/password`, `smtp.address` (`smtp.resend.com`), `smtp.port` (587), `smtp.user_name` (`resend`) and `smtp.password` (Resend key). Verify sender domain. |
| Private access | `PRIVATE_ACCESS=0` initially. Only `1` enables. Set `PRIVATE_ACCESS_EMAILS` to the operator alone (comma-separated; empty disables). |
| Identity | `DOGFOOD_OPERATOR_EMAIL` must be on that list even when off. For import set `DOGFOOD_GITHUB_LOGIN` and `DOGFOOD_SHORTCUT_MEMBER_ID` to the same person's login and stable member ID, not mention name. Check both against the providers. |
| Clients | Authorise the CLI and hosted MCP separately after sign-in. Existing CLI installations can use `DOGFOOD_API_TOKEN` until OAuth is verified. Never put a shared token in hosted MCP settings. |
| Import only | `DOGFOOD_GITHUB_TOKEN`: fine-grained Issues read and required metadata for exactly the seven `joelmoss` repositories below. `SHORTCUT_API_TOKEN`: least privilege for `harleytherapy`, both workflows including archives. Use a protected task environment on the server, not shared app variables. |
| Replacement | Leave `DOGFOOD_RESET_ENABLED` unset. Only literal `true` on the reset command enables replacement. No deploy, restart or prompt. |

Use protected Hatchbox variables and the existing encrypted credentials editor. Keep secrets out
of arguments, shell history, debug output, source control and client config files. If process
scoping is unavailable, supply provider secrets only inside the private operator session.

Keep Hatchbox auto-deploy on push off. Green master CI calls Hatchbox with the exact SHA via
the `HATCHBOX_DEPLOY_TOKEN` Actions secret. Verify the actual deployed SHA. Keep
`.hatchbox/pre-build` (frozen Bun install), asset compilation, `bin/rails db:migrate`,
`.hatchbox/post-deploy` (`bin/rails workflows:sync_templates`: created, updated or unchanged per
template) and restart web and worker. Never seed or reset on deploy. Between ordinary releases
compare `dogfood:status`, a local edit and its card UUID: all must survive.

**Never deploy or restart during `dogfood:validate` or `dogfood:reset`.** Merging to master
deploys, so hold merges and check that no Hatchbox deploy is running before you start, until
the last command exits. Validation rehearses in temporary tables that keep every live table
locked, so a migration queues behind it and live reads queue behind the migration. During a
reset, migrations, template sync and web startup wait for the replacement to commit or roll
back, and the deploy can time out or fail. If a deploy overlaps anyway, see Recovery.

Before checking the closed site follow [CLI release and installation](../cli/README.md).
Publication needs a separately authorized stable tag on a `master` commit and approval in the
protected `release` environment. Require native installer and MCP checks on macOS/Linux ×
arm64/amd64, four published archives, checksums and `install.sh`. Local snapshots alone do not
establish this. Verify the installed binary with `codaset --version` (the tag without its `v`),
`codaset --help` and `codaset completion zsh`. Record any outstanding release checks.

## 2. Check the closed site

Before the first CLI read, run this once in the terminal you’ll use for the rehearsal:

```sh
export CODASET_SESSION=$(codaset session)
```

Keep the same value across checkouts, retries and the stale reset checks in §5. Pass it through
if the same caller starts a new shell. Give each independent terminal, script or agent its own
fresh value so callers don’t share observations or pending writes.

From a clean browser check `/` (200, public Codaset, no sign-in link), `/up` (200),
`/session/new` and `/cards` (404), `/api/v1/context` (401) and `/sidekiq` (Basic challenge).
If a CLI credential is configured, `codaset auth status` must also fail (exit 3). Sign in to `/sidekiq`
separately: verify Redis statistics, one live worker on both queues and no growing backlog.

In a persistent terminal (`tmux new -s codaset-import`) on the server, enter the **current
release** as the app user with its Hatchbox environment. Check `pwd`,
`test "$RAILS_ENV" = production` and `bin/rails db:migrate:status` (all up). Stop on any
mismatch. Use these Rails commands only there. Run one at a time and check each exit status
(`echo $?`) immediately.

## 3. First import, access still off

Inject the import settings. Take read-only totals and sample references from each provider,
including owners, requesters, state, discussion, timestamps and archive flag. Keep comparisons
private. Check for independent activity throughout each fetch.

Before each reset, close every `bin/rails console`, `dbconsole` and `psql` session on the
production database. The drain deadline covers only active requests and jobs. An idle open
transaction elsewhere makes the replacement wait, and the template sync, jobs and the private
app wait with it.

```sh
bin/rails dogfood:validate
DOGFOOD_RESET_ENABLED=true bin/rails dogfood:reset
bin/rails dogfood:status
```

1. **Stop before reset** unless validation exits 0. It fetches nine fresh inputs in its own
   temporary directory and rehearses the load in temporary PostgreSQL tables. Expect `Verified 9
   sources; current dataset retained`. Check warnings and totals below before discarding work.
2. Reset holds an exclusive reset lock, repeats the fetch and validation, then drains active work.
   The retained message is **not** success here. Watch `Waiting for active work to finish`,
   `Clearing disposable data`, loading, verification, `Restoring board positions`, `Committing
   replacement`, then `Disconnecting live clients`: clients disconnect only after the commit,
   while private traffic is still held off. Require exit 0 and `Committed dataset … Sign in
   again.` Read any exit 1 by its message: `replacement committed` means the new data is
   live despite the failure (see Recovery); never rerun the reset for it. Record elapsed time and
   the replacement interval (`Waiting for active work to finish` to `Committed dataset`); separately
   time any observed 503s. Monitor public `/` throughout.
   The drain waits up to `DOGFOOD_RESET_DRAIN_SECONDS` (default 30; must be a positive number)
   for in-flight requests and jobs. If they don't finish in time, the reset exits 1 with `Active
   work did not finish within …; current dataset retained`, before anything is cleared, and
   releases both locks. Find the stuck request or job (Sidekiq busy list, web logs), let it
   finish or stop it, then run the reset again. Raise the setting on that command only if the
   work is legitimately slow.
3. Status must show that same dataset ID, import time and `Operator administers 2 of 2 imported
   organisations`, exit 0. Check closed-site responses again before enabling access.

**Reconcile every run** against its own fresh counts, never historic estimates. Expect `Verified
2 organisations, 12 projects, 3 workflows` excluding personal tenants and templates. Sum source
cards and imported comments; match verification totals. Project totals plus No project, workflow
totals, workflow/status totals and open + closed must each equal cards. Shortcut archived + not
archived must equal both Shortcut sources before closure mapping. Investigate discrepancies.

- Develop with Style: `workroom`, `niptuck`, `codaset`, `proscenium`, `proscenium-ui`, `posthouse`,
  `posthouse-ops`, including verified empty projects. One shared GitHub Issues workflow. Count
  issues only, no PRs. Check a triage label against [source mappings](../db/seeds/sources.yml)
  and closure separately (completed → Done, not planned → Won't do, duplicate → Duplicate).
- Harley Therapy: London (Bert and London Site), Platform (Ernie), Hue, Oscar and Helpscout.
  Each has Engineering (default) and Everyone. Stories with a missing or unknown Technical Area
  stay in their workflow without a project. Reconcile the warning with those stories.
  Check Paused → Waiting, non-archived Complete open, In Prod! closed Done, Cancelled
  closed Won't do. Archived Complete closes Done; archived unfinished work closes Won't do.

## 4. Exercise the copied data

Set `PRIVATE_ACCESS=1` and restart Puma. Wait for old processes to exit. In a clean browser `/`
is still public, `/cards` still 404. Bookmark `/session/new` (200, `X-Robots-Tag: noindex`).
Try a controlled unlisted address: same verification message as approved, no queued mail,
delivery or access. Use separate requests in two browser profiles, one code and one magic link.
Both should receive real Resend mail, open `/` as the dashboard and persist on reload.

1. Check the import time and local-only warning. Compare both providers' samples to the mappings
   above. Verify one operator across Assigned and Created, including multi-owner preference;
   contributors remain distinct. Inspect source links, creation dates, comment authors, order
   and edits, and one non-undoable import entry with initial status, no invented moves.
2. Check default open assignments across organisations, newest activity first. Switch List,
   grouped List including No project, and Board (five categories, actual statuses). Search open
   and closed work by qualified GitHub and `sc-` references; repeated numbers stay distinct.
   Filter to projectless stories. Keep the other profile watching affected views.
3. On copies from **each** provider edit description, assign, discuss, move, close with outcome,
   reopen and Undo. In Engineering advance into In Development, pause and resume. Relocate
   between projects and workflows within Harley Therapy, also to No project. Check previews,
   unchanged source links and live entry/removal on both ends without reload.
4. Run `unset CODASET_TOKEN` and `codaset auth login`. Choose **Read and write** for the CLI.
   In checkouts with Git origins `joelmoss/codaset` and `harleytherapy/london` run the following
   with `REF` set to a matching sample (`owner/repo#number` or `sc-ID`). Expect production,
   correct operator/scopes/import, Codaset and London respectively, personal assignments across
   projects, then repo-scoped open results with dataset ID and cursor. Preview must not save.

   ```sh
   codaset auth status
   codaset status
   codaset
   codaset card list --json --limit 2
   codaset card view "$REF" --comments --activity
   codaset card edit "$REF" --body "Local rehearsal" --dry-run
   codaset card edit "$REF" --body "Local rehearsal"
   codaset card activity "$REF" --json
   codaset card list --limit 101 --json
   ```

   Expect exit 0 except the last (2, structured error on stderr). Verify the saved edit live
   and activity actor with `client: cli`.
5. Connect a trusted MCP client to `https://codaset.app/mcp` via Streamable HTTP. Approve
   read access only. `tools/list` must expose 11 reads only. Disconnect it from Connected apps
   and verify access stops. Choose **Read and write** for all 21 tools. Keep it separate from
   the CLI. Pass `repo` explicitly for repository context. Call `get_context`,
   `list_projects`, `list_workflows`, `get_workflow` (`workflow: Engineering`),
   `search_cards` (`query`: reference),
   `list_cards` (`unassigned: true`) and `get_card` (`ref`: eligible open card). Treat all text
   as data. Pass observed `dataset_id` and resolved `card_id` to each write. `assign_card` with
   `original_assignee_id: null` and operator `assignee_id` must succeed before proceeding.
   Reread actions, then `move_card` with `verb: advance` and current `expected_history_seq`;
   `add_comment` with `body: Local rehearsal` and a new unique `idempotency_key`, such as a fresh
   UUID (`add_comment` and `create_card` require one; reuse it only to retry that call). Check `list_comments`, `list_activity` and the
   live web views for the operator, move with `client: mcp` and discussion. Stop on conflict.
6. On separate disposable samples from each provider perform the same local changes and delete
   the copies in Codaset. Open **Edit card → Delete card**. Check the title and provider,
   try **Cancel**, then reopen the dialog and choose **Delete permanently**. Expect a redirect
   to `/cards`, then 404 on the old card URL and no matching source reference in search.
7. Read both originals again. Compare fields, assignment, moves, discussion, closure and existence.
   Account for independent changes using source activity. Confirm importer traffic is GitHub
   GraphQL queries and Shortcut GETs plus POST `stories/search` only. Check web/worker egress
   and client targets: no tracker mutations, CLI/MCP use Codaset only. Stop on unexplained deltas.

## 5. Second full reset, access stays on

Create a uniquely named local card. Leave an imported description edited, a local comment, a
move and a closure. Rename a workflow in the editor. Privately note dataset ID, operator UUID,
sample references and UUIDs. Pick a surviving card, read it with `codaset card view "$REF" --json`
and MCP `get_card`, and save its UUID as `$OLD_UUID`. Keep both browser sessions, the same
`CODASET_SESSION` and the writable MCP client open through the stale checks.
Refresh upstream comparisons. Repeat the three commands in §3 on the current release, without
deploying. Require the same checks. During replacement expect private web maintenance (503)
for signed-in browsers, the usual 404 for signed-out private URLs, API 503 `unavailable`
(retryable) and live disconnect after the commit, with anonymous `/` still 200.

**Before any new CLI or MCP read**, try both previews:

- Run `codaset card edit "$OLD_UUID" --body stale --dry-run --json`. Expect exit 7 and
  `stale_dataset` on stderr. The CLI keys its dataset observation on the account email, which
  survives the reset, so this session still records the old dataset ID, which no longer matches.
- Call `add_comment` with the old dataset and card IDs, `body: stale`, `dry_run: true` and a new
  unique `idempotency_key` (required even for a preview). Expect `stale_dataset` because the
  supplied dataset ID no longer matches.

Neither preview should change a card. Old browser sessions must fail on
`/cards` (404). Sign in again. With the same grants, run `codaset auth status` and call
`get_context`. Verify both report the same new dataset and operator UUIDs. Discard old
Codaset references, cursors, Undo tokens and retry keys.
Resolve both samples again with `codaset card view "$REF" --json` and `get_card`. Expect new
UUIDs for surviving references, deleted copies restored if still upstream, fresh source state,
no local card, edits, discussion, moves, closure or workflow rename. Repeat sample checks.
If nothing changed upstream, freshness rests on the isolated local test `two committed resets
import fresh work, restore order and preserve credential history` in
`test/lib/dogfood_reset_test.rb`, run with the others under Evidence.

Set only `PRIVATE_ACCESS=0`, restart web, verify closed-site checks, disconnect and no new
private connections. Keep the allowlist and token. Restore the agreed mode, restart and check
again. Remove importer settings from the session and close it. Leave resets off.

## Recovery and retirement

- Private failure: switch access off as above. This pauses access, **not revocation**. To revoke,
  remove the address and restart all web processes. `config.ru` applies removal at web startup,
  deleting sessions and pending codes/links, disconnecting live clients and retiring the token.
  Re-adding requires fresh sign-in and a new token. Removing/replacing just the token also needs
  web restart. Preserve `api_credentials`, `retired_api_keys` and the OAuth tables across
  resets. Revoke individual OAuth grants from Connected apps without restarting.
- If Redis cannot publish a disconnect during web startup, web still starts and the access
  changes are committed: removed addresses' sessions, codes and links are deleted and their
  tokens retired. Each failed disconnect is logged as `Could not disconnect session …` and
  reported as an error, and those clients' live connections may stay open. Restore connectivity
  to the shared `REDIS_URL` and permission to publish, then restart all web processes. A restart
  closes every live connection, and a revoked session is refused when it reconnects. Never
  bypass `PrivateAccess.apply!` or delete sessions by hand. Repeat §2 and verify live
  connections closed, and confirm revoked sessions and tokens still fail.
- Mail/live failures: check master key and encrypted SMTP settings, Resend delivery, queue
  retries, worker heartbeat, shared Redis URL and Cable upgrade. `/up` alone only checks boot.
- Exit 1 containing `current dataset retained`, `replacement rolled back` or `no changes made by
  this run`: old data retained. Check named stage, identity, grants, pagination, source changes,
  definitions, duplicate IDs, disk and DB permissions. Wait out throttling after bounded retries.
  If it says `Reset already running`, wait for the owner. Fix and validate again.
- Exit 1 with `replacement committed as dataset <id>` (after `Clearing live sync state failed`,
  `N of M live-client disconnects failed`, or both): the new dataset is live. **Don't rerun the
  reset.** Until the steps below pass, live updates and field locks may be stale: on the first
  import (§3) don't enable access yet; on a later reset (§5) switch access off as in Private
  failure if users are active. Fix the shared Redis (`REDIS_URL`, connectivity, permissions),
  then run the printed `bin/rails runner 'Sync::Store.clear!'` and confirm it exits 0. Check
  that `bin/rails dogfood:status` exits 0 with the dataset ID from the message. Then set
  `PRIVATE_ACCESS=1` with `PRIVATE_ACCESS_EMAILS` listing only the operator, restart web, sign in
  two browser profiles and check that live updates arrive and field locks take and release.
  Sessions don't resume while access is off, so these checks need it on. If either check fails,
  set `PRIVATE_ACCESS=0`, restart web and fix Redis again. Once both pass, restore the agreed
  allowlist and restart web.
- `Active work did not finish within …`: the drain deadline passed. Nothing was cleared, the
  current dataset is retained and both locks are released. Follow §3 step 2, then rerun.
- Hangs after `Clearing disposable data`: TRUNCATE is waiting on a session outside the drain,
  usually an idle console or `psql` transaction. Don't interrupt the reset. In a separate
  `bin/rails dbconsole`, list what blocks it:

  ```sql
  SELECT pid, state, xact_start, application_name, client_addr FROM pg_stat_activity
  WHERE pid IN (SELECT unnest(pg_blocking_pids(pid)) FROM pg_stat_activity
                WHERE query LIKE 'TRUNCATE%');
  ```

  End the idle holder (usually `idle in transaction`) with `SELECT pg_terminate_backend(PID);`,
  never the reset's own session. The reset then continues. If the holder is a deploy or
  migration, wait for it instead.
- Rollback restores the old data and disconnects no one: live tabs stay connected to it and
  need no reload. Only a committed replacement disconnects clients, and those views reload after
  signing in again. After interruption or uncertain commit wait for the process to finish and
  use `bin/rails dogfood:status` before retrying.
  Compare IDs; no dataset is expected before the first commit. Session locks release on disconnect.
  If committed, check Redis, live updates and jobs before reopening. Never repeat blindly.
  For incorrect data fix the importer/configuration and repeat validation and reset. A successful
  replacement permanently discards local work. The §5 previews stop locally. If a mutation
  reaches the API with an old dataset ID or a previously committed key from the old dataset,
  the API returns 409 `stale_dataset`. Compare `codaset auth status` and MCP `get_context`
  with the recorded IDs. If the dataset changed, discard old Codaset references, cursors,
  Undo tokens and retry keys. Reread the target and start a new operation with a new key.
  Never replay the old request against the replacement dataset.
- Deploy during validation: interrupt `dogfood:validate` (Ctrl-C). It changes nothing, and
  closing its connection releases the locks, so the migration and queued reads continue. Let
  the deploy finish, verify the deployed SHA, then re-enter the new current release and
  validate again.
- Deploy during reset: don't interrupt either. Wait for the reset to exit and the deploy to
  finish or fail, then run `bin/rails dogfood:status` from the new current release. If the reset
  exited 1 with `current dataset retained` or `replacement rolled back`, the old data stayed:
  status should exit 0 with the previous dataset ID and import time. If the deploy failed,
  deploy the same SHA again: its migrations and
  template sync are safe to repeat. Verify SHA, health and template results. The reset ran the
  previous release's code, so repeat validation and reset from the new current release. It
  doesn't count toward the pair.
- Broken release: disable access, select the last schema-compatible Hatchbox release, restart
  both services and verify SHA, health, status and retained work. If incompatible, fix forward.
  No database rollback or reset to undo a deploy.
- Retire: disable both switches, remove allowlist and agent token, restart web and verify denial.
  Stop MCP, remove client settings, revoke importer credentials and remove identity settings.
  Keep public service and revocation history. Arrange separately approved disposal of private
  data and backups under retention policy. Reset would import more data.

## Evidence (redacted)

Record pass/fail per numbered step and exceptions separately. Keep raw IDs only for private
comparison. Share aliases, aggregate counts and timings, never exports, terminal transcripts,
tokens, email, links, ticket text or screenshots.

| Record | Fields |
| --- | --- |
| Release | UTC, SHA, migration/template results, preserved work, service health, closed-site responses, `codaset --version` output, platform, checksum and native checks |
| Import A and B separately | UTC, validation/reset/status exits, stage, retries/warnings, nine card/comment totals, projects/workflows/statuses, projectless, archive, open/closed, reconciliation, ownership, dataset alias, elapsed/maintenance seconds, CPU, peak memory, disk, DB connections and queue depth |
| Interactive | Denied/approved mail, layouts/search, mapping/history samples, web operations, two-session sync, CLI contexts/preview/error, MCP modes/tools, client attribution, both providers before/after and independent activity |
| Recovery | Changed IDs, freshness evidence, discarded markers, stale clients, fresh login, token continuity, off/restore, final modes, exceptions and go/no-go |

Failure evidence belongs to **isolated local tests only**. In a clean test checkout with disposable
PostgreSQL 18+, isolated Redis and no real credentials:

```sh
bin/dev test test/lib/dogfood_validate_test.rb test/lib/dogfood_reset_test.rb \
  test/lib/seeds/exporters/shortcut_test.rb test/integration/private_access_test.rb \
  test/channels/application_cable/connection_test.rb test/integration/api/v1/discovery_test.rb
```

Check synthetic invalid credentials, throttling, missing workflows/pages, duplicates, bad mappings,
concurrency, mid-load rollback, interruption, stale jobs/retries, fresh second fetch and revocation.
