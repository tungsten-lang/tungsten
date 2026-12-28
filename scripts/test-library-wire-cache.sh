#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
TUNGSTEN="${TUNGSTEN:-$ROOT/bin/tungsten-compiler}"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/tungsten-library-wire-cache-test.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

mkdir -p "$TMP/cache" "$TMP/local" "$TMP/corrupt-cache"
cp compiler/test/fixtures/library_wire_cache/local_lib.w "$TMP/local/local_lib.w"
cp compiler/test/fixtures/library_wire_cache/local_entry.w "$TMP/local/local_entry.w"

export TUNGSTEN_INCREMENTAL=0
export TUNGSTEN_FUNCTION_EMIT_CACHE=0
flags=(--release --native --fast --emit-ll --verbose)

compile_ll() {
  local cache_dir="$1"
  local source="$2"
  local label="$3"
  local mode="${4:-1}"
  TUNGSTEN_CACHE_DIR="$cache_dir" \
    TUNGSTEN_LIBRARY_WIRE_CACHE="$mode" \
    TUNGSTEN_LL_PATH="$TMP/$label.ll" \
    "$TUNGSTEN" compile "$source" --out "$TMP/$label" "${flags[@]}" \
    >"$TMP/$label.log" 2>&1
}

# First publish Core, then the raw library snapshot; the third independent
# compiler process must restore the library cohort. Release mode alone selects
# the non-debug frame policy: this test intentionally does not pass --no-debug.
compile_ll "$TMP/cache" compiler/test/fixtures/library_wire_cache/entry_a.w prime-core
grep -Fq 'library WIRE cache: bypass (waiting for a warm Core artifact)' "$TMP/prime-core.log"
compile_ll "$TMP/cache" compiler/test/fixtures/library_wire_cache/entry_a.w store
grep -Eq 'library WIRE cache: miss .*disk stored' "$TMP/store.log"
TUNGSTEN_GRAPH_MMAP=1 \
  compile_ll "$TMP/cache" compiler/test/fixtures/library_wire_cache/entry_a.w hit
grep -Eq 'library WIRE cache: hit .+ \([0-9]+ functions, 7 files\)' "$TMP/hit.log"
TUNGSTEN_GRAPH_MMAP=0 \
  compile_ll "$TMP/cache" compiler/test/fixtures/library_wire_cache/entry_a.w fread-hit

# Cache-off, cold/store, and warm-hit paths must produce the exact same module
# and symbol sidecar.
compile_ll "$TMP/cache" compiler/test/fixtures/library_wire_cache/entry_a.w disabled 0
# The first run is also the reference for a warm Core hit. This entry
# has unused imports whose symbols still belong in the complete sidemap.
cmp "$TMP/prime-core.ll" "$TMP/store.ll"
cmp "$TMP/prime-core.sidemap" "$TMP/store.sidemap"
cmp "$TMP/store.ll" "$TMP/hit.ll"
cmp "$TMP/disabled.ll" "$TMP/hit.ll"
cmp "$TMP/fread-hit.ll" "$TMP/hit.ll"
cmp "$TMP/store.sidemap" "$TMP/hit.sidemap"
cmp "$TMP/disabled.sidemap" "$TMP/hit.sidemap"
cmp "$TMP/fread-hit.sidemap" "$TMP/hit.sidemap"

# The entry body is intentionally different but has the same callable/type
# surface. Its compiler process should reuse the same library key.
compile_ll "$TMP/cache" compiler/test/fixtures/library_wire_cache/entry_b.w cross-entry
grep -Eq 'library WIRE cache: hit ' "$TMP/cross-entry.log"
compile_ll "$TMP/cache" compiler/test/fixtures/library_wire_cache/entry_b.w cross-entry-disabled 0
cmp "$TMP/cross-entry.ll" "$TMP/cross-entry-disabled.ll"
cmp "$TMP/cross-entry.sidemap" "$TMP/cross-entry-disabled.sidemap"

