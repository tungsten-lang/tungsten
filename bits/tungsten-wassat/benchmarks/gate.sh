#!/usr/bin/env bash
# The wassat pre-commit gate.
#
#   benchmarks/gate.sh <wassat-binary> [wrat-binary]
#
# Always run it against a binary built to a scratch path, NEVER over bin/ --
# concurrent agents have twice rebuilt bin/wassat into a silent no-op mid-run
# and produced fake TIMEOUTs from it.
#
# Covers the Wassat library specs, the 200-case differential in BOTH
# default and WASSAT_RAW_AT=0 modes, the forced covering case-split
# differential, the Kissat search profile forced onto every arm (threaded,
# sequential and certificate paths), and php87 --proof verified by wrat.
#
# The spec check parses the "N examples: N passed, M failed" summary and
# treats a MISSING summary as failure -- a spec that dies before summarising
# must never read as green.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
WASSAT_BIN="${1:?usage: gate.sh <wassat-binary> [wrat-binary]}"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/wassat-gate.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
TUNGSTEN="${TUNGSTEN:-$ROOT/bin/tungsten}"
WRAT_BIN="${2:-$TMP/wrat}"
cd "$ROOT"
# Test this checkout even when TUNGSTEN points at another installed compiler.
export BIT_HOME="$ROOT/bits"
fail=0

echo "### router tooling"
python3 bits/tungsten-wassat/benchmarks/router_tools_test.py || fail=1
python3 bits/tungsten-wassat/benchmarks/parallel_h2h_test.py || fail=1
python3 bits/tungsten-wassat/benchmarks/sc2026_test.py || fail=1
python3 bits/tungsten-wassat/benchmarks/sc2024_followup_test.py || fail=1
python3 bits/tungsten-wassat/competition/check_output_test.py || fail=1

echo "### smoke"
"$WASSAT_BIN" --version || { echo "FATAL: --version"; exit 2; }
python3 bits/tungsten-wassat/spec/conflict_budget_test.py --binary "$WASSAT_BIN" || fail=1
python3 bits/tungsten-wassat/spec/paired_cover_test.py "$WASSAT_BIN" || fail=1

if [[ ! -x "$WRAT_BIN" ]]; then
  echo "### building wrat (proof checker)"
  "$TUNGSTEN" compile bits/tungsten-wrat/bin/wrat.w --out "$WRAT_BIN" --no-lto >/dev/null || {
    echo "FATAL: wrat build failed"; exit 2; }
fi

echo
echo "### large native input"
python3 bits/tungsten-wassat/benchmarks/parser_large_test.py "$WASSAT_BIN" || fail=1

echo "### structural UNSAT soundness"
WRAT="$WRAT_BIN" python3 bits/tungsten-wassat/benchmarks/structural_unsat_test.py "$WASSAT_BIN" || fail=1

echo "### covering case split, forced differential"
WASSAT="$WASSAT_BIN" python3 bits/tungsten-wassat/benchmarks/cover_split_test.py || fail=1

echo "### gate congruence closure, exhaustive models"
WASSAT="$WASSAT_BIN" python3 bits/tungsten-wassat/benchmarks/gate_closure_test.py || fail=1

echo "### grouped cover, generated grids"
python3 bits/tungsten-wassat/benchmarks/grouped_cover_test.py --generated --solver "$WASSAT_BIN" || fail=1

echo "### bounded variable addition, exhaustive models"
WASSAT="$WASSAT_BIN" python3 bits/tungsten-wassat/benchmarks/bva_test.py || fail=1

echo "### parity sum, exhaustive verdicts"
WASSAT="$WASSAT_BIN" python3 bits/tungsten-wassat/benchmarks/parity_sum_test.py || fail=1

