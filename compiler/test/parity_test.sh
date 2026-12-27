#!/usr/bin/env bash
# Parity test: compile fixtures, run them,
# compare output against the Ruby interpreter (ground truth).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TUNGSTEN="$ROOT/bin/tungsten"
FIXTURES="$ROOT/compiler/test/fixtures"
TMP="$(mktemp -d)"

# Fixtures currently supported by the WIRE pipeline
SUPPORTED=(
  hello simple add arithmetic variables
  ifelse elsif while countdown break
  fib fib0 fib1 fib2 fib3
  func func_if innercall innercall_arg
  nocall othercall selfcall fib_norun
  fn_fib
  class class_var
  case
  rescue
  array
  block
  method_call
  classes
  capture
  closure_call
  yield
  hash
  range
  with
  multi_assign
  currency
  quantity
  duration
  short_circuit
  magic_constants
  case_value
  goroutine_basic
  block_item_shadow
  trailing_ro
  unit_convert
  unit_dim_algebra
  unit_prefixed_convert
  unit_registry_parity
  scientific_units
  implicit_new
  unit_pipes
  goroutine_channel
  math_notation
)

PASS=0
FAIL=0
SKIP=0
ERRORS=""

cleanup() { rm -rf "$TMP"; }
trap cleanup EXIT

echo "==> Generating ground truth (${#SUPPORTED[@]} fixtures)..."
# Step 1: Generate ground truth for fixtures without .expected files
for name in "${SUPPORTED[@]}"; do
  fixture="$FIXTURES/${name}.w"
  if [ ! -f "$fixture" ]; then
    continue
  fi
  if grep -q '## expect skip' "$fixture"; then
    echo "SKIP  $name (expect skip)"
    SKIP=$((SKIP + 1))
    continue
  fi
  expected="$TMP/${name}.expected"
  if [ -f "$FIXTURES/${name}.expected" ]; then
    cp "$FIXTURES/${name}.expected" "$expected"
  elif ! "$TUNGSTEN" run --ruby "$fixture" > "$expected" 2>/dev/null; then
    echo "SKIP  $name (interpreter error)"
    SKIP=$((SKIP + 1))
  fi
done

# Step 2: Batch compile all fixtures in one stage compiler invocation
COMPILE_LIST=()
for name in "${SUPPORTED[@]}"; do
  fixture="$FIXTURES/${name}.w"
  if [ ! -f "$fixture" ]; then
    continue
  fi
  if [ ! -f "$TMP/${name}.expected" ]; then
    continue  # skipped in phase 1
  fi
  # Copy fixture to TMP so output binary lands there
  cp "$fixture" "$TMP/${name}.w"
  COMPILE_LIST+=("$TMP/${name}.w")
done