# Locked imported functions join the same whole-program reachability closure
# as frozen Core. A real Lexer use keeps the transitive method set; disabling
# the optimization must retain the same linked program behavior. LLVM differs
# by design because the optimized artifact removes dead definitions.
TUNGSTEN_LIBRARY_REACHABILITY=0 \
  compile_ll "$TMP/cache" compiler/test/fixtures/library_wire_cache/entry_lexer.w lexer-reach-off
TUNGSTEN_LIBRARY_REACHABILITY=1 \
  compile_ll "$TMP/cache" compiler/test/fixtures/library_wire_cache/entry_lexer.w lexer-reach-on
# Some of the library is kept, some is pruned, and nothing is unaccounted for.
if ! awk '
  match($0, /; library [0-9]+\/[0-9]+ kept \([0-9]+ pruned\)/) {
    split(substr($0, RSTART, RLENGTH), n, /[^0-9]+/)
    ok = n[2] > 0 && n[4] > 0 && n[2] + n[4] == n[3]
  }
  END { exit(ok ? 0 : 1) }
' "$TMP/lexer-reach-on.log"; then
  echo "library reachability: expected some functions kept and some pruned" >&2
  grep 'core reachability' "$TMP/lexer-reach-on.log" >&2 || true
  exit 1
fi
TUNGSTEN_LIBRARY_REACHABILITY=0 \
  "$TUNGSTEN" compile compiler/test/fixtures/library_wire_cache/entry_lexer.w \
    --out "$TMP/lexer-reach-off" --release --native --fast --no-lto \
    >/dev/null
TUNGSTEN_LIBRARY_REACHABILITY=1 \
  "$TUNGSTEN" compile compiler/test/fixtures/library_wire_cache/entry_lexer.w \
  --out "$TMP/lexer-reach-on" --release --native --fast --no-lto \
  >/dev/null
"$TMP/lexer-reach-off" >"$TMP/lexer-reach-off.out"
"$TMP/lexer-reach-on" >"$TMP/lexer-reach-on.out"
cmp "$TMP/lexer-reach-off.out" "$TMP/lexer-reach-on.out"

# The source key contains the exact stat tuple and content digest. A metadata
# touch therefore misses safely, republishes, then hits on the next process.
compile_ll "$TMP/cache" "$TMP/local/local_entry.w" local-prime
grep -Fq 'library WIRE cache: bypass (waiting for a warm Core artifact)' "$TMP/local-prime.log"
compile_ll "$TMP/cache" "$TMP/local/local_entry.w" local-store
grep -Eq 'library WIRE cache: miss .*disk stored' "$TMP/local-store.log"
touch "$TMP/local/local_lib.w"
compile_ll "$TMP/cache" "$TMP/local/local_entry.w" touched
grep -Eq 'library WIRE cache: miss .*disk stored' "$TMP/touched.log"
compile_ll "$TMP/cache" "$TMP/local/local_entry.w" touched-hit
grep -Eq 'library WIRE cache: hit ' "$TMP/touched-hit.log"
cmp "$TMP/touched.ll" "$TMP/touched-hit.ll"
cmp "$TMP/touched.sidemap" "$TMP/touched-hit.sidemap"

# A content edit with unchanged public signatures must also miss: source WIRE,
# not only ABI context, participates in the key.
ruby -e 'path = ARGV[0]; text = File.read(path); File.write(path, text.sub("x * 2", "x * 3"))' "$TMP/local/local_lib.w"
compile_ll "$TMP/cache" "$TMP/local/local_entry.w" edited
grep -Eq 'library WIRE cache: miss .*disk stored' "$TMP/edited.log"
compile_ll "$TMP/cache" "$TMP/local/local_entry.w" edited-hit
grep -Eq 'library WIRE cache: hit ' "$TMP/edited-hit.log"
cmp "$TMP/edited.ll" "$TMP/edited-hit.ll"
cmp "$TMP/edited.sidemap" "$TMP/edited-hit.sidemap"