echo "### demand against room, covering bound, relayed count and clique coloring, differential"
if command -v cadical >/dev/null 2>&1; then
  WASSAT="$WASSAT_BIN" python3 bits/tungsten-wassat/benchmarks/threshold_cover_test.py || fail=1
  WASSAT="$WASSAT_BIN" python3 bits/tungsten-wassat/benchmarks/relay_count_test.py || fail=1
  WASSAT="$WASSAT_BIN" python3 bits/tungsten-wassat/benchmarks/clique_coloring_test.py || fail=1
  WASSAT="$WASSAT_BIN" python3 bits/tungsten-wassat/benchmarks/sgi_test.py || fail=1
else
  echo "skipped: no cadical on PATH (the tests compare verdicts with a reference solver)"
fi

echo "### library specs"
for spec in block_parity bva_drat chain_tables circuit_windows copy_order defense_walk domain_twins \
            gate_cases gate_probe guarded_gates layered_ring mixed_trace obligation_cover ordered_bdd \
            round_robin shifted_clauses strip_coloring sum_trace synthesis_bound tournament trace_cone \
            clique_width local_tables mdd_packing paired_cover periodic_orders project_recover \
            round_robin_breaks signed_hall subset_layers trace_prefix triangle_transversal triple_walk \
            solver kissat_search phase_snapshot shrink_scan ordered_scan heap_sift backjump_cursor clause_alive arena_growth lucky_watch_capacity parser_capacity parser_mmap input_empty inprocess inprocess_cancel flat_units vivification structural_pruning windmill cli cover_split gate_closure grouped_cover cover_walk paired_walk permutation_walk cyclic_walk cyclic_proposal box_net_completion specialist_dispatch affine_circuit sorting_network counting_lanes preprocess bve_index bve_storage preprocess_scc preprocess_graph congruence_scratch congruence_reuse congruence_capacity congruence_adaptive binary_membership subst_hash incremental sls sls_stop domain_walk domain_walk_native reconfiguration reconfiguration_native scout_walk trim explain portfolio multiplier aig_capacity circuit_certificate par32_units fermat sum_of_three_cubes mdp sgi arithmetic_coloring arithmetic_symmetry arithmetic_scan arithmetic_shape arithmetic_budget monochrome_cover project_schedule unit_orbits discrepancy brent formula_chain ternary_search threshold_diffusion weighted_demands interval_packing transition_capacity treewidth ramsey_lex ramsey_bound automata_sync ternary_affine ais coloring coloring_mask coloring_choice covering directed_kernel edge_matching sliding_puzzle stedman hantzsche_wendt knight_tour path_cover local_core latin_csp algebra_certificate router_trainer; do
  path="bits/tungsten-wassat/spec/${spec}_spec.w"
  if [[ "$spec" == "router_trainer" ]]; then
    path="bits/tungsten-wassat/benchmarks/router_trainer_spec.w"
  fi
  # `solver` includes true concurrent CAS/conflict-budget regressions and SLS
  # now exercises the same native atomic cancellation ABI. Run both against
  # the compiled runtime; compiler/test/test_interpreter.w separately pins the
  # source interpreter's single-threaded mirror of those calls.
  # Everything compiles except the interpreter-only trio; a new spec added to
  # the loop above therefore defaults to the compiled engine — the safe side,
  # since only interpreter-tolerant specs belong in the exclusion list.
  case "$spec" in incremental|trim|explain) gate_compile=0 ;; *) gate_compile=1 ;; esac
  if [[ "$gate_compile" == "1" ]]; then
    if ! "$TUNGSTEN" compile "$path" --out "$TMP/gate-$spec" --no-lto >/dev/null 2>&1; then
      echo "  FAIL [$spec] compile failed"; fail=1; continue
    fi
    out="$(WASSAT_TEST_BIN="$WASSAT_BIN" "$TMP/gate-$spec" 2>&1)"; rc=$?
  else
    out="$(WASSAT_TEST_BIN="$WASSAT_BIN" "$TUNGSTEN" run "$path" 2>&1)"; rc=$?
  fi
  summary=$(printf '%s\n' "$out" | grep -E '^[0-9]+ examples:' | tail -1)
  nfail=$(printf '%s\n' "$summary" | sed -nE 's/.*, ([0-9]+) failed.*/\1/p')
  printf '  %-14s rc=%-3s %s\n' "$spec" "$rc" "${summary:-<NO SUMMARY LINE>}"
  if [[ $rc -ne 0 || -z "$summary" || "${nfail:-1}" != "0" ]]; then
    fail=1
    printf '%s\n' "$out" | grep -iE 'fail|error' | head -5 | sed 's/^/      /'
  fi
