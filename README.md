# Codaset

Codaset tracks software work for small teams. See [product](PRODUCT.md), [vocabulary](GLOSSARY.md),
[workflows](WORKFLOW.md), [sync](docs/sync.md), [design](DESIGN.md) and [decisions](docs/adr/).
For the standalone command line and MCP server, see [installation and releases](cli/README.md).

## Local setup

With PostgreSQL, Redis, Ruby and Bun installed, run `bin/setup`. Use `bin/dev` to start Rails
with the checkout's own Redis and `.env.local`.
If Postgres.app cannot verify trust authentication, ask the owner to approve the connection.

Visit `https://codaset.localhost/` (`https://<directory>.localhost/` in a worktree).
Signed-out visitors see the public homepage. Sign in at `/session/new` to see the dashboard.
Only on a local development host, use the seed `margaret.hamilton@codaset.dev` and the prefilled
code. Development mail is at `/letter_thief`.

## Private production access

Follow the [operator runbook](docs/dogfooding.md) for Hatchbox configuration, both imports,
launch checks, recovery and retirement.

Set `PRIVATE_ACCESS=1` and `PRIVATE_ACCESS_EMAILS` to a comma-separated list of allowed email
addresses, then restart the app. Bookmark `/session/new`. Visitors see the landing page at `/`;
signed-in users on the list see their dashboard. Any other switch value or an empty list disables
private access.

### Private API

See the [v1 OpenAPI contract](docs/openapi/v1.yml) for discovery, pagination and errors.
Use `codaset auth login` for the CLI or connect an MCP client to
`https://codaset.app/mcp`. See [client setup](cli/README.md#connect-to-codaset).
Both use OAuth authorization codes with S256 PKCE and your existing Codaset sign-in.
Each connection starts with **Read only** selected. Choose **Read and write** to allow changes.
Disconnect an app under **Account menu → Connected apps**. Switching private access off suspends
grants. Removing the email from the allowlist and restarting the web server revokes them.

The CLI uses the public client `codaset-cli` for `/api/v1`. Hosted MCP clients discover
`/.well-known/oauth-protected-resource/mcp` and `/.well-known/oauth-authorization-server`,
register as public clients at `/oauth/register` and request the `/mcp` resource. Tokens for
one resource do not work on the other. Access tokens expire after 15 minutes. Refresh tokens
rotate on use and expire after 30 days of inactivity. Submitting the same sign-in code twice
disconnects that connection only. Keep the OAuth tables across resets. Approved apps stay
connected after a reset, but must read the new dataset before making changes.

For existing clients that use a configured token, set `DOGFOOD_OPERATOR_EMAIL` to an address
in `PRIVATE_ACCESS_EMAILS` and `DOGFOOD_API_TOKEN` to a fresh random secret (32+ random
bytes, hex). The matching `CODASET_TOKEN` overrides stored CLI credentials. Unset it
before signing in with OAuth. Remove the shared secret and restart after migrating clients.

### Validate a dogfood snapshot

Set `DOGFOOD_OPERATOR_EMAIL` to an address in `PRIVATE_ACCESS_EMAILS`. Set `DOGFOOD_GITHUB_LOGIN`
and `DOGFOOD_SHORTCUT_MEMBER_ID` to that person's GitHub login and Shortcut member ID. Give the
import process `DOGFOOD_GITHUB_TOKEN` with read access to Issues on the seven configured repositories
and `SHORTCUT_API_TOKEN` for the configured workspace.

Run `bin/rails dogfood:validate` on the deployed release. Private access can stay off. Each run
fetches all nine sources and loads them into temporary PostgreSQL tables. The current dataset
stays available. Check the counts and warnings on success. If the command exits with status 1,
correct the problem at the reported stage and run it again.

### Replace the dogfood dataset

Set `DOGFOOD_RESET_ENABLED=true` for the import process and run `bin/rails dogfood:reset`
manually. There is no prompt. This setting is independent of private access. A second reset
is refused while one is running. Ordinary deploys migrate and synchronise workflow templates
without resetting the dataset.

Reset fetches and validates all nine sources again. Check the counts and warnings. A failed
preflight leaves the dataset available. Replacement discards local work, customisations, sessions
and sign-in codes in one transaction. If it rolls back, correct the reported problem and rerun.
If the commit result is uncertain, check the current dataset ID before retrying. On success,
sign in again and refresh any saved card IDs. The configured API credential and its revocation
history survive replacement.
Use `bin/rails dogfood:status` to check the committed dataset and operator with access off.

## Checks

Run `bin/dev test`, `bun test`, `bin/rubocop` and, for browser flows, `bin/dev test:system`.
If the sandbox blocks worker sockets, use `PARALLEL_WORKERS=1 bin/dev test`. Bun's Proscenium
daemon also needs sockets. If interrupted browser tests leave fixture foreign-key violations,
check the database prefix, then run `RAILS_ENV=test bin/dev db:test:prepare` on the test DB.

