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

# A library function that hands its block to a method of the entry was lowered
# for what that method does with it. Another body that only runs the block
# keeps the library; one that keeps it needs heap cells for the block's variables.
cat >"$TMP/local/visit_lib.w" <<'W'
-> library_visit(sink, &b)
  sink.accept(b)
-> library_total(sink, start)
  total = start
  library_visit(sink) -> (y)
    total += y
    total
  total
W
visit_check() {
  local label="$1" body="$2" expected="$3"
  cat >"$TMP/local/visit_entry.w" <<W
use visit_lib
+ LibraryCacheSink
  -> new
    @kept = nil
  -> keep(b)
    @kept = b
    nil
  -> accept(b)
    $body
  -> again(x)
    @kept == nil ? 0 : @kept.call(x)
-> visit_twice(x)
  x * 2
sink = LibraryCacheSink.new
<< library_total(sink, 10)
<< sink.again(visit_twice(4))
W
  compile_ll "$TMP/cache" "$TMP/local/visit_entry.w" "$label"
  grep -Eq "library WIRE cache: $expected" "$TMP/$label.log" || {
    cat "$TMP/$label.log"
    exit 1
  }
  compile_ll "$TMP/cache" "$TMP/local/visit_entry.w" "$label-off" 0
  cmp "$TMP/$label.ll" "$TMP/$label-off.ll"
  cmp "$TMP/$label.sidemap" "$TMP/$label-off.sidemap"
}
visit_check visit-prime 'b(1)' 'bypass'
visit_check visit-store 'b(1)' 'miss .*disk stored'
visit_check visit-body 'b(1 + 2 % 5)' 'hit '
visit_check visit-kept 'keep(b); b(3)' 'miss .*disk stored'
TUNGSTEN_CACHE_DIR="$TMP/cache" "$TUNGSTEN" compile "$TMP/local/visit_entry.w" \
  --release --native --fast --no-lto --out "$TMP/visit-run" >/dev/null
test "$("$TMP/visit-run")" = $'13\n21'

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

# A launcher can initialize an object before importing the driver that uses
# it. Cache only the earlier complete files and replay startup in source order.
mkdir -p "$TMP/launcher" "$TMP/launcher-cache"
cp compiler/test/fixtures/library_wire_cache/local_lib.w "$TMP/launcher/box.w"
write_operation() {
  printf '%s\n' '-> launcher_operation(x)' "  library_cache_double(launcher_value(x)) + $1" >"$TMP/launcher/operation.w"
}
write_driver() {
  printf '%s\n' '-> launcher_value(x)' "  x + $1" '<< instance.plus(launcher_operation(10))' >"$TMP/launcher/driver.w"
}
write_operation 1
cat >"$TMP/launcher/main.w" <<'W'
use box
use operation
instance = LibraryCacheBox.new(14)
use driver
Tungsten.PROTECT_THE_CORE!
Tungsten.LOCK_THE_DOORS!
W
write_driver 0

launcher_check() {
  local label="$1" expected="$2"
  compile_ll "$TMP/launcher-cache" "$TMP/launcher/main.w" "$label"
  grep -Eq "library WIRE cache: $expected" "$TMP/$label.log" || {
    cat "$TMP/$label.log"
    exit 1
  }
  compile_ll "$TMP/launcher-cache" "$TMP/launcher/main.w" "$label-off" 0
  cmp "$TMP/$label.ll" "$TMP/$label-off.ll"
  cmp "$TMP/$label.sidemap" "$TMP/$label-off.sidemap"
}
compile_ll "$TMP/launcher-cache" "$TMP/launcher/main.w" launcher-prime
launcher_check launcher-store 'miss .*disk stored'
launcher_check launcher-hit 'hit .*2 files'
write_operation 2
launcher_check launcher-edit 'resumed [1-9][0-9]* functions from 1 files'
write_operation 3
launcher_check launcher-edit-again 'resumed [1-9][0-9]* functions from 1 files'
# Repeated edits to the same file should share the original checkpoint.
snapshots=("$TMP"/launcher-cache/library-wire-v1-*.twc)
test "${#snapshots[@]}" = 1
TUNGSTEN_CACHE_DIR="$TMP/launcher-cache" "$TUNGSTEN" compile "$TMP/launcher/main.w" \
  --release --native --fast --no-lto --out "$TMP/launcher-run" >/dev/null
test "$("$TMP/launcher-run")" = 37

# A change in the late import must invalidate the checkpoint index as well
# as the exact graph, even if its declarations have the same signatures.
write_driver 1
launcher_check launcher-tail 'miss .*disk stored'
launcher_check launcher-tail-hit 'hit .*2 files'

# Rebuild the early class and its local callers, then reuse the independent
# files after it. Compare every edit to lowering from scratch with warm Core.
write_worker() {
  cat >"$TMP/launcher/worker.w" <<W
+ CacheWorker
  -> new(@base = $1)
    nil
  -> adjust_value(x)
    x + $2
  -> label
    "$3"
W
}
cat >"$TMP/launcher/caller.w" <<'W'
+ CacheWorker
  -> compute(x)
    adjust_value(x) + @base
