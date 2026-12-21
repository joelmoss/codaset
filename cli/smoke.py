"""Verify GoReleaser's unpublished build: the files the release job uploads unchanged."""

import hashlib
import json
import re
import subprocess
import sys
import tarfile
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
from select import select
from tempfile import TemporaryDirectory
from threading import Thread


def verify(dist):
    checksums = (dist / "checksums.txt").read_text().splitlines()
    archives = {path.name for path in dist.glob("*.tar.gz")}
    expected = {f"codaset_{os}_{arch}.tar.gz"
                for os in ("darwin", "linux") for arch in ("amd64", "arm64")}
    if archives != expected:
        raise SystemExit(f"Expected four release targets, found: {archives}")
    for name in sorted(archives):
        path = dist / name
        digest = hashlib.sha256(path.read_bytes()).hexdigest()
        if f"{digest}  {name}" not in checksums:
            raise SystemExit(f"Missing or incorrect checksum: {name}")
        with tarfile.open(path) as archive:
            if archive.getnames() != ["codaset"] or not archive.getmember("codaset").isfile():
                raise SystemExit(f"Expected only the standalone executable in {name}")
        print(f"Verified {name}")


def built_version(dist):
    return json.loads((dist / "metadata.json").read_text())["version"]


def check_version(home, version):
    env = {"HOME": str(home), "PATH": str(home)}
    output = subprocess.check_output(["codaset", "--version"], cwd=home, env=env, timeout=10)
    if output.decode().strip() != f"codaset version {version}":
        raise SystemExit(f"Expected codaset version {version}, got: {output.decode().strip()}")


def stable_version(tag):
    match = re.fullmatch(r"v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)", tag)
    if not match:
        raise SystemExit(f"Expected a stable vMAJOR.MINOR.PATCH tag, got {tag}")
    return tuple(int(part) for part in match.groups())


def refuse_downgrade(current, new):
    version = stable_version(new)
    if current and version < stable_version(current):
        raise SystemExit(f"Refusing to replace {current} with {new}")


def install(home, dist):
    # Serve the unpublished release files in place of GitHub. Use the real installer over stdin.
    curl = home / "curl"
    curl.write_text("""#!/bin/sh
set -eu
while [ "$1" != "-o" ]; do url=$1; shift; done
case "$url" in
  https://github.com/joelmoss/codaset/releases/latest/download/*) cp "$DIST/${url##*/}" "$2" ;;
  *) exit 1 ;;
esac
""")
    curl.chmod(0o755)
    env = {"HOME": str(home), "PATH": f"{home}:/usr/bin:/bin", "DIST": str(dist)}
    with Path(__file__).with_name("install.sh").open() as script:
        subprocess.run(["sh"], stdin=script, env=env, check=True, timeout=30)
    return home / ".local" / "bin"


class Context(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path != "/api/v1/context":
            self.send_error(404)
            return
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.end_headers()
        self.wfile.write(b'{"user":{"id":"test"},"dataset_id":"sample",'
                         b'"environment":"test","scopes":["read"]}')


def smoke(home, version):
    # No checkout, Git, runtimes, inherited credentials or user configuration.
    check_version(home, version)
    env = {"HOME": str(home), "PATH": str(home)}
    for args in (["--help"], ["completion", "zsh"]):
        output = subprocess.check_output(["codaset", *args], cwd=home, env=env, timeout=10)
        if b"codaset" not in output:
            raise SystemExit(f"Unexpected output from codaset {args}")

    with HTTPServer(("127.0.0.1", 0), Context) as server:
        Thread(target=server.serve_forever, daemon=True).start()
        env.update(CODASET_HOST=f"http://127.0.0.1:{server.server_port}", CODASET_TOKEN="synthetic")
        request = {"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {
            "protocolVersion": "2025-11-25", "capabilities": {},
            "clientInfo": {"name": "smoke", "version": "1"}}}
        with subprocess.Popen(["codaset", "mcp", "--read-only"], cwd=home, env=env,
                              stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True) as peer:
            try:
                print(json.dumps(request), file=peer.stdin, flush=True)
                if not select([peer.stdout], [], [], 10)[0]:
                    raise SystemExit("MCP initialization timed out")
                reply = json.loads(peer.stdout.readline())
                if reply["id"] != 1 or reply["result"]["serverInfo"]["name"] != "codaset":
                    raise SystemExit("Unexpected MCP server")
                peer.stdin.close()
                if peer.wait(timeout=10):
                    raise SystemExit("MCP shutdown failed")
            finally:
                if peer.poll() is None:
                    peer.kill()
                server.shutdown()
    print(f"Installed CLI {version} help, zsh completion and MCP initialization passed")


if __name__ == "__main__":
    dist = Path(__file__).resolve().parent / "dist"
    if sys.argv[1:2] == ["--refuse-downgrade"]:
        refuse_downgrade(sys.argv[2], "v" + built_version(dist))
        sys.exit()
    verify(dist)
    with TemporaryDirectory() as tmp:
        binary_dir = install(Path(tmp), dist)
        smoke(binary_dir, built_version(dist))