done

echo
for mode in default raw0; do
  echo "### differential, 200 cases, $mode"
  if [[ "$mode" == raw0 ]]; then extra=(env WASSAT_RAW_AT=0); else extra=(env); fi
  "${extra[@]}" WASSAT="$WASSAT_BIN" WRAT="$WRAT_BIN" CASES=200 \
    python3 bits/tungsten-wassat/benchmarks/differential.py > "$TMP/diff-$mode.log" 2>&1
  rc=$?
  echo "  rc=$rc  $(tail -2 "$TMP/diff-$mode.log" | tr '\n' ' ')"
  [[ $rc -ne 0 ]] && fail=1
done

echo
echo "### Kissat search profile, forced on every arm with a compressed schedule"
if command -v cadical >/dev/null 2>&1; then
  WASSAT="$WASSAT_BIN" WRAT="$WRAT_BIN" CASES=60 \
    python3 bits/tungsten-wassat/benchmarks/kissat_search_test.py > "$TMP/kissat-search.log" 2>&1
  rc=$?
  echo "  rc=$rc  $(tail -1 "$TMP/kissat-search.log")"
  [[ $rc -ne 0 ]] && fail=1
else
  echo "  skipped: no cadical on PATH"
fi

echo
echo "### php87 certificate dialects, verified by wrat"
PHP87="${BENCH:-/tmp/satbench}/php87.cnf"
if [[ ! -f "$PHP87" ]]; then
  echo "  SKIP: $PHP87 absent (run benchmarks/gen_instances.py)"
else
  for dialect in wrat lrat drat; do
    cert="$TMP/php87.$dialect"
    case "$dialect" in
      wrat) proof_flag=--proof ;;
      lrat) proof_flag=--lrat ;;
      drat) proof_flag=--drat ;;
    esac
    "$WASSAT_BIN" "$PHP87" "$proof_flag" "$cert" > "$TMP/php87-$dialect.out" 2>&1
    rc=$?
    echo "  $dialect solve rc=$rc  $(grep '^s ' "$TMP/php87-$dialect.out")"
    [[ $rc -ne 20 ]] && { echo "  FAIL: expected exit 20"; fail=1; }
    "$WRAT_BIN" "$PHP87" "$cert" > "$TMP/check-$dialect.out" 2>&1
    rc=$?
    echo "  $dialect check rc=$rc  $(tail -1 "$TMP/check-$dialect.out")"
    [[ $rc -ne 0 ]] && fail=1
  done

  # Main-track packaging asks for DRAT while the library's native audit trail
  # is WRAT. Pin simultaneous emission too: a future output-plumbing change
  # must not make either side stale while the other continues to verify.
  "$WASSAT_BIN" "$PHP87" --proof "$TMP/php87-dual.wrat" \
    --drat "$TMP/php87-dual.drat" > "$TMP/php87-dual.out" 2>&1
  rc=$?
  echo "  dual solve rc=$rc  $(grep '^s ' "$TMP/php87-dual.out")"
  [[ $rc -ne 20 ]] && { echo "  FAIL: expected exit 20"; fail=1; }
  for dialect in wrat drat; do
    "$WRAT_BIN" "$PHP87" "$TMP/php87-dual.$dialect" \
      > "$TMP/check-dual-$dialect.out" 2>&1
    rc=$?
    echo "  dual $dialect check rc=$rc  $(tail -1 "$TMP/check-dual-$dialect.out")"
    [[ $rc -ne 0 ]] && fail=1
  done
fi

echo
if [[ $fail -eq 0 ]]; then echo "GATE PASS"; else echo "GATE FAIL"; fi
exit $fail
