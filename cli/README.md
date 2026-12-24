# Codaset CLI and MCP server

One `codaset` executable runs on Apple silicon Macs, and on Linux on ARM64 and AMD64. It needs no
Rails checkout, database or language runtime. Git is optional for inferring repository context.

## Install a published release

Run the installer from the latest [GitHub Release](https://github.com/joelmoss/codaset/releases):

```sh
curl -fsSL https://codaset.app/cli/install.sh | sh
```

The script checks the archive's SHA256 checksum and installs `codaset` in `~/.local/bin`.
Add that directory to `PATH` if needed. To choose a different directory, replace `sh` after
the pipe with `CODASET_INSTALL_DIR=/your/bin sh`. You need `curl`, `tar` and either `sha256sum`
or `shasum`. The installer doesn't use sudo or change your shell settings.

To update the CLI and its MCP server, run:

```sh
codaset update
```

The command checks GitHub for a newer stable release. It verifies the archive against the
SHA256 digest from GitHub before replacing the executable in place. The directory must be
writable. Restart any running MCP clients to use the new version. Neither installation nor
updates need Codaset credentials. For development builds, use the installer instead.

### Manual installation

Download `checksums.txt` and the matching archive from the **same**
[GitHub Release](https://github.com/joelmoss/codaset/releases). Choose `darwin` for macOS
or `linux` for Linux, and `arm64` for Apple silicon or aarch64, `amd64` for x86_64 Linux. Intel
Macs aren't supported.
For example, in a fresh directory on a Linux x86_64 workroom:

```sh
archive=codaset_linux_amd64.tar.gz
grep -F "  $archive" checksums.txt | sha256sum -c - &&
  tar -xzf "$archive" codaset &&
  install -Dm755 codaset "$HOME/.local/bin/codaset"
```

On macOS, use `shasum -a 256 -c -` for verification and `mkdir -p "$HOME/.local/bin"`
followed by `install -m755 codaset "$HOME/.local/bin/codaset"` after extraction. Include
the install directory in `PATH`. Releases are not Apple notarized. If Gatekeeper blocks
launch, verify the checksum and review the app in System Settings → Privacy & Security.

## Connect to Codaset

Check `codaset --version`, `codaset --help` and `codaset completion zsh` without credentials.
Run these commands on a machine with a browser and macOS Keychain or Linux Secret Service:

```sh
unset CODASET_TOKEN
codaset auth login
codaset auth status
codaset status
```

Check the account and return address before you choose **Allow access**. The default is
**Read only**. Choose **Read and write** if you want to change cards or comments. The browser
returns to a temporary port on `127.0.0.1`. If it doesn't open, use the link printed in the
terminal on that machine. The CLI stores your grant in the system keyring and renews it
automatically. `CODASET_HOST` defaults to `https://codaset.app`. Each host has its own sign-in.

Run `codaset auth logout` to revoke this installation and clear its keyring entry. If the
server was unreachable, disconnect the app from the account menu in Codaset. An explicit
`CODASET_TOKEN` still overrides the keyring for API calls. Unset it when switching to OAuth.

## Connect an MCP client

Use Streamable HTTP with `https://codaset.app/mcp`. No CLI installation or shared token is
needed. For example, in a client that uses `mcpServers`:

```json
{
  "mcpServers": {
    "codaset": { "type": "http", "url": "https://codaset.app/mcp" }
  }
}
```

Authorise each client in the browser. **Read only** exposes the 16 read tools.
**Read and write** adds 18 write tools. Disconnect individual grants in **Account menu → Connected
apps**. The CLI and MCP clients have separate grants.

The hosted server can't read your checkout. Pass `repo` as `owner/repo` on tools that accept
it. A coding agent can get this from the checkout's Git origin. Outside a recognised checkout,
omit it and use explicit project or organisation filters. Always read through the client you
will use to make changes.

For clients that only support stdio, `codaset mcp --read-only` still uses the CLI sign-in and
the local Git origin. Remove `--read-only` to expose permitted mutations.

## Editing safely

Start a separate CLI session for each terminal, script or agent that will make changes.
Run this once before the first read:

```sh
export CODASET_SESSION=$(codaset session)
codaset status
```

Keep the same value for subsequent commands, including retries. If an agent starts a
new shell for each command, pass the value in each shell's environment. Give independent
agents fresh values even when they inherit the same environment. Sharing a value shares
the record of what you read and any pending writes.

Without `CODASET_SESSION` you can still read, but writes and previews exit with code 2
(`missing_session`).
Each MCP server has its own session. Read through the interface you plan to write with.

Run `codaset card view <ref>` before editing, assigning or moving a card, or changing its
parent. For moves and closure you can also read `card actions`. For a child, `card children`
on its parent counts as reading its parent. Read `card comments` before editing or deleting
a comment. `--card` checks the comment's card and does not replace that read. A conditional claim
with `--if-unassigned` supplies its own original value. After a conflict, inspect the
current values before trying again. A list or saved edit also counts as a read for
the fields it shows. For example, a text list shows titles but not descriptions.
Failed output and `--quiet` without `--json` don't count as reads.

Every card in a project has a number, such as `CODA-12`. It starts with the project's code, which
`codaset project list` shows. A card number works anywhere a reference such as `owner/repo#42`
does, in either case, and a card's old numbers still find it. Two organisations can use the same
number. The command then lists the cards that match, so you can use the UUID of the one you mean.
A bare number such as `42` always means a GitHub issue in the current repository.

A card can have one parent, and a child can't have children of its own. `card children <ref>`
shows how many are closed and lists them in order. Use `card create-child`, `card set-parent`,
`card remove-parent` and `card reorder-child` to change them. `--hide-children` leaves cards
with a parent out of `card list` and `search`.

A card can also wait for other cards. `card blockers <ref>` lists the cards to finish first, and
`card blocked-cards <ref>` lists the cards that wait for this one. Use
`card add-blocker <ref> <blocker-ref>` and `card remove-blocker <ref> <blocker-ref>` to change
them. `--blocked` on `card list` and `search` shows only cards that wait for an open card, and
`--blocked=false` shows the others.

Related cards are linked for context only. `card related <ref>` lists them. Use
`card add-related <ref> <related-ref>` and `card remove-related <ref> <related-ref>` to change
them. The link reads the same from both cards.

To work through a parent, find its next child, claim it and then start it:

```sh
codaset workflow view Engineering                                  # copy the status UUIDs
codaset card next CODA-12 --status <ready-id> --start <doing-id>   # finds CODA-15
codaset card claim-next CODA-12 CODA-15 --status <ready-id> --start <doing-id>
codaset card view CODA-15                                          # check it is still yours
codaset card move CODA-15 --to <doing-id>
```

`card next` finds the first child that is open, unassigned, not blocked and in a `--status` you
name, and says why it skipped others. Both flags take status UUIDs only, because a status name
doesn't say that its cards are ready. Repeat `--status` for each ready status. `--start` also
requires that you could move the card there, and each workflow can have one. `card claim-next`
assigns the card to you only if it is still the next, and doesn't start it. Start it with
`card move`, not `card advance`, because Advance can skip a status.

A person must confirm closing a parent with open children or starting a blocked card.
`card actions` marks these actions, and the error gives the page where a person can confirm.

For `--to`, use the status name, the full label shown by `card actions` or the UUID.
If more than one stage has the same status name, use the label or UUID.

Name a member by full email address, by login (`ada` for `ada@example.com` or
`ada (GitHub)`), by UUID or as `me`. A login that matches more than one person is refused
with the candidates; use the full name or UUID shown.

The CLI keeps field digests in your user cache by host, account email, session and
dataset. Until a write gets a definite answer it also stores the request, including any
private text, and its key in an owner-only file. Verify the result before repeating the
identical command with the same input and repository context: the repeat replays the
stored request with its original key and says `replayed`, so it can't apply twice. A
pending create uses its original destination even if someone renamed the project.
`codaset pending list` shows unconfirmed writes in this session, and
`codaset pending discard <key>` drops one after you have checked the card. A pending write
older than 24 hours is replayed only with `--idempotency-key <key>`. After reset, read again and
discard old IDs, keys and Undo tokens.

## Test without publishing

```sh
go -C cli test ./...
python3 -I -B -m unittest discover -s cli -p smoke_test.py
goreleaser check
goreleaser release --snapshot --clean
python3 cli/smoke.py
```

`--clean` replaces `cli/dist/`. Keep `--snapshot` for local builds. No tags, release tokens
or Codaset credentials are needed. The smoke test verifies all three archives and checksums.
It runs the installer in a temporary directory with local downloads and checks the version
stamped at build time, help, shell completion and MCP initialization against a synthetic
loopback API. Local `go build` binaries report `codaset version dev`.

## Publish

In `joelmoss/codaset`, create a `release` environment with required reviewers and a deployment
rule that allows only `v*` tags. The workflow uses its own `GITHUB_TOKEN` to publish.

The [CLI workflow](../.github/workflows/cli.yml) tests snapshots on CLI changes. Only a pushed
stable `vMAJOR.MINOR.PATCH` tag triggers publication, and only for a commit already on
`master`. GoReleaser builds the tagged release once without publishing it. Each native runner
uses `install.sh` to install the matching archive and runs the smoke test. After all three pass
and a reviewer approves the `release` environment, the release job checks the tag and refuses
to replace a newer release. It uploads the tested archives, `checksums.txt` and `install.sh`
to GitHub Releases.

Check the published assets and run the installer before announcing availability. If publication
fails, use **Re-run failed jobs** to reuse the tested files. Rerunning all jobs rebuilds and
retests the release and may pick up a newer Go patch. If the tag points to the wrong commit,
delete it and tag a `master` commit.
