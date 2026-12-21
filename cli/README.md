# Codaset CLI and MCP server

One `codaset` executable runs on macOS and Linux, on ARM64 and AMD64. It needs no Rails
checkout, database or language runtime. Git is optional for inferring repository context.

## Install a published release

Run the installer from the latest [GitHub Release](https://github.com/joelmoss/codaset/releases):

```sh
curl -fsSL https://github.com/joelmoss/codaset/releases/latest/download/install.sh | sh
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
or `linux` for Linux, and `arm64` for Apple silicon or aarch64, `amd64` for x86_64.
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
For API calls, inject the [private API](../README.md#private-api) credential as
`CODASET_TOKEN` in the process environment. `CODASET_HOST` defaults to
`https://codaset.app`. Check `codaset auth status` before using `codaset status` or listing
cards. Configure the MCP client to launch the installed executable with arguments
`["mcp", "--read-only"]` and the same environment.
Remove `--read-only` to expose permitted mutations. Keep tokens out of arguments and logs.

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

Run `codaset card view <ref>` before editing, assigning or moving a card. For moves and
closure you can also read `card actions`. Read `card comments` before editing or deleting
a comment. `--card` checks the parent and does not replace that read. A conditional claim
with `--if-unassigned` supplies its own original value. After a conflict, inspect the
current values before trying again. A list or saved edit also counts as a read for
the fields it shows. For example, a text list shows titles but not descriptions.
Failed output and `--quiet` without `--json` don't count as reads.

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
python3 -I -m unittest discover -s cli -p smoke_test.py
goreleaser check
goreleaser release --snapshot --clean
python3 cli/smoke.py
```

`--clean` replaces `cli/dist/`. Keep `--snapshot` for local builds. No tags, release tokens
or Codaset credentials are needed. The smoke test verifies all four archives and checksums.
It runs the installer in a temporary directory with local downloads and checks the version
stamped at build time, help, shell completion and MCP initialization against a synthetic
loopback API. Local `go build` binaries report `codaset version dev`.

## Publish

In `joelmoss/codaset`, create a `release` environment with required reviewers and a deployment
rule that allows only `v*` tags. The workflow uses its own `GITHUB_TOKEN` to publish.

The [CLI workflow](../.github/workflows/cli.yml) tests snapshots on CLI changes. Only a pushed
stable `vMAJOR.MINOR.PATCH` tag triggers publication, and only for a commit already on
`master`. GoReleaser builds the tagged release once without publishing it. Each native runner
uses `install.sh` to install the matching archive and runs the smoke test. After all four pass
and a reviewer approves the `release` environment, the release job checks the tag and refuses
to replace a newer release. It uploads the tested archives, `checksums.txt` and `install.sh`
to GitHub Releases.

Check the published assets and run the installer before announcing availability. If publication
fails, use **Re-run failed jobs** to reuse the tested files. Rerunning all jobs rebuilds and
retests the release and may pick up a newer Go patch. If the tag points to the wrong commit,
delete it and tag a `master` commit.
