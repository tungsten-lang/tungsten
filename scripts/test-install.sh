#!/usr/bin/env bash
# scripts/install.sh, end to end, against a throwaway repository served over
# file://: which version it picks, what it does before any release exists, and
# that a prebuilt package is only installed when its checksum matches.
#
# The fixture's bin/tungsten is a stub whose `bootstrap` records how it was
# called, so this builds no compiler. HOME, the install prefix and the link
# directory are all temporary: ~/.tungsten is never touched.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/tungsten-install-test.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

fail() {
  printf 'FAIL %s\n' "$1" >&2
  sed 's/^/  | /' "$TMP/out" >&2 || true
  exit 1
}

export HOME="$TMP/home" GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.invalid
export GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.invalid
mkdir -p "$HOME"
unset TUNGSTEN_HOME TUNGSTEN_BIN TUNGSTEN_REPO
FIXTURE="$TMP/fixture"
REPO="file://$FIXTURE"

# Commit a toolchain whose VERSION is $1 to the fixture repository.
fixture_commit() {
  mkdir -p "$FIXTURE/bin"
  printf '%s\n' "$1" >"$FIXTURE/VERSION"
  cat >"$FIXTURE/bin/tungsten" <<'EOF'
#!/bin/sh
root="$(cd "$(dirname "$0")/.." && pwd)"
[ "$1" = bootstrap ] || exit 0
[ "$PWD" = "$root" ] || { echo "bootstrap run from $PWD"; exit 1; }
printf '%s: %s\n' "$(cat "$root/VERSION")" "$*" >>"$root/bootstrap.log"
[ ! -e "$HOME/fail-build" ]
EOF
  chmod 755 "$FIXTURE/bin/tungsten"
  git -C "$FIXTURE" add -A
  git -C "$FIXTURE" commit -qm "$1"
}

# install PREFIX [ARG...]: run the installer into $TMP/PREFIX.
install() {
  local prefix="$TMP/$1"
  shift
  TUNGSTEN_HOME="$prefix" TUNGSTEN_BIN="$prefix.bin" TUNGSTEN_REPO="$REPO" \
    sh "$ROOT/scripts/install.sh" "$@" >"$TMP/out" 2>&1
}
said() { grep -Fq -- "$1" "$TMP/out" || fail "$2: did not say \"$1\""; }
built() {
  [[ "$(tail -n 1 "$TMP/$1/bootstrap.log" 2>/dev/null)" == "$2: bootstrap --release --strict" ]] ||
    fail "$3: did not build $2"
  [[ "$(readlink "$TMP/$1.bin/tungsten")" == "$TMP/$1/bin/tungsten" ]] || fail "$3: did not link the toolchain"
}
rejected() {
  local prefix="$1" text="$2" what="$3"
  shift 3
  if install "$prefix" "$@"; then fail "$what: was accepted"; fi
  said "$text" "$what"
  [[ ! -e "$TMP/$prefix.bin/tungsten" ]] || fail "$what: linked a toolchain"
}

git init -q -b main "$FIXTURE"
fixture_commit main-1

# --- before the first release ------------------------------------------------
install early || fail "no release yet: install failed"
said "no release has been published yet" "no release yet"
built early main-1 "no release yet"
rejected early-prebuilt "no release has been published yet" "prebuilt before a release" --prebuilt
rejected early-version "there is no release 2026.01.01" "a version that does not exist" --version 2026.01.01
printf 'ok  no release yet: says so and installs main\n'

# --- the latest release ------------------------------------------------------
# Tagged out of order, with a same-day release, a prerelease and a stray tag.
for version in 2026.02.10 2026.02.10.10 2026.02.10.9 2026.02.09 2025.12.31 2027.01.01-rc1; do
  fixture_commit "$version"
  git -C "$FIXTURE" tag -a "v$version" -m "$version"
done
git -C "$FIXTURE" tag vault
fixture_commit main-2

install latest || fail "latest release: install failed"
said "installing release 2026.02.10.10" "latest release"
built latest 2026.02.10.10 "latest release"
install early || fail "update to the latest release: install failed"
built early 2026.02.10.10 "update to the latest release"
printf 'ok  installs the latest release, and updates to it\n'

