#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
COMPILER="${TUNGSTEN_COMPILER:-$ROOT/bin/tungsten-compiler}"
REAL_CC="${REAL_CC:-$(command -v clang)}"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/tungsten-compile-profiles.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT INT TERM

# Each profile is a set of flags for the backend that links the program: Cinder
# by default, clang with TUNGSTEN_BACKEND=clang. Both are pinned here, so an
# ambient backend or override must not stand in for them.
unset TUNGSTEN_CLANG_OPT TUNGSTEN_LINK_CACHE TUNGSTEN_BACKEND

printf '<< "profile probe"\n' >"$TMP/probe.w"
cat >"$TMP/trace-cc" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >>"$TRACE_FILE"
exec "$REAL_CC" "$@"
SH
# The driver starts Cinder as `env NAME=VALUE... bits/tungsten-cinder/bin/cinder
# compile ...`, so an `env` first on PATH sees every Cinder command line.
mkdir "$TMP/shim"
cat >"$TMP/shim/env" <<'SH'
#!/bin/bash
case " $* " in
  *"/cinder compile "*) printf '%s\n' "$*" >>"$TRACE_FILE" ;;
esac
exec /usr/bin/env "$@"
SH
chmod +x "$TMP/trace-cc" "$TMP/shim/env"

# traced NAME CACHE COMMAND...: run the compiler with a tracing C compiler.
# Every clang invocation lands in $TMP/NAME.trace, one command line per line;
# the last line is the link. Cases that name the same CACHE share its runtime
# archive. TUNGSTEN_INCREMENTAL=0 turns the binary caches off, so every case
# still runs its own link.
traced() {
  local name="$1" cache="$2"
  shift 2
  : >"$TMP/$name.trace"
  TRACE_FILE="$TMP/$name.trace" REAL_CC="$REAL_CC" \
    TUNGSTEN_BACKEND=clang TUNGSTEN_CC="$TMP/trace-cc" \
    TUNGSTEN_CACHE_DIR="$TMP/cache-$cache" \
    TUNGSTEN_INCREMENTAL=0 \
    "$COMPILER" "$@" >"$TMP/$name.build"
}

# cinder_traced NAME COMMAND...: the same for the default backend's command.
cinder_traced() {
  local name="$1"
  shift
  : >"$TMP/$name.trace"
  TRACE_FILE="$TMP/$name.trace" PATH="$TMP/shim:$PATH" \
    TUNGSTEN_CACHE_DIR="$TMP/cache-cinder" TUNGSTEN_INCREMENTAL=0 \
    "$COMPILER" "$@" >"$TMP/$name.build"
}

link_of() { tail -n 1 "$TMP/$1.trace"; }

has() { grep -Eq -- "(^| )$2( |$)" <<<"$1"; }

# expect WHAT LINE [+FLAG | -FLAG | +~REGEX | -~REGEX]...
#   +FLAG   the command line carries FLAG as a whole word
#   -FLAG   it does not
#   +~RE    the command line matches RE anywhere (paths)
#   -~RE    it does not
expect() {
  local what="$1" line="$2" spec
  shift 2
  for spec in "$@"; do
    case "$spec" in
      +~*) grep -Eq -- "${spec#+~}" <<<"$line" ||
             { printf '%s: expected %s in:\n%s\n' "$what" "${spec#+~}" "$line" >&2; exit 1; } ;;
      -~*) ! grep -Eq -- "${spec#-~}" <<<"$line" ||
             { printf '%s: unexpected %s in:\n%s\n' "$what" "${spec#-~}" "$line" >&2; exit 1; } ;;
      +*)  has "$line" "${spec#+}" ||
             { printf '%s: expected %s in:\n%s\n' "$what" "${spec#+}" "$line" >&2; exit 1; } ;;
      -*)  ! has "$line" "${spec#-}" ||
             { printf '%s: unexpected %s in:\n%s\n' "$what" "${spec#-}" "$line" >&2; exit 1; } ;;
    esac
  done
}

no_lto_anywhere() {
  if grep -Eq -- "(^| )$ANY_LTO( |$)" "$TMP/$1.trace"; then
    printf '%s compiled or linked LTO bitcode:\n' "$1" >&2
    cat "$TMP/$1.trace" >&2
    exit 1
  fi
}

runs() { [[ "$("$1")" == "profile probe" ]] || { printf '%s did not run\n' "$1" >&2; exit 1; }; }

ANY_LTO='-flto(=[a-z]+)?'
ARCHIVE='/runtime-w-clang-[0-9a-f]+\.a'

# ── Cinder, the default backend ─────────────────────────────────────────────
# default: symbols and no LTO, at Cinder's own optimization level.
cinder_traced cinder-default compile --out "$TMP/default" "$TMP/probe.w"
expect 'cinder default' "$(link_of cinder-default)" +--debug +--no-lto --O0 --O3 ---lto ---full-lto
runs "$TMP/default"
cp "$TMP/default" "$TMP/cinder-default"

