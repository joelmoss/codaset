# Private production: operator runbook

Production retains the dataset from the [completed rehearsal](https://github.com/joelmoss/codaset/issues/169).
Treat every card, comment and workflow as permanent. Never replace the database to refresh imports
or recover a release. Keep GitHub and Shortcut authoritative until each project migrates.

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
| Replacement | Leave `DOGFOOD_RESET_ENABLED` unset. Production rejects `dogfood:reset` regardless of this setting. |

Use protected Hatchbox variables and the existing encrypted credentials editor. Keep secrets out
of arguments, shell history, debug output, source control and client config files. If process
scoping is unavailable, supply provider secrets only inside the private operator session.

Keep Hatchbox auto-deploy on push off. Green master CI calls Hatchbox with the exact SHA via
the `HATCHBOX_DEPLOY_TOKEN` Actions secret. Verify the actual deployed SHA. Keep
`.hatchbox/pre-build` (frozen Bun install), asset compilation, `bin/rails db:migrate`,
`.hatchbox/post-deploy` (`bin/rails workflows:sync_templates`: created, updated or unchanged per
template) and restart web and worker. Never seed or reset on deploy. Between ordinary releases
compare `dogfood:status`, a local edit and its card UUID: all must survive.

Do not deploy during `dogfood:validate`. Validation loads temporary tables and can delay
migrations. It does not update production cards or replace a backup.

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

Keep the same value across checkouts and retries. Pass it through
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

## 3. Check the dataset

Run `bin/rails dogfood:status` before and after a deploy. Expect the same dataset ID and
import time, operator access to both imported organisations and exit 0. Check a recent edit
and its card ID. The API context should report `disposable: false`.

If you need to check the source mappings, use `bin/rails dogfood:validate` with temporary
import credentials. Remove the credentials and close the shell afterwards. The following
checks apply to the validation snapshot, not to the live cards, which can change independently.

**Reconcile every run** against its own fresh counts, never historic estimates. Expect `Verified
2 organisations, 12 projects, 3 workflows` excluding personal tenants and templates. Sum source
cards and imported comments; match verification totals. Project totals plus No project, workflow
totals, workflow/status totals and open + closed must each equal cards. Shortcut archived + not
archived must equal both Shortcut sources before closure mapping. Investigate discrepancies.

- Develop with Style: `workroom`, `niptuck`, `codaset`, `proscenium`, `proscenium-ui`, `posthouse`,
  `posthouse-ops`, including verified empty projects. One shared GitHub Issues workflow. Count
  issues only, no PRs. A `links` line counts each repository's parents, children and dependencies,
  a dependency under the issue it blocks. Each link has been compared with GitHub's by then. One
  that Codaset can't hold stops the run and names the issues: correct them on GitHub and rerun. Check a triage label against [source mappings](../db/seeds/sources.yml)
  and closure separately (completed → Done, not planned → Won't do, duplicate → Duplicate).
- Harley Therapy: London (Bert and London Site), Platform (Ernie), Hue, Oscar and Helpscout.
  Each has Engineering (default) and Everyone. Stories with a missing or unknown Technical Area
  stay in their workflow without a project. Reconcile the warning with those stories.
  Check Paused → Waiting, non-archived Complete open, In Prod! closed Done, Cancelled
  closed Won't do. Archived Complete closes Done; archived unfinished work closes Won't do.

## 4. Check private access

Set `PRIVATE_ACCESS=1` and restart Puma. Wait for old processes to exit. In a clean browser `/`
is still public, `/cards` still 404. Bookmark `/session/new` (200, `X-Robots-Tag: noindex`).
Try a controlled unlisted address: same verification message as approved, no queued mail,
delivery or access. Use separate requests in two browser profiles, one code and one magic link.
Both should receive real Resend mail, open `/` as the dashboard and persist on reload.

Check the import time and confirm the dashboard explains that edits stay in Codaset.
Verify the CLI and MCP [connections](../cli/README.md#connect-to-codaset) against the same
account and dataset. Use read operations or previews. Do not edit or delete imported records
as a test. Run destructive scenarios only in isolated local databases.

To suspend access, set `PRIVATE_ACCESS=0` and restart web. Verify the closed site as in §2.
Restore the agreed mode, restart and verify access again.

## Recovery and retirement

- Private failure: switch access off as above. This pauses access, **not revocation**. To revoke,
  remove the address and restart all web processes. `config.ru` applies removal at web startup,
  deleting sessions and pending codes/links, disconnecting live clients and retiring the token.
  Re-adding requires fresh sign-in and a new token. Removing/replacing just the token also needs
  web restart. Preserve `api_credentials`, `retired_api_keys` and the OAuth tables.
  Revoke individual OAuth grants from Connected apps without restarting.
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
- Incorrect production data: stop affected writes and investigate. Plan a targeted correction
  or a separately approved restore from a verified backup. Never use seeds or an old release's
  reset task for recovery.
- Broken release: disable access, select the last schema-compatible Hatchbox release, restart
  both services and verify SHA, health, status and retained work. If incompatible, fix forward.
  No database rollback or reset to undo a deploy.
- Retire: disable private access, remove allowlist and agent token, restart web and verify denial.
  Stop MCP, remove client settings, revoke importer credentials and remove identity settings.
  Keep public service and revocation history. Arrange separately approved disposal of private
  data and backups under retention policy.

## Local reset recovery

Only development and test support [dataset replacement](../README.md#replace-a-local-dataset).
If a reset fails before commit, the old data remains. If the result is uncertain, check
`bin/dev dogfood:status` before retrying. If replacement committed but live updates failed,
do not repeat the reset. Restore local Redis connectivity, clear stale sync state with
`bin/dev runner 'Sync::Store.clear!'`, restart local services and sign in again. Discard
old IDs, cursors, retry keys and Undo tokens. Confirm that live updates and field locks work.

Failure evidence belongs to **isolated local tests only**. In a clean test checkout with disposable
PostgreSQL 18+, isolated Redis and no real credentials:

```sh
bin/dev test test/lib/dogfood_validate_test.rb test/lib/dogfood_reset_test.rb \
  test/lib/seeds/exporters/shortcut_test.rb test/integration/private_access_test.rb \
  test/channels/application_cable/connection_test.rb test/integration/api/v1/discovery_test.rb
```

Check synthetic invalid credentials, throttling, missing workflows/pages, duplicates, bad mappings,
concurrency, mid-load rollback, interruption, stale jobs/retries, fresh second fetch and revocation.
