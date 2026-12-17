# Codaset CLI and MCP server

One `codaset` executable runs on macOS and Linux, on ARM64 and AMD64. It needs no Rails
checkout, database or language runtime. Git is optional for inferring repository context.

## Install a published release

With Homebrew 7.0.11 or later:

```sh
brew tap joelmoss/tap
brew trust --cask joelmoss/tap/codaset
brew install --cask joelmoss/tap/codaset
```

Alternatively, download `checksums.txt` and the matching archive from the **same**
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
or Codaset credentials are needed. The smoke test verifies all four archives, checksums and
cask downloads, installs the native archive in a temporary directory and checks the version
stamped at build time, help, shell completion and MCP initialization against a synthetic
loopback API. Local `go build` binaries report `codaset version dev`.

## Publish

Before the first release, create a public `joelmoss/homebrew-tap` repository with an initial
commit. Allow a fine-grained token to write contents only in that tap. In `joelmoss/codaset`,
create a `release` environment with required reviewers and a deployment rule that allows only
`v*` tags, and store the token there as its `HOMEBREW_TAP_TOKEN` secret. The workflow uses its
own `GITHUB_TOKEN` for GitHub Releases.

The [CLI workflow](../.github/workflows/cli.yml) tests snapshots on CLI changes. Only a pushed
stable `vMAJOR.MINOR.PATCH` tag triggers publication, and only for a commit already on
`master`. GoReleaser builds the tagged release once without publishing it. Each native runner
installs those archives through a local copy of the generated cask, compares the installed
binary to the one exercised by the smoke test, and checks that it reports the tag's version.
After all four pass and a reviewer approves the `release` environment, the release job:

1. refuses a tag whose commit is not on `master`;
2. checks that the tested files were built from this tag;
3. proves the tap token can push, with `git push --dry-run`, before publishing anything;
4. refuses a version older than the tap's current cask (the same version may be republished);
5. uploads the tested archives and `checksums.txt` to the GitHub Release;
6. commits the tested `Casks/codaset.rb` to the tap.

Check both destinations before announcing availability. If the job fails, fix the cause (for
example, replace the tap token) and use **Re-run failed jobs**. The rerun publishes the same
tested files: it replaces assets already on the release and skips a cask the tap already has.
Re-running all jobs rebuilds the same commit and retests it before publishing. The archives
come out identical only if setup-go resolves the same Go patch release (`1.27.x` floats);
otherwise the rerun replaces the assets, checksums and cask with the new, retested build. For
a tag on the wrong commit, delete the tag and tag a `master` commit.