# --dev: -O0, no LTO.
cinder_traced cinder-dev compile --dev --out "$TMP/dev" "$TMP/probe.w"
expect 'cinder dev' "$(link_of cinder-dev)" +-O0 +--debug +--no-lto --O3 ---lto
runs "$TMP/dev"

# --release: -O3, no dev checks, and LTO across the program and its runtime.
cinder_traced cinder-release compile --release --out "$TMP/release" "$TMP/probe.w"
expect 'cinder release' "$(link_of cinder-release)" +-O3 +--no-debug +--lto ---no-lto ---full-lto --O0
runs "$TMP/release"

cinder_traced cinder-full-lto compile --release --full-lto --out "$TMP/full-lto" "$TMP/probe.w"
expect 'cinder --release --full-lto' "$(link_of cinder-full-lto)" +-O3 +--no-debug +--full-lto ---no-lto
runs "$TMP/full-lto"

cinder_traced cinder-no-lto compile --release --no-lto --out "$TMP/no-lto" "$TMP/probe.w"
expect 'cinder --release --no-lto' "$(link_of cinder-no-lto)" +-O3 +--no-debug +--no-lto ---lto ---full-lto
runs "$TMP/no-lto"

# --lto outside --release: LTO on the default (checked, symbolized) profile.
cinder_traced cinder-lto compile --lto --out "$TMP/lto" "$TMP/probe.w"
expect 'cinder --lto' "$(link_of cinder-lto)" +--debug +--lto ---no-lto ---full-lto
runs "$TMP/lto"

cinder_traced cinder-fast compile --release --fast --out "$TMP/fast" "$TMP/probe.w"
expect 'cinder --release --fast' "$(link_of cinder-fast)" +-O3 +--fast +--lto
runs "$TMP/fast"

# A release batch links each input in its own worker, on the same profile.
printf '<< "profile probe"\n' >"$TMP/probe2.w"
cinder_traced cinder-batch compile-batch --release "$TMP/probe.w" "$TMP/probe2.w"
batch_links="$(grep -E -- '/probe2?\.wc$' "$TMP/cinder-batch.trace")"
[[ "$(wc -l <<<"$batch_links" | tr -d ' ')" == 2 ]] ||
  { printf 'cinder batch --release: expected two links:\n%s\n' "$batch_links" >&2; exit 1; }
while IFS= read -r batch_link; do
  expect 'cinder batch --release' "$batch_link" +-O3 +--no-debug +--lto ---no-lto
done <<<"$batch_links"
runs "$TMP/probe.wc"
runs "$TMP/probe2.wc"
rm -f "$TMP/probe.wc" "$TMP/probe2.wc"

# ── clang ───────────────────────────────────────────────────────────────────
# Every clang profile links a runtime archive clang builds from core/runtime,
# and none of them uses LTO: only Cinder optimizes the program and the runtime
# together. The profiles with debug tables share one archive and the release
# profiles share one; the two may differ, because a runtime function needs a
# frame record to appear in an error's list of calls.
archive_of() { link_of "$1" | grep -Eo "[^ ]*$ARCHIVE" | head -n 1; }
same_archive() {
  local archive
  archive="$(archive_of "$1")"
  [[ -n "$archive" && "$archive" == "$2" ]] ||
    { printf '%s links the runtime archive %s, not %s\n' "$1" "$archive" "$2" >&2; exit 1; }
}
# default: -O3 with symbols.
traced default native compile --out "$TMP/default" "$TMP/probe.w"
default_link="$(link_of default)"
expect 'default link' "$default_link" +-O3 +-g --O0 --DNDEBUG "+~$ARCHIVE"
no_lto_anywhere default
runs "$TMP/default"
debug_archive="$(archive_of default)"

# --dev: -O0 for the module.
traced dev native compile --dev --out "$TMP/dev" "$TMP/probe.w"
expect 'dev link' "$(link_of dev)" +-O0 +-g --O3 "+~$ARCHIVE"
same_archive dev "$debug_archive"
no_lto_anywhere dev
runs "$TMP/dev"

# --release, with and without the LTO switches: -O3 and no dev checks.
release_archive=""
for flags in '--release' '--release --full-lto' '--release --no-lto'; do
  # shellcheck disable=SC2086
  traced release native compile $flags --out "$TMP/release" "$TMP/probe.w"
  expect "$flags link" "$(link_of release)" +-O3 +-DNDEBUG --g --O0 "+~$ARCHIVE"
  release_archive="${release_archive:-$(archive_of release)}"
  same_archive release "$release_archive"
  no_lto_anywhere release
  runs "$TMP/release"
done

