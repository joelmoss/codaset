#!/usr/bin/env bash
# Shared database-naming logic for scripts/workroom_setup and workroom_teardown.
# Sourced, never executed. Requires WORKROOM_ROOT_PATH.
#
# The two scripts must agree exactly on the prefix a workroom's databases live under:
# setup records the prefix in the workroom's .env.local, and teardown checks the recorded
# prefix against the one it would have derived before dropping anything. Keeping the
# derivation in one file is what makes that check meaningful — two copies could drift, and
# then teardown would either refuse (leaving databases orphaned) or accept a prefix that
# isn't this workroom's.

# Postgres truncates identifiers at 63 bytes, silently, which would collide two workrooms
# whose names share a long stem onto one database. The longest name we derive from the
# prefix is `<prefix>_development`, so the prefix itself gets 63 minus those 12 bytes.
MAX_DB_PREFIX_LEN=51

# Names reach us from `workroom create <name>` and end up in three places that each
# constrain them: a quoted Postgres identifier, a single-quoted SQL string literal, and
# teardown's POSIX regex. ASCII letters, digits, hyphen and underscore are safe in all
# three. Restricting to ASCII also keeps bash's character counting equal to Postgres's byte
# counting, so the length cap below can't be fooled by a multibyte locale into producing a
# name Postgres still truncates.
db_name_safe() {
  [[ "$1" =~ ^[A-Za-z0-9_-]+$ ]]
}

# Prints the value assigned to key $1 in the env file $2, or nothing if the file or key is
# absent. Takes the last assignment, as dotenv does within a single file. Assumes the plain,
# unquoted `KEY=value` form used throughout our .env files.
read_env_var() {
  [[ -f "$2" ]] || return 0
  sed -n "s/^[[:space:]]*$1=//p" "$2" | tail -n 1
}

sha256_hex() {
  # shasum ships with macOS and most Linux distros; sha256sum is the GNU name.
  if command -v shasum >/dev/null 2>&1; then
    shasum -a 256
  else
    sha256sum
  fi
}

# The database name prefix the parent project is using. config/database.yml derives
# `<prefix>_development` and `<prefix>_test` from it, and the fallback here must match the
# ENV.fetch default there — for the root project that fallback IS the answer, since nothing
# assigns DB_LOCAL_PREFIX outside a workroom's own .env.local. The files are read anyway so
# that a workroom nested under another resolves against its parent, and .env.local wins over
# .env, as it does for dotenv.
#
# Files only, never the environment: workroom_teardown sources the workroom's own .env.local
# under `set -a` before calling us, so reading the environment here would return the
# WORKROOM's prefix as the root's. Teardown's guard re-derives the expected prefix from this
# function, so that would make it compare a value against itself-plus-the-name and refuse
# every time, orphaning the databases it exists to drop.
root_db_prefix() {
  local prefix
  prefix=$(read_env_var DB_LOCAL_PREFIX "${WORKROOM_ROOT_PATH}/.env.local")
  [[ -n "$prefix" ]] || prefix=$(read_env_var DB_LOCAL_PREFIX "${WORKROOM_ROOT_PATH}/.env")
  echo "${prefix:-codaset}"
}

# The prefix for the workroom named $1. Hyphens are kept: every identifier we build is
# quoted, and folding `-` to `_` would map the distinct names `foo-bar` and `foo_bar` onto
# one prefix, so the second workroom would silently adopt the first's databases. Over-long
# prefixes keep a truncated stem plus a hash of the full value, so workrooms sharing a stem
# still get distinct databases.
#
# Prints nothing and returns 1 if the result wouldn't be safe to use.
workroom_db_prefix() {
  local name="$1" candidate hash

  candidate="$(root_db_prefix)_${name}"
  db_name_safe "$candidate" || return 1

  if ((${#candidate} <= MAX_DB_PREFIX_LEN)); then
    echo "$candidate"
    return
  fi

  hash=$(printf '%s' "$candidate" | sha256_hex | cut -c1-8)
  # Stem + '_' + 8 hash chars == MAX_DB_PREFIX_LEN.
  echo "${candidate:0:$((MAX_DB_PREFIX_LEN - 9))}_${hash}"
}
