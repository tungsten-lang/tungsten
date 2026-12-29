#!/usr/bin/env bash
# Where the compiler keeps its artifacts, and what their names cover.
#
# Every checkout, worktree and project shares one build store (default
# ~/.tungsten/cache; the compiler's own artifacts in its compile/ directory).
# A project no longer owns a build/cache. TUNGSTEN_BUILD_STORE moves the store,
# TUNGSTEN_CACHE_DIR replaces the compile directory outright. Because the
# directory is shared, runtime objects are named by the CONTENT of the runtime
# sources: a second toolchain root with the same runtime reuses them, and one
# whose runtime differs in any file (including an include fragment) does not.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
COMPILER="${TUNGSTEN_COMPILER:-$ROOT/bin/tungsten-compiler}"
REAL_CC="${REAL_CC:-$(command -v clang)}"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/tungsten-cache-location.XXXXXX")"
TMP="$(cd "$TMP" && pwd -P)"
# A compile goes on storing its artifacts after it has started the program, so
# a file can appear in a directory that is being removed.
cleanup() {
  local try
  for try in 1 2 3 4 5 6 7 8 9 10; do
    rm -rf "$TMP" 2>/dev/null && return
    sleep 1
  done
  rm -rf "$TMP"
}
trap cleanup EXIT INT TERM

PROJECT="$TMP/project"
STORE="$TMP/home/.tungsten/cache"
CACHE="$STORE/compile"
mkdir -p "$PROJECT" "$TMP/home"
printf 'name "cache-location"\n' >"$PROJECT/Bitfile"
printf '<< "cache probe"\n' >"$PROJECT/probe.w"

cat >"$TMP/trace-cc" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >>"$TRACE_FILE"
exec "$REAL_CC" "$@"
SH
chmod +x "$TMP/trace-cc"

# compile_probe TRACE command...
compile_probe() {
  local trace="$1"
  shift
  : >"$trace"
  (
    cd "$PROJECT"
    env -u TUNGSTEN_CACHE_DIR -u TUNGSTEN_BUILD_STORE -u TUNGSTEN_HOME \
      HOME="$TMP/home" \
      TUNGSTEN_ROOT="$ROOT" \
      TUNGSTEN_CC="$TMP/trace-cc" \
      TUNGSTEN_INCREMENTAL=1 \
      TRACE_FILE="$trace" \
      REAL_CC="$REAL_CC" \
      "$@"
  )
}

# The runtime archives in a compile directory, one "inode path" per line. They
# are published by rename, so a rebuilt archive has a new inode. Cinder names
# its archive runtime-w-v1-*, the clang fallback runtime-w-clang-*.
runtime_archives() {
  find "$1" -maxdepth 1 -name 'runtime-w-*.a' ! -name '*.tmp.*' -type f -exec ls -i {} + | sort
}

compile_probe "$TMP/first.trace" \
  "$COMPILER" compile --dev --no-lto --out "$PROJECT/probe" "$PROJECT/probe.w"
[[ "$("$PROJECT/probe")" == "cache probe" ]]
find "$CACHE" -maxdepth 1 -name 'irbin-*.bin' -type f | grep -q .
find "$CACHE" -maxdepth 1 -name 'irbin-*.manifest' -type f | grep -q .
first_archive="$(runtime_archives "$CACHE")"
[[ "$(printf '%s\n' "$first_archive" | grep -c .)" -eq 1 ]]
# Runtime objects must not name the checkout that compiled them.
if grep -aFq "$ROOT/core/runtime" "${first_archive#* }"; then
  printf 'the runtime archive names the checkout that built it\n' >&2
  exit 1
fi
# The project owns no cache, and nothing lands in the pre-store locations.
[[ ! -e "$PROJECT/build" ]]
[[ ! -e "$TMP/home/.tungsten/build" ]]
[[ ! -e "$TMP/home/.tungsten/cache/cache" ]]

# Disable the binary cache and compile to a fresh output. The runtime archive
# itself must stay warm: it is linked into the new program, not rebuilt.
compile_probe "$TMP/archive-warm.trace" env TUNGSTEN_INCREMENTAL=0 \
  "$COMPILER" compile --dev --no-lto --out "$PROJECT/probe-archive-warm" "$PROJECT/probe.w"
[[ "$("$PROJECT/probe-archive-warm")" == "cache probe" ]]
if [[ "$(runtime_archives "$CACHE")" != "$first_archive" ]]; then
  printf 'a warm compile rebuilt the runtime archive\n' >&2
  exit 1
fi

# The compiler Loader's Ruby-only serialized AST cache follows the same
# policy. Exercise its selector directly: `tungsten run --ruby probe.w`
# uses the ordinary tree-walker's separate in-memory loader and therefore is
# not a test of compiler/lib/loader.w.
(
  cd "$PROJECT"
  env -u TUNGSTEN_CACHE_DIR -u TUNGSTEN_BUILD_STORE -u TUNGSTEN_HOME HOME="$TMP/home" \
    "$ROOT/bin/tungsten" run --ruby -e \
      "use $ROOT/core/traits/enumerable; use $ROOT/compiler/lib/loader; << Loader.new().cache_dir()" \
    >"$TMP/ruby-loader-cache.out"
)
grep -Fqx "$CACHE" "$TMP/ruby-loader-cache.out"

# A warm compile must restore the incremental binary without invoking clang.
compile_probe "$TMP/warm.trace" \
  "$COMPILER" compile --dev --no-lto --out "$PROJECT/probe" "$PROJECT/probe.w"
[[ ! -s "$TMP/warm.trace" ]]