# --release --fast: fast FP belongs to the emitted module. The runtime archive
# is the IEEE one every other profile links.
TUNGSTEN_CLANG_OPT='-O3 -ffast-math' \
  traced release-fast native compile --release --fast --out "$TMP/release-fast" "$TMP/probe.w"
expect 'release --fast link' "$(link_of release-fast)" +-O3 +-ffast-math "+~$ARCHIVE"
same_archive release-fast "$release_archive"
runs "$TMP/release-fast"
archives="$(find "$TMP/cache-native" -name 'runtime-w-clang-*.a' | wc -l | tr -d ' ')"
linked="$(printf '%s\n' "$debug_archive" "$release_archive" | sort -u | wc -l | tr -d ' ')"
[[ "$archives" == "$linked" ]] ||
  { printf 'the clang profiles built %s runtime archives and link %s\n' "$archives" "$linked" >&2; exit 1; }

# Ordinary executables have no dynamic ABI. On macOS, explicitly restrict the
# export trie because the cached native runtime archive contains external C
# symbols; FullLTO can internalize them, but --no-lto cannot. Linux gets the
# same contract by omitting -rdynamic. The JIT host is detected from its call
# to w_jit_load_object and keeps the old export-all behavior.
printf '%s\n' \
  '-> keep_jit_loader(path, name)' \
  '  ccall("w_jit_load_object", path, name)' \
  '<< "jit host probe"' >"$TMP/jit-host.w"
traced jit-host native compile --release --native --fast --no-debug --no-lto \
  --out "$TMP/jit-host" "$TMP/jit-host.w"
jit_host_link="$(link_of jit-host)"

if [[ "$(uname -s)" == "Darwin" ]]; then
  grep -q -- '-Wl,-exported_symbol,_main' <<<"$default_link"
  if grep -q -- '-Wl,-export_dynamic' <<<"$default_link"; then
    printf 'ordinary executable unexpectedly exports its runtime\n' >&2
    exit 1
  fi
  grep -q -- '-Wl,-export_dynamic' <<<"$jit_host_link"
  xcrun dyld_info -exports "$TMP/default" >"$TMP/default.exports"
  xcrun dyld_info -exports "$TMP/jit-host" >"$TMP/jit-host.exports"
  if grep -Eq '[[:space:]]_w_add$' "$TMP/default.exports"; then
    printf 'ordinary executable export trie contains w_add\n' >&2
    exit 1
  fi
  grep -Eq '[[:space:]]_w_add$' "$TMP/jit-host.exports"
  nm -gU "$TMP/cinder-default" >"$TMP/cinder-default.exports"
  if grep -Eq '[[:space:]]_w_add$' "$TMP/cinder-default.exports"; then
    printf 'ordinary Cinder executable exports w_add\n' >&2
    exit 1
  fi
else
  if grep -Eq '(^| )-rdynamic( |$)' <<<"$default_link"; then
    printf 'ordinary executable unexpectedly uses -rdynamic\n' >&2
    exit 1
  fi
  grep -Eq '(^| )-rdynamic( |$)' <<<"$jit_host_link"
  nm -D --defined-only "$TMP/default" >"$TMP/default.exports"
  nm -D --defined-only "$TMP/jit-host" >"$TMP/jit-host.exports"
  if grep -Eq '[[:space:]]w_add$' "$TMP/default.exports"; then
    printf 'ordinary executable dynamic table contains w_add\n' >&2
    exit 1
  fi
  grep -Eq '[[:space:]]w_add$' "$TMP/jit-host.exports"
fi
[[ "$("$TMP/jit-host")" == "jit host probe" ]]

# ── compile-batch ───────────────────────────────────────────────────────────
# `compile-batch` has its own positional-file pass. Keep --dev out of that file
# list and prove the batch linker selects the same explicit O0 profile.
rm -f "$TMP/probe.wc"
traced batch-dev native compile-batch --dev --no-lto "$TMP/probe.w"
expect 'batch --dev link' "$(link_of batch-dev)" +-O0 --O3 "+~$ARCHIVE"
[[ -x "$TMP/probe.wc" ]]
runs "$TMP/probe.wc"

# --no-lto on a release batch: native archive, and no bitcode is compiled.
rm -f "$TMP/probe.wc"
traced batch-release-no-lto native compile-batch --release --no-lto "$TMP/probe.w"
expect 'batch --release --no-lto link' "$(link_of batch-release-no-lto)" +-O3 +-DNDEBUG "+~$ARCHIVE"
no_lto_anywhere batch-release-no-lto
runs "$TMP/probe.wc"

if "$COMPILER" compile --dev --release --out "$TMP/conflict" "$TMP/probe.w" \
    >"$TMP/conflict.out" 2>&1; then
  printf 'compile accepted mutually exclusive --dev and --release\n' >&2
  exit 1
fi
grep -q -- '--dev and --release are mutually exclusive' "$TMP/conflict.out"

printf 'compile profile contracts: PASS\n'