# --- an explicit choice ------------------------------------------------------
install pinned --version 2026.02.09 || fail "--version: install failed"
built pinned 2026.02.09 "--version"
install pinned --version=v2027.01.01-rc1 || fail "--version of a prerelease: install failed"
built pinned 2027.01.01-rc1 "--version of a prerelease"
install pinned --main || fail "--main: install failed"
built pinned main-2 "--main"
rejected bad-version "there is no release 2026.02.1" "part of a version" --version 2026.02.1
rejected bad-option "unknown option: --master" "an unknown option" --master
printf 'ok  --version and --main\n'

# --- what is already in the prefix -------------------------------------------
mkdir -p "$TMP/cached/cache"
printf 'keep\n' >"$TMP/cached/cache/entry"
install cached || fail "a prefix that only holds a build store: install failed"
built cached 2026.02.10.10 "a prefix that only holds a build store"
[[ "$(cat "$TMP/cached/cache/entry")" == keep ]] || fail "the build store was not kept"
mkdir -p "$TMP/foreign/bin"
printf '#!/bin/sh\n' >"$TMP/foreign/bin/tungsten"
chmod 755 "$TMP/foreign/bin/tungsten"
rejected foreign "holds a toolchain this script did not install" "a prefix with another toolchain"
git clone -q "$FIXTURE" "$TMP/edited"
printf 'edited\n' >"$TMP/edited/VERSION"
rejected edited "could not check out" "a checkout with local changes"
[[ "$(cat "$TMP/edited/VERSION")" == edited ]] || fail "local changes were overwritten"
printf 'ok  keeps a build store, another toolchain and local changes\n'

# --- failures ----------------------------------------------------------------
touch "$HOME/fail-build"
rejected failed "the compiler build failed" "a failed build"
rm "$HOME/fail-build"
REPO="file://$TMP/nowhere"
rejected offline "could not list the releases" "an unreachable repository"
REPO="file://$FIXTURE"
printf 'ok  a failed build or an unreachable repository installs nothing\n'

# --- prebuilt packages -------------------------------------------------------
case "$(uname -s)-$(uname -m)" in
  Darwin-arm64) labels=(macos-arm64) ;;
  Darwin-*) labels=(macos-x86_64-v2 macos-x86_64-v3) ;;
  *-aarch64|*-arm64) labels=(linux-arm64) ;;
  *) labels=(linux-x86_64-v2 linux-x86_64-v3) ;;
esac
assets="$FIXTURE/releases/download/v2026.02.10.10"
mkdir -p "$assets"
rejected no-assets "run this again without --prebuilt" "a release without packages" --prebuilt
for label in "${labels[@]}"; do
  package="tungsten-2026.02.10.10-$label"
  mkdir -p "$TMP/$package/bin"
  printf '#!/bin/sh\necho prebuilt\n' >"$TMP/$package/bin/tungsten"
  chmod 755 "$TMP/$package/bin/tungsten"
  tar -C "$TMP" -czf "$assets/$package.tar.gz" "$package"
done
(cd "$assets" && if command -v sha256sum >/dev/null 2>&1; then sha256sum *.tar.gz; else shasum -a 256 *.tar.gz; fi) >"$TMP/sums"

cp "$TMP/sums" "$assets/SHA256SUMS"
install prebuilt --prebuilt || fail "--prebuilt: install failed"
said "checksum verified" "--prebuilt"
[[ "$("$TMP/prebuilt.bin/tungsten")" == prebuilt ]] || fail "--prebuilt: did not link the package"
[[ ! -e "$TMP/prebuilt/bootstrap.log" ]] || fail "--prebuilt: built a compiler"
sed 's/^......../00000000/' "$TMP/sums" >"$assets/SHA256SUMS"
rejected tampered "checksum mismatch" "a package that does not match its checksum" --prebuilt
printf '%s  other.tar.gz\n' "$(printf '0%.0s' {1..64})" >"$assets/SHA256SUMS"
rejected unlisted "does not list" "a package without a checksum" --prebuilt
rm "$assets/SHA256SUMS"
rejected no-sums "has no SHA256SUMS" "a release without checksums" --prebuilt
printf 'ok  --prebuilt installs a package only when its checksum matches\n'

[[ -z "$(ls -A "$HOME")" ]] || fail "the installer wrote to HOME: $(ls -A "$HOME")"
printf 'install.sh: ok\n'
