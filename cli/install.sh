#!/bin/sh
# Keep the entry point last so a truncated download cannot start an install.
set -eu

fail() {
  echo "codaset: $*" >&2
  exit 1
}

download() {
  curl -qfsSL --proto '=https' --proto-redir '=https' --max-time 120 \
    "https://github.com/joelmoss/codaset/releases/latest/download/$1" -o "$tmp/$1"
}

install_codaset() {
  case $(uname -s) in
    Darwin) os=darwin ;;
    Linux) os=linux ;;
    *) fail 'Only macOS and Linux are supported.' ;;
  esac
  case $(uname -m) in
    x86_64|amd64) arch=amd64 ;;
    arm64|aarch64) arch=arm64 ;;
    *) fail 'Only AMD64 and ARM64 are supported.' ;;
  esac

  [ "$os-$arch" != darwin-amd64 ] ||
    fail 'Intel Macs are not supported. On Apple silicon, install from a terminal without Rosetta.'

  bin=${CODASET_INSTALL_DIR:-"$HOME/.local/bin"}
  mkdir -p "$bin"
  bin=$(CDPATH='' cd "$bin" && pwd -P)
  [ ! -d "$bin/codaset" ] || fail "$bin/codaset is a directory."
  tmp=$(mktemp -d "$bin/.codaset.XXXXXXXX")
  trap 'rm -rf "$tmp"' EXIT
  archive=codaset_${os}_${arch}.tar.gz
  download checksums.txt
  download "$archive"
  if command -v sha256sum >/dev/null 2>&1; then
    digest=$(sha256sum < "$tmp/$archive")
  else
    digest=$(shasum -a 256 < "$tmp/$archive")
  fi
  grep -Fxq "${digest%% *}  $archive" "$tmp/checksums.txt" || fail "Checksum mismatch for $archive."

  tar -xOzf "$tmp/$archive" codaset > "$tmp/codaset"
  chmod 755 "$tmp/codaset"
  "$tmp/codaset" --version
  mv -f "$tmp/codaset" "$bin/codaset"
  echo "Installed $bin/codaset"
  case ":$PATH:" in
    *":$bin:"*) ;;
    *) echo "Add $bin to PATH to run codaset." ;;
  esac
}

install_codaset
