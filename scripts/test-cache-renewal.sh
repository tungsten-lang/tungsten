#!/usr/bin/env bash
# A link renews the cache entries it used, so that the age sweep keeps them.
# The search for snapshots and probes reads the whole cache directory, which
# all checkouts share: it may run once an hour, not after every link, or a
# test suite piles up searches faster than they finish.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TUNGSTEN="${TUNGSTEN:-$ROOT/bin/tungsten}"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/tungsten-cache-renewal.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
export TUNGSTEN_CACHE_DIR="$TMP/cache"
printf '<< 1\n' >"$TMP/a.w"

# Link, then wait for the background renewal: it renews $1 or has had 10 s.
link() {
  printf '<< %s\n' "$RANDOM$RANDOM" >"$TMP/a.w"
  "$TUNGSTEN" -o "$TMP/a" "$TMP/a.w" >/dev/null
}
old_probe() { touch -t 202001010000 "$TMP/cache/target-probe-test"; }
renewed() { find "$TMP/cache/target-probe-test" -mmin -60 | grep -q .; }
wait_renewed() {
  for _ in $(seq 100); do
    renewed && return 0
    sleep 0.1
  done
  return 1
}
fail() { echo "FAIL $1" >&2; exit 1; }

link
old_probe
rm -f "$TMP"/cache/.renewed-*
link
wait_renewed || fail "a link does not renew the probes"
stamps="$(find "$TMP/cache" -maxdepth 1 -name '.renewed-*' | wc -l | tr -d ' ')"
[[ "$stamps" = 1 ]] || fail "expected one stamp, found $stamps"

old_probe
link
sleep 2
! renewed || fail "a second link within the hour searched the directory again"

touch -t 202001010000 "$TMP"/cache/.renewed-*
link
wait_renewed || fail "the search does not run again after an hour"
echo "PASS cache renewal: one search an hour"