W
cat >"$TMP/launcher/main.w" <<'W'
use worker
use caller
use remaining
instance = CacheWorker.new()
use driver
Tungsten.PROTECT_THE_CORE!
Tungsten.LOCK_THE_DOORS!
W
cat >"$TMP/launcher/remaining.w" <<'W'
-> worker_scale(x)
  x * 2
W
cat >"$TMP/launcher/driver.w" <<'W'
<< instance.label()
<< worker_scale(instance.compute(10))
W
write_worker 1 2 first
launcher_check worker-store 'miss .*disk stored'
launcher_check worker-hit 'hit .*3 files'
suffix_hit='reused suffix \(functions=1, files=1, after=2\)'
write_worker 1 3 first
launcher_check worker-edit "$suffix_hit"
write_worker 1 4 first
launcher_check worker-repeat "$suffix_hit"
TUNGSTEN_CACHE_DIR="$TMP/launcher-cache" "$TUNGSTEN" compile "$TMP/launcher/main.w" \
  --release --native --fast --no-lto --out "$TMP/worker-run" >/dev/null
test "$("$TMP/worker-run")" = $'first\n30'

# Short inline strings leave the shared string table alone.
write_worker 1 4 other
launcher_check worker-inline "$suffix_hit"
# The successful edits above kept the original graph on disk. An edit to
# the following file must now see both differences from the saved graph.
cat >"$TMP/launcher/remaining.w" <<'W'
-> worker_scale(x)
  x * 3
W
launcher_check worker-both 'miss .*disk stored'
write_worker 1 4 longer-first
launcher_check worker-string-store "$suffix_hit"
write_worker 1 4 longer-other
launcher_check worker-string-edit "$suffix_hit"
# A constructor default can affect calls even if the user code never names it.
write_worker 2 5 longer-other
launcher_check worker-default 'miss .*disk stored'

# A receiver call in a later file disqualifies the suffix even when a body
# edit preserves every declaration, counter, and string.
cat >>"$TMP/launcher/remaining.w" <<'W'
-> worker_call(x)
  CacheWorker.new().adjust_value(x)
W
launcher_check worker-caller-store 'miss .*disk stored'
write_worker 2 6 longer-other
launcher_check worker-caller 'miss .*disk stored'

# Both files use the middle string. Removing it in the worker moves its
# first use into the cached suffix. Introducing a suffix string early does
# the reverse. Exercise ordinary literals, switch keys and both kinds of
# call site, then call another method in the freshly lowered driver.
cat >"$TMP/launcher/remaining.w" <<'W'
-> worker_scale(x)
  x * 3
-> cached_label(key)
  case key
  when "suffix-first"
    "result-first"
  when "middle-shared"
    "result-middle"
  when "suffix-last"
    "result-last"
  else
    "unknown-label"
-> cached_sites(xs)
  a = [3, 4]
  a[0] + xs.size()
W
cat >"$TMP/launcher/driver.w" <<'W'
<< instance.label()
<< cached_label("middle-shared")
<< cached_label("suffix-first")
<< cached_sites([1, 2])
<< instance.compute(10)
W
write_sites() {
  cat >"$TMP/launcher/worker.w" <<W
+ CacheWorker
  -> new(@base = 1)
    nil
  -> adjust_value(x)
    x + 2
  -> label
    "$1"
  -> probe(xs)
    a = [5, 6]
    $2
W
}
write_sites middle-shared 'a[0] + xs.size()'
compile_ll "$TMP/launcher-cache" "$TMP/launcher/main.w" relocate-prime
launcher_check relocate-store 'miss .*disk stored'
relocated='reused suffix \(functions=3, files=1, after=2\)'
write_sites suffix-first 'a[1] + xs.size()'
launcher_check relocate-shared "$relocated"
write_sites middle-shared 'a[0] + a[1]'
TUNGSTEN_LIBRARY_FILE_PROFILE=1 launcher_check relocate-direct "$relocated"
grep -Fq 'library relocation strings=0 ic=-1 calls=1' "$TMP/relocate-direct.log"
write_sites tiny 'xs.size() + xs.size()'
TUNGSTEN_LIBRARY_FILE_PROFILE=1 launcher_check relocate-dynamic "$relocated"
grep -Fq 'library relocation strings=-1 ic=1 calls=-1' "$TMP/relocate-dynamic.log"
write_sites another-value 'xs.size() + xs.size()'
launcher_check relocate-same-count "$relocated"
TUNGSTEN_CACHE_DIR="$TMP/launcher-cache" "$TUNGSTEN" compile "$TMP/launcher/main.w" \
  --release --native --fast --no-lto --out "$TMP/relocated-run" >/dev/null
test "$("$TMP/relocated-run")" = $'another-value\nresult-middle\nresult-first\n5\n13'

# Adding another arithmetic expression changes the infix report. Site
# relocation cannot stand in for checking the remainder of the state.
write_sites another-value 'a[0] + a[1] + xs.size()'
launcher_check relocate-state 'miss .*disk stored'

echo "library WIRE cache: OK"
