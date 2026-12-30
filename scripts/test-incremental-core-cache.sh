#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
TUNGSTEN="${TUNGSTEN:-$ROOT/bin/tungsten-compiler}"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/tungsten-core-cache-contract.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

mkdir -p "$TMP/src" "$TMP/solo" "$TMP/cache"
export TUNGSTEN_CACHE_DIR="$TMP/cache"
export TUNGSTEN_INCREMENTAL=0
cp compiler/test/fixtures/core_abi_stable_a.w "$TMP/src/a.w"
cp compiler/test/fixtures/core_abi_stable_b.w "$TMP/src/b.w"
cp compiler/test/fixtures/closed_world_dispatch.w "$TMP/src/closed.w"
cp compiler/test/fixtures/core_abi_stable_a.w "$TMP/src/a_again.w"

sources=(
  "$TMP/src/a.w"
  "$TMP/src/b.w"
  "$TMP/src/closed.w"
  "$TMP/src/a_again.w"
)
flags=(--emit-ll --ll --release --native --fast --no-debug)

# A and B share one Core closure, closed has another, and a_again must still
# find the first immutable cohort after the intervening miss.
TUNGSTEN_CORE_CACHE_KEY_REPORT="$TMP/key" \
  "$TUNGSTEN" compile-batch --jobs 1 "${sources[@]}" "${flags[@]}" -v \
  >"$TMP/batch.log" 2>&1
statuses="$(awk '/core cache:/{print $3}' "$TMP/batch.log" | paste -sd ' ' -)"
if [[ "$statuses" != "miss hit miss hit" ]]; then
  echo "FAIL: expected cache sequence 'miss hit miss hit', got '$statuses'" >&2
  cat "$TMP/batch.log" >&2
  exit 1
fi

key_count="$(find "$TMP" -maxdepth 1 -type f -name 'key.*' | wc -l | tr -d ' ')"
if [[ "$key_count" != "2" ]]; then
  echo "FAIL: expected two exact Core-closure compatibility keys, got $key_count" >&2
  exit 1
fi
if ! grep -l '^lowered-core-v3$' "$TMP"/key.* >/dev/null; then
  echo "FAIL: Core cache key reports are missing their format identity" >&2
  exit 1
fi
if ! grep -l 'core/math.w' "$TMP"/key.* >/dev/null; then
  echo "FAIL: Core cache key report does not contain the loaded Core closure" >&2
  exit 1
fi

# Native CPU names can cover multiple feature sets. Source-level on guards
# must be part of the identity even when the backend is Cinder.
for report in "$TMP"/key.*; do
  grep -q 'features=' "$report" || { echo "FAIL: missing target features in Core cache key" >&2; exit 1; }
done

# A separate compiler process must reconstruct the frozen Core graph from the
# persistent snapshot and emit the exact same artifact.
TUNGSTEN_LL_PATH="$TMP/solo/disk-hit.ll" \
  "$TUNGSTEN" compile "$TMP/src/a.w" --out "$TMP/solo/disk-hit" \
  "${flags[@]}" -v >"$TMP/solo/disk-hit.log" 2>&1
if ! grep -E 'core cache: hit .+\(.*disk\)' "$TMP/solo/disk-hit.log" >/dev/null; then
  echo "FAIL: fresh compiler process did not report a persistent Core hit" >&2
  cat "$TMP/solo/disk-hit.log" >&2
  exit 1
fi
cmp "$TMP/src/a.ll" "$TMP/solo/disk-hit.ll"
cmp "$TMP/src/a.wc.sidemap" "$TMP/solo/disk-hit.sidemap"

# A truncated snapshot is a miss, never a partially reconstructed graph. The
# cold rebuild atomically replaces it and remains byte-identical.
default_key_report="$(grep -l 'core/math.w' "$TMP"/key.* | head -1)"
default_key="${default_key_report##*.}"
cache_file="$(find "$TUNGSTEN_CACHE_DIR" -maxdepth 1 -type f -name "core-wire-*-$default_key.twc" -print -quit)"
if [[ -z "$cache_file" ]]; then
  echo "FAIL: persistent Core snapshot was not written" >&2
  exit 1
fi
printf 'truncated' >"$cache_file"
TUNGSTEN_LL_PATH="$TMP/solo/corrupt-rebuild.ll" \
  "$TUNGSTEN" compile "$TMP/src/a.w" --out "$TMP/solo/corrupt-rebuild" \
  "${flags[@]}" -v >"$TMP/solo/corrupt-rebuild.log" 2>&1
