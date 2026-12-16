# Codaset

Codaset tracks software work for small teams. See [product](PRODUCT.md), [vocabulary](GLOSSARY.md),
[workflows](WORKFLOW.md), [sync](docs/sync.md), [design](DESIGN.md) and [decisions](docs/adr/).

## Local setup

With PostgreSQL, Redis, Ruby and Bun installed, run `bin/setup`. Use `bin/dev` to start Rails
with the checkout's own Redis and `.env.local`. Set `WIP=1` there for the authenticated app.
If Postgres.app cannot verify trust authentication, ask the owner to approve the connection.

Visit `https://codaset.localhost/session/new` (`https://<directory>.localhost` in a worktree).
Only on a local development host, use the seed `margaret.hamilton@codaset.dev` and the prefilled
code. Development mail is at `/letter_thief`.

## Private production access

Set `PRIVATE_ACCESS=1` and `PRIVATE_ACCESS_EMAILS` to a comma-separated list of allowed email
addresses, then restart the app. Bookmark `/session/new`. Visitors see the landing page at `/`;
signed-in users on the list see their dashboard. Any other switch value or an empty list disables
private access. Production ignores `WIP`.

## Checks

Run `bin/dev test`, `bun test`, `bin/rubocop` and, for browser flows, `bin/dev test:system`.
If the sandbox blocks worker sockets, use `PARALLEL_WORKERS=1 bin/dev test`. Bun's Proscenium
daemon also needs sockets. If interrupted browser tests leave fixture foreign-key violations,
check the database prefix, then run `RAILS_ENV=test bin/dev db:test:prepare` on the test DB.

