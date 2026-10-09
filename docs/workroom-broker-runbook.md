# Workroom broker runbook

The Workroom credential broker (joelmoss/workroom#250, codaset#40) lets remote Workroom workrooms
fetch and push to GitHub while the user's laptop is closed. It holds each user's GitHub App user
token and mints one-hour installation tokens, scoped to one repository, for the agent on the
remote machine. This page covers setting it up and what to do when something goes wrong.

## Moving parts

- **Workroom GitHub App**: repository permissions `contents: write` and `workflows: write`, account
  permission "email addresses: read", "Expire user authorization tokens" on. Named "Workroom"
  with `public/images/workroom-app-logo.png` as its logo; callback URL `https://codaset.dev/workroom/sign-in/callback`.
- **Secrets** (Rails credentials): `github_app` (`app_id`, `client_id`, `client_secret`,
  `private_key`, `slug`) and `active_record_encryption` (`primary_key`, `deterministic_key`,
  `key_derivation_salt`; generate with `bin/rails db:encryption:init`). `smtp` for the
  account-link email, sent through Resend: `address: smtp.resend.com`, `port: 587`,
  `user_name: resend`, `password:` a Resend API key; codaset.dev must be verified in Resend. A missing broker secret makes every broker endpoint answer 503
  `broker_unavailable` naming it; the rest of the site is unaffected.
- **Solid Cache** (`solid_cache_entries`, primary database): proof replay ids (fail closed),
  rate limits (fail open), sign-in attempts and loopback codes.
- **Client IPs**: per-IP rate limits key on `request.remote_ip`. Behind Cloudflare and Caddy that
  is the Cloudflare edge unless `CloudflareClientIp` (`config/initializers/cloudflare_client_ip.rb`)
  takes the visitor from `CF-Connecting-IP`. It holds Cloudflare's published ranges; refresh them
  from `cloudflare.com/ips-v4` and `ips-v6` when Cloudflare announces a change.
- **Rate limits** (all answer 429 `rate_limited`): `POST /broker/grants` 60 an hour and
  `POST /broker/base-clone-tokens` 10 an hour, each per device key; `agents#token` 120 an hour per
  agent key; `agents#enrol` 10 per 10 minutes and `devices#create` 10 a minute, both per IP;
  install checks 30 an hour per user. Rails keys a limit by controller and `by:` only, so two
  limits in one controller that share a `by:` need distinct `name:`s, or they share a counter
  (`GrantsController` did, until grant creates started using up the base-clone-token allowance).
- **Sidekiq**: `RevokeIssuedTokenJob`, `SuspendUserGrantsJob`, `ResumeSuspendedGrantsJob`.
- **Tables**: `github_identities`, `devices`, `workroom_grants`, `issued_tokens`, `broker_events`.

## Deploying

Credentials first, then migrations, then code. There is no feature flag: broker routes answer as
soon as the code is live. After deploying: `/up`, `/workroom`, `/install/<your org>`, then a
sign-in from a Nightly Workroom build and a mint from a test workroom.

JS dependencies: `.hatchbox/pre-build` runs `bun install --frozen-lockfile` before the build
(Proscenium 0.26 has no registry). Skipping it does not fail the build: `assets:precompile` exits 0
and the compiled chunks keep bare imports such as `from"idiomorph"`, which a browser cannot
resolve. On a release, `ls node_modules` should list packages and
`grep -rlE 'from"(idiomorph|@rails/actioncable)"' public/assets --include='*.js'` should print
nothing.

## Rolling back

1. Revert the deploy. The reverted app has no broker routes, so nothing can mint a new token.
2. From a checkout of the **pre-revert** commit, with production credentials and database access,
   run `bin/rails workroom_broker:revoke_all_tokens`. It revokes every unexpired issued token at
   GitHub and exits non-zero if any revocation failed; re-run it until it succeeds.

Tokens left unrevoked expire within an hour regardless. The tables stay; redeploy when fixed.

## Rotating the App's private key

Generate a new key in the App's settings (GitHub allows several at once), put it in the
`github_app.private_key` credential, deploy, confirm a mint works, then delete the old key in
GitHub. Issued tokens and user tokens are unaffected.

## GitHub is down

Mints fail with `github_unavailable` (503); the agent's git helper keeps the token it has until it
expires, so pushes continue for up to an hour. Push re-checks that fail transiently keep the last
answer, so no grant is withdrawn because GitHub was unreachable. Revocations retry in Sidekiq and
are re-queued by later broker requests.

## Sidekiq backlog or Redis down

Revocations wait. Each broker request claims up to 20 due revocations and re-queues them, once
per token every five minutes. A token nobody revokes still dies within the hour.

## "My remote workroom can't push"

1. Find the user and their grants: `User.find_by(email_address:).workroom_grants`.
2. Read the grant's `state` and `state_reason`:
   - `suspended` / `sign_in`: the user's GitHub access died (they revoked the App, or the refresh
     token was rejected). They sign in again from Workroom; their grants resume if they can
     still push.
   - `suspended` / `app_not_installed`: the App was removed from the repository's owner, or the
     repository was deselected (or deleted). An org admin reinstalls it via
     `https://codaset.dev/install/<owner>`; the next mint recovers.
   - `withdrawn` / `no_push_access`: the user can no longer push. Final; the workroom needs a new
     grant once access is restored.
   - `cancelled`: the workroom was destroyed, its Mac was cut off (`device_removed`), or the
     enrolment code expired (`code_expired`).
3. `BrokerEvent.where(workroom_grant_id:).order(:created_at)` shows who did what and when.
4. Logs: every broker request logs one `[broker]` line with the action, status, outcome, device,
   grant, client and request id. `client` is the User-Agent: a Mac sends
   `Workroom/<version> (<dev|nightly|release>; build <n>)`, and the account page shows it per Mac
   (`devices.client`, updated when the app updates).
5. Orgs with an IP allow list answer `ip_allow_list`: not supported yet.

## Live test

`test/integration/github_app_live_test.rb` proves the GitHub assumptions against a real test App
(token scope, read-only tokens, workflow files, revocation, the repository-access 422, the push
check). Set the `GITHUB_APP_LIVE_*` variables listed at the top of that file and run it with
`bin/dev test test/integration/github_app_live_test.rb`. It creates and deletes a branch and a
workflow file in repository A, so point it at throwaway repositories.