# A second toolchain root whose runtime sources are byte-identical shares the
# archive: nothing is recompiled, although the root (and so every runtime
# path) differs. Its programs are its own: the incremental binary is not
# shared, only the content-named runtime objects.
ROOT2="$TMP/root2"
mkdir -p "$ROOT2/core"
for part in runtime languages data bits; do
  ln -s "$ROOT/$part" "$ROOT2/$part"
done
for entry in "$ROOT"/core/*; do
  [[ "$entry" == "$ROOT/core/runtime" ]] || ln -s "$entry" "$ROOT2/core/"
done
cp -R "$ROOT/core/runtime" "$ROOT2/core/runtime"
compile_probe "$TMP/root2.trace" env TUNGSTEN_ROOT="$ROOT2" \
  "$COMPILER" compile --dev --no-lto --out "$PROJECT/probe-root2" "$PROJECT/probe.w"
[[ "$("$PROJECT/probe-root2")" == "cache probe" ]]
if [[ "$(runtime_archives "$CACHE")" != "$first_archive" ]]; then
  printf 'an identical runtime in a second root was recompiled instead of shared\n' >&2
  exit 1
fi

# Change one file of the second root's runtime. Its next link must build its
# own archive, and the first root must keep the old one warm.
printf '\n# changed in root2 only\n' >>"$ROOT2/core/runtime/gc.w"
compile_probe "$TMP/root2-changed.trace" env TUNGSTEN_ROOT="$ROOT2" \
  "$COMPILER" compile --dev --no-lto --out "$PROJECT/probe-root2" "$PROJECT/probe.w"
[[ "$("$PROJECT/probe-root2")" == "cache probe" ]]
both_archives="$(runtime_archives "$CACHE")"
[[ "$(printf '%s\n' "$both_archives" | grep -c .)" -eq 2 ]]
printf '%s\n' "$both_archives" | grep -Fqx "$first_archive"
compile_probe "$TMP/root1-still-warm.trace" env TUNGSTEN_INCREMENTAL=0 \
  "$COMPILER" compile --dev --no-lto --out "$PROJECT/probe-archive-warm" "$PROJECT/probe.w"
if [[ "$(runtime_archives "$CACHE")" != "$both_archives" ]]; then
  printf 'a change in another root invalidated the first root runtime archive\n' >&2
  exit 1
fi

# Wrapper contents participate in binary identity. Changing a same-path tool
# must miss the incremental binary.
printf '\n# changed tool identity\n' >>"$TMP/trace-cc"
compile_probe "$TMP/tool-change.trace" \
  "$COMPILER" compile --dev --no-lto --out "$PROJECT/probe" "$PROJECT/probe.w"
[[ -s "$TMP/tool-change.trace" ]]

# TUNGSTEN_BUILD_STORE moves the whole store.
MOVED="$TMP/moved-store"
compile_probe "$TMP/moved.trace" env TUNGSTEN_BUILD_STORE="$MOVED" \
  "$COMPILER" compile --dev --no-lto --out "$PROJECT/probe-moved" "$PROJECT/probe.w"
runtime_archives "$MOVED/compile" | grep -q .
find "$MOVED/compile" -maxdepth 1 -name 'irbin-*.bin' -type f | grep -q .

# An explicit cache directory wins over everything. The runtime archive is the
# one exception: Cinder may read it from the store instead of rebuilding it.
OVERRIDE="$TMP/override-cache"
: >"$TMP/override.trace"
(
  cd "$PROJECT"
  HOME="$TMP/home" \
    TUNGSTEN_ROOT="$ROOT" \
    TUNGSTEN_BUILD_STORE="$MOVED" \
    TUNGSTEN_CACHE_DIR="$OVERRIDE" \
    TUNGSTEN_CC="$TMP/trace-cc" \
    TUNGSTEN_INCREMENTAL=1 \
    TRACE_FILE="$TMP/override.trace" \
    REAL_CC="$REAL_CC" \
    "$COMPILER" compile --dev --no-lto \
      --out "$PROJECT/probe-override" "$PROJECT/probe.w"
)
find "$OVERRIDE" -maxdepth 1 -name 'irbin-*.bin' -type f | grep -q .
(
  cd "$PROJECT"
  HOME="$TMP/home" TUNGSTEN_CACHE_DIR="$OVERRIDE" \
    "$ROOT/bin/tungsten" run --ruby -e \
      "use $ROOT/core/traits/enumerable; use $ROOT/compiler/lib/loader; << Loader.new().cache_dir()" \
    >"$TMP/ruby-loader-override.out"
)
grep -Fqx "$OVERRIDE" "$TMP/ruby-loader-override.out"

# `-e` materialises its program inside the cache directory. A toolchain
# installed in the same home (HOME/.tungsten/core, HOME/.tungsten/Bitfile)
# must not be mistaken for the program's toolchain or project: the program is
# resolved against the toolchain root that runs it.
mkdir -p "$TMP/home/.tungsten/core"
printf 'this is not a core manifest\n' >"$TMP/home/.tungsten/core/tungsten.w"
printf 'name "installed-toolchain"\n' >"$TMP/home/.tungsten/Bitfile"
eval_out="$(cd "$TMP" && env -u TUNGSTEN_CACHE_DIR -u TUNGSTEN_BUILD_STORE -u TUNGSTEN_HOME HOME="$TMP/home" \
  "$ROOT/bin/tungsten" -e '<< [3, 1, 2].sort.map(->(x) x * 2).sum')"
[[ "$eval_out" == "12" ]]
# (the program was compiled from inside the store: its binary is there)
find "$CACHE/run" -maxdepth 1 -name '*.wc' -type f | grep -q .

printf 'compiler cache location and identity contracts: PASS\n'