# Entry bodies are omitted, but their callable/type surface is not. Changing a
# parameter shape selects a new context key even though the library is intact.
ruby -e '
  path = ARGV[0]
  text = File.read(path)
  text = text.sub("library_cache_local_entry(x)", "library_cache_local_entry(x, y)")
  text = text.sub("LibraryCacheBox.new(x).plus(library_cache_double(x))", "LibraryCacheBox.new(x).plus(library_cache_double(x)) + y")
  text = text.sub("library_cache_local_entry(14)", "library_cache_local_entry(14, 0)")
  File.write(path, text)
' "$TMP/local/local_entry.w"
compile_ll "$TMP/cache" "$TMP/local/local_entry.w" abi-change
grep -Eq 'library WIRE cache: miss .*disk stored' "$TMP/abi-change.log"
compile_ll "$TMP/cache" "$TMP/local/local_entry.w" abi-hit
grep -Eq 'library WIRE cache: hit ' "$TMP/abi-hit.log"
cmp "$TMP/abi-change.ll" "$TMP/abi-hit.ll"
cmp "$TMP/abi-change.sidemap" "$TMP/abi-hit.sidemap"

# A file whose startup makes calls stays out of the cohort, but a hit restores
# the constants of the whole program. An edit to them must select a new key:
# the old entry would bring back their old values.
cp compiler/test/fixtures/library_wire_cache/constant_{lib,entry}.w "$TMP/local/"
cp compiler/test/fixtures/library_wire_cache/local_lib.w "$TMP/local/local_lib.w"
compile_ll "$TMP/cache" "$TMP/local/constant_entry.w" constant-prime
compile_ll "$TMP/cache" "$TMP/local/constant_entry.w" constant-store
compile_ll "$TMP/cache" "$TMP/local/constant_entry.w" constant-hit
grep -Eq 'library WIRE cache: hit .+, 1 files\)' "$TMP/constant-hit.log"
cmp "$TMP/constant-store.ll" "$TMP/constant-hit.ll"
for edit in 's/LIMIT = 700/LIMIT = 3/' 's/SCALE = ~1.5/SCALE = ~2.5/' 's/MASK = 700/MASK = 3/' 's/WIDE = 700_/WIDE = 300_/'; do
  sed "$edit" "$TMP/local/constant_lib.w" >"$TMP/constant_lib.new"
  ! cmp -s "$TMP/constant_lib.new" "$TMP/local/constant_lib.w"
  mv "$TMP/constant_lib.new" "$TMP/local/constant_lib.w"
  compile_ll "$TMP/cache" "$TMP/local/constant_entry.w" constant-edited
  compile_ll "$TMP/cache" "$TMP/local/constant_entry.w" constant-reference 0
  cmp "$TMP/constant-reference.ll" "$TMP/constant-edited.ll"
done

# Checksummed corruption is an ordinary miss and atomic repair, never a
# partially restored graph.
compile_ll "$TMP/corrupt-cache" "$TMP/local/local_entry.w" corrupt-prime
compile_ll "$TMP/corrupt-cache" "$TMP/local/local_entry.w" corrupt-store
bucket="$(find "$TMP/corrupt-cache" -maxdepth 1 -name 'library-wire-v1-*.twc' | head -1)"
test -n "$bucket"
printf 'broken' >"$bucket"
compile_ll "$TMP/corrupt-cache" "$TMP/local/local_entry.w" corrupt-repair
grep -Eq 'library WIRE cache: miss .*disk stored' "$TMP/corrupt-repair.log"
compile_ll "$TMP/corrupt-cache" "$TMP/local/local_entry.w" corrupt-hit
grep -Eq 'library WIRE cache: hit ' "$TMP/corrupt-hit.log"
cmp "$TMP/corrupt-repair.ll" "$TMP/corrupt-hit.ll"
cmp "$TMP/corrupt-repair.sidemap" "$TMP/corrupt-hit.sidemap"

echo "library WIRE cache: OK"