if [ ${#COMPILE_LIST[@]} -gt 0 ]; then
  echo "==> Compiling ${#COMPILE_LIST[@]} fixtures..."
  compile_out="$TMP/batch_compile.log"
  # --no-lto: parity checks output equivalence, not performance, so LTO is
  # pointless here — and on a constrained CI runner (2 cores) the LTO links are
  # slow enough that the 600s batch budget expires after only a fraction of the
  # fixtures, leaving the rest binary-less ("compile error"). Non-LTO links keep
  # the whole batch well under budget; the produced output is identical.
  perl -e 'alarm shift; exec @ARGV' 600 \
    "$TUNGSTEN" compile-batch --no-lto "${COMPILE_LIST[@]}" \
    > "$compile_out" 2>&1 || true
  echo "    done"
fi

echo "==> Running and comparing..."
# Step 3: Run each compiled binary and diff
for name in "${SUPPORTED[@]}"; do
  fixture="$FIXTURES/${name}.w"
  if [ ! -f "$fixture" ]; then
    echo "SKIP  $name (file not found)"
    SKIP=$((SKIP + 1))
    continue
  fi

  expected="$TMP/${name}.expected"
  if [ ! -f "$expected" ]; then
    continue  # already counted as skip
  fi

  binary="$TMP/${name}.wc"
  if [ ! -f "$binary" ]; then
    echo "FAIL  $name (compile error)"
    FAIL=$((FAIL + 1))
    continue
  fi

  # Run compiled binary (10s timeout)
  actual="$TMP/${name}.actual"
  if ! perl -e 'alarm shift; exec @ARGV' 10 "$binary" > "$actual" 2>&1; then
    echo "FAIL  $name (runtime error)"
    ERRORS="${ERRORS}\n--- $name (runtime) ---\n$(cat "$actual")"
    FAIL=$((FAIL + 1))
    continue
  fi

  # Diff
  if diff -q "$expected" "$actual" > /dev/null 2>&1; then
    echo "PASS  $name"
    PASS=$((PASS + 1))
  else
    echo "FAIL  $name (output mismatch)"
    ERRORS="${ERRORS}\n--- $name (diff) ---\nexpected: $(cat "$expected")\nactual:   $(cat "$actual")"
    FAIL=$((FAIL + 1))
  fi
done

echo ""
echo "Results: $PASS pass, $FAIL fail, $SKIP skip (${#SUPPORTED[@]} total)"

# Step 4: the same fixtures through the SELF-HOSTED TREE-WALK INTERPRETER
# (`tungsten run --interpret` → compiler/lib/interpreter.w), diffed against
# the same expected output — which step 1 generated with the RUBY tree-walker
# (`run --ruby`), so this leg is a real cross-engine gate, not the compiled
# engine compared with itself. Known gaps are listed in INTERP_SKIP — a
# failure outside that list gates, so interpreter/compiler divergence can
# only shrink.
INTERP_SKIP=(
  argv_clock          # argv differs under `run`
  goroutine_basic     # go is queued/drained; re-verify channel fixtures next
  goroutine_channel
  array               # subscript-assign through alias still diverges
  # Shrink only — never grow. Cleared 2026-07: fn_fib, class_var, with,
  # duration, block_item_shadow, func_if (fn_def / @@cvar / with / duration /
  # standalone ro accessors / StringBuffer.append).
)

interp_skipped() {
  local needle="$1"; local x
  for x in "${INTERP_SKIP[@]}"; do [ "$x" = "$needle" ] && return 0; done
  return 1
}

echo ""
echo "==> Interpreter leg (tungsten run --interpret)..."
IPASS=0
IFAIL=0
ISKIP=0
for name in "${SUPPORTED[@]}"; do
  fixture="$FIXTURES/${name}.w"
  expected="$TMP/${name}.expected"
  [ -f "$fixture" ] || continue
  [ -f "$expected" ] || continue
  if interp_skipped "$name"; then
    echo "iSKIP $name (known interpreter gap)"
    ISKIP=$((ISKIP + 1))
    continue
  fi
  iactual="$TMP/${name}.iactual"
  if ! perl -e 'alarm shift; exec @ARGV' 10 "$TUNGSTEN" run --interpret "$fixture" > "$iactual" 2>&1; then
    echo "iFAIL $name (interpreter error)"
    ERRORS="${ERRORS}\n--- $name (interp) ---\n$(head -3 "$iactual")"
    IFAIL=$((IFAIL + 1))
    continue
  fi
  if diff -q "$expected" "$iactual" > /dev/null 2>&1; then
    IPASS=$((IPASS + 1))
  else
    echo "iFAIL $name (interpreter output mismatch)"
    ERRORS="${ERRORS}\n--- $name (interp diff) ---\nexpected: $(cat "$expected")\nactual:   $(cat "$iactual")"
    IFAIL=$((IFAIL + 1))
  fi
done
echo "Interpreter: $IPASS pass, $IFAIL fail, $ISKIP known-skip"

# Negative quantity cases need the native runtime to reject the operation.
# They cannot be ordinary parity fixtures because successful output is not the
# expected result.
echo ""
echo "==> Native quantity rejection cases..."
for reject in unit_semantic_mismatch unit_temperature_point_add scientific_baud_conversion_mismatch scientific_lab_conversion_mismatch scientific_ratio_conversion_mismatch; do
  cp "$FIXTURES/$reject.w" "$TMP/$reject.w"
  if "$TUNGSTEN" compile --no-lto "$TMP/$reject.w" --out "$TMP/$reject" > "$TMP/$reject.build" 2>&1 &&
     ! "$TMP/$reject" > "$TMP/$reject.out" 2>&1 &&
     grep -Eq 'dimension mismatch|absolute temperatures' "$TMP/$reject.out"; then
    echo "PASS  $reject"
  else
    echo "FAIL  $reject"
    ERRORS="${ERRORS}\n--- $reject ---\n$(head -20 "$TMP/$reject.build" "$TMP/$reject.out" 2>/dev/null)"
    FAIL=$((FAIL + 1))
  fi
done

echo ""
echo "==> Static scientific quantity rejection cases..."
for reject in scientific_baud_mismatch scientific_lab_mismatch scientific_ratio_mismatch; do
  cp "$FIXTURES/$reject.w" "$TMP/$reject.w"
  if ! "$TUNGSTEN" compile --no-lto "$TMP/$reject.w" --out "$TMP/$reject" > "$TMP/$reject.build" 2>&1 &&
     grep -Eq 'cannot (add|subtract) .+ and .+ \(dimension mismatch\)' "$TMP/$reject.build"; then
    echo "PASS  $reject"
  else
    echo "FAIL  $reject"
    ERRORS="${ERRORS}\n--- $reject ---\n$(head -20 "$TMP/$reject.build" 2>/dev/null)"
    FAIL=$((FAIL + 1))
  fi
done

# The compiled REPL must read unit prose at runtime rather than baking it into
# the compiler. Point it at a temporary metadata root with a unique sentinel;
# seeing that sentinel proves both the feature and the external-file contract.
echo ""
echo "==> Compiled REPL external unit metadata..."
META_ROOT="$TMP/metadata-root"
mkdir -p "$META_ROOT/data" "$META_ROOT/build"
# The REPL is a compiler image of the same root.
ln -s "$ROOT/build/compiler-images" "$META_ROOT/build/compiler-images"
cp "$ROOT/data/unit_names.txt" "$META_ROOT/data/unit_names.txt"
printf '# symbol<TAB>description<TAB>etymology<TAB>history<TAB>source<TAB>year<TAB>status\nm\tEXTERNAL-METADATA-SENTINEL\tfrom-test-etymology\tfrom-test-history\ttest-source\t2026\texact\n' \
  > "$META_ROOT/data/unit_metadata.tsv"
REPL_OUT="$TMP/repl-metadata.out"
if printf '? 1 m\n' | TUNGSTEN_ROOT="$META_ROOT" "$ROOT/bin/tungsten-compiler" --repl > "$REPL_OUT" 2>&1 &&
   grep -q 'EXTERNAL-METADATA-SENTINEL' "$REPL_OUT" &&
   grep -q 'from-test-etymology' "$REPL_OUT" &&
   grep -q 'from-test-history' "$REPL_OUT"; then
  echo "PASS  compiled REPL external unit metadata"
else
  echo "FAIL  compiled REPL external unit metadata"
  ERRORS="${ERRORS}\n--- compiled REPL metadata ---\n$(head -20 "$REPL_OUT")"
  FAIL=$((FAIL + 1))
fi

# Unit spellings are also data, loaded once when the lexer module initializes.
# A spelling absent from the compiled source must become a quantity when it is
# present in the external registry, proving the membership set is not embedded.
echo ""
echo "==> Compiled lexer external unit-name registry..."
printf 'external_startup_unit\n' >> "$META_ROOT/data/unit_names.txt"
printf '1 external_startup_unit\n' > "$TMP/external-unit-name.w"
LEXER_REGISTRY_OUT="$TMP/lexer-registry.out"
if TUNGSTEN_ROOT="$META_ROOT" "$ROOT/bin/tungsten-compiler" --lex "$TMP/external-unit-name.w" > "$LEXER_REGISTRY_OUT" 2>&1 &&
   grep -Fq '44 [1, external_startup_unit]' "$LEXER_REGISTRY_OUT"; then
  echo "PASS  compiled lexer external unit-name registry"
else
  echo "FAIL  compiled lexer external unit-name registry"
  ERRORS="${ERRORS}\n--- compiled lexer unit names ---\n$(head -20 "$LEXER_REGISTRY_OUT")"
  FAIL=$((FAIL + 1))
fi

echo ""
echo "==> Exhaustive Ruby/compiled unit registry superset..."
if ! ruby "$ROOT/compiler/test/unit_registry_startup_test.rb" ||
   ! ruby "$ROOT/compiler/test/unit_registry_data_test.rb" ||
   ! ruby "$ROOT/scripts/test-unit-release-package.rb" ||
   ! ruby "$ROOT/scripts/test-ruby-unit-package.rb"; then
  FAIL=$((FAIL + 1))
  ERRORS="${ERRORS}\n--- external unit registry contract failed ---"
fi
if ! ruby "$ROOT/compiler/test/unit_registry_superset_test.rb"; then
  FAIL=$((FAIL + 1))
  ERRORS="${ERRORS}\n--- exhaustive unit registry superset failed ---"
fi

if ! "$TUNGSTEN" compile --no-lto "$ROOT/compiler/test/unit_lexer_superset.w" --out "$TMP/unit-lexer-superset" > "$TMP/unit-lexer-superset.build" 2>&1 ||
   ! TUNGSTEN_ROOT="$ROOT" "$TMP/unit-lexer-superset"; then
  FAIL=$((FAIL + 1))
  ERRORS="${ERRORS}\n--- exhaustive lexer unit superset failed ---\n$(tail -20 "$TMP/unit-lexer-superset.build")"
fi

echo ""
echo "==> Self-hosted RegexLexer parity..."
REGEX_PARITY_BIN="$TMP/regex-lexer-parity"
REGEX_PARITY_LOG="$TMP/regex-lexer-parity.log"
REGEX_FIXTURES=("$FIXTURES"/*.w)
if "$TUNGSTEN" compile --no-lto "$ROOT/compiler/lex_parity.w" --out "$REGEX_PARITY_BIN" > "$REGEX_PARITY_LOG" 2>&1 &&
   TUNGSTEN_ROOT="$ROOT" "$REGEX_PARITY_BIN" "${REGEX_FIXTURES[@]}" >> "$REGEX_PARITY_LOG" 2>&1; then
  tail -1 "$REGEX_PARITY_LOG"
else
  echo "FAIL  self-hosted RegexLexer parity"
  ERRORS="${ERRORS}\n--- RegexLexer parity ---\n$(tail -30 "$REGEX_PARITY_LOG")"
  FAIL=$((FAIL + 1))
fi

if [ -n "$ERRORS" ]; then
  echo ""
  echo "=== Failures ==="
  echo -e "$ERRORS"
fi

exit $((FAIL + IFAIL))