if ! grep -E 'core cache: miss .+disk stored' "$TMP/solo/corrupt-rebuild.log" >/dev/null; then
  echo "FAIL: corrupt persistent Core snapshot did not fail closed and rebuild" >&2
  cat "$TMP/solo/corrupt-rebuild.log" >&2
  exit 1
fi
cmp "$TMP/src/a.ll" "$TMP/solo/corrupt-rebuild.ll"

# Lowering toggles are part of compatibility, even for an embedder that
# changes its environment between calls in one long-lived process.
TUNGSTEN_BIGINT_CMP0=0 TUNGSTEN_CORE_CACHE_KEY_REPORT="$TMP/tuned-key" \
  TUNGSTEN_LL_PATH="$TMP/solo/tuned.ll" \
  "$TUNGSTEN" compile "$TMP/src/a.w" --out "$TMP/solo/tuned" \
  "${flags[@]}" >"$TMP/tuned.log" 2>&1
tuned_key_report="$(find "$TMP" -maxdepth 1 -type f -name 'tuned-key.*' | head -1)"
if [[ -z "$tuned_key_report" ]] || cmp -s "$default_key_report" "$tuned_key_report"; then
  echo "FAIL: a Core-lowering environment change reused the default key" >&2
  exit 1
fi

# Every warm batch artifact, including the symbol sidecar, must match a fresh
# process that performs the same cold-cache compile.
for src in "${sources[@]}"; do
  name="$(basename "${src%.w}")"
  out="$TMP/solo/$name"
  TUNGSTEN_LL_PATH="$out.ll" \
    "$TUNGSTEN" compile "$src" --out "$out" "${flags[@]}" \
    >"$out.log" 2>&1
  cmp "$TMP/src/$name.ll" "$out.ll"
  cmp "$TMP/src/$name.wc.sidemap" "$out.sidemap"
done

TUNGSTEN_CORE_LOWER_CACHE=0 \
  "$TUNGSTEN" compile-batch --jobs 1 "$TMP/src/a.w" "$TMP/src/b.w" \
  "${flags[@]}" -v >"$TMP/disabled.log" 2>&1
disabled="$(awk '/core cache:/{print $3}' "$TMP/disabled.log" | paste -sd ' ' -)"
if [[ "$disabled" != "bypass bypass" ]]; then
  echo "FAIL: disabling the Core cache did not select the ordinary path" >&2
  exit 1
fi

# The product path emits independent binaries, not merely IR. In release/LTO
# mode this also guards the batch-local runtime object bundle (notably the
# mixed LTO/native object case on macOS).
"$TUNGSTEN" compile-batch --jobs 1 "$TMP/src/a.w" "$TMP/src/b.w" \
  --release --native --fast --no-debug >"$TMP/link.log" 2>&1
if [[ ! -x "$TMP/src/a.wc" || ! -x "$TMP/src/b.wc" ]]; then
  echo "FAIL: compile-batch did not produce standalone executables" >&2
  exit 1
fi
if [[ "$("$TMP/src/a.wc")" != "9" || "$("$TMP/src/b.wc")" != "8" ]]; then
  echo "FAIL: linked cache miss/hit executables returned unexpected output" >&2
  exit 1
fi

# A Core class variable touched only inside Core method bodies is registered
# while those bodies are lowered, which a hit skips. The persistent hit must
# still define its global (it once failed with an undefined @cvar.Base64.*).
mkdir -p "$TMP/cvar"
cp compiler/test/fixtures/core_cache_method_cvar.w "$TMP/cvar/cvar.w"
for run in cold warm; do
  TUNGSTEN_CACHE_DIR="$TMP/cvar-cache" \
    "$TUNGSTEN" compile "$TMP/cvar/cvar.w" --out "$TMP/cvar/$run" -v \
    >"$TMP/cvar/$run.log" 2>&1 || { cat "$TMP/cvar/$run.log" >&2; echo "FAIL: $run Core-cvar compile failed" >&2; exit 1; }
  if [[ "$("$TMP/cvar/$run")" != "64" ]]; then
    echo "FAIL: $run Core-cvar executable returned unexpected output" >&2
    exit 1
  fi
done
if ! grep -E 'core cache: hit .+\(.*disk\)' "$TMP/cvar/warm.log" >/dev/null; then
  echo "FAIL: the Core-cvar recompile did not hit the persistent Core cache" >&2
  cat "$TMP/cvar/warm.log" >&2
  exit 1
fi

# The body of Enumerable comes from Core. EachOnly and InfiniteEach belong
# to the second program, so a disk hit must still emit their methods.
for spec in compiler/closure_arity_and_loop_scope core/enumerable_native; do
  name=${spec##*/}
  TUNGSTEN_CACHE_DIR="$TMP/trait-cache" \
    "$TUNGSTEN" compile "spec/${spec}_spec.w" --out "$TMP/$name" -v \
      >"$TMP/$name.log" 2>&1 || { cat "$TMP/$name.log" >&2; exit 1; }
  "$TMP/$name" >"$TMP/$name.out" || { cat "$TMP/$name.out" >&2; exit 1; }
done
if ! grep -E 'core cache: hit .+\(.*disk\)' "$TMP/enumerable_native.log" >/dev/null; then
  echo "FAIL: the trait receiver test did not hit the persistent Core cache" >&2
  cat "$TMP/enumerable_native.log" >&2
  exit 1
fi

# Core top-level startup (such as core/env.w's ENV_FETCH_MISSING = EnvFetchMissing.new)
# must never collide with cached Core @.ic slots on a warm hit and must emit
# byte-identical LLVM IR between the cold miss and warm hit.
mkdir -p "$TMP/startup"
cat >"$TMP/startup/env_use.w" <<'W'
v = Env.get("TUNGSTEN_NONEXISTENT_TEST_VAR", "fallback")
<< v
W
for run in cold warm; do
  TUNGSTEN_CACHE_DIR="$TMP/startup-cache" TUNGSTEN_LL_PATH="$TMP/startup/$run.ll" \
    "$TUNGSTEN" compile "$TMP/startup/env_use.w" --out "$TMP/startup/$run" -v \
    >"$TMP/startup/$run.log" 2>&1 || { cat "$TMP/startup/$run.log" >&2; echo "FAIL: $run Core-startup compile failed" >&2; exit 1; }
  if [[ "$("$TMP/startup/$run")" != "fallback" ]]; then
    echo "FAIL: $run Core-startup executable returned unexpected output" >&2
    exit 1
  fi
done
if ! grep -E 'core cache: hit .+\(.*disk\)' "$TMP/startup/warm.log" >/dev/null; then
  echo "FAIL: the Core-startup recompile did not hit the persistent Core cache" >&2
  cat "$TMP/startup/warm.log" >&2
  exit 1
fi
cmp "$TMP/startup/cold.ll" "$TMP/startup/warm.ll"

# A snapshot holds Core's strings only. The program that wrote it must not put
# its own class and method names into the next one with the same Core closure.
mkdir -p "$TMP/strings"
cat >"$TMP/strings/author.w" <<'W'
+ StringAuthor
  -> .author_only_method
    << "author"

StringAuthor.author_only_method
W
printf '<< "reader"\n' >"$TMP/strings/reader.w"
for name in author reader; do
  TUNGSTEN_CACHE_DIR="$TMP/strings-cache" TUNGSTEN_LL_PATH="$TMP/strings/$name.ll" \
    "$TUNGSTEN" compile "$TMP/strings/$name.w" --out "$TMP/strings/$name" -v \
    >"$TMP/strings/$name.log" 2>&1 || { cat "$TMP/strings/$name.log" >&2; exit 1; }
done
if ! grep -E 'core cache: hit .+\(.*disk\)' "$TMP/strings/reader.log" >/dev/null; then
  echo "FAIL: the second program did not hit the first one's Core snapshot" >&2
  exit 1
fi
if grep -q 'author_only_method' "$TMP/strings/reader.ll"; then
  echo "FAIL: a Core snapshot kept a string of the program that wrote it" >&2
  exit 1
fi

# Ruby's coverage recorder has an ordinary method named define_method.
# Only the unqualified call below should disqualify closed-world lowering.
cat > "$TMP/qualified.w" <<'EOF'
+ Recorder
  -> define_method(key)
    key.size()

recorder = Recorder.new()
<< recorder.define_method("abc")
EOF
cat > "$TMP/implicit.w" <<'EOF'
+ Recorder
  -> define_method(key)
    key.size()
  -> test(key)
    define_method(key)

<< Recorder.new().test("abc")
EOF
for kind in qualified implicit; do
  TUNGSTEN_LL_PATH="$TMP/$kind.ll" TUNGSTEN_EXPLAIN_CLOSED_WORLD=1 \
    "$TUNGSTEN" compile "$TMP/$kind.w" --out "$TMP/$kind" "${flags[@]}" >"$TMP/$kind.log" 2>&1
done
if grep -q 'closed-world lowering off' "$TMP/qualified.log" ||
   ! grep -q 'call i64 @w_fast_size(' "$TMP/qualified.ll" ||
   ! grep -q 'closed-world lowering off: .*call define_method' "$TMP/implicit.log"; then
  cat "$TMP/qualified.log" "$TMP/implicit.log" >&2
  echo "FAIL: closed-world detection for define_method" >&2
  exit 1
fi

echo "incremental Core cache contract: ok"
