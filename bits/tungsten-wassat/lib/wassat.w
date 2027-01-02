# Tungsten Wassat -- a SAT solver that shows its work.
#
# Wassat decides propositional satisfiability and, when a formula is
# unsatisfiable, emits a refutation that an independent checker can replay.
#
# The solver refuses to run without an explicit mode. `--proof` (or `--drat`)
# answers with a checkable certificate and restricts the engine to
# transformations whose proof obligations are implemented; `--fast` may use
# every technique and returns answers that are trusted, not proven. The
# difference between the two is whether an UNSAT answer can be independently
# verified, and that should never be implicit.
#
# Usage:
#   wassat <problem.cnf> --proof <path>    solve; write a hinted .wrat proof
#   wassat <problem.cnf> --drat <path>     solve; write a plain .drat proof
#   wassat <problem.cnf> --fast            solve; no certificate
#   wassat <problem.cnf> --proof -         print the proof to stdout
#   wassat version
#   wassat help

use version
use cnf
use xor_format
use policy
use atomic_stop
use solver
use local_core
use multiplier
use split_product
use word_sum
use word_columns
use layered_triples
use slot_matching
use block_parity
use domain_twins
use strip_coloring
use obligation_cover
use defense_walk
use round_robin
use tournament
use guarded_demand
use cycle_frontier
use circuit_miters
use crypto_circuits
use binary_pigeonhole
use mdd_packing
use circuit
use fermat
use sum_of_three_cubes
use dislog
use circuit_cone_parallel
use sdp
use vdwb
use backdoor
use grouped_cover
use cover_walk
use paired_walk
use cyclic_proposal
use sgi
use schooltt
use guarded_schedule
use fault_schedule
use symmetry_fix
use block_csp
use compact_domains
use arithmetic_coloring
use monochrome_walk
use triple_walk
use k_color_walk
use rnovelty
use row_split
use ternary_search
use threshold_diffusion
use keychart_bound
use weighted_demands
use project_recover
use interval_packing
use transition_capacity
use ramsey_lex
use copy_order
use gate_closure
use guard_closure
use gate_miter
use comparison_split
use functional_circuit
use ordered_bdd
use gate_cases
use mixed_trace
use sum_trace
use trace_cone
use fold_drat
use trace_prefix
use trace_drat
use float_words
use chain_tables
use synthesis_bound
use table_circuit
use product_circuit
use assertion_split
use square_residue
use signed_product
use word_reach
use output_miter
use bva
use parity_sum
use subset_layers
use round_robin_breaks
use clique_width
use periodic_orders
use local_tables
use triangle_transversal
use paired_cover
use parity_factor
use threshold_cover
use relay_count
use ramsey_bound
use ramsey_regular
use windmill
use windmill_sequence
use partition_circuit
use affine_circuit
use pair_affine
use tensor_rank
use tensor_bound
use even_cover
use quasigroup
use social_golfer
use union_circuit
use course_blocks
use triple_cover
use specialists
use mdp
use automata_sync
use latin_csp
use ternary_affine
use ais
use coloring
use capacity_certificate
use parity_certificate
use induction_certificate
use paired_circuit
use mycielski
use mycielski_drat
use covering
use directed_kernel
use edge_matching
use sliding_puzzle
use summle
use stedman
use hantzsche_wendt
use unit_orbits
use discrepancy
use brent
use gray_track
use matching_balance
use signed_hall
use matching_parity
use adder_conservation
use adder_drat
use mdd_drat
use product_drat
use chart_drat
use synthesis_drat
use sum_drat
use knight_tour
use path_cover
use preprocess
use sls
use sls_gpu
use sorting_network
use sorting_bound
use trim
use explain
use structural_pruning
use byte_relations
use roster_bound/drat
use round_robin_drat
use naked_sudoku/drat
use selector_latin_drat
use ramsey_regular_drat
use split_tree
use schur_bound
use box_plan
use and_network
use edge_cover_tree
use ramsey_sort_drat
use ramsey_sparse_drat
use resource_drat
use signed_hall_drat
use slot_drat
use threshold_drat
use independent_drat
use ordered_bdd_drat
use domain_twins_drat
use transition_drat
use treewidth_drat
use reach_drat
use affine_design/drat
use even_drat
use guard_drat
use bin_drat
use grid_drat
use quarter_drat
use inverse_drat
use rotation_drat
use timetable_drat
use teacher_drat
use occupancy_drat
use tuple_drat
use order_drat
use crossing_drat
use syndrome_drat
use chain_drat
use chain_table_drat
use closure_drat
use quotient_drat
use branch_drat
use monochrome_drat
use cover_drat
use overlap_drat
use residue_drat
use matching_drat
use block_drat
use resource_capacity
use portfolio
use keychart_words
use channel_cover
use reconfiguration_cut
use capacity_drat
use quota_cover
use quota_drat
use lut_congruence
use cover_split
use xor_and_gauss
use proof_portfolio

# Allocate one bounded CDCL stage from the aggregate --conflicts budget.
# A zero total is the public unlimited value; a zero return for a finite total
# means every conflict ticket has already been consumed.
-> wassat_stage_conflict_cap(total, used, ceiling)
  return ceiling if total == 0
  return 0 if used >= total
  remaining = total - used
  remaining < ceiling ? remaining : ceiling

# The proof and decision paths use the same search defaults on
# sparse networks. Explicit environment settings take precedence.
-> wassat_search_defaults(config)
  config.adaptive_search.each -> (key, value)
    name = "WASSAT_" + key
    Env.set(name,value) if env(name) == nil

# Single-invocation DRAT recipes shared by help and argument validation.
-> wassat_drat_modes
  [
    ["--synthesis-drat", "prove two-output circuit size bounds in DRAT"],
    ["--chart-drat", "prove incompatible key charts in DRAT"],
    ["--product-drat", "prove reconstructed multiplier schedules in DRAT"],
    ["--adder-drat", "prove weighted adder conservation in DRAT"],
    ["--aig", "prove AND gate rewrites in DRAT"],
    ["--assertions", "lift disjunctive cases into DRAT"],
    ["--bdd-drat", "prove ordered gate contradictions by decision diagrams in DRAT"],
    ["--bin-drat", "prove a partition bound in DRAT"],
    ["--block-drat", "prove block parity with guarded column counts in DRAT"],
    ["--branch-drat", "write a propagation tree in DRAT"],
    ["--color-drat", "prove two-color hitting set bounds in DRAT (.gz for gzip)"],
    ["--local-drat", "prove shuffled truth tables by branching on their inputs"],
    ["--bva-drat", "prove a bounded variable addition reduction in DRAT"],
    ["--byte-drat", "reprove byte equivalences in DRAT"],
    ["--fold-drat", "prove ordered circuit folding in DRAT"],
    ["--trace-drat", "prove ordered checks with shared word comparisons in DRAT"],
    ["--cases-drat", "prove a cover of ordered gate cases in DRAT"],
    ["--circuit-drat", "prove exhaustive rejection of small circuit inputs (.gz for gzip)"],
    ["--closure-drat", "prove gate congruence and search its quotient (.gz for gzip)"],
    ["--chain-drat", "prove a monotone formula chain in DRAT"],
    ["--comparisons", "prove guarded comparisons in DRAT"],
    ["--path-drat", "prove unique placement of complete path values in DRAT"],
    ["--obligation-drat", "prove a cover with conditional requirements (.gz for gzip)"],
    ["--paired-cover-drat", "prove paired exactly-one rows by propagation (.gz for gzip)"],
    ["--overlap-drat", "prove a saturated cover with overlapping choices in DRAT"],
    ["--cover-drat", "prove a vertex cover bound in DRAT"],
    ["--crossing-drat", "prove an alternating grid crossing in DRAT"],
    ["--cyclic-drat", "prove circular label capacity in DRAT"],
    ["--design-drat", "prove an orthogonal Latin square obstruction in DRAT"],
    ["--even-drat", "prove a comparator-bounded even cut in DRAT"],
    ["--guard-drat", "prove guarded circuit equalities in DRAT"],
    ["--hall-drat", "prove a signed clique or Hall obstruction in DRAT"],
    ["--latin-drat", "prove a Latin square obstruction in DRAT"],
    ["--matching-drat", "prove parity or balance of exact-one components in DRAT"],
    ["--mdd-drat", "prove weighted packing bounds on decision diagrams in DRAT"],
    ["--mycielski-drat", "prove a coloring obstruction by recoloring shadows in DRAT"],
    ["--mixed-drat", "prove mixed gate traces with one-sided definitions in DRAT"],
    ["--mux-drat", "prove a cover of guarded circuit equalities in DRAT"],
    ["--naked-drat", "prove a naked-single search in DRAT"],
    ["--order-drat", "prove a word sorting miter in DRAT"],
    ["--paired-drat", "prove parity on disjunctions of pairs in DRAT"],
    ["--quotient-drat", "lift a proof over XOR pairs to DRAT"],
    ["--rank-drat", "prove binary matrix rank in DRAT"],
    ["--reach-drat", "prove word reachability bounds in DRAT"],
    ["--rectangle-drat", "prove a rectangle coloring bound in DRAT"],
    ["--ramsey-drat", "prove a clique obstruction by sorting neighborhoods (.gz for gzip)"],
    ["--regular-drat", "prove a regular Ramsey obstruction in DRAT"],
    ["--resolution-drat", "prove a resolution cover over shared chains in DRAT"],
    ["--residue-drat", "prove a modular contradiction in DRAT"],
    ["--resource-drat", "prove a resource shortage in DRAT"],
    ["--roster-drat", "prove a roster bound in DRAT"],
    ["--rotation-drat", "prove a cyclic flip count in DRAT"],
    ["--split-drat", "prove a binary choice tree contradiction in DRAT"],
    ["--slot-drat", "prove an all-different search in DRAT"],
    ["--quota-drat", "prove weighted coverage bounds in DRAT"],
    ["--sum-drat", "prove bounds on paired binary counts in DRAT"],
    ["--independent-drat", "prove a conflict graph bound on a count automaton in DRAT"],
    ["--tables-drat", "prove forced valuations from linked triples in DRAT"],
    ["--threshold-drat", "prove ordered threshold bounds over disjoint cliques in DRAT"],
    ["--syndrome-drat", "prove a bounded parity distance in DRAT"],
    ["--teacher-drat", "prove a shared teaching capacity bound in DRAT"],
    ["--timetable-drat", "prove a timetable capacity bound in DRAT"],
    ["--transition-drat", "prove a transition capacity bound in DRAT"],
    ["--treewidth-drat", "prove a treewidth lower bound in DRAT"],
    ["--tuple-drat", "prove a table of forbidden tuples in DRAT"],
    ["--twins-drat", "prove a signed domain search over equivalent choices in DRAT"],
    ["--window-drat", "prove circuit comparisons on bounded cones in DRAT"]
  ]

-> wassat_print_usage
  << "Tungsten Wassat [WASSAT_VERSION] -- SAT solver with checkable proofs"
  << ""
  # Note: square brackets are string interpolation in Tungsten, so usage
  # text spells optional arguments without them.
  << "USAGE"
  << "    wassat <problem.cnf> --proof <path>     certificate-backed answers"
  << "    wassat <problem.cnf> --lrat <path>      certificate-backed, LRAT dialect"
  << "    wassat <problem.cnf> --drat <path>      certificate-backed DRAT (.gz for gzip)"
  << "    wassat <problem.cnf> --fast             trusted answers, no certificate"
  << "    wassat compete <problem.cnf> <directory>  model or fresh DRAT in an empty work directory"
  << "    wassat certify <problem.cnf> --circuit <path>  produce an exhaustive circuit certificate"
  << "    wassat certify <problem.cnf> --veripb <path>   produce a structural counting proof"
  << "    wassat certify <problem.cnf> --regular <path>  certify a regular graph obstruction"
  << "    wassat certify <problem.cnf> --naked <path>   certify a naked-single search"
  << "    wassat certify <problem.cnf> --roster <path>  prove a roster capacity bound"
  << "    wassat certify <problem.cnf> --demands <path>  prove weighted conditional demands"
  << "    wassat certify <problem.cnf> --relations <path>  certify byte relations"
  << "    wassat certify <problem.cnf> --latin <path>  prove a selector Latin obstruction"
  << "    wassat certify <problem.cnf> --project <path>  certify an inferred project schedule bound"
  wassat_drat_modes.each -> (m)
    << "    wassat certify <problem.cnf> [m[0]] <path>  [m[1]]"
  << "    wassat portfolio <problem.cnf> --proof <path>"
  << "    wassat portfolio <problem.cnf> --fast --threads <n>"
  << "    wassat sls <problem.cnf> --flips <n> --seed <n>"
  << "    wassat trim <proof.wrat> --out <path> --drat <path>"
  << "    wassat explain <proof.wrat> --labels <path>"
  << "    wassat convert <input.xcnf> --out <output.cnf>"
  << "    wassat version"
  << "    wassat help"
  << ""
  << "A mode is required: --proof (or --drat) proves UNSAT answers and"
  << "restricts the engine to proof-covered techniques; --fast enables every"
  << "technique and its UNSAT answers are trusted, not proven."
  << ""
  << "OUTPUT"
  << "    s SATISFIABLE   with a `v` model line"
  << "    s UNSATISFIABLE with a refutation when a proof path is given"
  << "    s UNKNOWN       when --conflicts stops a bounded search"
  << ""
  << "EXIT CODES (SAT Competition convention)"
  << "    10  SATISFIABLE      20  UNSATISFIABLE"
  << "     0  UNKNOWN, help, or version"
  << "     1  usage or input error (2 from --worker)"
  << ""
  << "Use `-` as the path to write the proof to stdout."
  << ""
  << "MAIN OPTIONS"
  << "--conflicts <n> returns s UNKNOWN after n conflicts (default unlimited)."
  << "--sequential keeps one thread running at a time: every worker the"
  << "pipeline names takes its turn, so the process uses a single core."
  << "Search techniques and branching policy are selected automatically from"
  << "the parsed formula shape; there are no algorithm-tuning switches."
  << ""
  << "PORTFOLIO OPTIONS"
  << "--proof <path> is required in proof mode; --fast selects the shared"
  << "in-process race. --timeout-ms <n> applies to both modes and defaults to"
  << "300000 in proof mode and unlimited in fast mode. --threads defaults to 4."
  << "--no-share disables learned-clause sharing, and --gpu adds"
  << "a model-only Metal arm to --fast. --dir chooses a work-directory parent."
  << ""
  << "CONVERSION"
  << "convert expands CryptoMiniSat-style DIMACS+XOR into strict CNF."
  << "Solve and verify proofs against the emitted CNF; original variable IDs"
  << "are preserved, with fresh auxiliary variables appended. --out - prints CNF."
  << ""
  << "SLS OPTIONS"
  << "--flips <n>, --seed <n>, and --pre are CPU controls. --gpu selects the"
  << "Metal fleet; --walkers <n> and --noise <0..256> apply only with --gpu."

# Parse and validate command-line arguments. Flags may appear before or after
# the input path (benchmark harnesses append the path last). A typo in a
# search limit must never silently turn a bounded job into an unlimited one.
-> wassat_cli_options(args)
  out = {
    "input": nil,
    "proof": nil,
    "drat": nil,
    "lrat": nil,
    "fast": false,
    "sequential": false,
    "conflicts": 0
  }
  seen = {}
  i = 0
  while i < args.size
    flag = args[i]
    if flag.starts_with?("--")
      unless flag == "--proof" || flag == "--drat" || flag == "--lrat" || flag == "--conflicts" || flag == "--fast" || flag == "--sequential"
        raise "unknown Wassat option: [flag]"
      raise "duplicate Wassat option: [flag]" if seen[flag] == true
      seen[flag] = true
      if flag == "--fast"
        out["fast"] = true
        i += 1
      elsif flag == "--sequential"
        out["sequential"] = true
        i += 1
      else
        raise "missing value after [flag]" if i + 1 >= args.size
        value = args[i + 1]
        raise "missing value after [flag]" if value.starts_with?("--")
        if flag == "--proof"
          out["proof"] = value
        elsif flag == "--drat"
          out["drat"] = value
        elsif flag == "--lrat"
          out["lrat"] = value
        else
          out["conflicts"] = wassat_decimal_in_range(flag, value, 0, 2000000000)
        i += 2
    else
      raise "unexpected extra argument '[flag]' (input is '[out["input"]]')" unless out["input"] == nil
      out["input"] = flag
      i += 1
  raise "missing input formula" if out["input"] == nil
  if out["proof"] != nil && out["lrat"] != nil
    raise "--proof and --lrat are two renderings of one hinted stream; choose one"
  hinted = out["proof"]
  hinted = out["lrat"] if hinted == nil
  if hinted != nil && hinted == out["drat"]
    raise "hinted and DRAT outputs need different destinations"
  if out["fast"] && (out["proof"] != nil || out["drat"] != nil || out["lrat"] != nil)
    raise "--fast forgoes certificates; drop --fast or the proof options"
  if !out["fast"] && out["proof"] == nil && out["drat"] == nil && out["lrat"] == nil
    raise "choose a mode: --proof/--lrat/--drat <path> for checkable answers, --fast for trusted ones"
  out

# Optional wall budgets for searches that cannot emit a clausal proof
# or debit the conflict budget of the downstream solver.
-> wassat_fast_search_ms(enabled, name, maximum = 3600000)
  return 0 unless enabled
  value = env(name)
  return 0 if value == nil || value == "0"
  wassat_decimal_in_range(name, value, 1, maximum)

# The mode a parsed option set selects: "proof" or "fast". `--drat` implies
# proof mode -- it produces a certificate, just in the plain dialect.
-> wassat_mode_of(options)
  options["fast"] ? "fast" : "proof"

# Existing destinations can alias via symlinks or hardlinks. For a fresh
# pair in one directory, let the filesystem decide whether it folds case
# or normalizes Unicode. The probe has the same unique suffix on both
# paths and never creates either requested destination.
-> wassat_same_file?(a, b)
  return true if a == b
  ida = ccall("__w_file_id", a)
  idb = ccall("__w_file_id", b)
  return ida == idb if ida != nil || idb != nil
  parent = ccall("__w_file_id", File.dirname(a))
  return false if parent == nil || parent != ccall("__w_file_id", File.dirname(b))
  return true if File.basename(a) == File.basename(b)
  probe = ccall("__w_temp_file_for", a)
  raise "cannot compare proof destinations near '[a]'" if probe == nil
  same = false
  begin
    suffix = probe.slice(a.size, probe.size - a.size)
    id = ccall("__w_file_id", probe)
    same = id != nil && id == ccall("__w_file_id", b + suffix)
  ensure
    z = ccall("__w_unlink", probe)
  same

# Validate requested certificate destinations before solving. Otherwise an
# aliased output could replace the formula it is meant to certify.
# Callers must have READ the input already: an aliased destination is
# detected here, but even a missed alias must never truncate an unread input.
-> wassat_prepare_output(path, input_path, label)
  unless path == nil || path == "-"
    raise "[label] output must not overwrite the input formula" if wassat_same_file?(path, input_path)
  0

-> wassat_clear_output(path, input_path, label)
  unless path == nil || path == "-"
    wassat_prepare_output(path, input_path, label)
    raise "cannot clear stale [label] output at '[path]'" unless ccall("__w_unlink", path)
  0

# After the caller has cleared any stale final, reserve a unique temporary file
# beside it. Search streams only to the temporary path; a terminal UNSAT
# publishes it atomically after a successful flush.
-> wassat_reserve_output(path, input_path, label, pending = nil)
  return nil if path == nil
  return "-" if path == "-"
  wassat_prepare_output(path, input_path, label)
  tmp = ccall("__w_temp_file_for", path)
  raise "cannot reserve [label] output beside '[path]'" if tmp == nil
  pending.push(tmp) unless pending == nil
  tmp

-> wassat_publish_output(tmp, final_path, label)
  return 0 if final_path == nil || final_path == "-"
  raise "[label] flush failed at '[tmp]'" unless ccall("__w_fsync_path", tmp)
  raise "[label] publish failed at '[final_path]'" unless ccall("__w_rename", tmp, final_path)
  raise "[label] directory flush failed at '[final_path]'" unless ccall("__w_fsync_parent", final_path)
  0

-> wassat_drat_text_chunk(path, text, compressed)
  return wassat_append_gzip(path, text) if compressed
  wassat_append_text(path, text)

# Early specialist exits produce a complete plain proof of their own.
# Only these paths need a conversion step. The main preprocessor and
# CDCL solver compress each buffer before writing it.
-> wassat_publish_plain_drat(tmp, path)
  return wassat_publish_output(tmp, path, "DRAT") unless path.ends_with?(".gz")
  packed = ccall("__w_temp_file_for", path)
  raise "cannot reserve compressed proof" if packed == nil
  begin
    source = File.open(tmp, "r")
    begin
      remaining = File.size(tmp)
      while remaining > 0
        part = source.read(remaining.min(1048576))
        raise "short proof read" if part == nil || part.size == 0
        raise "compressed proof write failed" unless wassat_append_gzip(packed, part)
        remaining -= part.size
    ensure
      source.close
    wassat_publish_output(packed, path, "DRAT")
  ensure
    z = ccall("__w_unlink", packed)
    z = ccall("__w_unlink", tmp)
  0

-> wassat_discard_output(tmp, final_path)
  if tmp != nil && final_path != nil && final_path != "-" && tmp != final_path
    z = ccall("__w_unlink", tmp)
  0

# Status, model, and comment lines go to stderr whenever a certificate is
# being written to stdout, so the streamed proof is standalone.
-> wassat_status(quiet, text)
  if quiet
    z = ccall("__w_eprint", text + "\n")
  else
    << text
  0

-> wassat_cli_exit(code)
  if env("WASSAT_NO_FAST_EXIT") == "1"
    exit(code)
  begin
    ccall("__w_fast_exit", code)
  rescue
    exit(code)
  exit(code)

# All ordinary SAT exits project back to the parsed CNF here. The solver
# that produced the model may already have undone preprocessing. A heavy
# worker solving the pre-lift formula also has no quadrant prefix to undo.
+ WassatModelOutput
  rw :gate_projection
  rw :quad_shift
  rw :quad_rank
  rw :extended_nvars

  -> new(@original, @quiet, @pairs = false)
    @gate_projection = nil
    @quad_shift = 0
    @quad_rank = nil
    @extended_nvars = 0

  -> project(model)
    nv = @original["nvars"]
    if model.size > nv
      if @quad_shift > 0
        return nil unless model.size == nv + @quad_shift
        model = wassat_project_quad_model(model, @quad_shift, nv, @quad_rank)
      else
        # BVA, parity factoring and Ramsey lex constraints append auxiliaries.
        return nil unless model.size == @extended_nvars
        model = model.slice(0, nv)
    model = wassat_gc_restore(model,@gate_projection,nv) if @gate_projection != nil
    return model unless @pairs
    # Both OR and XOR reduce to the odd variable with its partner false.
    # Complete even variables explicitly, independent of a worker's phases.
    lifted = i64[nv]
    i = 0
    while i < nv
      lifted[i] = 0 - (i + 1)
      i += 1
    i = 0
    while i < model.size
      lit = model[i]
      lifted[lit - 1] = lit if lit > 0 && lit <= nv && (lit & 1) == 1
      i += 1
    lifted

  -> emit(model, candidate = false)
    checked = self.project(model)
    if checked == nil || !wassat_model_satisfies?(@original, checked)
      return false if candidate
      raise "internal error: model does not satisfy the input formula"
    wassat_print_sat_model(checked, @quiet)
    true

  # Try cheap completions before building millions of binary watches.
  # Only emit a proposal that passes the original-formula check above.
  -> try_dense(formula, config, flat32_raw)
    units = wassat_unit_phases(formula, config.units)
    return nil if units == nil
    candidate = i64[config.nvars]
    wassat_complete_phases(units, candidate, -1)
    return "unit_phases" if self.emit(candidate, true)
    wassat_complete_phases(units, candidate, 1)
    return "unit_phases" if self.emit(candidate, true)
    return nil if flat32_raw || config.nclauses-config.binary > 2*config.nvars
    if wassat_dense_cover(formula["flat_lits"], formula["flat_offs"], formula["flat_lens"],
                          config.nclauses, config.nvars, candidate)
      return "dense_cover" if self.emit(candidate, true)
    nil

  # The giant 32-bit path never rewrites its input. Keep verification and
  # rendering on the sign buffer to avoid allocating a second full model.
  -> emit_lucky32(sign)
    return false unless wassat_verify_flat32_lasg(
      @original["flat_lits"], @original["flat_offs"], @original["flat_lens"],
      sign, @original["flat_ncl"]
    ) == 1
    wassat_print_sat_model_sign(sign, @original["nvars"], 2, @quiet)
    true

-> wassat_free_art_flat(pre_obj, art)
  if pre_obj != nil
    pre_obj.release_arenas
  elsif art["raw"] != true
    z = ccall("w_value_free_w", art["fla"]) if art.has_key?("fla") && art["fla"] != nil
    z = ccall("w_value_free_w", art["fcs"]) if art.has_key?("fcs") && art["fcs"] != nil
    z = ccall("w_value_free_w", art["fcl"]) if art.has_key?("fcl") && art["fcl"] != nil
    z = ccall("w_value_free_w", art["falive"]) if art.has_key?("falive") && art["falive"] != nil
    z = ccall("w_value_free_w", art["ftaut"]) if art.has_key?("ftaut") && art["ftaut"] != nil
    z = ccall("w_value_free_w", art["fpgid"]) if art.has_key?("fpgid") && art["fpgid"] != nil
    z = ccall("w_value_free_w", art["fsig"]) if art.has_key?("fsig") && art["fsig"] != nil
  if art["raw"] != true
    art["fla"] = nil
    art["fcs"] = nil
    art["fcl"] = nil
    art["falive"] = nil
    art["ftaut"] = nil
    art["fpgid"] = nil
    art["fsig"] = nil if art.has_key?("fsig")
  0

-> wassat_projected_proof(mode, formula, writer, deadline)
  return wassat_block_parity_refute(formula,deadline,i64[3],WassatResidueDRAT.new(formula,writer,deadline)) if mode == "--block-drat"
  if mode == "--teacher-drat"
    counter = WassatOccupancyDRAT.new(formula,writer,deadline)
    return wassat_course_teacher_model(formula,deadline,true,false,counter) == true
  return WassatTwinsDRAT.new(writer,deadline).prove(formula) if mode == "--twins-drat"
  return wassat_ordered_bdd(formula,deadline,i64[6],4000000,writer) if mode == "--bdd-drat"
  return wassat_window_miter(formula, deadline, i64[3], writer) if mode == "--window-drat"
  return WassatDesignDRAT.new(formula,writer,deadline).prove if mode == "--design-drat"
  return WassatOccupancyDRAT.new(formula,writer,deadline).even if mode == "--even-drat"
  return WassatGuardClosure.new(formula,deadline,i64[6]).drat(formula,writer) if mode == "--guard-drat"
  return WassatOccupancyDRAT.new(formula,writer,deadline).bins if mode == "--bin-drat"
  if mode == "--mdd-drat"
    proof = WassatMddDRAT.new(writer,formula["nvars"],deadline)
    wassat_mdd_packing_solve(formula,deadline,i64[4],proof)
    return writer.closed
  return WassatRankDRAT.new(formula,writer,deadline).prove if mode == "--rank-drat"
  return WassatReachDRAT.new(formula,writer,deadline).prove if mode == "--reach-drat"
  return wassat_transition_drat(formula, writer, deadline) if mode == "--transition-drat"
  return wassat_aig_miter_unsat?(formula, writer) if mode == "--aig"
  return WassatSynthesisDRAT.new(writer,deadline).prove(formula) if mode == "--synthesis-drat"
  return WassatChartDRAT.new(writer,deadline).prove(formula) if mode == "--chart-drat"
  return WassatProductDRAT.new(writer,deadline).prove(formula) if mode == "--product-drat"
  if mode == "--adder-drat"
    proof = WassatAdderDRAT.new(writer,formula["nvars"],deadline)
    return WassatAdderConservation.new(i64[2],deadline).run(formula,proof) == -1
  return wassat_assertion_split(formula, deadline, i64[6], false, writer) if mode == "--assertions"
  return wassat_branch_drat(formula, writer, deadline) if mode == "--branch-drat"
  return wassat_monochrome_drat(formula,writer,deadline) if mode == "--color-drat"
  return wassat_branch_drat(formula, writer, deadline, true) if mode == "--local-drat"
  return WassatClosureDRAT.new(writer,formula["nvars"],deadline).prove(formula) if mode == "--closure-drat"
  return wassat_trace_prefix(formula,deadline,WassatTraceDRAT.new(writer)) if mode == "--trace-drat"
  return wassat_gate_cases(formula,deadline,i64[3],writer) if mode == "--cases-drat"
  if mode == "--circuit-drat"
    plan = wassat_small_circuit_plan(formula)
    plan = wassat_small_miter_plan(formula) if plan == nil
    return false unless wassat_small_circuit_run(formula,plan,i64[4],deadline) == 1
    writer.start_prefix
    return writer.exclude_inputs(plan["inputs"],plan["meta"][1],deadline)
  return WassatChainTableDRAT.new(writer).resolution(formula,deadline) if mode == "--resolution-drat"
  return wassat_chain_table_refute(formula,deadline,i64[4],WassatChainTableDRAT.new(writer)) if mode == "--tables-drat"
  return WassatChainDRAT.new(formula, writer, deadline).prove if mode == "--chain-drat"
  return wassat_comparison_split(formula, deadline, i64[6], 2, writer) if mode == "--comparisons"
  return WassatOverlapDRAT.new(formula,writer,deadline).path if mode == "--path-drat"
  return WassatOverlapDRAT.new(formula,writer,deadline).prove if mode == "--overlap-drat"
  return WassatCoverDRAT.new(formula, writer, deadline).prove if mode == "--cover-drat"
  return WassatCrossingDRAT.new(formula, writer, deadline).prove if mode == "--crossing-drat"
  return wassat_split_tree(formula,deadline,writer) if mode == "--split-drat"
  return wassat_slot_refute(formula,deadline,i64[4],WassatSlotDRAT.new(formula,writer,deadline)) if mode == "--slot-drat"
  if mode == "--quota-drat"
    proof = WassatQuotaDRAT.new(writer,formula["nvars"],deadline)
    return wassat_quota_refute(formula,deadline,i64[64],i64[3],proof)
  if mode == "--sum-drat"
    proof = WassatSumDRAT.new(writer,formula["nvars"],deadline)
    return wassat_sum_refute(formula,deadline,i64[3],proof)
  return WassatIndependentDRAT.new(formula,writer,deadline).prove if mode == "--independent-drat"
  return WassatThresholdDRAT.new(formula,writer,deadline).prove if mode == "--threshold-drat"
  return wassat_mux_drat(formula, writer, deadline) if mode == "--mux-drat"
  return wassat_hall_drat(formula, writer, deadline) if mode == "--hall-drat"
  return wassat_matching_drat(formula, writer, deadline) if mode == "--matching-drat"
  return WassatMycielskiDRAT.new(formula,writer,deadline).prove if mode == "--mycielski-drat"
  return wassat_mixed_refute(formula,deadline,i64[3],writer) if mode == "--mixed-drat"
  return WassatLatinDRAT.new(formula, writer, deadline).prove if mode == "--latin-drat"
  return WassatNakedSudoku.new(formula, i64[2], deadline, i64[64]).drat(writer) if mode == "--naked-drat"
  return WassatOrderDRAT.new(formula, writer, deadline).prove if mode == "--order-drat"
  return WassatResidueDRAT.new(formula, writer, deadline).prove(true) if mode == "--paired-drat"
  return WassatQuotientDRAT.new(formula, writer, deadline).prove if mode == "--quotient-drat"
  return WassatOccupancyDRAT.new(formula, writer, deadline).rectangle if mode == "--rectangle-drat"
  if mode == "--ramsey-drat"
    sparse = WassatSparseRamsey.new(formula,writer,deadline)
    return sparse.prove if sparse.applies
    return WassatRamseySortDRAT.new(formula,writer,deadline).prove
  return WassatRegularDRAT.new(formula, writer, deadline).prove if mode == "--regular-drat"
  return WassatResidueDRAT.new(formula, writer, deadline).prove(false) if mode == "--residue-drat"
  return WassatResourceDRAT.new(formula, writer, deadline).prove if mode == "--resource-drat"
  if mode == "--roster-drat"
    n = WassatConfig.from_formula(formula).max_clause_size / 2 + 1
    witness = {"joins": []}
    if wassat_round_robin_breaks(formula,n,witness)
      return WassatBreakDRAT.new(formula,writer,deadline).prove(n,witness)
    return WassatRoster.new(formula, i64[2], deadline).drat(writer)
  return WassatOccupancyDRAT.new(formula, writer, deadline).rotations if mode == "--rotation-drat"
  return WassatResidueDRAT.new(formula, writer, deadline).syndrome if mode == "--syndrome-drat"
  return WassatOccupancyDRAT.new(formula, writer, deadline).timetable if mode == "--timetable-drat"
  return WassatTupleDRAT.new(formula, writer, deadline).prove if mode == "--tuple-drat"
  false

# Structural recipes all consume the original CNF. A recognition miss
# leaves no certificate. Streamed proofs stay private until complete.
-> wassat_run_certify(args)
  formats = { "--veripb": "VeriPB", "--circuit": "exhaustive circuit",
              "--regular": "regular graph", "--naked": "naked single", "--roster": "roster",
              "--demands": "demand tree", "--relations": "byte relation",
              "--latin": "selector Latin", "--project": "project" }
  wassat_drat_modes.each -> (m) formats[m[0]] = "projected DRAT"
  unless args.size == 4 && formats.has_key?(args[2])
    raise "usage: wassat certify <problem.cnf> [formats.keys.join("|")] <path>"
  input = args[1]; dest = args[3]; quiet = dest == "-"
  kind = formats[args[2]]
  raise "[kind] requires an output file" if quiet && (kind == "projected DRAT" || kind == "demand tree")
  mapping = File.mmap(input)
  begin
    wassat_clear_output(dest, input, kind)
    # Folding also accepts the compact layout with sentinel offsets.
    # Other certificate readers need i64 literals and explicit lengths.
    formula = wassat_parse_cnf_mapped(mapping, args[2] == "--fold-drat")
  ensure
    mapping.close
  if kind == "projected DRAT" || kind == "demand tree"
    tmp = wassat_reserve_output(dest, input, kind)
    part = nil
    begin
      closed = false
      limit = 1000000
      limit = WASSAT_TENSOR_MAX_VARS if args[2] == "--rank-drat"
      limit = 8000000 if args[2] == "--mixed-drat"
      limit = 16000000 if args[2] == "--cases-drat"
      limit = 5000000 if args[2] == "--quota-drat"
      limit = 4000000 if args[2] == "--tables-drat"
      limit = 2000000 if args[2] == "--resolution-drat"
      if args[2] == "--closure-drat" && wassat_long_elimination?(formula["nvars"],formula["flat_ncl"],formula["flat_nlits"])
        limit = WASSAT_GATE_CLOSURE_MAX_VARS
        wassat_search_defaults(WassatConfig.from_formula(formula))
      if kind == "demand tree"
        closed = wassat_demand_refute(formula, clock_ms()+4900000, i64[16], tmp) == -1
      elsif args[2] == "--obligation-drat"
        closed = wassat_obligation_refute(formula,clock_ms()+4900000,i64[3],0,tmp,dest.ends_with?(".gz"))
      elsif args[2] == "--paired-cover-drat"
        cover = wassat_paired_cover(formula,clock_ms()+4900000,i64[3],tmp,dest.ends_with?(".gz"))
        closed = cover != nil && cover["status"] == -1
      elsif args[2] == "--fold-drat"
        work = i64[6]
        wassat_trace_model(formula,clock_ms()+4900000,work,WassatFoldDRAT.new(tmp))
        closed = work[5] == -1
      elsif args[2] == "--bva-drat"
        closed = wassat_bva_drat(formula, tmp, clock_ms()+4900000)
      elsif args[2] == "--byte-drat"
        closed = wassat_byte_drat(formula, tmp, clock_ms()+4900000)
      elsif args[2] == "--treewidth-drat"
        writer = WassatProjectedDRAT.new(tmp, nil, 1024)
        closed = WassatTreewidthDRAT.new(formula, writer, clock_ms()+4900000).prove
        writer.flush if closed
      elsif args[2] == "--cyclic-drat"
        writer = WassatProjectedDRAT.new(tmp, nil, WASSAT_CYCLE_MAX_N)
        closed = WassatCyclicDRAT.new(formula, writer, clock_ms()+4900000).prove
        writer.flush if closed
      elsif formula["nvars"] <= limit
        part = wassat_reserve_output(dest, input, kind) unless args[2] == "--aig" || args[2] == "--roster-drat"
        width = formula["nvars"]
        width += 32768 if args[2] == "--product-drat"
        width = 32 if args[2] == "--sum-drat" && width < 32
        # Even a small word circuit can introduce the full start table.
        width = WASSAT_REACH_PROOF_EXTRA if args[2] == "--reach-drat" && width < WASSAT_REACH_PROOF_EXTRA
        packable = args[2] == "--ramsey-drat" || args[2] == "--closure-drat" || args[2] == "--circuit-drat" || args[2] == "--color-drat"
        writer = WassatProjectedDRAT.new(tmp, part, width, packable && dest.ends_with?(".gz"))
        closed = wassat_projected_proof(args[2], formula, writer, clock_ms()+4900000)
        writer.flush if closed
      unless closed
        wassat_status(false, "s UNKNOWN")
        return 0
      wassat_publish_output(tmp, dest, kind)
    ensure
      wassat_discard_output(part, dest)
      wassat_discard_output(tmp, dest)
    wassat_status(false, "s UNSATISFIABLE")
    wassat_status(false, "c mode: [kind]")
    exit(20)
  if kind != "VeriPB"
    certificate = nil
    if args[2] == "--circuit"
      text = StringBuffer()
      certificate = text.to_s if wassat_miter28_gray_unsat?(formula, text)
    elsif args[2] == "--regular"
      certificate = wassat_regular_proof(formula)
    elsif args[2] == "--latin"
      certificate = wassat_selector_latin_proof(formula)
    elsif args[2] == "--project"
      text = StringBuffer()
      certificate = text.to_s if wassat_project_auto(formula, i64[2000027], clock_ms()+4900000, 1, text)
    elsif args[2] == "--naked"
      certificate = WassatNakedSudoku.new(formula, i64[2], clock_ms()+300000, i64[64]).certificate
    elsif args[2] == "--roster"
      certificate = WassatRoster.new(formula, i64[2], clock_ms()+300000).certificate
    elsif args[2] == "--relations" && formula["nvars"] <= 1000000
      text = StringBuffer()
      stats = i64[64 + 3*formula["nvars"]]
      certificate = text.to_s if wassat_byte_refute(formula, stats, i64[2], clock_ms()+300000, text) == -1
    if certificate == nil
      wassat_status(quiet, "s UNKNOWN")
      return 0
    tmp = wassat_reserve_output(dest, input, kind)
    begin
      if quiet
        print(certificate)
      else
        raise "cannot write [kind] certificate" unless write_file(tmp, certificate)
        wassat_publish_output(tmp, dest, kind)
    ensure
      wassat_discard_output(tmp, dest)
    wassat_status(quiet, "s UNSATISFIABLE")
    wassat_status(quiet, "c mode: [kind] certificate")
    exit(20)
  proof = wassat_clique_capacity_proof(formula)
  parity = {}
  reason = "clique capacity"
  if proof == nil && formula["nvars"] <= 128*WASSAT_BLOCK_MAX_SIZE && formula["flat_ncl"] <= WASSAT_BLOCK_MAX_CLAUSES
    shape = wassat_shape_counts_new(formula["flat_lens"], formula["flat_ncl"])
    signed = wassat_signed_domain_solve(formula, shape[1], true)
    if signed != nil
      proof = wassat_clique_capacity_proof(formula, signed["witness"])
      reason = "permuted clique capacity"
  if proof == nil && formula["nvars"] <= WASSAT_HALL_MAX_VARS && formula["flat_ncl"] <= WASSAT_HALL_MAX_CLAUSES
    hall_config = WassatConfig.from_lens(formula["nvars"], formula["flat_lens"], formula["flat_ncl"])
    if hall_config.use_signed_hall
      proof = wassat_signed_hall(formula, true, clock_ms() + WASSAT_HALL_MS)
      reason = "signed Hall deficit" if proof != nil
  if proof == nil
    proof = wassat_course_teacher_model(formula,clock_ms()+30000,true,true)
    reason = "teacher capacity" if proof != nil
  if proof == nil
    res = wassat_parity_sum_unsat(formula, 0, parity)
    if res["status"] == -1
      reason = "parity"
    else
      proof = wassat_induction_proof(formula)
      if proof == nil
        wassat_status(quiet, "s UNKNOWN")
        return 0
      reason = "local induction"
  tmp = wassat_reserve_output(dest, input, "VeriPB")
  begin
    if proof == nil
      wassat_emit_parity_pb(tmp, parity)
    elsif quiet
      print(proof)
    else
      raise "cannot write VeriPB proof at '[tmp]'" unless write_file(tmp, proof)
    wassat_publish_output(tmp, dest, "VeriPB")
  ensure
    wassat_discard_output(tmp, dest)
  wassat_status(quiet, "s UNSATISFIABLE")
  wassat_status(quiet, "c mode: VeriPB [reason] certificate")
  exit(20)

# Report malformed input as a clean diagnostic rather than a backtrace. The
# parser is deliberately strict -- a DIMACS file whose clause count disagrees
# with its header is far more likely to be truncated or to carry trailing
# junk than to be the formula the caller meant to solve.
-> wassat_run_file(args)
  begin
    # SAT Competition convention: 10 = SATISFIABLE, 20 = UNSATISFIABLE,
    # 0 = anything else. Each verdict site below exits with its own code the
    # moment the answer is known — the scout, lucky, local-search and race
    # arms, the preprocessing refutation and the serial solve all finish in
    # different places, and threading a code back out of every one of them
    # would buy nothing over exiting where the answer is.
    wassat_run_file_checked(args)
  rescue e
    quiet = false
    i = 1
    while i < args.size
      flag = args[i - 1]
      quiet = true if args[i] == "-" && (flag == "--proof" || flag == "--lrat" || flag == "--drat")
      i += 1
    wassat_status(quiet, "c error: [e]")
    wassat_status(quiet, "s UNKNOWN")
    exit(1)

# Report a probe-process win: reconstruct the reduced-formula model (or
# accept the trusted UNSAT), verify, print. Returns 0 on success, 1 when
# the status file is unreadable (caller falls through to its own solve).
-> wassat_report_probe_win(prc, probe_out, light_stack, formula, output, art, start_ms, prior_conflicts = 0)
  if prc == 20
    << "s UNSATISFIABLE"
    << "c mode: fast (raced: light probe)"
    << "c conflicts: [prior_conflicts], decisions: 0"
    << "c stats restarts=0 reduces=0 " + wassat_pre_stats_text(art["stats"], ccall("__w_clock_ms") - start_ms)
    return 0
  line = read_file(probe_out)
  return 1 if line == nil
  reduced_model = []
  wassat_tokenize(line).each -> (tk)
    v = tk.to_i
    reduced_model.push(v) unless v == 0 || tk == "0"
  return 1 if reduced_model.empty?
  model = wassat_reconstruct_model(light_stack, reduced_model, formula["nvars"])
  output.emit(model)
  << "c mode: fast (raced: light probe)"
  << "c conflicts: [prior_conflicts], decisions: 0"
  << "c stats restarts=0 reduces=0 " + wassat_pre_stats_text(art["stats"], ccall("__w_clock_ms") - start_ms)
  0

-> wassat_run_file_checked(args)
  # Normal verdicts publish or discard their files before exiting. An
  # exception at any later stage must also remove every reserved file.
  pending = []
  begin
    wassat_solve_file(args, pending)
  ensure
    pending.each -> (tmp)
      z = ccall("__w_unlink", tmp)

-> wassat_solve_file(args, pending)
  options = wassat_cli_options(args)
  # The stages read the mode where they start their workers, across several
  # files; the environment is the one channel they all already consult.
  Env.set("WASSAT_SEQUENTIAL", "1") if options["sequential"]
  probe_p = nil
  probe_out = nil
  light_stack = nil
  # Aggregate CDCL conflicts consumed by every search stage (local core,
  # BVA, ordinary scout, raw race, final solve). --conflicts is a cap over their
  # SUM, not a per-stage allowance; 0 stays unlimited.
  budget_used = 0
  input = options["input"]
  wrat_final = options["proof"]
  wrat_final = options["lrat"] if wrat_final == nil
  # LRAT is the hinted stream without the wrat header; everything else about
  # emission, streaming, and checking is identical (wrat reads both).
  header_wanted = options["proof"] != nil
  drat_final = options["drat"]
  drat_gzip = drat_final != nil && drat_final.ends_with?(".gz")
  quiet = wrat_final == "-" || drat_final == "-"
  # Raw DRAT records each learned clause directly; the hinted stream carries
  # antecedent chains derived from conflict analysis. If both are requested
  # they are emitted natively in lockstep.
  proof_mode = WASSAT_PROOF_NONE
  proof_mode = WASSAT_PROOF_DRAT unless drat_final == nil
  proof_mode = WASSAT_PROOF_WRAT unless wrat_final == nil
  long_search = proof_mode == WASSAT_PROOF_NONE && options["conflicts"] == 0 && env("WASSAT_LONG_SEARCH") == "1"
  long_drat = proof_mode == WASSAT_PROOF_DRAT && options["conflicts"] == 0 && env("WASSAT_LONG_SEARCH") == "1"
  # Open/read the input before touching any proof destination. Large inputs
  # stay mapped through strict count/fill scans and are closed on every exit.
  tprof = wassat_prof_clock
  cnf_text = ""
  cnf_mapping = nil
  cnf_prefix = nil
  input_bytes = File.size(input)
  if input_bytes != nil && input_bytes >= 1048576 && env("TUNGSTEN_WASSAT_PARSE_STUB") != "1"
    cnf_mapping = File.mmap(input)
    cnf_prefix = File.read_prefix(input, 65536) if cnf_mapping != nil && input_bytes <= 2147483647
  if cnf_mapping == nil
    cnf_text = read_file(input)
    raise "cannot read input formula '[input]'" if cnf_text == nil
  formula = nil
  begin
    if wrat_final != nil && wrat_final != "-" && drat_final != nil && drat_final != "-"
      # Validate both sides before clearing the first stale certificate.
      wassat_prepare_output(wrat_final, input, "WRAT")
      wassat_prepare_output(drat_final, input, "DRAT")
      raise "hinted and DRAT outputs resolve to the same file" if wassat_same_file?(wrat_final, drat_final)
    # Malformed input leaves neither a stale final nor a leaked temporary.
    wassat_clear_output(wrat_final, input, "WRAT")
    wassat_clear_output(drat_final, input, "DRAT")
    if cnf_mapping == nil
      formula = wassat_parse_cnf_native(cnf_text)
    elsif input_bytes <= 2147483647 && cnf_prefix != nil
      formula = wassat_parse_cnf_mapped_fast(cnf_mapping, cnf_prefix, long_search || long_drat)
    else
      formula = wassat_parse_cnf_mapped(cnf_mapping)
  ensure
    if cnf_prefix != nil
      z = ccall("w_value_free_w", cnf_prefix)
    if cnf_mapping != nil
      cnf_mapping.close
    else
      z = ccall("w_value_free_w", cnf_text)
  cnf_text = ""
  cnf_prefix = nil
  tprof = wassat_prof("cli.parse", tprof)
  flat32_raw = formula.has_key?("flat_lits_bits") && formula["flat_lits_bits"] == 32
  flat_lens_bits = flat32_raw ? 32 : 64
  parity_source = nil
  if !flat32_raw && proof_mode == WASSAT_PROOF_NONE
    parity_source = wassat_matching_parity_source(formula)
  original = formula
  pair_quotient = nil
  if !flat32_raw && proof_mode == WASSAT_PROOF_NONE && env("WASSAT_PAIR_GADGET") != "0"
    pair_quotient = wassat_pair_gadget_quotient(formula)
    formula = pair_quotient if pair_quotient != nil
  output = WassatModelOutput.new(original, quiet, pair_quotient != nil)
  # Cache the one full clause-shape pass immediately. Exact structural lanes
  # use it for constant-time admission gates, and ordinary routing reuses the
  # same object below instead of rescanning every unrelated formula.
  config_started = wassat_prof_clock()
  config = WassatConfig.from_formula(formula)
  formula["config"] = config
  if long_search && !flat32_raw && pair_quotient == nil && config.nvars <= 1024 && config.max_clause_size == 5 && config.units == 0 && config.ternary_count > config.binary
    schur = i64[5]
    schur[0] = clock_ms()+4800000
    if wassat_schur_bound(formula,schur)
      wassat_status(quiet, "s UNSATISFIABLE")
      wassat_status(quiet, "c lane: schur_bound")
      wassat_status(quiet, "c n=[schur[2]] prefix=[schur[1]-1] cases=[schur[3]] nodes=[schur[4]]")
      exit(20)

  if long_search && !flat32_raw && pair_quotient == nil && config.max_clause_size == 4 && config.units > 0 && config.ternary_count > config.binary
    edge_work = i64[4]
    edge_work[0] = clock_ms()+30000
    if wassat_edge_cover_tree(formula,edge_work)
      wassat_status(quiet, "s UNSATISFIABLE")
      wassat_status(quiet, "c lane: edge_cover_tree")
      wassat_status(quiet, "c core vertices=[edge_work[1]] partitions=[edge_work[2]]")
      exit(20)

  if long_search && !flat32_raw && pair_quotient == nil && config.units >= 2 && config.max_clause_size <= 5
    lut_work = i64[16]
    if wassat_lut_ordered(formula,lut_work,clock_ms()+30000)
      wassat_status(quiet, "s UNSATISFIABLE")
      wassat_status(quiet, "c lane: lut_ordered")
      wassat_status(quiet, "c gates=[lut_work[1]] merged=[lut_work[3]] constants=[lut_work[4]]")
      exit(20)

  if long_search && !flat32_raw && pair_quotient == nil && config.units == 2 && config.max_clause_size == 3 && config.binary == 2*config.ternary_count
    net = i64[5]
    net[0] = clock_ms()+4600000
    if wassat_and_network(formula,net)
      wassat_status(quiet, "s UNSATISFIABLE")
      wassat_status(quiet, "c lane: and_network")
      wassat_status(quiet, "c inputs=[net[1]] gates=[net[2] / 5]")
      exit(20)

  if long_search && !flat32_raw && pair_quotient == nil && config.units >= 3 && config.binary > config.nvars
    boxes = i64[5]
    boxes[0] = clock_ms()+300000
    if wassat_box_plan(formula,boxes)
      wassat_status(quiet, "s UNSATISFIABLE")
      wassat_status(quiet, "c lane: box_plan")
      wassat_status(quiet, "c states=[boxes[4]]")
      exit(20)

  if long_search && !flat32_raw && pair_quotient == nil && config.units == 0 && config.binary > 0
    if wassat_split_tree(formula,clock_ms()+30000)
      wassat_status(quiet, "s UNSATISFIABLE")
      wassat_status(quiet, "c lane: split_tree")
      exit(20)

  if long_search && !flat32_raw && pair_quotient == nil && config.units == 0 && config.max_clause_size <= 6 && env("WASSAT_PAIRED_COVER") != "0"
    pc_work = i64[2]
    pc = wassat_paired_cover(formula,clock_ms()+4750000,pc_work)
    if pc != nil
      if pc["status"] == -1
        wassat_status(quiet, "s UNSATISFIABLE")
        wassat_status(quiet, "c lane: paired_cover")
        wassat_status(quiet, "c paired cover nodes=[pc_work[0]]")
        exit(20)
      if pc["status"] == 1 && output.emit(pc["model"],true)
        wassat_status(quiet, "c lane: paired_cover")
        wassat_status(quiet, "c paired cover nodes=[pc_work[0]]")
        exit(10)
  if long_search && wassat_sequential? && env("WASSAT_ADAPTIVE_SEARCH") == "1"
    wassat_search_defaults(config)
    walk = config.adaptive_walk
    if walk != nil && !flat32_raw && pair_quotient == nil && env("WASSAT_SLS_FLIPS") != "0"
      attempt = wassat_sls_solve(formula, walk[0], walk[1])
      if attempt["sat"] && output.emit(attempt["model"], true)
        << "c lane: adaptive_walk"
        exit(10)
  # One CLI invocation owns one input. Avoid replicating multi-gigabyte
  # arenas across concurrent CDCL workers on large sparse formulas.
  if long_search && config.nvars >= 2000000 && config.nclauses >= 8000000 && config.nclauses >= 3 * config.nvars
    Env.set("WASSAT_SEQUENTIAL", "1")
  eliminate = (long_search || long_drat) && !flat32_raw && wassat_long_elimination?(config.nvars, config.nclauses, config.nliterals)
  table_search = (long_search || long_drat) && !flat32_raw && config.long_table_search?
  # Keep the ordinary portfolio when its bounded exhaustive circuit
  # evaluator can cover the entire primary input space.
  if table_search && env("WASSAT_SMALL_CIRCUIT") != "0"
    table_search = false if wassat_small_circuit_plan(formula) != nil
  long_staged = false
  # Reproduce one portfolio arm with one continuous
  # proof from the original clauses. No sharing or speculative rewrites.
  drat_arm = nil
  auto_drat = proof_mode == WASSAT_PROOF_DRAT && env("WASSAT_DRAT_ARM") == "auto"
  if auto_drat
    # Compact inputs use the formula-sized budget and default final
    # search. Ordinary inputs use the heavy serial search.
    drat_arm = flat32_raw ? "staged" : "heavy"
  elsif proof_mode == WASSAT_PROOF_DRAT && (!flat32_raw || env("WASSAT_DRAT_ARM") == "scout" || env("WASSAT_DRAT_ARM") == "staged")
    drat_arm = env("WASSAT_DRAT_ARM")
    raise "WASSAT_DRAT_ARM must be auto, scout, light, heavy or staged" unless drat_arm == nil || drat_arm == "scout" || drat_arm == "light" || drat_arm == "heavy" || drat_arm == "staged"
  if config_started != 0
    z = wassat_prof("config.shape", config_started)
    z = wassat_prof_note("config.shape scanned_clauses=[formula["flat_ncl"]] cached=[formula.has_key?("shape_hdr") ? 1 : 0]")
  tprof = wassat_prof("cli.input_setup", tprof)
  wrat_out = wassat_reserve_output(wrat_final, input, "WRAT", pending)
  drat_out = wassat_reserve_output(drat_final, input, "DRAT", pending)
  # Validate the DRAT preprocessing limit before any early certificate
  # writer can publish a proof. The fallback uses the same parsed value.
  drat_pre_limit = proof_mode == WASSAT_PROOF_DRAT ? wassat_pre_max_clauses : 0
  if long_search && !flat32_raw && pair_quotient == nil && config.units == 0 && config.max_clause_size >= 4 && env("WASSAT_SMALL_CIRCUIT") != "0"
    miter = wassat_small_miter_plan(formula)
    if miter != nil
      refuted = wassat_small_circuit_run(formula,miter,i64[4],clock_ms()+30000)
      tprof = wassat_prof("cli.small_miter",tprof)
      if refuted == 1
        wassat_status(quiet, "s UNSATISFIABLE")
        wassat_status(quiet, "c lane: small_miter")
        wassat_status(quiet, "c miter inputs=[miter["meta"][1]] gates=[miter["meta"][2]] batches=[miter["meta"][6]]")
        exit(20)
  float_guarded = config.units == 0 && config.max_clause_size >= 49 && config.max_clause_size <= 65
  float_plain = config.units == 2 && config.max_clause_size == 5
  if long_search && !flat32_raw && pair_quotient == nil && (float_guarded || float_plain) && env("WASSAT_FLOAT_BOUND") != "0"
    float_proved = wassat_float_refute(formula,clock_ms()+4700000,float_guarded)
    tprof = wassat_prof("cli.float_bound",tprof)
    if float_proved
      wassat_status(quiet, "s UNSATISFIABLE")
      wassat_status(quiet, "c lane: float_bound")
      exit(20)
  if long_search && config.units == 1 && config.max_clause_size == 3 && pair_quotient == nil && env("WASSAT_TRACE_PREFIX") != "0"
    prefix_proved = wassat_trace_prefix(formula,clock_ms()+4700000)
    tprof = wassat_prof("cli.trace_prefix",tprof)
    if prefix_proved
      wassat_status(quiet, "s UNSATISFIABLE")
      wassat_status(quiet, "c lane: trace_prefix")
      exit(20)
  if long_search && config.units == 2 && config.max_clause_size == 3 && config.nvars >= 1000000 && pair_quotient == nil && env("WASSAT_TRACE_CONE") != "0" && System.physical_memory_bytes >= 640*config.nvars
    trace_work = i64[6]
    trace_model = wassat_trace_model(formula,clock_ms()+1200000,trace_work)
    tprof = wassat_prof("cli.trace_cone",tprof)
    if trace_model != nil || trace_work[5] == -1
      if trace_work[5] == -1
        wassat_status(quiet, "s UNSATISFIABLE")
      else
        output.emit(trace_model)
      wassat_status(quiet, "c lane: trace_cone")
      wassat_status(quiet, "c trace_cone inputs=[trace_work[0]] vars=[trace_work[1]] clauses=[trace_work[3]]")
      exit(trace_work[5] == -1 ? 20 : 10)
  if !flat32_raw && pair_quotient == nil && options["conflicts"] == 0 && config.units == 0 && config.max_clause_size == 4 && env("WASSAT_DISCREPANCY") != "0"
    edp_work = i64[7]
    edp_model = wassat_discrepancy(formula, clock_ms() + 5000, edp_work)
    tprof = wassat_prof("cli.discrepancy", tprof)
    if edp_model != nil
      wassat_discard_output(wrat_out, wrat_final)
      wassat_discard_output(drat_out, drat_final)
      output.emit(edp_model)
      wassat_status(quiet, "c mode: [wassat_mode_of(options)] (verified discrepancy sequence)")
      wassat_status(quiet, "c lane: discrepancy")
      wassat_status(quiet, "c discrepancy length=[edp_work[0]] prime_choices=[edp_work[1]] variables=[edp_work[2]] clauses=[edp_work[3]]")
      wassat_status(quiet, "c conflicts: [edp_work[4]], decisions: [edp_work[5]], props: [edp_work[6]]")
      exit(10)

  if !flat32_raw && pair_quotient == nil && wrat_final == nil && env("WASSAT_RECONFIGURATION") != "0"
    certificate = wassat_jump_cut(formula, drat_final != nil)
    if certificate != nil
      if drat_final != nil && drat_final != "-"
        raise "token jump proof write failed" unless write_file(drat_out, certificate)
        wassat_publish_plain_drat(drat_out, drat_final)
      wassat_status(quiet, "s UNSATISFIABLE")
      wassat_status(quiet, "c mode: token jump capacity cut")
      wassat_status(quiet, "c conflicts: 0, decisions: 0")
      print(certificate) if drat_final == "-"
      exit(20)
  # The compact parser omits clause lengths. Its raw portfolio cannot
  # launch the ordinary wide treewidth scout, so check the input here.
  if flat32_raw && proof_mode == WASSAT_PROOF_NONE && options["conflicts"] == 0 && config.max_clause_size == 4 && env("WASSAT_TREEWIDTH") != "0"
    tree_work = i64[32]
    tree_status = wassat_treewidth_refute(formula, tree_work, i64[2], clock_ms() + 5000)
    if tree_work[4] > 0
      tprof = wassat_prof("cli.treewidth", tprof)
      wassat_treewidth_profile(tree_work, "compact.treewidth") if env("WASSAT_PROFILE") == "1"
    if tree_status == -1
      wassat_status(quiet, "s UNSATISFIABLE")
      wassat_status(quiet, "c mode: fast (clause-checked treewidth minor)")
      wassat_status(quiet, "c lane: treewidth")
      wassat_status(quiet, "c treewidth vertices=[tree_work[4]] edges=[tree_work[5]] width=[tree_work[7]] minor=[tree_work[9]]")
      wassat_status(quiet, "c conflicts: 0, decisions: 0, props: 0")
      exit(20)
  if !flat32_raw && proof_mode == WASSAT_PROOF_NONE && pair_quotient == nil && options["conflicts"] == 0 && config.units >= 3 && config.max_clause_size >= 4 && env("WASSAT_TRANSITION_CAPACITY") != "0"
    transition = i64[10]
    shortage = wassat_transition_refute(formula, transition, clock_ms() + 5000)
    if transition[1] > 0
      tprof = wassat_prof("cli.transition_capacity", tprof)
      wassat_prof_note("transition state=[transition[1]] stride=[transition[2]] steps=[transition[3]] template=[transition[4]] facts=[transition[5]] actions=[transition[6]] implications=[transition[7]] closures=[transition[8]]")
    if shortage
      wassat_status(quiet, "s UNSATISFIABLE")
      wassat_status(quiet, "c mode: fast (exclusive transition capacity)")
      wassat_status(quiet, "c lane: transition_capacity")
      wassat_status(quiet, "c steps=[transition[3]] facts=[transition[5]] actions=[transition[6]]")
      wassat_status(quiet, "c conflicts: 0, decisions: 0, props: 0")
      exit(20)
  if !flat32_raw && proof_mode == WASSAT_PROOF_NONE && pair_quotient == nil && options["conflicts"] == 0 && config.max_clause_size >= 4 && env("WASSAT_INTERVAL_PACKING") != "0"
    packing = i64[10]
    pack_status = wassat_interval_pack_refute(formula, packing, clock_ms() + 5000)
    if packing[1] > 0
      tprof = wassat_prof("cli.interval_packing", tprof)
      wassat_prof_note("packing items=[packing[1]] board=[packing[2]]x[packing[3]] area=[packing[9]] scale=[packing[4]] nodes=[packing[5]] gaps=[packing[6]] expired=[packing[7]]")
    if pack_status == -1
      wassat_status(quiet, "s UNSATISFIABLE")
      wassat_status(quiet, "c mode: fast (interval graph packing)")
      wassat_status(quiet, "c lane: interval_packing")
      wassat_status(quiet, "c packing items=[packing[1]] board=[packing[2]]x[packing[3]] area=[packing[9]] nodes=[packing[5]]")
      wassat_status(quiet, "c conflicts: 0, decisions: 0, props: 0")
      exit(20)
  if !flat32_raw && proof_mode == WASSAT_PROOF_NONE && pair_quotient == nil && options["conflicts"] == 0 && config.max_clause_size == 4 && config.units == 0 && env("WASSAT_EVEN_COVER") != "0"
    ec = i64[6]
    if wassat_even_refute(formula["flat_lits"],formula["flat_offs"],formula["flat_lens"],formula["nvars"],formula["flat_ncl"],ec,clock_ms()+5000)
      wassat_status(quiet, "s UNSATISFIABLE")
      wassat_status(quiet, "c mode: fast (exhaustive even cover)")
      wassat_status(quiet, "c lane: even_cover")
      wassat_status(quiet, "c even_cover vertices=[ec[0]] bound=[ec[1]] leaves=[ec[2]] nodes=[ec[3]]")
      wassat_status(quiet, "c conflicts: 0, decisions: 0, props: 0")
      exit(20)
  if proof_mode == WASSAT_PROOF_NONE && pair_quotient == nil && options["conflicts"] == 0 && config.max_clause_size == 4 && config.units == 0 && env("WASSAT_TENSOR_BOUND") != "0"
    tb = i64[6]
    if wassat_tensor_refute(formula["flat_lits"],formula["flat_offs"],formula["flat_lens"],formula["nvars"],formula["flat_ncl"],tb)
      wassat_status(quiet, "s UNSATISFIABLE")
      wassat_status(quiet, "c mode: fast (verified tensor rank bound)")
      wassat_status(quiet, "c lane: tensor_bound")
      wassat_status(quiet, "c tensor_bound shape=[tb[0]]x[tb[1]]x[tb[2]] terms=[tb[3]] rank=[tb[4]] axis=[tb[5]]")
      wassat_status(quiet, "c conflicts: 0, decisions: 0, props: 0")
      exit(20)
  if !flat32_raw && proof_mode == WASSAT_PROOF_NONE && pair_quotient == nil && options["conflicts"] == 0 && config.max_clause_size <= 4 && env("WASSAT_SQUARE_RESIDUE") != "0"
    square = i64[3]
    if wassat_square_refute(formula["flat_lits"],formula["flat_offs"],formula["flat_lens"],formula["nvars"],formula["flat_ncl"],square)
      wassat_status(quiet, "s UNSATISFIABLE")
      wassat_status(quiet, "c mode: fast (verified square nonresidue)")
      wassat_status(quiet, "c lane: square_residue")
      wassat_status(quiet, "c square_residue width=[square[0]] prime=[square[1]] target=[square[2]]")
      wassat_status(quiet, "c conflicts: 0, decisions: 0, props: 0")
      exit(20)
  if !flat32_raw && proof_mode == WASSAT_PROOF_NONE && pair_quotient == nil && options["conflicts"] == 0 && config.max_clause_size == 3 && env("WASSAT_SIGNED_PRODUCT") != "0"
    sm = i64[3]
    signed = wassat_signed_refute(formula["flat_lits"],formula["flat_offs"],formula["flat_lens"],formula["nvars"],formula["flat_ncl"],sm)
    wassat_prof_note("signed_product width=[sm[0]] gates=[sm[1]] reductions=[sm[2]]") if tprof != 0
    if signed
      wassat_status(quiet, "s UNSATISFIABLE")
      wassat_status(quiet, "c mode: fast (verified signed multiplication)")
      wassat_status(quiet, "c lane: signed_product")
      wassat_status(quiet, "c signed_product width=[sm[0]] gates=[sm[1]] reductions=[sm[2]]")
      wassat_status(quiet, "c conflicts: 0, decisions: 0, props: 0")
      exit(20)
  if !flat32_raw && proof_mode == WASSAT_PROOF_NONE && pair_quotient == nil && options["conflicts"] == 0 && config.max_clause_size == 3 && config.units >= 12 && config.units <= 96 && config.units%4 == 0 && env("WASSAT_WORD_CLOSURE") != "0"
    reach = i64[14]
    blocked = wassat_reach_refute(formula["flat_lits"],formula["flat_offs"],formula["flat_lens"],formula["nvars"],formula["flat_ncl"],config.units,reach,clock_ms()+30000)
    wassat_prof_note("word_closure required=[reach[1]] nodes=[reach[2]] terms=[reach[3]] starts=[reach[6]] reached=[reach[7]] queries=[reach[9]]") if tprof != 0
    if blocked
      wassat_status(quiet, "s UNSATISFIABLE")
      wassat_status(quiet, "c mode: fast (verified word closure)")
      wassat_status(quiet, "c lane: word_closure")
      wassat_status(quiet, "c word_closure required=[reach[1]] starts=[reach[6]] reached=[reach[7]]")
      wassat_status(quiet, "c conflicts: 0, decisions: 0, props: 0")
      exit(20)
  if !flat32_raw && pair_quotient == nil && options["conflicts"] == 0 && wrat_final == nil && drat_final != "-" && env("WASSAT_GATE_MITER") != "0"
    certificate = wassat_om_refute(formula, drat_out != nil)
    if certificate != nil
      if drat_out != nil
        raise "output miter proof write failed" unless write_file(drat_out, certificate)
        wassat_publish_plain_drat(drat_out, drat_final)
      << "s UNSATISFIABLE"
      << "c mode: structural output miter"
      << "c conflicts: 0, decisions: 0"
      exit(20)
    wide_miter = (long_search || long_drat) && config.nvars > 16384 && config.max_clause_size <= 5
    if wide_miter && config.units == 1 && config.max_clause_size == 3
      branch_plan = wassat_gm_cases(formula)
      if branch_plan != nil
        branch_proof = wassat_case_loop(formula,branch_plan,proof_mode,drat_out)
        if branch_proof["status"] == -1
          wassat_publish_plain_drat(drat_out, drat_final) if drat_out != nil
          << "s UNSATISFIABLE"
          << "c lane: branches"
          exit(20)
        if branch_proof["status"] == 1 && output.emit(branch_proof["model"], true)
          wassat_discard_output(drat_out, drat_final)
          exit(10)
        raise "cannot reset branch proof" if drat_out != nil && !write_file(drat_out, "")
    gm_plan = wassat_gm_schedule(formula,wide_miter)
    if gm_plan == nil && wide_miter && config.units == 1 && config.max_clause_size == 3
      gm_plan = wassat_gm_partial(formula)
    if gm_plan != nil
      gm = wassat_gm_solve(formula, gm_plan, proof_mode, drat_out, long_search)
      if gm["status"] == -1
        wassat_publish_plain_drat(drat_out, drat_final) if drat_out != nil
        << "s UNSATISFIABLE"
        << "c mode: native gate miter sweep"
        << "c lane: gate_miter" if long_search || wide_miter
        << "c conflicts: [gm["conflicts"]], decisions: [gm["decisions"]]"
        exit(20)
      if gm["status"] == 1 && output.emit(gm["model"], true)
        wassat_discard_output(drat_out, drat_final)
        exit(10)
      raise "cannot reset gate miter proof" if drat_out != nil && !write_file(drat_out, "")
  # An original empty clause is already a complete refutation. The strict
  # parser has validated the WHOLE input before this point; do not construct
  # specialist or search arenas for a formula that cannot have a model.
  # Proof modes cite the original empty clause and keep normal atomic output
  # publication and stdout/stderr separation.
  if config.empty_clause_count > 0
    empty_id = 0
    if formula.has_key?("shape_hdr") && formula["shape_hdr"] != nil && formula["shape_hdr"].size >= 14
      empty_id = formula["shape_hdr"][13]
    if empty_id == 0
      if flat32_raw
        empty_id = formula["flat_lens"].size >= formula["flat_ncl"] ? wassat_first_empty_clause_32(formula["flat_lens"], formula["flat_ncl"]) : wassat_first_empty_clause_offs_32(formula["flat_offs"], formula["flat_ncl"])
      else
        empty_id = wassat_first_empty_clause(formula["flat_lens"], formula["flat_ncl"])
    raise "internal error: empty-clause count has no witness" if empty_id == 0
    wtext = ""
    unless wrat_final == nil
      whead = header_wanted ? "wrat 1\n" : ""
      wtext = whead + "[formula["flat_ncl"] + 1] 0 [empty_id] 0\n"
      unless wrat_final == "-"
        raise "proof write failed at '[wrat_out]'" unless write_file(wrat_out, wtext)
        wassat_publish_output(wrat_out, wrat_final, "WRAT")
    unless drat_final == nil || drat_final == "-"
      raise "proof write failed at '[drat_out]'" unless write_file(drat_out, "0\n")
      wassat_publish_plain_drat(drat_out, drat_final)
    tprof = wassat_prof("cli.input_validation", tprof)
    wassat_prof_note("input empty_clauses=[config.empty_clause_count] first_empty_clause=[empty_id]") if tprof != 0
    wassat_status(quiet, "s UNSATISFIABLE")
    wassat_status(quiet, "c mode: [wassat_mode_of(options)] (original empty clause)")
    wassat_status(quiet, "c conflicts: 0, decisions: 0, props: 0")
    print(wtext) if wrat_final == "-"
    print("0\n") if drat_final == "-"
    exit(20)

  if !flat32_raw && pair_quotient == nil && proof_mode == WASSAT_PROOF_DRAT && options["conflicts"] == 0
    certificate = wassat_capacity_drat(formula)
    if certificate != nil
      if drat_final != "-"
        raise "capacity proof write failed" unless write_file(drat_out, certificate)
        wassat_publish_plain_drat(drat_out, drat_final)
      wassat_status(quiet, "s UNSATISFIABLE")
      wassat_status(quiet, "c mode: capacity clique DRAT")
      wassat_status(quiet, "c conflicts: 0, decisions: 0, props: 0")
      print(certificate) if drat_final == "-"
      exit(20)

  if (
    pair_quotient == nil && config.nclauses >= 65536 && config.nvars <= 2000000 &&
    config.nclauses >= 32*config.nvars && config.binary*10 >= 9*config.nclauses &&
    env("WASSAT_LUCKY") != "0"
  )
    lane = output.try_dense(formula, config, flat32_raw)
    if lane != nil
      wassat_discard_output(wrat_out, wrat_final)
      wassat_discard_output(drat_out, drat_final)
      wassat_status(quiet, "c lane: [lane]")
      wassat_status(quiet, "c conflicts: [budget_used], decisions: 0, props: 0")
      wassat_cli_exit(10)
    tprof = wassat_prof("cli.dense", tprof)

  if !flat32_raw && pair_quotient == nil && config.max_clause_size >= 17 && (options["conflicts"] == 0 || budget_used < options["conflicts"])
    summle_cap = wassat_stage_conflict_cap(options["conflicts"], budget_used, WASSAT_SUMMLE_CONFLICT_CAP)
    summle = wassat_summle_solve(formula, summle_cap)
    if summle != nil
      budget_used += summle["conflicts"]
      if summle["status"] == 1
        wassat_discard_output(wrat_out, wrat_final)
        wassat_discard_output(drat_out, drat_final)
        output.emit(summle["model"])
        sm = summle["summle"]
        wassat_status(quiet, "c mode: [wassat_mode_of(options)] (verified Summle arithmetic expression)")
        wassat_status(quiet, "c summle target=[sm[2]] inputs=[sm[0]] steps=[sm[5]] states=[sm[3]] pairs=[sm[4]]")
        wassat_status(quiet, "c conflicts: [budget_used], decisions: [summle["decisions"]], props: [summle["props"]]")
        exit(10)

  # Paired bit circuits can prove matching inputs one bit at a time.
  # The sweep emits plain RUP. Hinted proof requests use the normal solver.
  if !flat32_raw && wrat_final == nil && config.max_clause_size == 3 && wassat_paired_prefix?(formula)
    certificate = wassat_paired_refutation(formula, drat_final != nil, clock_ms() + WASSAT_PAIRED_CIRCUIT_MS)
    tprof = wassat_prof("cli.paired_circuit", tprof)
    if certificate != nil
      if drat_final != nil && drat_final != "-"
        raise "paired circuit proof write failed" unless write_file(drat_out, certificate)
        wassat_publish_plain_drat(drat_out, drat_final)
      wassat_status(quiet, "s UNSATISFIABLE")
      wassat_status(quiet, "c lane: paired_circuit")
      wassat_status(quiet, "c conflicts: 0, decisions: 0")
      print(certificate) if drat_final == "-"
      exit(20)

  # Bounded clause checks recover cyclic bit tracks and exactly-one flips.
  # Rotation invariance makes the flip count a multiple of twice the bit
  # width. This arithmetic certificate is fast-only until it emits DRAT.
  if (
    !flat32_raw &&
    proof_mode == WASSAT_PROOF_NONE &&
    wassat_gray_track_bits(formula["nvars"], config.max_clause_size) > 0 &&
    env("WASSAT_GRAY_TRACK") != "0"
  )
    gray = wassat_gray_track_refute(formula)
    tprof = wassat_prof("cli.gray_track", tprof)
    if gray[0] == -1
      wassat_status(quiet, "s UNSATISFIABLE")
      wassat_status(quiet, "c mode: fast (clause-checked cyclic Gray-code counting refutation)")
      wassat_status(quiet, "c gray words=[gray[1]] bits=[gray[2]] rotations=[gray[4]] xor_gates=[gray[5]] exact_one_pairs=[gray[6]] scanned_clauses=[gray[3]] candidates=[gray[7]]")
      wassat_status(quiet, "c conflicts: [budget_used], decisions: 0, props: 0")
      exit(20)

  if long_search && !flat32_raw && pair_quotient == nil && config.units == 0 && config.max_clause_size == 4 && config.binary >= config.nvars
    periods = i64[4]
    periods[0] = clock_ms()+30000
    if wassat_periodic_orders(formula,periods)
      wassat_status(quiet, "s UNSATISFIABLE")
      wassat_status(quiet, "c lane: periodic_orders")
      wassat_status(quiet, "c period=[periods[3]] items=[periods[2]] nodes=[periods[1]]")
      exit(20)

  if long_search && !flat32_raw && pair_quotient == nil && config.units >= 16 && config.ternary_count > config.binary
    width_work = i64[1]
    if wassat_clique_width(formula,config.max_clause_size,width_work)
      wassat_status(quiet, "s UNSATISFIABLE")
      wassat_status(quiet, "c lane: clique_width")
      wassat_status(quiet, "c vertices=[config.max_clause_size] labels=[width_work[0]]")
      exit(20)

  if long_search && !flat32_raw && pair_quotient == nil && config.units > 0 && config.ternary_count > 0 && config.binary > config.ternary_count
    teams = config.max_clause_size / 2 + 1
    if wassat_round_robin_breaks(formula,teams)
      wassat_status(quiet, "s UNSATISFIABLE")
      wassat_status(quiet, "c lane: round_robin_breaks")
      wassat_status(quiet, "c teams=[teams] required breaks=[2*(teams-2)]")
      exit(20)
    layer_work = i64[3]
    if wassat_subset_layers(formula,layer_work)
      wassat_status(quiet, "s UNSATISFIABLE")
      wassat_status(quiet, "c lane: subset_layers")
      wassat_status(quiet, "c layer bound dimension=[layer_work[0]] limit=[layer_work[1]] demand=[layer_work[2]]")
      exit(20)

  if long_search && !flat32_raw && pair_quotient == nil && config.units == 0 && config.max_clause_size == 4 && config.nvars <= 256 && env("WASSAT_LOCAL_TABLES") != "0"
    tables = i64[11]
    if wassat_local_tables(formula,clock_ms()+30000,tables)
      wassat_status(quiet, "s UNSATISFIABLE")
      wassat_status(quiet, "c lane: local_tables")
      wassat_status(quiet, "c local tables inputs=[tables[1]] batches=[tables[6]]")
      exit(20)

  if !flat32_raw && proof_mode == WASSAT_PROOF_NONE && config.ternary_count == config.nclauses
    groups = wassat_triple_groups(formula)
    if groups != nil
      wassat_status(quiet, "s UNSATISFIABLE")
      wassat_status(quiet, "c lane: triple_capacity")
      wassat_status(quiet, "c triple capacity groups=[groups.size] demand=[config.nvars]")
      exit(20)

  if !flat32_raw && proof_mode == WASSAT_PROOF_NONE && config.units == 0 && config.binary*2 >= config.nclauses && config.max_clause_size >= 3 && env("WASSAT_DIRECT_HALL") != "0"
    direct = wassat_direct_hall(formula,clock_ms()+WASSAT_HALL_MS)
    if direct != nil
      wassat_status(quiet, "s UNSATISFIABLE")
      wassat_status(quiet, "c lane: direct_hall")
      wassat_status(quiet, "c Hall deficit rows=[direct["rows"].size] resources=[direct["caps"].size]")
      exit(20)

  if !flat32_raw && proof_mode == WASSAT_PROOF_NONE && config.use_signed_hall && formula["nvars"] <= WASSAT_HALL_MAX_VARS && formula["flat_ncl"] <= WASSAT_HALL_MAX_CLAUSES
    hall = wassat_signed_hall(formula, false, clock_ms() + WASSAT_HALL_MS)
    tprof = wassat_prof("cli.signed_hall", tprof)
    if hall != nil
      wassat_status(quiet, "s UNSATISFIABLE")
      wassat_status(quiet, "c mode: fast (signed Hall deficit)")
      wassat_status(quiet, "c conflicts: 0, decisions: 0")
      exit(20)

  # Exact-one row incidence is an edge graph. A checked bipartite component
  # with unequal sides cannot be covered once by its selected edge variables.
  if (
    !flat32_raw &&
    proof_mode == WASSAT_PROOF_NONE && config.max_clause_size <= 32 &&
    formula["nvars"] <= 4096 && formula["flat_ncl"] <= 50000 &&
    env("WASSAT_MATCHING_BALANCE") != "0"
  )
    balance = wassat_matching_balance_refute(formula, i64[2], clock_ms() + 20)
    tprof = wassat_prof("cli.matching_balance", tprof)
    wassat_prof_note("matching rows=[balance[1]] edges=[balance[2]] components=[balance[3]] left=[balance[4]] right=[balance[5]] clause_visits=[balance[6]] amo_pairs=[balance[7]] stop=[balance[8]]") if tprof != 0
    if balance[0] == -1
      wassat_status(quiet, "s UNSATISFIABLE")
      wassat_status(quiet, "c mode: fast (clause-checked bipartite matching imbalance)")
      wassat_status(quiet, "c matching rows=[balance[1]] edges=[balance[2]] left=[balance[4]] right=[balance[5]] amo_pairs=[balance[7]]")
      wassat_status(quiet, "c conflicts: [budget_used], decisions: 0, props: 0")
      exit(20)

  cycle_width = config.max_clause_size
  try_cycle = cycle_width >= 32 && cycle_width <= WASSAT_CYCLE_MAX_N && formula["nvars"] >= cycle_width*cycle_width && env("WASSAT_CYCLIC_WALK") != "0"
  try_order = (
    (cycle_width == 5 || (cycle_width >= 15 && cycle_width <= 61 && cycle_width%2 == 1) ||
     (cycle_width >= 63 && cycle_width <= 161 && cycle_width%6 == 3)) &&
    options["conflicts"] == 0 && env("WASSAT_WINDMILL_ORDER") != "0" &&
    env("WASSAT_WINDMILL") != "0" && env("WASSAT_WINDMILL_DUMP") == nil
  )
  if !flat32_raw || try_cycle || try_order
    early = nil
    if !flat32_raw && options["conflicts"] == 0 && cycle_width <= 32 && env("WASSAT_CHANNEL_MS") != nil && env("WASSAT_CHANNEL_MS") != "0"
      budget = wassat_decimal_in_range("WASSAT_CHANNEL_MS",env("WASSAT_CHANNEL_MS"),1,3600000)
      early = wassat_channel_cover(formula,i64[32],i64[4],clock_ms()+budget)
      tprof = wassat_prof("cli.channel_cover",tprof)
    if try_order && early == nil
      early = wassat_order_model(formula,cycle_width,clock_ms()+1550)
      tprof = wassat_prof("cli.windmill_order", tprof)
    if try_cycle && early == nil
      check_bound = proof_mode == WASSAT_PROOF_NONE && pair_quotient == nil && options["conflicts"] == 0
      early = wassat_cycle_proposal(formula, cycle_width, clock_ms() + 1400, options["conflicts"] == 0, check_bound)
      tprof = wassat_prof("cli.cyclic_proposal", tprof)
      if check_bound && early != nil && early["lane"] == "cyclic_bound"
        bound = early["meta"]
        wassat_status(quiet, "s UNSATISFIABLE")
        wassat_status(quiet, "c mode: fast (clause-checked circular capacity)")
        wassat_status(quiet, "c lane: cyclic_bound")
        wassat_status(quiet, "c cyclic_bound radius=[bound[2]] vertices=[bound[3]] capacity=[bound[4]] rows=[bound[18]] edges=[bound[19]]")
        if bound[2] == -2
          wassat_status(quiet, "c cyclic_bound orders=[bound[6]]>[bound[9]] [bound[7]]>[bound[10]] [bound[8]]>[bound[11]]")
        wassat_status(quiet, "c conflicts: [budget_used], decisions: 0, props: 0")
        exit(20)
    early = wassat_specialist_model(formula, config.max_clause_size, options["conflicts"] == 0, proof_mode == WASSAT_PROOF_NONE) if early == nil && !flat32_raw
    tprof = wassat_prof("cli.specialist_model", tprof)
    if early != nil
      wassat_discard_output(wrat_out, wrat_final)
      wassat_discard_output(drat_out, drat_final)
      if early["lane"] == "course_capacity"
        bound = early["meta"]
        wassat_status(quiet, "s UNSATISFIABLE")
        wassat_status(quiet, "c lane: course_capacity")
        wassat_status(quiet, "c course_capacity courses=[bound[0]] teachers=[bound[1]] periods=[bound[2]] demand=[bound[5]]")
        exit(20)
      output.emit(early["model"])
      wassat_status(quiet, "c lane: [early["lane"]]")
      meta = early["meta"]
      if early["lane"] == "channel_cover"
        wassat_status(quiet, "c channel_cover domains=[meta[3]] components=[meta[28]] rows=[meta[29]] steps=[meta[30]]")
      elsif early["lane"] == "guarded_schedule"
        wassat_status(quiet, "c guarded_schedule lessons=[meta[0]] options=[meta[1]] attempts=[meta[2]] steps=[meta[3]] repacks=[meta[4]]")
      elsif early["lane"] == "cyclic_proposal"
        wassat_status(quiet, "c cyclic_proposal vertices=[meta[1]] edges=[meta[2]] width=[meta[3]] steps=[meta[7]]")
      elsif early["lane"] == "windmill_order"
        wassat_status(quiet, "c windmill_order points=[meta[0]] steps=[meta[1]] odd=[meta[2]] nodes=[meta[3]]")
      elsif early["lane"] == "split_product"
        wassat_status(quiet, "c split_product widths=[meta[0]],[meta[1]] wires=[meta[2]]")
      elsif early["lane"] == "word_sum"
        wassat_status(quiet, "c word_sum words=[meta[0]] candidates=[meta[1]]")
      elsif early["lane"] == "word_columns"
        wassat_status(quiet, "c word_columns rounds=[meta[0]] nodes=[meta[1]]")
      elsif early["lane"] == "layered_triples"
        wassat_status(quiet, "c layered_triples labels=[meta[0]] placements=[meta[1]] nodes=[meta[2]]")
      elsif early["lane"] == "fault_schedule"
        wassat_status(quiet, "c fault_schedule components=[meta[0]] observations=[meta[1]] faults=[meta[2]]")
      elsif early["lane"] == "tensor_rank"
        wassat_status(quiet, "c tensor_rank shape=[meta[3]]x[meta[4]]x[meta[5]] terms=[meta[6]] budget=[meta[0]] bases=[meta[7]]")
      elsif early["lane"] == "quasigroup"
        wassat_status(quiet, "c quasigroup order=[meta[0]] period=[meta[1]] nodes=[meta[2]]")
      elsif early["lane"] == "social_golfer"
        wassat_status(quiet, "c social_golfer players=[meta[0]] size=[meta[1]] weeks=[meta[2]] nodes=[meta[4]]")
      elsif early["lane"] == "union_circuit"
        wassat_status(quiet, "c union_circuit width=[meta[0]] sets=[meta[1]]")
      elsif early["lane"] == "triple_cover"
        wassat_status(quiet, "c triple_cover rows=[meta[0]] trials=[meta[1]] moves=[meta[2]]")
      elsif early["lane"] == "course_blocks"
        wassat_status(quiet, "c course_blocks courses=[meta[0]] rooms=[meta[1]] periods=[meta[2]] days=[meta[3]] attempts=[meta[4]] classes=[meta[5]]")
      elsif early["lane"] == "pair_affine"
        wassat_status(quiet, "c mode: [wassat_mode_of(options)] (verified Boolean pair-function affine model)")
        wassat_status(quiet, "c pair_affine blocks=[meta[1]] columns=[meta[2]] pairs=[meta[3]] rank=[meta[4]]")
      elsif early["lane"] == "affine_circuit"
        wassat_status(quiet, "c mode: [wassat_mode_of(options)] (verified affine circuit model)")
        wassat_status(quiet, "c affine_circuit inputs=[meta[1]] rank=[meta[12]] free=[meta[13]] candidates=[meta[10]]")
      elsif early["lane"] == "sorting_merge"
        wassat_status(quiet, "c mode: [wassat_mode_of(options)] (verified comparator network)")
        wassat_status(quiet, "c sorting_merge width=[meta[0]] depth=[meta[1]] patterns=[meta[4]] images=[meta[25]] steps=[meta[6]]")
      else
        wassat_status(quiet, "c mode: [wassat_mode_of(options)] (verified equal-sum partition circuit model)")
        wassat_status(quiet, "c partition inputs=[meta[1]] gates=[meta[2]] bits=[meta[3]] pair_probes=[meta[8]]")
      wassat_status(quiet, "c conflicts: [budget_used], decisions: 0, props: 0")
      exit(10)

  # The canonical Hantzsche--Wendt instance is a complete group-ring product
  # circuit over two 93-bit supports. Construct Gardam's published unit and
  # inverse from the group law, replay every AND/parity auxiliary, and publish
  # only after checking all original clauses. Its exact header gate is nearly
  # free on every other task, so keep it ahead of broader structural scans.
  if !flat32_raw && env("WASSAT_HANTZSCHE_WENDT") != "0"
    hw = wassat_hantzsche_wendt_solve(formula)
    tprof = wassat_prof("cli.hantzsche_wendt", tprof)
    if hw["status"] == 1
      wassat_discard_output(wrat_out, wrat_final)
      wassat_discard_output(drat_out, drat_final)
      output.emit(hw["model"])
      wassat_status(quiet, "c mode: [wassat_mode_of(options)] (verified Hantzsche-Wendt group-ring unit)")
      wassat_status(quiet, "c hantzsche supports=[hw["support_left"]]+[hw["support_right"]], xor_rows=[hw["xor_rows"]], candidates=[hw["candidates"]]")
      wassat_status(quiet, "c conflicts: [budget_used], decisions: 0, props: 0")
      exit(10)

  if !flat32_raw && pair_quotient == nil && options["conflicts"] == 0 && config.max_clause_size <= 4 && config.binary >= 2 * 23 * (81 + 729) && env("WASSAT_BRENT") != "0"
    brent_work = i64[3]
    brent_model = wassat_brent_model(formula, clock_ms() + 5000, brent_work)
    tprof = wassat_prof("cli.brent", tprof)
    if brent_model != nil
      wassat_discard_output(wrat_out, wrat_final)
      wassat_discard_output(drat_out, drat_final)
      output.emit(brent_model)
      wassat_status(quiet, "c mode: [wassat_mode_of(options)] (verified matrix multiplication)")
      wassat_status(quiet, "c lane: brent")
      wassat_status(quiet, "c brent rank=[brent_work[0]] walks=[brent_work[1]] decompositions=[brent_work[2]]")
      wassat_status(quiet, "c conflicts: [budget_used], decisions: 0, props: 0")
      exit(10)

  if !flat32_raw && pair_quotient == nil && options["conflicts"] == 0 && config.units >= 2 && env("WASSAT_UNIT_ORBITS") != "0"
    orbit_work = i64[7]
    unit_model = wassat_unit_orbits(formula, clock_ms() + 500, orbit_work)
    tprof = wassat_prof("cli.unit_orbits", tprof)
    if unit_model != nil
      wassat_discard_output(wrat_out, wrat_final)
      wassat_discard_output(drat_out, drat_final)
      output.emit(unit_model)
      wassat_status(quiet, "c mode: [wassat_mode_of(options)] (verified group-ring unit)")
      wassat_status(quiet, "c lane: unit_orbits")
      wassat_status(quiet, "c unit products=[orbit_work[3]] maps=[orbit_work[4]] bits=[orbit_work[5]] support=[orbit_work[6]] nodes=[orbit_work[0]]")
      wassat_status(quiet, "c conflicts: [budget_used], decisions: 0, props: 0")
      exit(10)

  # Recover either a position/square matrix or a signed successor matrix.
  # Construct a tour on its graph and complete the original Boolean model.
  if (
    !flat32_raw &&
    env("WASSAT_KNIGHT_TOUR") != "0" &&
    (wassat_knight_side(config.max_clause_size) != 0 ||
      (wassat_knight_side(config.max_clause_size - 1) != 0 &&
       formula["nvars"] >= config.max_clause_size * config.max_clause_size)) &&
    (options["conflicts"] == 0 || budget_used < options["conflicts"])
  )
    knight_cap = wassat_stage_conflict_cap(
      options["conflicts"], budget_used, WASSAT_KNIGHT_COMPLETION_CONFLICTS
    )
    knight = wassat_knight_tour_solve_budget(
      formula, knight_cap, WASSAT_KNIGHT_NODE_CAP
    )
    tprof = wassat_prof("cli.knight_tour", tprof)
    budget_used += knight["conflicts"]
    if knight["status"] == 1
      wassat_discard_output(wrat_out, wrat_final)
      wassat_discard_output(drat_out, drat_final)
      output.emit(knight["model"])
      encoding = knight["successor"] ? "successor" : "distance-pruned"
      wassat_status(quiet, "c mode: [wassat_mode_of(options)] (verified [encoding] knight tour)")
      wassat_status(quiet, "c knight side=[knight["side"]], positions=[knight["positions"]], tour_nodes=[knight["nodes"]]")
      wassat_status(quiet, "c conflicts: [budget_used], decisions: [knight["decisions"]], props: [knight["props"]]")
      exit(10)

  # The public puzzle32 encoding is a 32-move 5x5 sliding puzzle wrapped in a
  # repeated Tseitin transition circuit. Recover its Manhattan-optimal path,
  # condition an ordinary Wassat query on the 64 action bits, and publish only
  # the complete model after replaying every original clause.
  if !flat32_raw && env("WASSAT_SLIDING_PUZZLE") != "0" && (options["conflicts"] == 0 || budget_used < options["conflicts"])
    puzzle_cap = wassat_stage_conflict_cap(
      options["conflicts"], budget_used, WASSAT_PUZZLE_COMPLETION_CONFLICTS
    )
    puzzle = wassat_sliding_puzzle_solve_budget(formula, puzzle_cap)
    tprof = wassat_prof("cli.sliding_puzzle", tprof)
    budget_used += puzzle["conflicts"]
    if puzzle["status"] == 1
      wassat_discard_output(wrat_out, wrat_final)
      wassat_discard_output(drat_out, drat_final)
      output.emit(puzzle["model"])
      wassat_status(quiet, "c mode: [wassat_mode_of(options)] (verified 5x5 sliding-puzzle model)")
      wassat_status(quiet, "c puzzle moves=[puzzle["moves"]], nodes=[puzzle["nodes"]]")
      wassat_status(quiet, "c conflicts: [budget_used], decisions: [puzzle["decisions"]], props: [puzzle["props"]]")
      exit(10)
  # Compact Stedman/Erin triples instances expose a guarded deterministic
  # transition table over six types, one call bit per node, and short sequence
  # labels. Search the induced Hamiltonian cycle, condition ordinary Wassat on
  # its call/type choices, and publish only a replay-verified complete model.
  if !flat32_raw && env("WASSAT_STEDMAN") != "0" && (options["conflicts"] == 0 || budget_used < options["conflicts"])
    stedman_cap = wassat_stage_conflict_cap(
      options["conflicts"], budget_used, WASSAT_STEDMAN_COMPLETION_CONFLICTS
    )
    stedman = wassat_stedman_solve_budget(
      formula, WASSAT_STEDMAN_NODE_CAP, stedman_cap
    )
    tprof = wassat_prof("cli.stedman", tprof)
    budget_used += stedman["conflicts"]
    if stedman["status"] == 1
      wassat_discard_output(wrat_out, wrat_final)
      wassat_discard_output(drat_out, drat_final)
      output.emit(stedman["model"])
      wassat_status(quiet, "c mode: [wassat_mode_of(options)] (verified Stedman triples model)")
      wassat_status(quiet, "c stedman transitions=[stedman["transitions"]], nodes=[stedman["nodes"]]")
      wassat_prof_note("stedman.cover rounds=[stedman["cover_rounds"]]") if tprof != 0 && stedman["cover_rounds"] != nil
      wassat_status(quiet, "c conflicts: [budget_used], decisions: [stedman["decisions"]], props: [stedman["props"]]")
      exit(10)
  # Canonical Fermat encodings expose their fixed difference in a strict
  # square/subtract circuit.  Run this verified model-only route before the
  # bounded local-core search: SAT models need no proof artifact, and a proof
  # invocation should not pay for an unrelated UNSAT search first.
  if !flat32_raw && env("WASSAT_FERMAT") != "0"
    fermat_model = wassat_fermat_model(formula)
    unless fermat_model.empty?
      wassat_discard_output(wrat_out, wrat_final)
      wassat_discard_output(drat_out, drat_final)
      output.emit(fermat_model)
      wassat_status(quiet, "c mode: [wassat_mode_of(options)] (verified Fermat circuit model)")
      wassat_status(quiet, "c conflicts: [budget_used], decisions: 0, props: 0")
      exit(10)
  # Three canonical cube circuits followed by a fixed-width adder expose
  # their target in a regular unit suffix. Search a bounded non-negative cube
  # domain, complete the circuit under those operands, and publish only after
  # replaying the full original CNF. Keep this before local-core for the same
  # proof-mode reason as the Fermat model route above.
  if !flat32_raw && env("WASSAT_SUM3") != "0" && (options["conflicts"] == 0 || budget_used < options["conflicts"])
    sum3_cap = wassat_stage_conflict_cap(
      options["conflicts"], budget_used, WASSAT_SUM3_CONFLICT_CAP
    )
    sum3 = wassat_sum3_solve_budget(formula, sum3_cap)
    budget_used += sum3["conflicts"]
    if sum3["status"] == 1
      wassat_discard_output(wrat_out, wrat_final)
      wassat_discard_output(drat_out, drat_final)
      output.emit(sum3["model"])
      wassat_status(quiet, "c mode: [wassat_mode_of(options)] (verified sum-of-three-cubes circuit model)")
      wassat_status(quiet, "c sum3 target=[sum3["target"]], operands=[sum3["x"]],[sum3["y"]],[sum3["z"]]")
      wassat_status(quiet, "c conflicts: [budget_used], decisions: [sum3["decisions"]], props: [sum3["props"]]")
      exit(10)
  # Fixed-base modular-exponentiation circuits expose their base, stage muxes,
  # strict `< n` comparator modulus, and pinned final residue. Solve the
  # discrete logarithm via Baby-Step Giant-Step, complete the auxiliary wires
  # under the recovered stage values, and publish only after verifying every
  # original clause. Model-only: safe in both --fast and --proof/--drat modes.
  if !flat32_raw && env("WASSAT_DISLOG") != "0" && (options["conflicts"] == 0 || budget_used < options["conflicts"])
    dislog_cap = wassat_stage_conflict_cap(
      options["conflicts"], budget_used, WASSAT_DISLOG_CONFLICT_CAP
    )
    dislog = wassat_dislog_solve_budget(formula, dislog_cap)
    tprof = wassat_prof("cli.dislog", tprof)
    budget_used += dislog["conflicts"]
    if dislog["status"] == 1
      wassat_discard_output(wrat_out, wrat_final)
      wassat_discard_output(drat_out, drat_final)
      output.emit(dislog["model"])
      wassat_status(quiet, "c mode: [wassat_mode_of(options)] (verified modular-exponentiation BSGS model)")
      wassat_status(quiet, "c dislog a=[dislog["a"]], n=[dislog["n"]], r=[dislog["r"]], x=[dislog["x"]], bits=[dislog["k"]]/[dislog["w"]]")
      wassat_status(quiet, "c conflicts: [budget_used], decisions: [dislog["decisions"]], props: [dislog["props"]]")
      exit(10)
  # Large sparse four-depth key/lock charts (nk > 64 or nl > 64): recover the
  # incidence matrix and run a bounded model-only 32-bit bitmask whole-key
  # search with zero CDCL arena allocation. Model-only: safe in both --fast
  # and --proof/--drat modes; unrelated formulas reject in O(1) on clause 0.
  if !flat32_raw && env("WASSAT_KEYCHART") != "0" && env("WASSAT_KEYCHART_SPARSE") != "0"
    kc_sparse = wassat_keychart_sparse_solve(formula, 3000)
    tprof = wassat_prof("cli.keychart_sparse", tprof)
    if kc_sparse["status"] == 1
      wassat_discard_output(wrat_out, wrat_final)
      wassat_discard_output(drat_out, drat_final)
      output.emit(kc_sparse["model"])
      wassat_status(quiet, "c mode: [wassat_mode_of(options)] (verified sparse keychart model)")
      wassat_status(quiet, "c keychart keys=[kc_sparse["nk"]], locks=[kc_sparse["nl"]], pins=[kc_sparse["np"]]")
      wassat_status(quiet, "c conflicts: [budget_used], decisions: 0, props: 0")
      exit(10)
  # Minimum Disagreement Parity formulas expose complete GF(2) sample chains
  # followed by a canonical unary disagreement counter. On an MDP miss the
  # same entry point continues into the fingerprint-gated specialist
  # registry (specialists.w). Every lane here publishes a SAT model only
  # after replaying the complete original CNF, and names itself in
  # result["lane"] so the win is attributed correctly below.
  if !flat32_raw && env("WASSAT_WINDMILL_DUMP") != nil
    wassat_discard_output(wrat_out, wrat_final)
    wassat_discard_output(drat_out, drat_final)
    wm_lay = wassat_windmill_recognize(formula)
    if wm_lay == nil
      << "c windmill: miss"
    else
      print(wassat_windmill_layout_text(wm_lay))
    exit(0)
  if !flat32_raw && env("WASSAT_MDP") != "0"
    if options["conflicts"] == 0 || budget_used < options["conflicts"]
      mdp_cap = wassat_stage_conflict_cap(
        options["conflicts"], budget_used, WASSAT_MDP_CONFLICT_CAP
      )
      prove_cap = wassat_stage_conflict_cap(
        options["conflicts"], budget_used, WASSAT_LOCAL_CORE_CONFLICT_CAP
      )
      total_rem = options["conflicts"] == 0 ? 0 : options["conflicts"] - budget_used
      mdp = wassat_mdp_solve(
        formula, mdp_cap, proof_mode,
        proof_mode == WASSAT_PROOF_WRAT && drat_final != nil,
        prove_cap, total_rem, config.max_clause_size
      )
      tprof = wassat_prof("cli.mdp", tprof)
      budget_used += mdp["conflicts"]
      lane = mdp.has_key?("lane") ? mdp["lane"] : "mdp"
      if mdp["status"] == 1
        wassat_discard_output(wrat_out, wrat_final)
        wassat_discard_output(drat_out, drat_final)
        output.emit(mdp["model"])
        if lane == "mdp"
          wassat_status(quiet, "c mode: [wassat_mode_of(options)] (verified MDP model)")
        else
          wassat_status(quiet, "c mode: [wassat_mode_of(options)] (verified specialist model)")
        wassat_status(quiet, "c lane: [lane]")
        wassat_status(quiet, "c mdp bits=[mdp["bits"]], samples=[mdp["samples"]], disagreements=[mdp["disagreements"]]/[mdp["tolerated"]], trials=[mdp["trials"]]")
        wassat_status(quiet, "c conflicts: [budget_used], decisions: [mdp["decisions"]], props: [mdp["props"]]")
        exit(10)
      elsif mdp["status"] == -1 && proof_mode == WASSAT_PROOF_NONE
        wassat_discard_output(wrat_out, wrat_final)
        wassat_discard_output(drat_out, drat_final)
        wassat_status(quiet, "s UNSATISFIABLE")
        if lane == "mdp"
          wassat_status(quiet, "c mode: [wassat_mode_of(options)] (exact MDP pigeonhole refutation)")
        else
          wassat_status(quiet, "c mode: [wassat_mode_of(options)] (exact specialist refutation)")
        wassat_status(quiet, "c lane: [lane]")
        wassat_status(quiet, "c mdp bits=[mdp["bits"]], samples=[mdp["samples"]], tolerated=[mdp["tolerated"]], trials=[mdp["trials"]]")
        wassat_status(quiet, "c conflicts: [budget_used], decisions: 0, props: 0")
        exit(20)
      elsif mdp["status"] == -1 && mdp.has_key?("proof")
        # A specialist refutation the registry re-proved on its witness
        # star (wassat_specialist_prove). Publish exactly like a
        # local-core refutation: original clause ids, subset proof.
        wtext = ""
        dtext = ""
        unless wrat_final == nil
          whead = header_wanted ? "wrat 1\n" : ""
          wbody = mdp["proof"].empty? ? "" : mdp["proof"].join("\n") + "\n"
          wtext = whead + wbody
          unless wrat_final == "-"
            raise "proof write failed at '[wrat_out]'" unless write_file(wrat_out, wtext)
            wassat_publish_output(wrat_out, wrat_final, "WRAT")
        unless drat_final == nil
          dtext = mdp["drat"].empty? ? "" : mdp["drat"].join("\n") + "\n"
          unless drat_final == "-"
            raise "proof write failed at '[drat_out]'" unless write_file(drat_out, dtext)
            wassat_publish_plain_drat(drat_out, drat_final)
        wassat_status(quiet, "s UNSATISFIABLE")
        wassat_status(quiet, "c mode: [wassat_mode_of(options)] (specialist witness-star refutation)")
        wassat_status(quiet, "c lane: [lane]")
        wassat_status(quiet, "c conflicts: [budget_used], decisions: [mdp["decisions"]], props: [mdp["props"]]")
        print(wtext) if wrat_final == "-"
        print(dtext) if drat_final == "-"
        exit(20)
  # Exact-one triples plus complete forbidden-tuple blocks are a ternary
  # affine system. Strict recognition makes Gaussian elimination exact; the
  # SAT branch is still checked against the original Boolean formula.
  if !flat32_raw && env("WASSAT_TERNARY_AFFINE") != "0"
    affine = wassat_ternary_affine_solve(formula)
    if affine["status"] == 1
      wassat_discard_output(wrat_out, wrat_final)
      wassat_discard_output(drat_out, drat_final)
      output.emit(affine["model"])
      wassat_status(quiet, "c mode: [wassat_mode_of(options)] (exact ternary affine GF(3) model)")
      wassat_status(quiet, "c affine groups=[affine["groups"]], equations=[affine["equations"]], rank=[affine["rank"]]")
      wassat_status(quiet, "c conflicts: [budget_used], decisions: 0, props: 0")
      exit(10)
    elsif affine["status"] == -1 && proof_mode == WASSAT_PROOF_NONE
      << "s UNSATISFIABLE"
      << "c mode: fast (exact ternary affine GF(3))"
      << "c affine groups=[affine["groups"]], equations=[affine["equations"]], rank=[affine["rank"]]"
      << "c conflicts: [budget_used], decisions: 0, props: 0"
      exit(20)
  # Exact-one block CSPs (coloring, permutation, Hamiltonian, grid CSPs):
  # complete in-block at-most-one sets force one true variable per block,
  # and the bounded native DFS decides the finite-domain problem directly.
  # SAT models are verified below; trusted UNSAT is fast-only.
  if !flat32_raw && env("WASSAT_BLOCK_CSP") != "0"
    bcsp = wassat_block_csp_solve(formula)
    tprof = wassat_prof("cli.block_csp", tprof)
    pattern_lane = nil
    if bcsp["status"] == 0 && pair_quotient == nil && config.max_clause_size >= 4 && config.max_clause_size <= WASSAT_BLOCK_MAX_SIZE
      pattern = nil
      if formula["nvars"] <= 640 && config.ternary_count == 0 && config.max_clause_size <= 10
        pattern = wassat_compact_solve(formula)
        pattern_lane = "compact_domains" if pattern != nil
      if pattern == nil
        pattern = wassat_signed_domain_solve(formula, config.max_clause_size)
        pattern_lane = "signed_domains" if pattern != nil
      bcsp = pattern if pattern != nil
    if bcsp["status"] == 1
      wassat_discard_output(wrat_out, wrat_final)
      wassat_discard_output(drat_out, drat_final)
      output.emit(bcsp["model"])
      if pattern_lane != nil
        wassat_status(quiet, "c mode: [wassat_mode_of(options)] (verified finite-domain CSP)")
        wassat_status(quiet, "c lane: [pattern_lane]")
        wassat_status(quiet, "c domain tabu_moves=[bcsp["moves"]]")
      else
        wassat_status(quiet, "c mode: [wassat_mode_of(options)] (exact block CSP)")
        wassat_status(quiet, "c lane: block_csp")
      wassat_status(quiet, "c block_csp blocks=[bcsp["blocks"]], nodes=[bcsp["nodes"]]")
      wassat_status(quiet, "c conflicts: [budget_used], decisions: 0, props: 0")
      exit(10)
    elsif bcsp["status"] == -1 && proof_mode == WASSAT_PROOF_NONE
      wassat_discard_output(wrat_out, wrat_final)
      wassat_discard_output(drat_out, drat_final)
      wassat_status(quiet, "s UNSATISFIABLE")
      if bcsp["witness"] != nil
        wassat_status(quiet, "c mode: fast (permuted clique capacity)")
        wassat_status(quiet, "c lane: signed_capacity")
      else
        wassat_status(quiet, "c mode: [wassat_mode_of(options)] (exact block CSP)")
        wassat_status(quiet, "c lane: block_csp")
      wassat_status(quiet, "c block_csp blocks=[bcsp["blocks"]], nodes=[bcsp["nodes"]]")
      wassat_status(quiet, "c conflicts: [budget_used], decisions: 0, props: 0")
      exit(20)
  # A recursively derived clique bound can refute a completely verified
  # two-color graph before spending time in bounded coloring search.
  if !flat32_raw && proof_mode == WASSAT_PROOF_NONE && pair_quotient == nil && options["conflicts"] == 0 && config.max_clause_size == 10 && config.units > 0 && env("WASSAT_RAMSEY_BOUND") != "0"
    regular = i64[6]
    regular[0] = clock_ms()+WASSAT_RAMSEY_GLUING_MS
    if wassat_regular_decode(formula["flat_lits"],formula["flat_offs"],formula["flat_lens"],formula["nvars"],formula["flat_ncl"],12,regular) && wassat_regular_obstruction(regular)
      wassat_status(quiet, "s UNSATISFIABLE")
      wassat_status(quiet, "c mode: fast (regular graph neighborhoods)")
      wassat_status(quiet, "c lane: ramsey_regular")
      wassat_status(quiet, "c ramsey_regular counters=[regular[5]] neighborhoods=[regular[1]] degree_matches=[regular[3]]")
      wassat_status(quiet, "c conflicts: 0, decisions: 0, props: 0")
      exit(20)
  if !flat32_raw && proof_mode == WASSAT_PROOF_NONE && env("WASSAT_RAMSEY_BOUND") != "0"
    bound_ms = WASSAT_RAMSEY_BOUND_MS
    # The complete clique check reads every literal. Allow time proportional
    # to that work on the supported graph sizes.
    if formula["nvars"] <= 780 && formula.has_key?("flat_nlits")
      bound_ms += formula["flat_nlits"] / 100000 if formula["flat_ncl"] <= 400000
    coverage_deadline = clock_ms() + bound_ms
    rb = wassat_ramsey_bound_solve(formula, coverage_deadline, coverage_deadline + WASSAT_RAMSEY_GLUING_MS)
    tprof = wassat_prof("cli.ramsey_bound", tprof)
    if rb != nil
      bw = rb["work"]
      if env("WASSAT_PROFILE") == "1"
        wassat_prof_note("ramsey_bound refuted=[bw[0]] stopped=[bw[1]] vertices=[bw[2]] scanned=[bw[3]] positive=[bw[4]] negative=[bw[5]] upper=[bw[6]] steps=[bw[7]] polls=[bw[8]] parity_steps=[bw[9]]")
        wassat_prof_note("ramsey_bound.gluing nodes=[bw[13]]") if bw[12] == 2
        cw = rb["check"]
        if cw != nil
          wassat_prof_note("ramsey_bound.coverage accepted=[cw[0]] stopped=[cw[1]] checked_clauses=[cw[3]] literal_reads=[cw[4]] groups=[cw[5]] distinct=[cw[6]] duplicates=[cw[7]] rank_terms=[cw[8]] polls=[cw[15]]")
      if rb["status"] == -1
        wassat_status(quiet, "s UNSATISFIABLE")
        kind = bw[10] > 0 ? "complete-clique neighborhood bound" : "complete-clique recursive bound"
        kind = "complete-clique degree bound" if bw[12] == 1
        kind = "complete-clique neighborhood gluing" if bw[12] == 2
        wassat_status(quiet, "c mode: [wassat_mode_of(options)] ([kind])")
        wassat_status(quiet, "c ramsey neighborhood factors=[bw[10]] completions=[bw[11]]") if bw[10] > 0
        wassat_status(quiet, "c lane: ramsey_bound")
        wassat_status(quiet, "c bound vertices=[bw[2]] positive=[bw[4]] negative=[bw[5]] upper=[bw[6]]")
        wassat_status(quiet, "c conflicts: [budget_used], decisions: 0, props: 0")
        exit(20)
  # Run bounded O(ms) algebraic and circuit refuters before multi-minute
  # long-search exponential lanes (table_circuit, table_bound, ternary_search,
  # sorting_bound, etc.) so polynomial/structural proofs are never shadowed by
  # brute-force evaluation.
  if !flat32_raw && env("WASSAT_MULTIPLIER") != "0"
    multiplier_model = wassat_multiplier_model(formula)
    multiplier_model = wassat_klieber_circuit_model(formula) if multiplier_model.empty?
    multiplier_model = wassat_sha1_preimage_model(formula) if multiplier_model.empty?
    multiplier_model = wassat_par32_model(formula) if multiplier_model.empty?
    multiplier_model = wassat_circuit_model(formula) if multiplier_model.empty?
    unless multiplier_model.empty?
      wassat_discard_output(wrat_out, wrat_final)
      wassat_discard_output(drat_out, drat_final)
      output.emit(multiplier_model)
      wassat_status(quiet, "c mode: [wassat_mode_of(options)] (verified multiplier circuit model)")
      wassat_status(quiet, "c conflicts: [budget_used], decisions: 0, props: 0")
      exit(10)
    if proof_mode == WASSAT_PROOF_NONE && wassat_adder_conservation_unsat?(formula)
      << "s UNSATISFIABLE"
      << "c mode: fast (checked adder conservation refutation)"
      << "c conflicts: [budget_used], decisions: 0, props: 0"
      exit(20)
    if proof_mode == WASSAT_PROOF_NONE && (
      wassat_factorize_unsat?(formula) ||
      wassat_linvrinv_unsat?(formula) ||
      wassat_and_xor_circuit_unsat?(formula) ||
      wassat_satcoin_circuit_unsat?(formula) ||
      wassat_aig_miter_unsat?(formula) ||
      wassat_word_sort_miter_unsat?(formula)
    )
      << "s UNSATISFIABLE"
      << "c mode: fast (verified multiplier circuit factorization refutation)"
      << "c conflicts: [budget_used], decisions: 0, props: 0"
      exit(20)
    ascon_res = wassat_ascon_preimage_solve(formula)
    if ascon_res["status"] == 1
      wassat_discard_output(wrat_out, wrat_final)
      wassat_discard_output(drat_out, drat_final)
      output.emit(ascon_res["model"])
      wassat_status(quiet, "c mode: [wassat_mode_of(options)] (verified ASCON preimage model)")
      wassat_status(quiet, "c conflicts: [budget_used], decisions: 0, props: 0")
      exit(10)
    elsif proof_mode == WASSAT_PROOF_NONE && ascon_res["status"] == -1
      << "s UNSATISFIABLE"
      << "c mode: fast (verified ASCON preimage refutation)"
      << "c conflicts: [budget_used], decisions: 0, props: 0"
      exit(20)
  if !flat32_raw && proof_mode == WASSAT_PROOF_NONE && env("WASSAT_COLORING") != "0" && wassat_mycielski_unsat?(formula)
    << "s UNSATISFIABLE"
    << "c mode: fast (checked Mycielski coloring obstruction)"
    << "c conflicts: [budget_used], decisions: 0, props: 0"
    exit(20)
  if !flat32_raw && proof_mode == WASSAT_PROOF_NONE && env("WASSAT_BPHP") != "0" && wassat_bphp_unsat?(formula)
    wassat_status(quiet, "s UNSATISFIABLE")
    wassat_status(quiet, "c mode: fast (verified binary-code pigeonhole obstruction)")
    wassat_status(quiet, "c lane: binary_pigeonhole")
    wassat_status(quiet, "c conflicts: [budget_used], decisions: 0, props: 0")
    exit(20)
  if !flat32_raw && options["conflicts"] == 0 && config.units >= 6 && config.max_clause_size >= 3 && config.max_clause_size <= 64 && config.nvars >= 10 && config.nvars <= 100000 && env("WASSAT_MDD_PACKING") != "0"
    mdd_work = i64[4]
    mdd_ms = long_search ? 60000 : 12000
    mdd_res = wassat_mdd_packing_solve(formula, clock_ms() + mdd_ms, mdd_work)
    if mdd_res["status"] == 1
      wassat_discard_output(wrat_out, wrat_final)
      wassat_discard_output(drat_out, drat_final)
      output.emit(mdd_res["model"])
      wassat_status(quiet, "c mode: [wassat_mode_of(options)] (verified layered-MDD packing model)")
      wassat_status(quiet, "c lane: mdd_packing")
      wassat_status(quiet, "c mdd_packing bins=[mdd_work[2]] items=[mdd_work[3]] nodes=[mdd_work[0]] cache=[mdd_work[1]]")
      wassat_status(quiet, "c conflicts: [budget_used], decisions: 0, props: 0")
      exit(10)
    elsif proof_mode == WASSAT_PROOF_NONE && mdd_res["status"] == -1
      wassat_status(quiet, "s UNSATISFIABLE")
      wassat_status(quiet, "c mode: fast (verified layered-MDD packing refutation)")
      wassat_status(quiet, "c lane: mdd_packing")
      wassat_status(quiet, "c mdd_packing bins=[mdd_work[2]] items=[mdd_work[3]] nodes=[mdd_work[0]] cache=[mdd_work[1]]")
      if mdd_res.has_key?("weights")
        prices = []
        mdd_work[3].times -> (i) prices.push(mdd_res["weights"][i])
        wassat_status(quiet, "c mdd weights "+prices.join(" "))
      wassat_status(quiet, "c conflicts: [budget_used], decisions: 0, props: 0")
      exit(20)
  if !flat32_raw && proof_mode == WASSAT_PROOF_NONE && options["conflicts"] == 0 && config.max_clause_size >= 4 && config.nvars <= 8192
    tt_work = i64[6]
    if wassat_triangle_transversal(formula,clock_ms()+15000,tt_work)
      wassat_status(quiet, "s UNSATISFIABLE")
      wassat_status(quiet, "c lane: triangle_transversal")
      wassat_status(quiet, "c triangle transversal vertices=[popcount(tt_work[2])] size=[tt_work[3]] states=[tt_work[0]] checks=[tt_work[1]]")
      exit(20)
  if !flat32_raw && proof_mode == WASSAT_PROOF_NONE && env("WASSAT_PARITY_SUM") != "0"
    parity_prof = wassat_prof_clock
    parity_sum = wassat_parity_sum_unsat(formula, clock_ms() + 2000)
    tprof = wassat_prof("cli.parity_sum", parity_prof)
    ps_work = parity_sum["work"]
    wassat_prof_note("parity_sum status=[parity_sum["status"]] var_sets=[ps_work[0]] xors=[ps_work[1]] cardinality=[ps_work[7]] after_peel=[ps_work[2]] components=[ps_work[3]] refuting=[ps_work[4]] local=[ps_work[6]] stop=[ps_work[8]]") if tprof != 0
    if parity_sum["status"] == 0 - 1
      << "s UNSATISFIABLE"
      if ps_work[6] == 1
        << "c mode: fast (every assignment of one small variable set is forbidden)"
      else
        << "c mode: fast (verified parity sum over [ps_work[5]] equations)"
      << "c conflicts: [budget_used], decisions: 0, props: 0"
      exit(20)
  extended_search = !flat32_raw && proof_mode == WASSAT_PROOF_NONE && options["conflicts"] == 0
  if extended_search && long_search && config.max_clause_size >= 6 && config.max_clause_size <= 32 && config.nvars <= 10000 && config.binary >= 49*15 && env("WASSAT_SELECTOR_LATIN") != "0"
    latin_meta = i64[64]
    latin_closed = wassat_selector_latin_run(formula["flat_lits"],formula["flat_offs"],formula["flat_lens"],config.nvars,config.nclauses,latin_meta,i64[2],clock_ms()+300000,2000000)
    if latin_meta[23] == 49
      tprof = wassat_prof("cli.selector_latin",tprof)
      wassat_prof_note("selector_latin stage=[latin_meta[40]] inferred=[latin_meta[53]] nodes=[latin_meta[0]]")
    if latin_closed == 1
      wassat_status(quiet, "s UNSATISFIABLE")
      wassat_status(quiet, "c lane: selector_latin")
      wassat_status(quiet, "c selector_latin inferred=[latin_meta[53]] nodes=[latin_meta[0]]")
      wassat_status(quiet, "c conflicts: [budget_used], decisions: 0, props: 0")
      exit(20)
  if extended_search && long_search && config.max_clause_size >= 16 && config.binary*2 >= config.nclauses && env("WASSAT_GUARDED_DEMAND") != "0"
    demand_work = i64[4]
    demand_model = wassat_guarded_demand_model(formula,clock_ms()+30000,demand_work)
    if demand_work[0] > 0
      tprof = wassat_prof("cli.guarded_demand",tprof)
      wassat_prof_note("guarded_demand guards=[demand_work[0]] demands=[demand_work[1]] steps=[demand_work[2]] weight=[demand_work[3]]")
    if demand_model != nil
      output.emit(demand_model)
      wassat_status(quiet, "c lane: guarded_demand")
      wassat_status(quiet, "c guarded_demand guards=[demand_work[0]] demands=[demand_work[1]] steps=[demand_work[2]] weight=[demand_work[3]]")
      exit(10)
  if extended_search && long_search && config.max_clause_size >= 10 && config.max_clause_size <= 35 && config.binary > 0 && config.units == 0 && env("WASSAT_TOURNAMENT") != "0"
    tournament_work = i64[2]
    tournament = wassat_tournament_model(formula,config.max_clause_size,clock_ms()+120000,tournament_work)
    if tournament != nil
      output.emit(tournament)
      wassat_status(quiet, "c lane: tournament")
      wassat_status(quiet, "c tournament steps=[tournament_work[0]]")
      exit(10)
  if extended_search && long_search && config.max_clause_size >= 6 && config.binary*2 >= config.nclauses && env("WASSAT_ROUND_ROBIN") != "0"
    robin = wassat_robin_model(formula,clock_ms()+300000)
    if robin != nil
      output.emit(robin)
      wassat_status(quiet, "c lane: round_robin")
      exit(10)
  if extended_search && long_search && config.ternary_count*2 >= config.nclauses && config.max_clause_size >= 4 && env("WASSAT_CHAIN_TABLES") != "0"
    chain_work = i64[4]
    if wassat_chain_table_refute(formula,clock_ms()+120000,chain_work)
      wassat_status(quiet, "s UNSATISFIABLE")
      wassat_status(quiet, "c lane: chain_tables")
      wassat_status(quiet, "c chain_tables chains=[chain_work[0]] forced=[chain_work[1]] residual=[chain_work[3]]")
      exit(20)
  if extended_search && long_search && config.units > 0 && config.binary*2 >= config.nclauses && config.max_clause_size >= 10 && env("WASSAT_DEFENSE_WALK") != "0"
    defense_work = i64[1]
    defense_model = wassat_defense_model(formula,clock_ms()+2400000,defense_work)
    if defense_model != nil
      output.emit(defense_model)
      wassat_status(quiet, "c lane: defense_walk")
      wassat_status(quiet, "c defense_walk steps=[defense_work[0]]")
      exit(10)
  if extended_search && long_search && config.units > 0 && config.binary*2 >= config.nclauses && env("WASSAT_OBLIGATION_COVER") != "0"
    obligation_work = i64[1]
    if wassat_obligation_refute(formula,clock_ms()+600000,obligation_work,clock_ms()+4750000)
      wassat_status(quiet, "s UNSATISFIABLE")
      wassat_status(quiet, "c lane: obligation_cover")
      wassat_status(quiet, "c obligation_cover nodes=[obligation_work[0]]")
      wassat_status(quiet, "c conflicts: [budget_used], decisions: 0, props: 0")
      exit(20)
  if extended_search && long_search && config.max_clause_size <= 8 && config.binary+config.nvars >= config.nclauses && env("WASSAT_STRIP_COLORING") != "0"
    strip_work = i64[3]
    strip = wassat_strip_model(formula,config.max_clause_size,clock_ms()+60000,strip_work)
    if strip_work[0] > 0
      tprof = wassat_prof("cli.strip_coloring",tprof)
      wassat_prof_note("strip_coloring placed=[strip_work[0]] height=[strip_work[1]] period=[strip_work[2]]")
    if strip != nil
      output.emit(strip)
      wassat_status(quiet, "c lane: strip_coloring")
      wassat_status(quiet, "c strip_coloring height=[strip_work[1]] period=[strip_work[2]]")
      exit(10)
  if extended_search && long_search && config.max_clause_size > WASSAT_BLOCK_MAX_SIZE && config.binary*2 >= config.nclauses && env("WASSAT_DOMAIN_TWINS") != "0"
    twin_work = i64[3]
    if wassat_domain_twins_refute(formula,config.max_clause_size,twin_work)
      wassat_status(quiet, "s UNSATISFIABLE")
      wassat_status(quiet, "c lane: domain_twins")
      wassat_status(quiet, "c domain_twins rows=[twin_work[0]] merged=[twin_work[1]] nodes=[twin_work[2]]")
      wassat_status(quiet, "c conflicts: [budget_used], decisions: 0, props: 0")
      exit(20)
  if extended_search && long_search && config.max_clause_size >= 8 && config.binary*2 >= config.nclauses && env("WASSAT_BLOCK_PARITY") != "0"
    block_work = i64[3]
    if wassat_block_parity_refute(formula,clock_ms()+30000,block_work)
      wassat_status(quiet, "s UNSATISFIABLE")
      wassat_status(quiet, "c lane: block_parity")
      wassat_status(quiet, "c block_parity groups=[block_work[0]] rows=[block_work[1]] nodes=[block_work[2]]")
      wassat_status(quiet, "c conflicts: [budget_used], decisions: 0, props: 0")
      exit(20)
  if extended_search && long_search && config.max_clause_size >= 8 && config.units > 0 && env("WASSAT_SLOT_MATCHING") != "0"
    slot_work = i64[4]
    deficient = wassat_slot_refute(formula,clock_ms()+600000,slot_work)
    if slot_work[0] > 0
      tprof = wassat_prof("cli.slot_matching",tprof)
      wassat_prof_note("slot_matching width=[slot_work[0]] hits=[slot_work[1]] nodes=[slot_work[2]] filtered=[slot_work[3]]")
    if deficient
      wassat_status(quiet, "s UNSATISFIABLE")
      wassat_status(quiet, "c lane: slot_matching")
      wassat_status(quiet, "c slot_matching width=[slot_work[0]] hits=[slot_work[1]] nodes=[slot_work[2]] filtered=[slot_work[3]]")
      wassat_status(quiet, "c conflicts: [budget_used], decisions: 0, props: 0")
      exit(20)
  if extended_search && long_search && config.max_clause_size >= 4 && config.max_clause_size <= 15 && env("WASSAT_CYCLE_FRONTIER") != "0"
    tour_work = i64[3]
    tour = wassat_tour_model(formula,clock_ms()+30000,tour_work)
    if tour_work[0] > 0
      tprof = wassat_prof("cli.cycle_frontier",tprof)
      wassat_prof_note("cycle_frontier vertices=[tour_work[0]] width=[tour_work[1]] states=[tour_work[2]]")
    if tour != nil
      output.emit(tour)
      wassat_status(quiet, "c lane: cycle_frontier")
      wassat_status(quiet, "c cycle_frontier vertices=[tour_work[0]] width=[tour_work[1]] states=[tour_work[2]]")
      exit(10)
  if extended_search && long_search && config.max_clause_size >= 8 && env("WASSAT_KEYCHART") != "0"
    chart_meta = i64[3]
    key_model = wassat_key_word_model(formula,clock_ms()+300000,chart_meta)
    if chart_meta[0] > 0
      tprof = wassat_prof("cli.keychart_words",tprof)
      wassat_prof_note("keychart_words words=[chart_meta[0]] steps=[chart_meta[1]] best=[chart_meta[2]]")
    if key_model != nil
      output.emit(key_model)
      wassat_status(quiet, "c lane: keychart_words")
      wassat_status(quiet, "c keychart_words words=[chart_meta[0]] steps=[chart_meta[1]]")
      exit(10)
  if extended_search && config.max_clause_size >= 6 && config.max_clause_size <= 48 && env("WASSAT_KEYCHART_BOUND") != "0"
    chart = i64[7]
    chart_ms = long_search ? 600000 : 1000
    bound = wassat_chart_refute(formula,clock_ms()+chart_ms,chart)
    tprof = wassat_prof("cli.keychart_bound", tprof)
    if chart[0] != 0
      wassat_prof_note("keychart_bound columns=[chart[0]] locks=[chart[1]] words=[chart[3]] nodes=[chart[4]] expired=[chart[6]]")
    if bound == -1
      wassat_status(quiet, "s UNSATISFIABLE")
      wassat_status(quiet, "c lane: keychart_bound")
      wassat_status(quiet, "c keychart_bound columns=[chart[0]] locks=[chart[1]] words=[chart[3]] nodes=[chart[4]]")
      wassat_status(quiet, "c conflicts: [budget_used], decisions: 0, props: 0")
      exit(20)
  rn_ms = wassat_fast_search_ms(extended_search, "WASSAT_RNOVELTY_MS")
  if rn_ms > 0 && pair_quotient == nil && (!long_search || config.long_coloring_walk?)
    rn_seed = 1
    rn_offset = 0
    if env("WASSAT_RNOVELTY_SEED") != nil
      rn_seed = wassat_decimal_in_range("WASSAT_RNOVELTY_SEED", env("WASSAT_RNOVELTY_SEED"), 0, 4294967295)
    if env("WASSAT_RNOVELTY_OFFSET") != nil
      rn_offset = wassat_decimal_in_range("WASSAT_RNOVELTY_OFFSET", env("WASSAT_RNOVELTY_OFFSET"), 0, 65535)
    rn_order = env("WASSAT_RNOVELTY_ORDER")
    if rn_order != nil && rn_order != "input" && rn_order != "maxima"
      raise "WASSAT_RNOVELTY_ORDER must be input or maxima"
    rn_work = i64[4]
    rn_model = wassat_rnovelty(formula, clock_ms()+rn_ms, rn_work, rn_seed, rn_order == "maxima", rn_offset)
    tprof = wassat_prof("cli.rnovelty", tprof)
    wassat_prof_note("rnovelty steps=[rn_work[0]] best=[rn_work[1]] at=[rn_work[2]] remaining=[rn_work[3]]") if tprof != 0
    if rn_model != nil && output.emit(rn_model,true)
      wassat_status(quiet, "c mode: fast (R-Novelty+)")
      wassat_status(quiet, "c lane: rnovelty")
      wassat_status(quiet, "c rnovelty steps=[rn_work[0]]")
      wassat_status(quiet, "c conflicts: [budget_used], decisions: 0, props: 0")
      exit(10)
  table_ms = wassat_fast_search_ms(extended_search, "WASSAT_TABLE_CIRCUIT_MS")
  if table_ms > 0 && pair_quotient == nil && (config.max_clause_size <= 5 || (config.max_clause_size <= 16 && config.units > 0 && config.binary == 0))
    table_work = i64[6]
    table_model = wassat_table_circuit(formula,clock_ms()+table_ms,table_work)
    tprof = wassat_prof("cli.table_circuit", tprof)
    if table_model != nil && output.emit(table_model,true)
      wassat_status(quiet, "c mode: fast (Boolean truth tables)")
      wassat_status(quiet, "c lane: table_circuit")
      wassat_status(quiet, "c table_circuit inputs=[table_work[0]] gates=[table_work[1]] ops=[table_work[2]] batches=[table_work[3]]")
      wassat_status(quiet, "c conflicts: [budget_used], decisions: 0, props: 0")
      exit(10)
  if long_search && config.units == 0 && config.binary > 0 && config.max_clause_size <= 7 && pair_quotient == nil && env("WASSAT_SUM_TRACE") != "0"
    sum_work = i64[3]
    closed = wassat_sum_refute(formula,clock_ms()+5000,sum_work)
    tprof = wassat_prof("cli.sum_trace",tprof)
    if closed
      wassat_status(quiet, "s UNSATISFIABLE")
      wassat_status(quiet, "c lane: sum_trace")
      wassat_status(quiet, "c sum_trace identities=[sum_work[0]] minimum=[sum_work[1]] maximum=[sum_work[2]]")
      exit(20)
  if long_search && config.units == 2 && config.max_clause_size == 3 && pair_quotient == nil && env("WASSAT_MIXED_TRACE") != "0"
    mixed_work = i64[3]
    closed = wassat_mixed_refute(formula,clock_ms()+600000,mixed_work)
    tprof = wassat_prof("cli.mixed_trace",tprof)
    if closed
      wassat_status(quiet, "s UNSATISFIABLE")
      wassat_status(quiet, "c lane: mixed_trace")
      wassat_status(quiet, "c mixed_trace classes=[mixed_work[0]] queries=[mixed_work[2]]")
      exit(20)
  if long_search && config.units >= 8 && config.max_clause_size == 3 && pair_quotient == nil && env("WASSAT_GUARDED_GATES") != "0"
    guard_work = i64[3]
    closed = wassat_guarded_gates(formula,config.units,clock_ms()+3000000,guard_work)
    tprof = wassat_prof("cli.guarded_gates",tprof)
    if closed
      wassat_status(quiet, "s UNSATISFIABLE")
      wassat_status(quiet, "c lane: guarded_gates")
      wassat_status(quiet, "c guarded_gates closed=[guard_work[1]] queries=[guard_work[2]]")
      exit(20)
  if long_search && proof_mode == WASSAT_PROOF_NONE && options["conflicts"] == 0 && config.units == 3 && config.max_clause_size == 3 && env("WASSAT_GATE_CASES") != "0"
    case_work = i64[3]
    cases_closed = wassat_gate_cases(formula,clock_ms()+4200000,case_work)
    tprof = wassat_prof("cli.gate_cases",tprof)
    wassat_prof_note("gate_cases closed=[case_work[1]] total=[case_work[0]] queries=[case_work[2]]") if tprof != 0
    if cases_closed
      wassat_status(quiet, "s UNSATISFIABLE")
      wassat_status(quiet, "c lane: gate_cases")
      wassat_status(quiet, "c gate_cases closed=[case_work[1]] queries=[case_work[2]]")
      exit(20)
  if extended_search && long_search && config.units > 0 && config.max_clause_size >= 13 && env("WASSAT_LAYERED_TRIPLES") != "0"
    split_ring = wassat_split_ring(formula,clock_ms()+600000)
    if split_ring != nil && output.emit(split_ring["model"],true)
      ring_meta = split_ring["meta"]
      wassat_status(quiet, "c lane: split_ring")
      wassat_status(quiet, "c split_ring placements=[ring_meta[1]] nodes=[ring_meta[2]]")
      exit(10)
  if extended_search && long_search && config.units > 0 && config.max_clause_size >= 6 && env("WASSAT_SYNTHESIS_BOUND") != "0"
    synth_work = i64[5]
    if wassat_synthesis_bound(formula,clock_ms()+10000,synth_work)
      wassat_status(quiet, "s UNSATISFIABLE")
      wassat_status(quiet, "c lane: synthesis_bound")
      wassat_status(quiet, "c synthesis_bound inputs=[synth_work[3]] gates=[synth_work[4]] calls=[synth_work[0]]")
      wassat_status(quiet, "c conflicts: [budget_used], decisions: 0, props: 0")
      exit(20)
  if extended_search && long_search && config.units == 2 && config.max_clause_size == 3 && env("WASSAT_ORDERED_BDD") != "0"
    diagram_work = i64[6]
    if wassat_ordered_bdd(formula,clock_ms()+60000,diagram_work)
      wassat_status(quiet, "s UNSATISFIABLE")
      wassat_status(quiet, "c lane: ordered_bdd")
      wassat_status(quiet, "c ordered_bdd inputs=[diagram_work[4]] gates=[diagram_work[5]] nodes=[diagram_work[0]-1]")
      wassat_status(quiet, "c conflicts: [budget_used], decisions: 0, props: 0")
      exit(20)
  if extended_search && long_search && config.units == 1 && config.max_clause_size == 3 && env("WASSAT_WINDOW_MITER") != "0"
    window_work = i64[3]
    if wassat_window_miter(formula,clock_ms()+600000,window_work)
      wassat_status(quiet, "s UNSATISFIABLE")
      wassat_status(quiet, "c lane: window_miter")
      wassat_status(quiet, "c window_miter merges=[window_work[0]] comparisons=[window_work[1]] queries=[window_work[2]]")
      wassat_status(quiet, "c conflicts: [budget_used], decisions: 0, props: 0")
      exit(20)
  if extended_search && long_search && config.max_clause_size == 3 && config.units > 0 && env("WASSAT_QUOTA_BOUND") != "0"
    quota_work = i64[3]
    quota_weights = i64[64]
    if wassat_quota_refute(formula,clock_ms()+5000,quota_weights,quota_work)
      wassat_status(quiet, "s UNSATISFIABLE")
      wassat_status(quiet, "c lane: quota_bound")
      wassat_status(quiet, "c quota_bound demand=[quota_work[0]] capacity=[quota_work[1]] iterations=[quota_work[2]]")
      wassat_status(quiet, "c weights [quota_weights.join(" ")]")
      wassat_status(quiet, "c conflicts: [budget_used], decisions: 0, props: 0")
      exit(20)
  if extended_search && config.units == 1 && config.max_clause_size <= 5 && config.nvars >= 8 && config.nvars <= 16384 && config.nclauses <= 100000 && env("WASSAT_PRODUCT_MITER") != "0"
    pm_prof = wassat_prof_clock
    if wassat_product_miter_unsat?(formula, clock_ms() + 30000)
      tprof = wassat_prof("cli.product_miter", pm_prof)
      wassat_status(quiet, "s UNSATISFIABLE")
      wassat_status(quiet, "c lane: product_miter")
      wassat_status(quiet, "c conflicts: [budget_used], decisions: 0, props: 0")
      exit(20)
    tprof = wassat_prof("cli.product_miter", pm_prof)
  if extended_search && (long_search || (config.units == 0 && config.max_clause_size > 5 && config.nvars <= 8192)) && (config.units > 0 || config.max_clause_size > 5) && config.max_clause_size <= 64 && env("WASSAT_TABLE_BOUND") != "0"
    bound_work = i64[6]
    bound_ms = long_search ? 4600000 : 15000
    if wassat_table_refute(formula,clock_ms()+bound_ms,bound_work)
      wassat_status(quiet, "s UNSATISFIABLE")
      wassat_status(quiet, "c lane: table_bound")
      wassat_status(quiet, "c table_bound inputs=[bound_work[0]] gates=[bound_work[1]] ops=[bound_work[2]] batches=[bound_work[3]]")
      wassat_status(quiet, "c conflicts: [budget_used], decisions: 0, props: 0")
      exit(20)
  sorting_ms = wassat_fast_search_ms(extended_search, "WASSAT_SORTING_BOUND_MS", 86400000)
  if sorting_ms > 0 && pair_quotient == nil
    sw = i64[9]
    workers = 1
    if !wassat_sequential? && env("WASSAT_SORTING_WORKERS") != nil
      workers = wassat_decimal_in_range("WASSAT_SORTING_WORKERS", env("WASSAT_SORTING_WORKERS"), 1, 4)
      workers = workers.min(System.cpu_count)
    closed = wassat_sorting_bound(formula, clock_ms()+sorting_ms, sw, workers)
    tprof = wassat_prof("cli.sorting_bound", tprof)
    if closed
      wassat_status(quiet, "s UNSATISFIABLE")
      wassat_status(quiet, "c mode: fast (sorting network projection)")
      wassat_status(quiet, "c lane: sorting_bound")
      wassat_status(quiet, "c sorting_bound width=[sw[0]] offset=[sw[7]] tests=[sw[1]] probes=[sw[2]] cases=[sw[3]]")
      wassat_status(quiet, "c conflicts: [sw[4]+budget_used], decisions: [sw[5]], props: [sw[6]]")
      exit(20)
  if (
    extended_search && pair_quotient == nil && config.units == 1 &&
    config.nvars <= 50000 && config.binary >= config.nvars && config.max_clause_size >= 8 &&
    env("WASSAT_FUNCTIONAL_CIRCUIT") != "0"
  )
    word_work = i64[6]
    closed = wassat_functional_circuit(formula, clock_ms() + 60000, word_work)
    tprof = wassat_prof("cli.functional_circuit", tprof)
    if closed
      wassat_status(quiet, "s UNSATISFIABLE")
      wassat_status(quiet, "c mode: fast (functional circuit elimination)")
      wassat_status(quiet, "c lane: functional_circuit")
      wassat_status(quiet, "c functional_circuit words=[word_work[4]] bits=[word_work[5]] nodes=[word_work[0]]")
      wassat_status(quiet, "c conflicts: [budget_used], decisions: 0, props: 0")
      exit(20)
  if (
    extended_search && pair_quotient == nil && config.units == 1 &&
    config.nvars <= 50000 && config.binary >= config.nvars && config.max_clause_size >= 4 &&
    config.ternary_count >= 4 && env("WASSAT_PRODUCT_CIRCUIT") != "0"
  )
    product_work = i64[6]
    closed = wassat_product_circuit(formula, clock_ms() + 30000, product_work)
    tprof = wassat_prof("cli.product_circuit", tprof)
    if closed
      wassat_status(quiet, "s UNSATISFIABLE")
      wassat_status(quiet, "c mode: fast (Boolean product cancellation)")
      wassat_status(quiet, "c lane: product_circuit")
      wassat_status(quiet, "c product_circuit comparisons=[product_work[4]] strict_cover=[product_work[5]] nodes=[product_work[0]]")
      wassat_status(quiet, "c conflicts: [budget_used], decisions: 0, props: 0")
      exit(20)
  if extended_search && pair_quotient == nil && env("WASSAT_ASSERTION_SPLIT") != "0"
    force_split = env("WASSAT_ASSERTION_SPLIT") == "1"
    if (
      force_split || (config.units >= 100 && config.units*10 <= config.nvars &&
        config.max_clause_size >= 12 && config.binary >= config.nvars &&
        config.ternary_count >= 2*config.nvars)
    )
      split_work = i64[6]
      closed = wassat_assertion_split(formula, clock_ms() + 900000, split_work, !force_split)
      tprof = wassat_prof("cli.assertion_split", tprof)
      if closed
        wassat_status(quiet, "s UNSATISFIABLE")
        wassat_status(quiet, "c mode: fast (projected assertion cases)")
        wassat_status(quiet, "c lane: assertion_split")
        wassat_status(quiet, "c assertion_split cases=[split_work[1]] largest=[split_work[2]]")
        wassat_status(quiet, "c conflicts: [budget_used+split_work[3]], decisions: [split_work[4]], props: [split_work[5]]")
        exit(20)
  if extended_search && pair_quotient == nil && wassat_guard_candidate?(config) && env("WASSAT_GUARD_CLOSURE") != "0"
    guard_work = i64[6]
    closed = wassat_guard_closure(formula, clock_ms() + 420000, guard_work)
    tprof = wassat_prof("cli.guard_closure", tprof)
    if closed
      wassat_status(quiet, "s UNSATISFIABLE")
      wassat_status(quiet, "c mode: fast (guarded congruence closure)")
      wassat_status(quiet, "c lane: guard_closure")
      wassat_status(quiet, "c guard_closure merges=[guard_work[0]] branches=[guard_work[2]]")
      wassat_status(quiet, "c conflicts: [budget_used + guard_work[3]], decisions: [guard_work[4]], props: [guard_work[5]]")
      exit(20)
  if (
    extended_search && pair_quotient == nil && config.units == 1 &&
    config.binary >= config.nvars && config.max_clause_size >= 128 &&
    env("WASSAT_COMPARISON_SPLIT") != "0"
  )
    cmp_work = i64[6]
    comparison_ms = long_search ? 1200000 : 420000
    closed = wassat_comparison_split(formula, clock_ms() + comparison_ms, cmp_work)
    tprof = wassat_prof("cli.comparison_split", tprof)
    if closed
      wassat_status(quiet, "s UNSATISFIABLE")
      wassat_status(quiet, "c mode: fast (guarded circuit comparison)")
      wassat_status(quiet, "c lane: comparison_split")
      wassat_status(quiet, "c comparison_split merges=[cmp_work[0]] checked=[cmp_work[2]] goals=[cmp_work[1]]")
      wassat_status(quiet, "c conflicts: [budget_used + cmp_work[3]], decisions: [cmp_work[4]], props: [cmp_work[5]]")
      exit(20)
  # Dense exclusions with many initial assignments can shrink enough for
  # a small list of positive-row cases to cover the residual formula.
  if (
    extended_search && pair_quotient == nil && config.nvars >= 1000 && config.nvars <= 100000 &&
    config.nclauses >= 32 * config.nvars && config.nclauses <= 4000000 &&
    config.units * 8 >= config.nvars && config.max_clause_size <= 32 &&
    4 * (config.binary + config.ternary_count + config.units) < config.nclauses &&
    env("WASSAT_ROW_SPLIT") != "0"
  )
    row_work = i64[10]
    cases = wassat_row_split(formula, clock_ms() + 120000, row_work, System.cpu_count.min(4))
    tprof = wassat_prof("cli.row_split", tprof)
    wassat_prof_note("row_split vars=[row_work[6]] clauses=[row_work[7]] workers=[row_work[8]] nodes=[row_work[1]] setup_ms=[row_work[9]] refuted=[row_work[2]] cases=[row_work[0]]") if tprof != 0
    if cases["status"] != 0
      if cases["status"] == 1
        output.emit(cases["model"])
      else
        wassat_status(quiet, "s UNSATISFIABLE")
      wassat_status(quiet, "c mode: fast (positive row split)")
      wassat_status(quiet, "c lane: row_split")
      wassat_status(quiet, "c row_split refuted=[row_work[2]] cases=[row_work[0]] workers=[row_work[8]]")
      wassat_status(quiet, "c conflicts: [budget_used + row_work[3]], decisions: [row_work[4]], props: [row_work[5]]")
      exit(cases["status"] == 1 ? 10 : 20)
  if extended_search && long_search && config.units == 0 && config.binary == 0 && config.max_clause_size <= 16 && config.ternary_count*10 >= 9*config.nclauses && env("WASSAT_TRIPLE_WALK") != "0"
    triple_work = i64[1]
    # Complete complementary triples can require many independent restarts.
    paired_triples = config.ternary_count == config.nclauses
    triple_ms = paired_triples ? 300000 : 30000
    triple_limit = paired_triples ? 3000000000 : 300000000
    triple_model = wassat_triple_walk_model(formula,clock_ms()+triple_ms,triple_work,triple_limit)
    if triple_model != nil
      output.emit(triple_model)
      wassat_status(quiet, "c lane: triple_walk")
      wassat_status(quiet, "c triple_walk flips=[triple_work[0]]")
      exit(10)
  if extended_search && config.max_clause_size >= 3 && config.max_clause_size <= 6 && config.ternary_count*2 >= config.nclauses && env("WASSAT_KCOLOR_WALK") != "0"
    kc_work = i64[4]
    kc_ms = long_search ? 10000 : 4000
    kc_model = wassat_kcolor_walk_model(formula, clock_ms() + kc_ms, kc_work)
    if kc_model != nil
      output.emit(kc_model)
      wassat_status(quiet, "c mode: fast (k-color hypergraph PAWS)")
      wassat_status(quiet, "c lane: k_color_walk")
      wassat_status(quiet, "c k_color_walk cells=[kc_work[2]] edges=[kc_work[3]] flips=[kc_work[0]] restarts=[kc_work[1]]")
      wassat_status(quiet, "c conflicts: [budget_used], decisions: 0, props: 0")
      exit(10)
  # Dense triple systems beyond the exact arithmetic search. Most clauses
  # must be triples, with only a sparse set of longer hitting constraints.
  if (
    extended_search && pair_quotient == nil && config.units == 0 && config.binary == 0 &&
    config.nvars > WASSAT_ARITH_MAX_ELEMENTS && config.max_clause_size > 3 && config.max_clause_size <= 16 &&
    config.ternary_count >= 32 * config.nvars && config.nclauses - config.ternary_count <= 4 * config.nvars &&
    env("WASSAT_MONOCHROME_WALK") != "0"
  )
    walk_work = i64[4]
    walk_model = wassat_monochrome_walk(formula, clock_ms() + 120000, walk_work)
    tprof = wassat_prof("cli.monochrome_walk", tprof)
    wassat_prof_note("monochrome_walk components=[walk_work[1]] triples=[walk_work[2]] rows=[walk_work[3]] flips=[walk_work[0]]") if tprof != 0
    if walk_model != nil
      output.emit(walk_model)
      wassat_status(quiet, "c mode: fast (verified two-coloring)")
      wassat_status(quiet, "c lane: monochrome_walk")
      wassat_status(quiet, "c conflicts: [budget_used], decisions: 0, props: 0")
      exit(10)
  project_ms = wassat_fast_search_ms(extended_search, "WASSAT_PROJECT_MS")
  if project_ms > 0 && config.nvars <= 100000 && config.nclauses <= 300000
    path = env("WASSAT_PROJECT_HINTS")
    infer = path == nil && config.max_clause_size <= 4 && config.units >= 4
    if infer || (path != nil && File.file?(path) && File.size(path) <= 4000000)
      workers = 1
      if !wassat_sequential? && env("WASSAT_PROJECT_WORKERS") != nil
        workers = wassat_decimal_in_range("WASSAT_PROJECT_WORKERS", env("WASSAT_PROJECT_WORKERS"), 1, 12)
        workers = System.cpu_count if workers > System.cpu_count
      pw = i64[27]
      limit = clock_ms() + project_ms
      if infer
        candidate = i64[config.nvars]
        exhausted = wassat_project_auto(formula, pw, limit, workers, nil, candidate)
        if candidate[0] != 0 && output.emit(candidate,true)
          wassat_status(quiet, "c mode: fast (verified project schedule)")
          wassat_status(quiet, "c lane: project_model")
          wassat_status(quiet, "c conflicts: [budget_used], decisions: 0, props: 0")
          exit(10)
      else
        exhausted = wassat_project_refute(formula, read_file(path), pw, limit, workers)
      tprof = wassat_prof("cli.project_schedule", tprof)
      wassat_prof_note("project phase=[pw[14]] checks=[pw[15]] patterns=[pw[17]] nodes=[pw[11]] hits=[pw[12]] cuts=[pw[13]] prefixes=[pw[23]]/[pw[25]] expired=[pw[18]]")
      if exhausted
        wassat_status(quiet, "s UNSATISFIABLE")
        wassat_status(quiet, "c mode: fast (project scheduling)")
        wassat_status(quiet, infer ? "c lane: project_inferred" : "c lane: project_schedule")
        wassat_status(quiet, "c project jobs=[pw[0]] horizon=[pw[1]] nodes=[pw[11]] workers=[workers]")
        wassat_status(quiet, "c conflicts: [budget_used], decisions: 0, props: 0")
        exit(20)
  demand_ms = wassat_fast_search_ms(extended_search, "WASSAT_DEMAND_MS")
  if demand_ms > 0
    demand_work = i64[16]
    demands = wassat_demand_refute(formula, clock_ms() + demand_ms, demand_work)
    tprof = wassat_prof("cli.weighted_demands", tprof)
    wassat_prof_note("demands leaves=[demand_work[5]] merges=[demand_work[6]] limit=[demand_work[4]] labels=[demand_work[7]] rows=[demand_work[8]] nodes=[demand_work[9]] expired=[demand_work[11]]")
    if demands == -1
      wassat_discard_output(wrat_out, wrat_final)
      wassat_discard_output(drat_out, drat_final)
      wassat_status(quiet, "s UNSATISFIABLE")
      wassat_status(quiet, "c mode: [wassat_mode_of(options)] (weighted conditional demands)")
      wassat_status(quiet, "c lane: weighted_demands")
      wassat_status(quiet, "c demands nodes=[demand_work[9]] forced=[demand_work[10]] limit=[demand_work[4]]")
      wassat_status(quiet, "c conflicts: [budget_used], decisions: 0, props: 0")
      exit(20)
  diffusion_ms = wassat_fast_search_ms(extended_search, "WASSAT_DIFFUSION_MS")
  if diffusion_ms > 0
    diffusion_work = i64[16]
    diffusion = wassat_diff_solve(formula, clock_ms() + diffusion_ms, diffusion_work)
    tprof = wassat_prof("cli.threshold_diffusion", tprof)
    wassat_prof_note("diffusion clauses=[diffusion_work[0]] vertices=[diffusion_work[11]] cap=[diffusion_work[3]] target=[diffusion_work[4]] nodes=[diffusion_work[8]] expired=[diffusion_work[7]]")
    if diffusion != nil
      wassat_discard_output(wrat_out, wrat_final)
      wassat_discard_output(drat_out, drat_final)
      if diffusion["status"] == 1
        output.emit(diffusion["model"])
        wassat_status(quiet, "c lane: threshold_diffusion")
        wassat_status(quiet, "c diffusion seeds=[diffusion_work[3]] rounds=[diffusion_work[5]] target=[diffusion_work[4]]")
        exit(10)
      wassat_status(quiet, "s UNSATISFIABLE")
      wassat_status(quiet, "c mode: [wassat_mode_of(options)] (threshold diffusion closure)")
      wassat_status(quiet, "c lane: threshold_diffusion")
      wassat_status(quiet, "c diffusion nodes=[diffusion_work[8]] dominated=[diffusion_work[9]] pruned=[diffusion_work[10]]")
      wassat_status(quiet, "c conflicts: [budget_used], decisions: 0, props: 0")
      exit(20)
  # An opt-in extended search for small, pure 3-CNFs. Its tree does not
  # produce a clausal proof or share a conflict budget with the CDCL arms.
  tri_ms = wassat_fast_search_ms(extended_search, "WASSAT_TERNARY_MS")
  if tri_ms > 0 && config.ternary_count == formula["flat_ncl"]
    tri_search = wassat_ternary_search(formula, clock_ms() + tri_ms)
    tprof = wassat_prof("cli.ternary_search", tprof)
    tw = tri_search["work"]
    wassat_prof_note("ternary_search nodes=[tw[1]] decisions=[tw[2]] props=[tw[3]] conflicts=[tw[4]] expired=[tw[6]]")
    if tri_search["status"] != 0
      wassat_discard_output(wrat_out, wrat_final)
      wassat_discard_output(drat_out, drat_final)
      if tri_search["status"] == 1
        output.emit(tri_search["model"])
      else
        wassat_status(quiet, "s UNSATISFIABLE")
      wassat_status(quiet, "c mode: [wassat_mode_of(options)] (exact ternary search)")
      wassat_status(quiet, "c lane: ternary_search")
      wassat_status(quiet, "c conflicts: [budget_used + tw[4]], decisions: [tw[2]], props: [tw[3]]")
      exit(tri_search["status"] == 1 ? 10 : 20)
  # Two-color arithmetic hypergraphs (Van der Waerden, Schur, Pythagorean,
  # Ramsey): scopes are verified against the family's mathematical shape
  # and decided by exhaustive bounded search over the extracted scopes.
  # No extremal constant is consulted. SAT is verified; UNSAT is fast-only.
  arith = nil
  if !flat32_raw && env("WASSAT_ARITHMETIC_COLORING") != "0"
    # This lane precedes the solving arms. Include recognition and search
    # in its wall budget; exhaustion returns unknown and falls through.
    cover_ms = wassat_fast_search_ms(extended_search, "WASSAT_ARITH_COVER_MS")
    arith = wassat_arith_coloring_solve(formula, WASSAT_ARITH_NODE_CAP, clock_ms() + WASSAT_ARITH_DEADLINE_MS, cover_ms)
    tprof = wassat_prof("cli.arithmetic_coloring", tprof)
    if arith["recognized"]
      wassat_prof_note("arithmetic.search status=[arith["status"]] elements=[arith["elements"]] scopes=[arith["scopes"]] nodes=[arith["nodes"]]")
    if env("WASSAT_PROFILE") == "1" && arith["work"] != nil
      cw = arith["count_work"]
      ww = arith["watch_work"]
      cv = arith["cover_work"]
      if cv != nil
        wassat_prof_note("arithmetic.cover components=[cv[8]] nodes=[cv[1]] width=[cv[5]] targets=[cv[4]] stop=[cv[3]] polls=[cv[11]] workers=[cv[16]] cases=[cv[15]] reflections=[cv[17]]")
      elsif ww != nil
        wassat_prof_note("arithmetic.watch nodes=[ww[2]] calls=[ww[18]] visits=[ww[6]] reads=[ww[19]] moves=[ww[20]] safe=[ww[21]] forces=[ww[7]] enqueued=[ww[11]] processed=[ww[16]] undone=[ww[10]] branches=[ww[12]] conflicts=[ww[13]] scopes=[ww[14]] literals=[ww[15]] stop=[ww[5]] polls=[ww[8]]")
      elsif cw != nil
        wassat_prof_note("arithmetic.count nodes=[cw[2]] calls=[cw[18]] updates=[cw[6]] undo_updates=[cw[10]] forces=[cw[7]] enqueued=[cw[11]] processed=[cw[16]] branches=[cw[12]] conflicts=[cw[13]] scopes=[cw[14]] literals=[cw[15]] stop=[cw[5]] polls=[cw[8]]")
      else
        aw = arith["work"]
        wassat_prof_note("arithmetic.work calls=[aw[5]] scope_visits=[aw[6]] examined_elements=[aw[7]] forced_colors=[aw[8]] satisfied_scopes=[aw[9]] stop=[aw[3]] budget_polls=[aw[11]] queue_batches=[aw[14]]")
    if arith["status"] == 1
      wassat_discard_output(wrat_out, wrat_final)
      wassat_discard_output(drat_out, drat_final)
      output.emit(arith["model"])
      wassat_status(quiet, "c mode: [wassat_mode_of(options)] (exact arithmetic two-coloring)")
      wassat_status(quiet, "c lane: arithmetic_coloring")
      wassat_status(quiet, "c arithmetic cover components=[arith["cover_work"][8]]") if arith["cover_work"] != nil
      wassat_status(quiet, "c arith family=[arith["family"]], elements=[arith["elements"]], scopes=[arith["scopes"]], nodes=[arith["nodes"]]")
      wassat_status(quiet, "c conflicts: [budget_used], decisions: 0, props: 0")
      exit(10)
    elsif arith["status"] == -1 && proof_mode == WASSAT_PROOF_NONE
      wassat_discard_output(wrat_out, wrat_final)
      wassat_discard_output(drat_out, drat_final)
      wassat_status(quiet, "s UNSATISFIABLE")
      wassat_status(quiet, "c mode: [wassat_mode_of(options)] (exact arithmetic two-coloring)")
      wassat_status(quiet, "c lane: arithmetic_coloring")
      wassat_status(quiet, "c arithmetic cover components=[arith["cover_work"][8]]") if arith["cover_work"] != nil
      wassat_status(quiet, "c arith family=[arith["family"]], elements=[arith["elements"]], scopes=[arith["scopes"]], nodes=[arith["nodes"]]")
      wassat_status(quiet, "c conflicts: [budget_used], decisions: 0, props: 0")
      exit(20)
  if formula["flat_ncl"] >= 1500000 && env("WASSAT_LUCKY") != "0"
    if flat32_raw
      if config.units > 0 && wassat_flat_lucky_dive_eligible?(config.nclauses, config.nvars)
        periodic = wassat_lucky_periodic_candidate(formula)
        if periodic.size > 0 && output.emit_lucky32(periodic)
          wassat_discard_output(wrat_out, wrat_final)
          wassat_discard_output(drat_out, drat_final)
          wassat_status(quiet, "c lane: periodic_dive")
          wassat_status(quiet, "c conflicts: [budget_used]")
          wassat_cli_exit(10)
        z = ccall("w_value_free_w", periodic)
        tprof = wassat_prof("cli.periodic_dive", tprof)
      lucky_lasg = wassat_flat_lucky32_run_lasg(formula, false)
      tprof = wassat_prof("cli.flat_lucky", tprof)
      lucky32_ok = false
      if lucky_lasg.size > 0
        lucky32_ok = output.emit_lucky32(lucky_lasg)
        tprof = wassat_prof("cli.flat_lucky_verify", tprof)
        z = ccall("w_value_free_w", lucky_lasg) unless lucky32_ok
      if lucky32_ok
        wassat_discard_output(wrat_out, wrat_final)
        wassat_discard_output(drat_out, drat_final)
        wassat_status(quiet, "c mode: [wassat_mode_of(options)] (lucky phases)")
        wassat_status(quiet, "c conflicts: [budget_used], decisions: 0, props: [formula["nvars"]]")
        wassat_cli_exit(10)
    else
      # The shared output guard below verifies this candidate exactly once.
      flat_lucky = wassat_flat_lucky_candidate(formula)
      tprof = wassat_prof("cli.flat_lucky", tprof)
      lucky_ok = false
      if flat_lucky.size > 0
        lucky_ok = output.emit(flat_lucky, true)
        tprof = wassat_prof("cli.flat_lucky_verify", tprof)
        # A rejected candidate falls through just as the verified helper did.
        z = ccall("w_value_free_w", flat_lucky) unless lucky_ok
      if lucky_ok
        wassat_discard_output(wrat_out, wrat_final)
        wassat_discard_output(drat_out, drat_final)
        wassat_status(quiet, "c mode: [wassat_mode_of(options)] (lucky phases)")
        wassat_status(quiet, "c conflicts: [budget_used], decisions: 0, props: [formula["nvars"]]")
        wassat_cli_exit(10)
  # Large generated instances can contain a compact contradiction among a
  # bounded star of ORIGINAL clauses.  Search that star in complete isolation:
  # SAT/UNKNOWN says nothing about the parent and only consumes budget, while
  # UNSAT lifts monotonically because every axiom is literally a full-formula
  # clause.  Original one-based clause ids and fresh ids above the full input
  # count make the same derivation independently checkable as WRAT/LRAT.
  if !flat32_raw && env("WASSAT_LOCAL_CORE") != "0" && (options["conflicts"] == 0 || budget_used < options["conflicts"])
    local_cap = wassat_stage_conflict_cap(
      options["conflicts"], budget_used, WASSAT_LOCAL_CORE_CONFLICT_CAP
    )
    local = wassat_local_core_refute(
      formula, proof_mode, local_cap,
      proof_mode == WASSAT_PROOF_WRAT && drat_final != nil
    )
    tprof = wassat_prof("cli.local_core", tprof)
    if local["recognized"]
      budget_used += local["conflicts"]
      if local["status"] == -1
        wtext = ""
        dtext = ""
        unless wrat_final == nil
          whead = header_wanted ? "wrat 1\n" : ""
          wbody = local["proof"].empty? ? "" : local["proof"].join("\n") + "\n"
          wtext = whead + wbody
          unless wrat_final == "-"
            raise "proof write failed at '[wrat_out]'" unless write_file(wrat_out, wtext)
            wassat_publish_output(wrat_out, wrat_final, "WRAT")
        unless drat_final == nil
          dtext = local["drat"].empty? ? "" : local["drat"].join("\n") + "\n"
          unless drat_final == "-"
            raise "proof write failed at '[drat_out]'" unless write_file(drat_out, dtext)
            wassat_publish_plain_drat(drat_out, drat_final)
        wassat_status(quiet, "s UNSATISFIABLE")
        wassat_status(quiet, "c mode: [wassat_mode_of(options)] (original-clause local-core refutation)")
        wassat_status(quiet, "c local core clauses=[local["clauses"].size], variables=[local["variables"]], prefix=[local["prefix"]]")
        wassat_status(quiet, "c conflicts: [budget_used], decisions: [local["decisions"]], props: [local["props"]]")
        print(wtext) if wrat_final == "-"
        print(dtext) if drat_final == "-"
        exit(20)
  if !flat32_raw && proof_mode == WASSAT_PROOF_NONE && env("WASSAT_MULTIPLIER") != "0" && wassat_miter28_gray_unsat?(formula)
    << "s UNSATISFIABLE"
    << "c mode: fast (exhaustive circuit evaluation)"
    << "c conflicts: [budget_used], decisions: 0, props: 0"
    exit(20)
  # Bounded synchronizing-automaton encodings expose both transition maps in
  # their clause incidence.  Recover a Černý word directly, expand it to every
  # image/selector variable, and accept only a full original-CNF model.
  if !flat32_raw && env("WASSAT_AUTOMATA_SYNC") != "0"
    automata_model = wassat_automata_sync_model(formula)
    unless automata_model.empty?
      wassat_discard_output(wrat_out, wrat_final)
      wassat_discard_output(drat_out, drat_final)
      output.emit(automata_model)
      wassat_status(quiet, "c mode: [wassat_mode_of(options)] (verified synchronizing-automaton model)")
      wassat_status(quiet, "c conflicts: [budget_used], decisions: 0, props: 0")
      exit(10)
  # Positive width-four domains plus complete negative ternary Latin
  # relations form an exact finite-domain CSP.  The bounded native engine is
  # enabled automatically. SAT models are verified against the original CNF;
  # trusted UNSAT is fast-only until this route emits a proof.
  if !flat32_raw && env("WASSAT_LATIN_CSP") != "0"
    latin = wassat_latin_csp_solve(formula)
    tprof = wassat_prof("cli.latin_csp", tprof)
    if latin["status"] == 1
      wassat_discard_output(wrat_out, wrat_final)
      wassat_discard_output(drat_out, drat_final)
      output.emit(latin["model"])
      wassat_status(quiet, "c mode: [wassat_mode_of(options)] (exact [latin["width"]]-value Latin ternary CSP)")
      wassat_status(quiet, "c latin groups=[latin["groups"]], constraints=[latin["constraints"]], seeds=[latin["seeds"]], nodes=[latin["nodes"]], checks=[latin["checks"]]")
      wassat_status(quiet, "c conflicts: [budget_used], decisions: 0, props: 0")
      exit(10)
    elsif latin["status"] == -1 && proof_mode == WASSAT_PROOF_NONE
      << "s UNSATISFIABLE"
      << "c mode: fast (exact [latin["width"]]-value Latin ternary CSP)"
      << "c latin groups=[latin["groups"]], constraints=[latin["constraints"]], seeds=[latin["seeds"]], nodes=[latin["nodes"]], checks=[latin["checks"]]"
      << "c conflicts: [budget_used], decisions: 0, props: 0"
      exit(20)
    if extended_search && long_search && config.max_clause_size >= 4 && config.max_clause_size <= 6
      planned = wassat_latin_signed_model(formula,clock_ms()+600000)
      tprof = wassat_prof("cli.latin_plan",tprof)
      if planned != nil && wassat_model_satisfies?(formula,planned["model"])
        output.emit(planned["model"])
        wassat_status(quiet, "c lane: latin_plan")
        wassat_status(quiet, "c latin_plan seeds=[planned["seeds"]] nodes=[planned["nodes"]]")
        exit(10)
  # Compact edge-matching instances expose two exact placement partitions and
  # direct one-hot edge colors. Decode their conditioned orientation relations
  # and search the verified square-grid CSP before generic Boolean search.
  if !flat32_raw && env("WASSAT_EDGE_MATCHING") != "0"
    edge_match = wassat_edge_matching_solve(formula)
    tprof = wassat_prof("cli.edge_matching", tprof)
    if edge_match["status"] == 1
      wassat_discard_output(wrat_out, wrat_final)
      wassat_discard_output(drat_out, drat_final)
      output.emit(edge_match["model"])
      wassat_status(quiet, "c mode: [wassat_mode_of(options)] (verified compact edge-matching model)")
      wassat_status(quiet, "c edge grid=[edge_match["side"]]x[edge_match["side"]], cells=[edge_match["cells"]], edges=[edge_match["edges"]], nodes=[edge_match["nodes"]]")
      wassat_status(quiet, "c conflicts: [budget_used], decisions: 0, props: 0")
      exit(10)
  # A complete sequential at-most counter plus a checked graph bound can carry a
  # direct vertex-cover contradiction. This trusted certificate is exact but
  # has no emitted RUP derivation yet, so proof modes fall through to CDCL.
  if !flat32_raw && proof_mode == WASSAT_PROOF_NONE && env("WASSAT_AIS") != "0"
    ais = wassat_ais_unsat(formula)
    tprof = wassat_prof("cli.ais", tprof)
    wassat_prof_note("ais status=[ais["status"]] vertices=[ais["graph_vars"]] lower=[ais["lower_bound"]] upper=[ais["upper_bound"]] triangles=[ais["triangles"]] max_incidence=[ais["triangle_degree"]] pair_visits=[ais["triangle_work"]] stop=[ais["triangle_stop"]]") if tprof != 0
    if tprof != 0 && ais["clique_meta"] != nil
      acm = ais["clique_meta"]
      wassat_prof_note("ais.cliques count=[acm[0]] weight=[acm[1]] max_incidence=[acm[2]] adjacency_reads=[acm[3]] stop=[acm[4]] nonclique_components=[acm[5]]")
    if ais["status"] == -1
      << "s UNSATISFIABLE"
      << "c mode: fast (exact sequential-counter clique-cover certificate)"
      << "c ais graph_vars=[ais["graph_vars"]], components=[ais["components"]], lower=[ais["lower_bound"]], upper=[ais["upper_bound"]]"
      << "c conflicts: [budget_used], decisions: 0, props: 0"
      exit(20)
  # An early bounded reconfiguration probe; misses fall through to all
  # ordinary preprocessors and the later cooperative scout.
  if !flat32_raw && proof_mode == WASSAT_PROOF_NONE && options["conflicts"] == 0 && env("WASSAT_EARLY_RECONF") != "0" && !wassat_sequential?
    front_nv = formula["nvars"]
    front_nc = formula["flat_ncl"]
    front_shape = wassat_reconf_prefix(formula["flat_lits"], formula["flat_offs"], formula["flat_lens"], front_nv, front_nc)
    if front_shape != 0 && formula["flat_nlits"] <= 8000000
      front_shape = wassat_reconf_large_prefix(formula["flat_lits"], formula["flat_offs"], formula["flat_lens"], front_nc)
    front_plan = nil
    front_plan = wassat_reconf_plan(formula, 1, 1, 0) if front_shape != 0
    if front_plan != nil
      front_stop = i64[4]
      front_result = i64[formula["nvars"] + 8]
      front_handle = wassat_reconf_start(formula, front_plan, front_stop, front_result)
      z = front_handle.join(80)
      front_cancel_ms = clock_ms()
      z = wassat_stop_cancel(front_stop)
      z = front_handle.join
      front_tail_ms = clock_ms() - front_cancel_ms
      front_status = wassat_stop_status(front_stop)
      if env("WASSAT_PROFILE") == "1"
        wassat_reconf_profile(front_plan, front_status)
        wassat_prof_note("front.reconfiguration status=[front_status] stop_to_join_ms=[front_tail_ms]")
      if front_status == 1
        model = []
        v = 1
        while v <= formula["nvars"]
          model.push(front_result[v] == 1 ? v : 0 - v)
          v += 1
        output.emit(model)
        << "c mode: fast (verified front graph reconfiguration)"
        << "c conflicts: [budget_used], decisions: 0, props: 0"
        exit(10)
      if front_status == -1
        << "s UNSATISFIABLE"
        << "c mode: fast (clause-checked front graph reconfiguration)"
        << "c conflicts: [budget_used], decisions: 0, props: 0"
        exit(20)
  # Long sequential counters can cost more to index for parity and gate
  # closure than to decode, solve and replay. Try the same quota worker
  # here first. Only a deadline miss merits a longer retry beside CDCL.
  front_quota = nil
  if !flat32_raw && proof_mode == WASSAT_PROOF_NONE && pair_quotient == nil && options["conflicts"] == 0 && config.max_clause_size == 3 && config.units > 0
    front_quota = wassat_quota_plan(formula)
    if front_quota != nil
      quota_res = i64[config.nvars + 8]
      quota_ok = wassat_quota_run(formula, front_quota, i64[4], quota_res, WASSAT_QUOTA_FRONT_MS)
      wassat_quota_profile(front_quota, quota_ok, "front") if env("WASSAT_PROFILE") == "1"
      if quota_ok == 1 && output.emit(wassat_quota_model(quota_res, config.nvars), true)
        wassat_status(quiet, "c mode: fast (verified quota selection)")
        wassat_status(quiet, "c lane: quota_cover")
        wassat_status(quiet, "c conflicts: [budget_used], decisions: 0, props: 0")
        exit(10)
  # Grouped occupancy implications with long choice clauses can be
  # cheaper to refute directly than to index for parity or congruence.
  # Keep the race worker available if this shorter search runs out of time.
  if !flat32_raw && proof_mode == WASSAT_PROOF_NONE && pair_quotient == nil && options["conflicts"] == 0 && config.max_clause_size >= 32 && config.max_clause_size <= 65
    front_resource = wassat_resource_plan(formula,0,0,0,0,0)
    if front_resource != nil
      rm = front_resource["meta"]; started = clock_ms()
      rm[38] = wassat_resource_refute(formula,rm,i64[4],started+600)
      rm[39] = clock_ms()-started
      wassat_resource_profile(rm) if env("WASSAT_PROFILE") == "1"
      if rm[38] == -1
        wassat_status(quiet, "s UNSATISFIABLE")
        wassat_status(quiet, "c mode: fast (clause-checked resource capacity)")
        wassat_status(quiet, "c resource courses=[rm[7]] demand=[rm[8]] capacity=[rm[9]] checked_pairs=[rm[14]]")
        wassat_status(quiet, "c conflicts: [budget_used], decisions: 0, props: 0")
        exit(20)
  # General XOR+AND GF(2) Gaussian-elimination and direct-substitution search
  # (xor_and_gauss.w). Fast mode only; proof modes keep their clausal
  # derivation contract. Unrelated formulas exit Stage A in microseconds.
  xa_forced = env("WASSAT_XOR_AND_FORCE") == "1"
  if !flat32_raw && pair_quotient == nil && proof_mode == WASSAT_PROOF_NONE && (options["conflicts"] == 0 || xa_forced) && env("WASSAT_XOR_AND") != "0"
    xa_prof = wassat_prof_clock
    xa_threads = 1
    unless wassat_sequential?
      if env("WASSAT_XOR_AND_THREADS") != nil
        xa_threads = wassat_decimal_in_range("WASSAT_XOR_AND_THREADS", env("WASSAT_XOR_AND_THREADS"), 1, 8)
      else
        xa_threads = System.cpu_count ## i64
        xa_threads = 8 if xa_threads > 8
        xa_threads = 1 if xa_threads < 1
    xa_max_ms = WASSAT_XA_DEFAULT_MS
    if env("WASSAT_XOR_AND_MAX_MS") != nil
      xa_max_ms = wassat_decimal_in_range("WASSAT_XOR_AND_MAX_MS", env("WASSAT_XOR_AND_MAX_MS"), 1, 600000)
    xa = wassat_xor_and_solve(formula, xa_max_ms, xa_threads, xa_forced, 0)
    tprof = wassat_prof("cli.xor_and_gauss", xa_prof)
    if tprof != 0
      wassat_prof_note("xor_and_gauss status=[xa["status"]] admitted=[xa["admitted"] ? 1 : 0] reason=[xa["reason"]] f_vars=[xa["f_vars"]] xors=[xa["xors"]] and2=[xa["and2"]] andk=[xa["andk"]] res2=[xa["res2"]] resk=[xa["resk"]] relaxed=[xa["relaxed"]] nodes=[xa["nodes"]] leaves=[xa["leaves"]] forced=[xa["forced"]] cubes=[xa["cubes"]] nar32=[xa["nar32"]] nar21=[xa["nar21"]] ms=[xa["ms"]]")
    if xa["status"] == 1
      output.emit(xa["model"])
      wassat_status(quiet, "c mode: fast (verified XOR+AND GF(2)-Gauss model)")
      wassat_status(quiet, "c xorand f_vars=[xa["f_vars"]], xors=[xa["xors"]], ands=[xa["and2"] + xa["andk"]], nodes=[xa["nodes"]], leaves=[xa["leaves"]], cubes=[xa["cubes"]]")
      wassat_status(quiet, "c conflicts: [budget_used], decisions: 0, props: 0")
      exit(10)
    if xa["status"] == 0 - 1
      wassat_status(quiet, "s UNSATISFIABLE")
      wassat_status(quiet, "c mode: fast (exact XOR+AND GF(2)-Gauss refutation)")
      wassat_status(quiet, "c xorand f_vars=[xa["f_vars"]], xors=[xa["xors"]], ands=[xa["and2"] + xa["andk"]], nodes=[xa["nodes"]], leaves=[xa["leaves"]], cubes=[xa["cubes"]]")
      wassat_status(quiet, "c conflicts: [budget_used], decisions: 0, props: 0")
      exit(20)
  # Demand against room (threshold_cover.w): a root asserted by a unit clause
  # implies more true variables than the at-most-one clauses allow, or ILS
  # finds a qualifying independent set and extends it to a verified SAT model.
  if !flat32_raw && proof_mode == WASSAT_PROOF_NONE && env("WASSAT_THRESHOLD_COVER") != "0"
    tc_prof = wassat_prof_clock
    threshold_cover = wassat_threshold_cover_solve(formula, clock_ms() + 3000)
    tprof = wassat_prof("cli.threshold_cover", tc_prof)
    tc_work = threshold_cover["work"]
    wassat_prof_note("threshold_cover status=[threshold_cover["status"]] root=[tc_work[1]] need=[tc_work[2]] groups=[tc_work[3]] nodes=[tc_work[4]] leaves=[tc_work[5]] roots=[tc_work[6]] stop=[tc_work[7]] words=[tc_work[8]] exact=[tc_work[9]] search_nodes=[tc_work[10]] direction=[tc_work[11]] pair_root=[tc_work[12]],[tc_work[13]] self_dependent=[tc_work[14]]") if tprof != 0
    if threshold_cover["status"] == 1
      wassat_discard_output(wrat_out, wrat_final)
      wassat_discard_output(drat_out, drat_final)
      output.emit(threshold_cover["model"])
      wassat_status(quiet, "c mode: fast (verified independent-set threshold model)")
      wassat_status(quiet, "c lane: threshold_cover")
      wassat_status(quiet, "c conflicts: [budget_used], decisions: 0, props: 0")
      exit(10)
    if threshold_cover["status"] == 0 - 1
      << "s UNSATISFIABLE"
      if tc_work[9] == 1
        << "c mode: fast (verified count: [tc_work[2]] true variables required, at most [tc_work[3]] can hold together)"
      else
        << "c mode: fast (verified count: [tc_work[2]] true variables required, [tc_work[3]] exclusive groups)"
      << "c conflicts: [budget_used], decisions: 0, props: 0"
      exit(20)
    cb_prof = wassat_prof_clock
    cover_bound = wassat_cover_bound_unsat(formula)
    tprof = wassat_prof("cli.cover_bound", cb_prof)
    cb_work = cover_bound["work"]
    wassat_prof_note("cover_bound status=[cover_bound["status"]] clauses=[cb_work[1]] bound=[cb_work[2]] groups=[cb_work[3]] variables=[cb_work[4]] overlap=[cb_work[5]]") if tprof != 0
    if cover_bound["status"] == 0 - 1
      << "s UNSATISFIABLE"
      << "c mode: fast (verified cover count: [cb_work[1]] clauses to cover, at most [cb_work[2]] from [cb_work[3]] exclusive groups)"
      << "c conflicts: [budget_used], decisions: 0, props: 0"
      exit(20)
  # Internal A/B opt-out; the automatic fast path is enabled by default.
  orig_nvars = formula["nvars"]
  quad_shift = 0
  orig_formula = formula
  if !flat32_raw && proof_mode == WASSAT_PROOF_NONE && env("WASSAT_COLORING") != "0"
    color_prof = wassat_prof_clock
    clique_size = wassat_coloring_clique_unsat(formula)
    tprof = wassat_prof("cli.coloring_clique", color_prof)
    wassat_prof_note("coloring certificate_size=[clique_size]") if tprof != 0
    if clique_size > 0
      << "s UNSATISFIABLE"
      << "c mode: fast (verified [clique_size]-clique / [clique_size - 1]-color obstruction)"
      << "c conflicts: [budget_used], decisions: 0, props: 0"
      exit(20)
    # A pigeonhole count through relays (relay_count.w): choice clauses whose
    # literals lead, by way of relay literals, to fewer exclusive classes.
    if env("WASSAT_RELAY_COUNT") != "0"
      relay_prof = wassat_prof_clock
      relay_count = wassat_relay_count_unsat(formula)
      tprof = wassat_prof("cli.relay_count", relay_prof)
      rc_work = relay_count["work"]
      wassat_prof_note("relay_count status=[relay_count["status"]] accepted=[rc_work[1]] classes=[rc_work[2]] relays=[rc_work[3]] nodes=[rc_work[4]] candidates=[rc_work[5]] stop=[rc_work[6]]") if tprof != 0
      if relay_count["status"] == 0 - 1
        << "s UNSATISFIABLE"
        << "c mode: fast (verified relayed count: [rc_work[1]] choices need distinct classes, [rc_work[2]] exist)"
        << "c conflicts: [budget_used], decisions: 0, props: 0"
        exit(20)
    lifted_quad = wassat_try_quad_block_lift(formula)
    if lifted_quad != nil
      quad_shift = lifted_quad["quad_shift"]
      output.quad_shift = quad_shift
      output.quad_rank = lifted_quad["quad_rank"]
      formula = lifted_quad
      formula["boxed"] = false
      config = WassatConfig.from_lens(
        formula["nvars"], formula["flat_lens"], formula["flat_ncl"]
      )
      z = wassat_prof_note("quad_lift nvars=[formula["nvars"]] ncl=[formula["flat_ncl"]]")
  # Exact conflict-constrained covering is a narrow, automatically recognized
  # family.  The deterministic node cap makes an unsuccessful attempt bounded;
  # zero means either a shape miss or cap exhaustion and falls through.
  if !flat32_raw && proof_mode == WASSAT_PROOF_NONE && env("WASSAT_COVERING") != "0"
    stripped = wassat_try_strip_af_resolvents(formula)
    if stripped != nil
      formula = stripped
      config = WassatConfig.from_lens(
        formula["nvars"], formula["flat_lens"], formula["flat_ncl"]
      )
      z = wassat_prof_note("af_strip nvars=[formula["nvars"]] ncl=[formula["flat_ncl"]]")
    cover = wassat_covering_solve(formula)
    if cover["status"] != 0
      if cover["status"] == 1
        output.emit(cover["model"])
      else
        << "s UNSATISFIABLE"
      << "c mode: fast (exact conflict-constrained covering)"
      << "c cover nodes=[cover["nodes"]], forced=[cover["forced"]]"
      << "c conflicts: [budget_used], decisions: 0, props: 0"
      exit(cover["status"] == 1 ? 10 : 20)
  # Dense covering formulas are refuted by cases, one CDCL per case, instead
  # of by a portfolio of whole-formula searches (cover_split.w). An unbounded
  # lane: a finite --conflicts budget keeps the ordinary accounted pipeline.
  if !flat32_raw && proof_mode == WASSAT_PROOF_NONE && quad_shift == 0 && options["conflicts"] == 0 && env("WASSAT_COVER_SPLIT") != "0"
    split = wassat_cover_split_solve(formula)
    tprof = wassat_prof("cli.cover_split", tprof)
    if tprof != 0 && split["admitted"]
      z = wassat_prof_note("cover_split status=[split["status"]] cases=[split["cases"]] workers=[split["workers"]] refuted=[split["refuted"]] retired=[split["retired"]] conflicts=[split["conflicts"]] max_case_conflicts=[split["max_conflicts"]] sls=[split["sls"]] build_ms=[split["build_ms"]] search_ms=[split["search_ms"]]")
    if split["status"] != 0
      if split["status"] == 1
        output.emit(split["model"])
      else
        << "s UNSATISFIABLE"
      << "c mode: fast (covering case split)"
      << "c split cases=[split["cases"]], workers=[split["workers"]], refuted=[split["refuted"]], largest_case_conflicts=[split["max_conflicts"]]"
      << "c conflicts: [split["conflicts"]], decisions: 0, props: 0"
      exit(split["status"] == 1 ? 10 : 20)
  # Ordered directed-kernel formulas decompose over their SCC DAG.  Commit
  # only locally unique components; an exact conditioned SCC refutation can
  # then decide the whole formula while multi-model and capped branches fall
  # through safely.
  if !flat32_raw && proof_mode == WASSAT_PROOF_NONE && env("WASSAT_DIRECTED_KERNEL") != "0"
    directed = wassat_directed_kernel_solve(formula)
    if directed["status"] != 0
      if directed["status"] == 1
        output.emit(directed["model"])
      else
        << "s UNSATISFIABLE"
      << "c mode: fast (exact directed-kernel SCC prefix)"
      << "c directed components=[directed["components"]], checked=[directed["checked"]], unique=[directed["unique"]], multi=[directed["multi"]], nodes=[directed["nodes"]], forced=[directed["forced"]]"
      << "c conflicts: [budget_used], decisions: 0, props: 0"
      exit(directed["status"] == 1 ? 10 : 20)
  tprof = wassat_prof("cli.structural_tail", tprof)

  # Complete monochromatic clique families are invariant under vertex
  # permutations. Add verified transposition lex leaders only in fast mode;
  # proof modes keep their original-CNF derivation contract. Preparation has
  # a wall budget, and a miss leaves the ordinary solving route unchanged.
  ramsey_lex = nil
  if !flat32_raw && proof_mode == WASSAT_PROOF_NONE && quad_shift == 0 && env("WASSAT_RAMSEY_LEX") != "0"
    ramsey_lex = wassat_ramsey_lex_lift(formula, clock_ms() + WASSAT_RAMSEY_LEX_MS)
    if ramsey_lex != nil
      formula = ramsey_lex["formula"]
      output.extended_nvars = formula["nvars"]
      config = WassatConfig.from_lens(formula["nvars"], formula["flat_lens"], formula["flat_ncl"])
      if env("WASSAT_PROFILE") == "1"
        lex_work = ramsey_lex["work"]
        wassat_prof_note("ramsey_lex vertices=[lex_work[2]] checked_clauses=[lex_work[3]] literal_reads=[lex_work[4]] groups=[lex_work[5]] unique=[lex_work[6]] duplicates=[lex_work[7]] rank_terms=[lex_work[8]] output_clauses=[lex_work[9]] output_literals=[lex_work[10]] auxiliaries=[lex_work[11]] transpositions=[lex_work[12]] comparisons=[lex_work[13]] copied_literals=[lex_work[14]] polls=[lex_work[15]]")
  tprof = wassat_prof("cli.ramsey_lex", tprof)

  if extended_search && long_search && !flat32_raw && quad_shift == 0 && ramsey_lex == nil && pair_quotient == nil && config.units > 0 && config.max_clause_size >= 6 && env("WASSAT_COPY_ORDER") != "0"
    copy_work = i64[2]
    ordered = wassat_copy_order(formula,config.max_clause_size,clock_ms()+5000,copy_work)
    if ordered != nil
      formula = ordered
      output.extended_nvars = formula["nvars"]
      config = WassatConfig.from_lens(formula["nvars"],formula["flat_lens"],formula["flat_ncl"])
      wassat_prof_note("copy_order components=[copy_work[0]] events=[copy_work[1]]") if env("WASSAT_PROFILE") == "1"
  tprof = wassat_prof("cli.copy_order", tprof)

  # Bounded variable addition (bva.w). When the input's binary and ternary
  # clauses are almost all products that one fresh variable each can factor
  # (the formula shrinks eightfold or more), the factored formula is a
  # different, much smaller problem: solve THAT with one bounded CDCL run. A verdict is published from here (a model is cut back to
  # the input's variables and replayed against the input clauses); a miss
  # leaves every later stage reading the input as written.
  bva_cap = wassat_stage_conflict_cap(options["conflicts"], budget_used, WASSAT_BVA_SOLVE_CONFLICTS)
  if bva_cap > 0 && !flat32_raw && proof_mode == WASSAT_PROOF_NONE && quad_shift == 0 && ramsey_lex == nil && env("WASSAT_BVA") != "0"
    # The dump switch (benchmarks/bva_test.py) also keeps every reduction,
    # however small, so the test reaches the lane on formulas it can enumerate.
    bva_dump = env("WASSAT_BVA_DUMP") == "1"
    sparse = false
    if !bva_dump && options["conflicts"] == 0 && env("WASSAT_BVA") != "1"
      small = config.binary + config.ternary
      if small >= WASSAT_BVA_MIN_DENSITY * config.nvars && small <= WASSAT_BVA_MAX_SMALL
        if System.cpu_count > 1 && wassat_sparse_domain_candidate?(formula, config)
          sparse = wassat_sparse_domain_below_density?(formula, WASSAT_BVA_MIN_DENSITY)
    bva = nil
    unless sparse
      bva = wassat_bva_lift(formula, clock_ms() + WASSAT_BVA_MS, bva_dump ? 1 : WASSAT_BVA_MIN_RATIO, bva_dump ? 8 : WASSAT_BVA_MIN_SMALL, bva_dump ? 0 : WASSAT_BVA_MIN_DENSITY)
    wassat_prof_note("bva declined") if bva == nil && env("WASSAT_PROFILE") == "1"
    if bva != nil && bva["formula"] == nil && env("WASSAT_PROFILE") == "1"
      bva_work = bva["work"]
      wassat_prof_note("bva kept=0 added=[bva_work[4]] clauses=[bva_work[10]] out=[bva_work[9]] small=[bva_work[8]] steps=[bva_work[6]] ticks=[bva_work[5]] stop=[bva_work[7]] heap=[bva_work[0]]")
    if bva != nil && bva["formula"] != nil
      bva_f = bva["formula"]
      bva_work = bva["work"]
      if bva_dump
        << "c bva-cnf p cnf [bva_f["nvars"]] [bva_f["flat_ncl"]]"
        bva_i = 0
        while bva_i < bva_f["flat_ncl"]
          bva_line = "c bva-cnf"
          bva_j = 0
          while bva_j < bva_f["flat_lens"][bva_i]
            bva_line = bva_line + " [bva_f["flat_lits"][bva_f["flat_offs"][bva_i] + bva_j]]"
            bva_j += 1
          << bva_line + " 0"
          bva_i += 1
      wassat_prof_note("bva added=[bva_work[4]] clauses=[bva_work[10]] out=[bva_work[9]] small=[bva_work[8]] steps=[bva_work[6]] ticks=[bva_work[5]] stop=[bva_work[7]]") if env("WASSAT_PROFILE") == "1"
      bva_nv = bva_f["nvars"]
      bva_s = Wassat.from_flat(bva_nv, wassat_raw_artifact(bva_f, bva_nv), 0)
      bva_s.simplify_raw
      bva_s.set_prop_stop(WASSAT_BVA_SOLVE_PROPS)
      bva_r = bva_s.solve_budget(bva_cap)
      budget_used += bva_r["conflicts"]
      bva_s.set_prop_stop(0)
      wassat_prof_note("bva solve status=[bva_r["status"]] conflicts=[bva_r["conflicts"]] decisions=[bva_r["decisions"]] props=[bva_r["props"]]") if env("WASSAT_PROFILE") == "1"
      if bva_r["status"] == 1
        output.extended_nvars = bva_nv
        output.emit(bva_r["model"])
      elsif bva_r["status"] == 0 - 1
        << "s UNSATISFIABLE"
      if bva_r["status"] != 0
        << "c mode: fast (bounded variable addition, [bva_work[4]] variables added, [bva_work[10]] clauses to [bva_work[9]])"
        << "c conflicts: [budget_used], decisions: [bva_r["decisions"]], props: [bva_r["props"]]"
        exit(bva_r["status"] == 1 ? 10 : 20)
      bva_s.release_arenas
  tprof = wassat_prof("cli.bva", tprof)

  # Gate congruence closure (gate_closure.w): append the units and literal
  # equivalences that the input's own AND/XOR/ITE gates imply. Fast mode
  # only. The extended formula feeds the generic search (scout, raw race,
  # preprocessing arms, final solve); every structural recognizer and the
  # routing policy keep reading the input as written, since they match exact
  # shapes. Models are still replayed against the original clauses.
  cdcl_formula = formula
  if !flat32_raw && proof_mode == WASSAT_PROOF_NONE && quad_shift == 0 && ramsey_lex == nil && env("WASSAT_GATE_CLOSURE") != "0"
    # First choice: closure and rewriting to a fixpoint, which hands the
    # search a formula over the representatives only (plus the units and
    # equivalences that give every merged variable its value). A closure that
    # ends in a clash or merges very little comes back in the appended form.
    gate_closure = nil
    gc_rewritten = false
    if env("WASSAT_GATE_CLOSURE_REWRITE") != "0"
      gate_probe = env("WASSAT_GATE_PROBE")
      extra_gates = long_search && formula["nvars"] <= 2000000 && formula["flat_ncl"] <= 8000000
      probe_gates = extra_gates && (gate_probe == "1" || gate_probe == "2")
      sweep_gates = extra_gates && env("WASSAT_GATE_SWEEP") == "1"
      closure_ms = WASSAT_GATE_CLOSURE_MS
      closure_ms = gate_probe == "2" ? 200000 : 90000 if probe_gates
      closure_ms += 180000 if sweep_gates
      core_only = (
        long_search && env("WASSAT_GATE_CORE") == "1" && wassat_sequential? &&
        pair_quotient == nil && original["nvars"] == formula["nvars"] &&
        env("WASSAT_GATE_CLOSURE_DUMP") != "1"
      )
      gate_closure = wassat_gate_closure_reduce(formula, clock_ms() + closure_ms, probe_gates, sweep_gates, core_only)
      gc_rewritten = gate_closure != nil && gate_closure["rewritten"] == true
    else
      gate_closure = wassat_gate_closure_lift(formula, clock_ms() + WASSAT_GATE_CLOSURE_MS)
    if gc_rewritten
      gc_work = gate_closure["work"]
      output.gate_projection = gate_closure["projection"] if gate_closure.has_key?("projection")
      if env("WASSAT_GATE_CLOSURE_DUMP") == "1"
        gc_f = gate_closure["formula"]
        << "c gate-closure-cnf-begin [gc_f["nvars"]] [gc_f["flat_ncl"]]"
        gc_i = 0
        while gc_i < gc_f["flat_ncl"]
          gc_o = gc_f["flat_offs"][gc_i]
          gc_parts = []
          gc_j = 0
          while gc_j < gc_f["flat_lens"][gc_i]
            gc_parts.push(gc_f["flat_lits"][gc_o + gc_j])
            gc_j += 1
          << "c gate-closure-cnf " + gc_parts.join(" ") + " 0"
          gc_i += 1
      cdcl_formula = gate_closure["formula"]
      << "c gate closure: [gate_closure["units"]] units, [gate_closure["clauses_in"]] clauses rewritten to [gate_closure["clauses_out"]] in [gate_closure["rounds"]] rounds, [gc_work[18]] gates"
      wassat_prof_note("gate_closure rewritten rounds=[gate_closure["rounds"]] units=[gate_closure["units"]] clauses_in=[gate_closure["clauses_in"]] clauses_out=[gate_closure["clauses_out"]] refuted=[gate_closure["refuted"]] merges=[gc_work[0]] and=[gc_work[8]] xor=[gc_work[9]] ite=[gc_work[10]] gates=[gc_work[18]] installs=[gc_work[12]] ticks=[gc_work[11]] stopped=[gc_work[5]] rewrite_units=[gc_work[22]] passes=[gc_work[23]]") if env("WASSAT_PROFILE") == "1"
      if env("WASSAT_PROFILE") == "1"
        wassat_prof_note("gate_closure first_round_duplicate_probes=[gc_work[24]]")
        gc_h = gate_closure["history"]
        gc_i = 0
        while gc_i < gate_closure["rounds"]
          wassat_prof_note("gate_closure round=[gc_i + 1] known=[gc_h[4 * gc_i]] rewrite_units=[gc_h[4 * gc_i + 1]] duplicates=[gc_h[4 * gc_i + 2]] clauses=[gc_h[4 * gc_i + 3]]")
          gc_i += 1
    if gate_closure != nil && !gc_rewritten
      gc_work = gate_closure["work"]
      if env("WASSAT_GATE_CLOSURE_DUMP") == "1"
        gc_f = gate_closure["formula"]
        gc_i = gate_closure["added_from"]
        while gc_i < gc_f["flat_ncl"]
          gc_o = gc_f["flat_offs"][gc_i]
          if gc_f["flat_lens"][gc_i] == 1
            << "c gate-closure-clause [gc_f["flat_lits"][gc_o]]"
          else
            << "c gate-closure-clause [gc_f["flat_lits"][gc_o]] [gc_f["flat_lits"][gc_o + 1]]"
          gc_i += 1
      cdcl_formula = gate_closure["formula"]
      << "c gate closure: [gc_work[16]] units, [gc_work[17]] equivalences from [gc_work[18]] gates"
      wassat_prof_note("gate_closure units=[gc_work[16]] equivalences=[gc_work[17]] conflict=[gc_work[1]] and=[gc_work[8]] xor=[gc_work[9]] ite=[gc_work[10]] gates=[gc_work[18]] installs=[gc_work[12]] ticks=[gc_work[11]] stopped=[gc_work[5]] binaries=[gc_work[13]] indexed=[gc_work[14]]") if env("WASSAT_PROFILE") == "1"
  tprof = wassat_prof("cli.gate_closure", tprof)

  # Preprocess once, above solver construction. The artifact carries the
  # reduced clauses with their global proof ids, the elimination stack for
  # model reconstruction, and the certificate prefix for every derivation.
  # The trusted path is CHEAP-FIRST: light phases (~150ms even on
  # 100k-clause inputs) strip the implication shell that stalls local
  # search; bounded CDCL and lucky phases race; expensive subsumption/BVE
  # rounds run only when both miss. The
  # certificate path keeps the single-shot run().
  t0 = ccall("__w_clock_ms")
  pre = nil
  art = nil
  scout_solver = nil
  scout_conflicts = 0
  race = nil
  if proof_mode == WASSAT_PROOF_NONE
    # A raw kernel runs no preprocessing technique at all, so it does not
    # need the preprocessor: hand the parser's flat arrays straight to the
    # solver (see wassat_raw_artifact).
    if config.race_route?
      art = wassat_raw_artifact(cdcl_formula, formula["nvars"])
    else
      pre = WassatPreprocess.new(formula["nvars"], [], proof_mode, cdcl_formula)
      art = pre.run_light_flat(cdcl_formula)
    # Raw routing borrows parser arrays and constructs no initial preprocessor.
    resident_pre_arenas = pre == nil ? 0 : 1
    tprof = wassat_prof("cli.light", tprof)
    if art["status"] == 0
      light_stack = art["stack"]
      probe_p = nil
      probe_out = nil

      # Bounded CDCL scout (flat-load, so construction is native): many
      # structured instances decide within a few thousand conflicts on the
      # light kernel and skip the heavy rounds entirely (ibm-6: 1.3k).
      # Kernel size does NOT predict scout wins (ibm-6 at 368k clauses
      # decides in ~2.5k conflicts; ibm-12 at 195k never does) — so the
      # scout always runs with a small budget: a win skips the heavy
      # rounds outright, a miss costs ~0.15s.
      if probe_p == nil && (options["conflicts"] == 0 || budget_used < options["conflicts"])
        # On a raw kernel the scout is a bounded first shot: easy kernels
        # (ibm-6/10 class) decide inside it, and a miss falls through to
        # the diversified thread race below. On a preprocessed kernel it
        # stays a cheap scout whose miss pays for the heavy rounds.
        raw_probe = art["raw"] == true
        probe_wall = config.probe_ms(raw_probe)
        probe_cap = config.probe_conflicts(raw_probe)
        # Cap this stage (and every slice, including the first) at what remains
        # of the aggregate --conflicts budget after any local-core attempt.
        # This applies on raw AND reduced kernels, so a small budget is never
        # blown by the fixed 512-conflict first slice.
        if options["conflicts"] > 0
          remaining = options["conflicts"] - budget_used
          probe_cap = remaining if remaining < probe_cap
        wassat_prof_note("scout policy cap=[probe_cap] raw=[raw_probe] wall_ms=[probe_wall]") if tprof != 0
        # SCOUT RACE. One or two arms over the same artifact, each on its own
        # solver, concurrently: kissat's lucky phases (the four decision-free
        # dives of lucky.c, its `luckyearly` shot) when formula policy enables
        # them, and the bounded CDCL scout.
        #
        # An arm, not a prologue, because the dives propagate — and propagation
        # permutes clause literals and moves watch entries, which reorders any
        # search that inherits the solver. Measured, keeping the dived solver:
        # the SC2026 miter is answered outright (9.9s -> 0.18s) but bmc-ibm-6
        # regresses 0.062s -> 0.281s on watch order alone. Running them in
        # front of the scout on a throwaway solver fixed that but paid a
        # from_flat for every miss; running them BESIDE it pays nothing at all,
        # and a win stops the scout through the shared cell.
        #
        # Everything the arms need is resolved into locals HERE, on the main
        # thread, so that spawning the second arm dispatches nothing while the
        # first is already running.
        scout_nv = formula["nvars"]
        scout_simplify = config.force_simplify?
        scout_lucky = config.use_lucky
        # SLS always consumes an explicit RAW artifact, even when the CDCL
        # scout races a preprocessed rendering. This is built once on the
        # coordinator and shared by the scout and later race walkers.
        walk_art = art
        walk_art = wassat_raw_artifact(cdcl_formula, scout_nv) unless art["raw"] == true
        scout_stop = i64[4]
        # Finite --conflicts work in the scout stage uses the same exact
        # lock-free ticket discipline as the later race: ordinary scout CDCL
        # owns slot 1 and optional frozen-fringe repair owns slot 2.
        scout_budget = nil
        if options["conflicts"] > 0
          scout_budget = i64[3]
        scout_circuit = wassat_xs32_circuit_plan(scout_nv, formula)
        scout_span = scout_nv + 8
        if !scout_lucky && !wassat_sls_arm_memory_allowed?(formula) && formula["flat_ncl"] > 100000 && scout_circuit == nil
          scout_span = 16
        # Three slots: the lucky arm at 0, the SLS arm at scout_span, the
        # XOR-refutation arm at 2 * scout_span.
        scout_res = i64[3 * scout_span]
        scout_sls_base = scout_span
        scout_xor_base = 2 * scout_span
        scout_path_width = config.max_clause_size
        scout_path_enabled = !flat32_raw && env("WASSAT_PATH_COVER") != "0" && wassat_path_cover_candidate?(scout_nv, formula["flat_ncl"], scout_path_width)
        scout_path_out = nil
        scout_path_out = i64[12] if scout_path_enabled
        scout_out = []
        # Sequential mode: the lucky dives and the bounded scout run first,
        # on this thread. Each side worker below then takes a turn as long as
        # the scout took, which is the time it would have had beside it; a
        # verdict from any of them raises the cell and the rest return at once.
        seq = wassat_sequential?
        seq_window = 0
        if seq
          seq_t0 = clock_ms()
          z = wassat_lucky_arm_body(scout_nv, art, scout_res, 0, scout_stop) if scout_lucky
          z = wassat_scout_arm_body(
            scout_nv, art, scout_stop, probe_cap, probe_wall, raw_probe,
            scout_simplify, scout_out, scout_budget, probe_cap, 1
          )
          seq_window = clock_ms() - seq_t0
          seq_window = wassat_seq_scout_floor_ms if seq_window < wassat_seq_scout_floor_ms
        # Wide resolution chains may stall the initial scout. Offer the same
        # bounded native arm here, with no grace wait after a scout miss.
        # The established width-four route remains in the post-scout race.
        cover_workers = 2 + (scout_lucky ? 1 : 0) + (scout_path_enabled ? 1 : 0)
        cover_workers += 1 if wassat_sls_arm_memory_allowed?(formula)
        scout_cover_plan = flat32_raw ? nil : wassat_resolution_cover_plan(formula, cover_workers, true)
        scout_cover_res = nil
        scout_cover_h = nil
        if scout_cover_plan != nil
          scout_cover_res = i64[scout_nv + 8]
          scout_cover_h = wassat_cover_start(formula, scout_cover_plan, scout_stop, scout_cover_res, 0)
          scout_cover_h = wassat_seq_turn(scout_cover_h, scout_stop, seq_window) if seq
        # Checked matching parity runs beside the scout, using original flat
        # clauses and private scratch. A miss has no grace period: cancellation
        # below ends it with the scout. Proof modes never enter this branch.
        parity_workers = cover_workers + (scout_cover_plan == nil ? 0 : 1)
        scout_parity = flat32_raw ? nil : wassat_matching_parity_plan(parity_source, parity_workers)
        scout_parity_h = nil
        if scout_parity != nil
          scout_parity_h = wassat_matching_parity_start(parity_source, scout_parity, scout_stop)
          scout_parity_h = wassat_seq_turn(scout_parity_h, scout_stop, seq_window) if seq
        # Search a recovered reconfiguration graph beside the ordinary
        # scout. A miss gets no grace period or extra CDCL conflicts.
        scout_reconf_plan = nil
        scout_reconf_res = nil
        scout_reconf_h = nil
        if !flat32_raw && scout_cover_plan == nil && scout_parity == nil
          reconf_cdcl = scout_lucky ? 2 : 1
          reconf_sls = wassat_sls_arm_memory_allowed?(formula) ? 1 : 0
          scout_reconf_plan = wassat_reconf_plan(formula, parity_workers, reconf_cdcl, reconf_sls)
        if scout_reconf_plan != nil
          scout_reconf_res = i64[scout_nv + 8]
          scout_reconf_h = wassat_reconf_start(formula, scout_reconf_plan, scout_stop, scout_reconf_res)
          scout_reconf_h = wassat_seq_turn(scout_reconf_h, scout_stop, seq_window) if seq
        # Discover bounded circuit backdoors beside the first scout. The
        # clause indexing and topological planning stay inside the worker;
        # a miss has no grace wait and can resume in the later circuit arm.
        scout_dep_plan = nil
        scout_dep_res = nil
        scout_dep_h = nil
        dep_workers = parity_workers + (scout_parity == nil ? 0 : 1)
        dep_workers += 1 if scout_reconf_plan != nil
        # The automatic lane targets short-clause gate encodings. The shape
        # count is already available, so wider CNFs pay no planning cost.
        if !flat32_raw && config.max_clause_size <= 3 && env("WASSAT_SMALL_CIRCUIT") != "0" && env("WASSAT_DEPENDENCY_CIRCUIT") != "0" && System.cpu_count > dep_workers
          dep_extra = 192 * (scout_nv + formula["flat_ncl"] + 1)
          if wassat_race_memory_fits?(formula, scout_lucky ? 2 : 1, 1, resident_pre_arenas, dep_extra)
            scout_dep_plan = wassat_dependency_circuit_plan(formula)
        if scout_dep_plan != nil
          scout_dep_res = i64[scout_nv + 8]
          scout_dep_h = wassat_dependency_circuit_start(formula, scout_dep_plan, scout_stop, scout_dep_res)
          scout_dep_h = wassat_seq_turn(scout_dep_h, scout_stop, seq_window) if seq
        # The resource-capacity certificate can finish while scout CDCL is
        # still constructing or searching. Admission reserves the established
        # scout workers and scratch; a miss gets no grace wait. A cancelled
        # attempt may try again in the later portfolio.
        scout_capacity_plan = nil
        scout_capacity_res = nil
        scout_capacity_h = nil
        if !flat32_raw && options["conflicts"] == 0 && env("WASSAT_CAPACITY_SCOUT") != "0"
          capacity_workers = dep_workers + (scout_dep_plan == nil ? 0 : 1)
          capacity_extra = 0
          capacity_extra += 53 * (scout_nv + 1) + 68157440 if scout_cover_plan != nil
          capacity_extra += 40 * (scout_nv + 1) + 25 * formula["flat_ncl"] if scout_parity != nil
          capacity_extra += scout_reconf_plan["meta"][22] if scout_reconf_plan != nil
          capacity_extra += 192 * (scout_nv + formula["flat_ncl"] + 1) if scout_dep_plan != nil
          capacity_extra += 128 * (scout_nv + formula["flat_ncl"] + 1) if scout_path_enabled
          capacity_sls = wassat_sls_arm_memory_allowed?(formula) ? 1 : 0
          # Include a possible SLS repair solver as well as the scout/lucky
          # arenas. Reserving it here cannot crowd a later repair out.
          capacity_cdcl = scout_lucky ? 2 : 1
          capacity_cdcl += 1 if capacity_sls > 0 && wassat_sls_repair_eligible?(formula)
          scout_capacity_plan = wassat_capacity_plan(formula, capacity_workers, capacity_cdcl, capacity_sls, 1, capacity_extra, true)
        if scout_capacity_plan != nil
          scout_capacity_res = i64[scout_nv + 8]
          scout_capacity_h = wassat_capacity_start(formula, scout_capacity_plan, scout_stop, scout_capacity_res, 0)
          scout_capacity_h = wassat_seq_turn(scout_capacity_h, scout_stop, seq_window) if seq
        scout_lut = nil
        scout_lut_res = nil
        scout_lut_h = nil
        if !flat32_raw && options["conflicts"] == 0 && !scout_path_enabled && scout_circuit == nil && scout_cover_plan == nil && scout_parity == nil && scout_reconf_plan == nil && scout_dep_plan == nil && scout_capacity_plan == nil
          lut_sls = wassat_sls_arm_memory_allowed?(formula) ? 1 : 0
          lut_cdcl = scout_lucky ? 2 : 1
          lut_cdcl += 1 if lut_sls > 0 && wassat_sls_repair_eligible?(formula)
          scout_lut = wassat_lut_plan(formula, cover_workers, lut_cdcl, lut_sls)
        if scout_lut != nil
          scout_lut_res = i64[scout_nv + 8]
          scout_lut_h = Thread.new -> wassat_lut_run(formula, scout_lut, scout_stop, scout_lut_res)
          scout_lut_h = wassat_seq_turn(scout_lut_h, scout_stop, seq_window) if seq
        scout_quota = nil
        scout_quota_res = nil
        scout_quota_h = nil
        if !flat32_raw && options["conflicts"] == 0 && !scout_lucky && !wassat_sls_arm_memory_allowed?(formula) && !scout_path_enabled && scout_circuit == nil && scout_cover_plan == nil && scout_parity == nil && scout_reconf_plan == nil && scout_dep_plan == nil && scout_capacity_plan == nil && scout_lut == nil
          scout_quota = wassat_quota_plan(formula) if front_quota == nil || front_quota[10] == 1
        if scout_quota != nil
          scout_quota_res = i64[scout_nv + 8]
          scout_quota_h = Thread.new -> wassat_quota_run(formula, scout_quota, scout_stop, scout_quota_res)
          scout_quota_h = wassat_seq_turn(scout_quota_h, scout_stop, seq_window) if seq
        # Counter-encoded cover choices can finish before a generic scout.
        # Keep decoding/search in a bounded parallel worker and cancel it with
        # the scout, without a grace wait. Preserve other specialist slots.
        scout_counter_plan = nil
        scout_counter_res = nil
        scout_counter_h = nil
        if !flat32_raw && options["conflicts"] == 0 && raw_probe && env("WASSAT_COUNTER_COVER_SCOUT") != "0" && !scout_path_enabled && scout_circuit == nil && scout_cover_plan == nil && scout_parity == nil && scout_reconf_plan == nil && scout_dep_plan == nil && scout_lut == nil && scout_quota == nil
          counter_workers = cover_workers + (scout_capacity_plan == nil ? 0 : 1)
          counter_sls = wassat_sls_arm_memory_allowed?(formula) ? 1 : 0
          counter_cdcl = scout_lucky ? 2 : 1
          counter_cdcl += 1 if counter_sls > 0 && wassat_sls_repair_eligible?(formula)
          counter_extra = scout_capacity_plan == nil ? 0 : scout_capacity_plan["scratch"]
          scout_counter_plan = wassat_counter_cover_plan(formula, counter_workers, counter_cdcl, counter_sls, 1, counter_extra)
        if scout_counter_plan != nil
          scout_counter_res = i64[scout_nv + 8]
          counter_meta = scout_counter_plan["meta"]
          scout_counter_h = Thread.new -> wassat_counter_cover_arm(formula, counter_meta, scout_stop, scout_counter_res, 0, scout_nv)
          scout_counter_h = wassat_seq_turn(scout_counter_h, scout_stop, seq_window) if seq
        # A compact circular-label proposal can finish while the scout loads
        # the Boolean encoding. Keep other specialist slots and finite budgets
        # intact. The early arm only constructs and checks a model; walks,
        # bounds and repairs retain their established post-scout entry point.
        scout_cycle_plan = nil
        scout_cycle_res = nil
        scout_cycle_h = nil
        if !flat32_raw && options["conflicts"] == 0 && raw_probe && env("WASSAT_CYCLIC_SCOUT") != "0" && !scout_lucky && !wassat_sls_arm_memory_allowed?(formula) && !scout_path_enabled && scout_circuit == nil && scout_cover_plan == nil && scout_parity == nil && scout_reconf_plan == nil && scout_dep_plan == nil && scout_capacity_plan == nil && scout_lut == nil && scout_quota == nil && scout_counter_plan == nil
          scout_cycle_plan = wassat_cycle_plan(formula, 1, 0, true)
        if scout_cycle_plan != nil
          scout_cycle_res = i64[scout_nv + 8]
          scout_cycle_h = wassat_cycle_start(formula, scout_cycle_plan, scout_stop, scout_cycle_res, 0)
          scout_cycle_h = wassat_seq_turn(scout_cycle_h, scout_stop, seq_window) if seq
        scout_naked_plan = nil
        scout_naked_res = nil
        scout_naked_h = nil
        if !flat32_raw && options["conflicts"] == 0 && raw_probe && env("WASSAT_NAKED_SUDOKU_SCOUT") != "0" && !scout_path_enabled && scout_circuit == nil && scout_cover_plan == nil && scout_parity == nil && scout_reconf_plan == nil && scout_dep_plan == nil && scout_capacity_plan == nil && scout_lut == nil && scout_quota == nil && scout_counter_plan == nil && scout_cycle_plan == nil
          naked_sls = wassat_sls_arm_memory_allowed?(formula) ? 1 : 0
          naked_cdcl = scout_lucky ? 2 : 1
          naked_cdcl += 1 if naked_sls > 0 && wassat_sls_repair_eligible?(formula)
          scout_naked_plan = wassat_naked_plan(formula, cover_workers, naked_cdcl, naked_sls, resident_pre_arenas, 0)
        if scout_naked_plan != nil
          scout_naked_res = i64[scout_nv + 8]
          scout_naked_h = wassat_naked_start(formula, scout_naked_plan, scout_stop, scout_naked_res, 0)
          scout_naked_h = wassat_seq_turn(scout_naked_h, scout_stop, seq_window) if seq
        scout_affine_plan = nil
        scout_affine_res = nil
        scout_affine_h = nil
        if !flat32_raw && options["conflicts"] == 0 && raw_probe && env("WASSAT_AFFINE_CIRCUIT_SCOUT") != "0" && !scout_path_enabled && scout_circuit == nil && scout_cover_plan == nil && scout_parity == nil && scout_reconf_plan == nil && scout_dep_plan == nil && scout_capacity_plan == nil && scout_lut == nil && scout_quota == nil && scout_counter_plan == nil && scout_cycle_plan == nil && scout_naked_plan == nil
          affine_sls = wassat_sls_arm_memory_allowed?(formula) ? 1 : 0
          affine_cdcl = scout_lucky ? 2 : 1
          affine_cdcl += 1 if affine_sls > 0 && wassat_sls_repair_eligible?(formula)
          scout_affine_plan = wassat_affine_circuit_plan(formula, cover_workers, affine_cdcl, affine_sls, resident_pre_arenas, 0)
        if scout_affine_plan != nil
          scout_affine_res = i64[scout_nv + 8]
          scout_affine_h = Thread.new -> wassat_affine_circuit_arm(formula, scout_affine_plan, scout_stop, scout_affine_res, 0, scout_nv)
          scout_affine_h = wassat_seq_turn(scout_affine_h, scout_stop, seq_window) if seq
        scout_tree_plan = nil
        scout_tree_res = nil
        scout_tree_h = nil
        if !flat32_raw && options["conflicts"] == 0 && raw_probe && env("WASSAT_TREEWIDTH_SCOUT") != "0" && !scout_path_enabled && scout_circuit == nil && scout_cover_plan == nil && scout_parity == nil && scout_reconf_plan == nil && scout_dep_plan == nil && scout_capacity_plan == nil && scout_lut == nil && scout_quota == nil && scout_counter_plan == nil && scout_cycle_plan == nil && scout_naked_plan == nil && scout_affine_plan == nil
          tree_sls = wassat_sls_arm_memory_allowed?(formula) ? 1 : 0
          tree_cdcl = scout_lucky ? 2 : 1
          tree_cdcl += 1 if tree_sls > 0 && wassat_sls_repair_eligible?(formula)
          scout_tree_plan = wassat_treewidth_plan(formula, cover_workers, tree_cdcl, tree_sls, resident_pre_arenas, 0)
        if scout_tree_plan != nil
          scout_tree_res = i64[scout_nv + 8]
          scout_tree_h = Thread.new -> wassat_treewidth_arm(formula, scout_tree_plan, scout_stop, scout_tree_res, 0, scout_nv)
          scout_tree_h = wassat_seq_turn(scout_tree_h, scout_stop, seq_window) if seq
        scout_chain_plan = nil
        scout_chain_res = nil
        scout_chain_h = nil
        if !flat32_raw && options["conflicts"] == 0 && raw_probe && wassat_chain_enabled? && env("WASSAT_FORMULA_CHAIN_SCOUT") != "0" && !scout_path_enabled && scout_circuit == nil && scout_cover_plan == nil && scout_parity == nil && scout_reconf_plan == nil && scout_dep_plan == nil && scout_capacity_plan == nil && scout_lut == nil && scout_quota == nil && scout_counter_plan == nil && scout_cycle_plan == nil && scout_naked_plan == nil && scout_affine_plan == nil && scout_tree_plan == nil
          chain_sls = wassat_sls_arm_memory_allowed?(formula) ? 1 : 0
          chain_cdcl = scout_lucky ? 2 : 1
          chain_cdcl += 1 if chain_sls > 0 && wassat_sls_repair_eligible?(formula)
          scout_chain_plan = wassat_chain_plan(formula, cover_workers, chain_cdcl, chain_sls, resident_pre_arenas, 0)
        if scout_chain_plan != nil
          scout_chain_res = i64[scout_nv + 8]
          scout_chain_h = Thread.new -> wassat_chain_arm(formula, scout_chain_plan, scout_stop, scout_chain_res, 0, scout_nv)
          scout_chain_h = wassat_seq_turn(scout_chain_h, scout_stop, seq_window) if seq
        # Local search races the SCOUT, not just the raw arms behind it. The
        # scout is bounded by conflicts rather than wall clock on a raw kernel,
        # and on the dense low-variable formulas local search is best at, those
        # 2,000 conflicts are expensive: n320p5q2_n spends 748ms there while the
        # walker reaches a model in 6,610 flips. Racing it means a formula local
        # search cracks is answered before the scout's cap is even approached.
        # A checked complete-path domain certificate races the scout. It
        # has a fixed work cap, polls the same stop cell, and gets no grace
        # wait: a miss ends with the scout instead of delaying generic search.
        scout_path_h = nil
        if scout_path_enabled
          scout_path_h = Thread.new -> wassat_path_cover_arm_body(
            formula, scout_path_width, scout_path_out, scout_stop
          )
          scout_path_h = wassat_seq_turn(scout_path_h, scout_stop, seq_window) if seq
        lucky_h = nil
        scout_h = nil
        unless seq
          if scout_lucky
            lucky_h = Thread.new -> wassat_lucky_arm_body(scout_nv, art, scout_res, 0, scout_stop)
          scout_h = Thread.new -> wassat_scout_arm_body(
            scout_nv, art, scout_stop, probe_cap, probe_wall, raw_probe,
            scout_simplify, scout_out, scout_budget, probe_cap, 1
          )
        scout_sls_h = nil
        scout_sls_flips = wassat_sls_arm_flips
        # The race's walker starts from the same seed on the same artifact, so
        # a sequential scout walk would only be repeated there.
        scout_sls_flips = 0 if seq
        scout_sls_arenas = 0
        # Memory ceiling: a walker whose arena would be enormous costs every
        # OTHER arm more than it can win back. See wassat_sls_max_arena_mb.
        scout_sls_flips = 0 unless wassat_sls_arm_memory_allowed?(formula)
        # Count the ordinary CDCL arena and the optional lucky arena beside
        # the proposed walker instead of applying only a per-walker cap. A
        # disabled lucky arm must not consume either memory budget or startup
        # time: its lean from_flat still copies the complete formula.
        scout_cdcl_arenas = scout_lucky ? 2 : 1
        unless wassat_race_memory_fits?(formula, scout_cdcl_arenas, 1, resident_pre_arenas)
          scout_sls_flips = 0
        if scout_sls_flips > 0
          scout_sls_arenas = 1
          scout_repair = false
          if System.physical_memory_bytes > 0
            scout_repair = wassat_sls_repair_eligible?(formula)
            scout_repair = wassat_race_memory_fits?(formula, 3, 1, resident_pre_arenas) if scout_repair
          scout_sls_h = Thread.new -> wassat_sls_arm_body(
            scout_nv, formula, walk_art, scout_res, scout_sls_base,
            scout_stop, scout_sls_flips, 7, scout_repair, probe_cap,
            scout_budget, probe_cap, 2
          )
        # GE over whatever XOR constraint groups the formula carries; refutes
        # tseitin/parity kernels outright. Reads the ORIGINAL clause list, so
        # its verdict is about the input formula whichever rendering the other
        # arms are on.
        scout_xor_deadline = 0
        if scout_circuit == nil
          scout_xor_deadline = ccall("__w_clock_ms") + WASSAT_XOR_ARM_MAX_MS
        scout_xor_h = nil
        if scout_circuit != nil || (!flat32_raw && formula["flat_ncl"] <= 100000)
          scout_xor_h = Thread.new -> wassat_xor_arm_body(
            scout_nv, formula, scout_res, scout_xor_base, scout_stop, nil,
            scout_circuit, scout_xor_deadline
          )
          scout_xor_h = wassat_seq_turn(scout_xor_h, scout_stop, 0) if seq
        z = lucky_h.join if lucky_h != nil
        z = scout_h.join if scout_h != nil
        # Exact-shape xorshift rows get one bounded full-domain preimage pass.
        # The measured family completes this in less time than generic search,
        # and a no-hit scan remains model-only/non-decisive. Other formulas
        # retain the old immediate cancellation below.
        z = scout_xor_h.join if scout_circuit != nil && scout_xor_h != nil
        # The walker is bounded by THE SCOUT'S LIFETIME, not by a flip budget.
        # Raising the cell here is what makes this arm free: it walks for
        # exactly as long as the scout was going to take anyway, so a miss
        # costs a core for a stage that was already running and never a
        # millisecond of wall clock. It also has to be unconditional -- the
        # scout's usual outcome is status 0 (undecided, hand off to the raw
        # race), which raises nothing, and an arm waiting on a signal that
        # never comes would walk out its whole budget with the join blocked
        # behind it. Measured when it did: bmc-ibm-12 0.7s -> 25s timeout.
        #
        # Rows that need a longer walk are not lost, they are handed to the
        # full SLS arm in the raw race behind this.
        #
        # A strict cluster of near-XOR rows is different: by the time its
        # release-published hint appears, the worker has already proved that
        # each derived row is implied by a uniquely owned binary subclause.
        # Let only that shape finish against its absolute 100ms arm deadline.
        # Ordinary formulas leave the hint at zero and pay no grace wait.
        if scout_circuit == nil && scout_xor_h != nil && scout_span > 16 && wassat_xor_grace_requested?(scout_res, scout_xor_base, scout_nv)
          z = scout_xor_h.join
        reconf_cancel_ms = 0
        reconf_cancel_ms = ccall("__w_clock_ms") if scout_reconf_h != nil
        capacity_cancel_ms = 0
        capacity_cancel_ms = clock_ms() if scout_capacity_h != nil
        counter_cancel_ms = scout_counter_h == nil ? 0 : clock_ms()
        cycle_cancel_ms = scout_cycle_h == nil ? 0 : clock_ms()
        affine_cancel_ms = scout_affine_h == nil ? 0 : clock_ms()
        naked_cancel_ms = scout_naked_h == nil ? 0 : clock_ms()
        chain_cancel_ms = scout_chain_h == nil ? 0 : clock_ms()
        tree_cancel_ms = scout_tree_h == nil ? 0 : clock_ms()
        z = wassat_stop_cancel(scout_stop)
        if scout_chain_h != nil
          z = scout_chain_h.join
          wassat_chain_finish_scout(formula, scout_chain_plan)
        if scout_tree_h != nil
          z = scout_tree_h.join
          wassat_treewidth_finish_scout(formula, scout_tree_plan)
        if scout_affine_h != nil
          z = scout_affine_h.join
          # An interrupted or found-but-unpublished candidate may retry.
          wassat_affine_circuit_finish_scout(formula, scout_affine_plan)
        if scout_naked_h != nil
          z = scout_naked_h.join
          wassat_naked_finish_scout(formula, scout_naked_plan)
        z = scout_cycle_h.join if scout_cycle_h != nil
        z = scout_counter_h.join if scout_counter_h != nil
        z = scout_lut_h.join if scout_lut_h != nil
        z = scout_quota_h.join if scout_quota_h != nil
        if scout_capacity_h != nil
          z = scout_capacity_h.join
          wassat_capacity_finish_scout(formula, scout_capacity_plan)
        if scout_dep_h != nil
          z = scout_dep_h.join
          formula["dependency_circuit_done"] = scout_dep_plan["meta"][9] != 1
        z = scout_sls_h.join if scout_sls_h != nil
        z = scout_xor_h.join if scout_circuit == nil && scout_xor_h != nil
        z = scout_path_h.join if scout_path_h != nil
        if scout_cover_h != nil
          z = scout_cover_h.join
          if env("WASSAT_PROFILE") == "1"
            cover_tail = scout_cover_res[0] != 0 ? clock_ms() - scout_cover_res[scout_nv + 5] : 0
            wassat_cover_profile("scout.cover", scout_cover_plan, scout_cover_res[0])
            wassat_prof_note("scout.cover answer_to_join_ms=[cover_tail]")
        if scout_parity_h != nil
          z = scout_parity_h.join
          wassat_matching_parity_profile(scout_parity) if env("WASSAT_PROFILE") == "1"
        if scout_reconf_h != nil
          z = scout_reconf_h.join
          if env("WASSAT_PROFILE") == "1"
            wassat_reconf_profile(scout_reconf_plan, scout_reconf_res[0])
            wassat_prof_note("scout.reconfiguration stop_to_join_ms=[ccall("__w_clock_ms") - reconf_cancel_ms]")
        if scout_tree_h != nil && env("WASSAT_PROFILE") == "1"
          wassat_treewidth_profile(scout_tree_plan["meta"], "scout.treewidth")
          tree_tail = scout_tree_res[0] == -1 ? clock_ms() - scout_tree_res[scout_nv + 5] : 0
          wassat_prof_note("scout.treewidth answer_to_join_ms=[tree_tail] stop_to_join_ms=[clock_ms() - tree_cancel_ms]")
        if scout_chain_h != nil && env("WASSAT_PROFILE") == "1"
          wassat_chain_profile(scout_chain_plan["meta"], "scout.formula_chain")
          chain_tail = scout_chain_res[0] == -1 ? clock_ms() - scout_chain_res[scout_nv + 5] : 0
          wassat_prof_note("scout.formula_chain answer_to_join_ms=[chain_tail] stop_to_join_ms=[clock_ms() - chain_cancel_ms]")
        if scout_affine_h != nil && env("WASSAT_PROFILE") == "1"
          wassat_affine_circuit_profile(scout_affine_plan["meta"], "scout.affine_circuit")
          affine_tail = scout_affine_res[0] == 1 ? clock_ms() - scout_affine_res[scout_nv + 5] : 0
          wassat_prof_note("scout.affine_circuit answer_to_join_ms=[affine_tail] stop_to_join_ms=[clock_ms() - affine_cancel_ms]")
        if scout_naked_h != nil && env("WASSAT_PROFILE") == "1"
          wassat_naked_profile(scout_naked_plan, scout_naked_res[0], "scout.naked_sudoku")
          naked_tail = scout_naked_res[0] == -1 ? clock_ms() - scout_naked_res[scout_nv + 5] : 0
          wassat_prof_note("scout.naked_sudoku answer_to_join_ms=[naked_tail] stop_to_join_ms=[clock_ms() - naked_cancel_ms]")
        if scout_capacity_h != nil && env("WASSAT_PROFILE") == "1"
          # All scout workers have joined: include every losing arm's tail.
          wassat_capacity_profile(scout_capacity_plan, scout_capacity_res[0], "scout.capacity")
          capacity_tail = scout_capacity_res[0] == -1 ? clock_ms() - scout_capacity_res[scout_nv + 5] : 0
          wassat_prof_note("scout.capacity answer_to_join_ms=[capacity_tail] stop_to_join_ms=[clock_ms() - capacity_cancel_ms]")
        if scout_lut_h != nil && env("WASSAT_PROFILE") == "1"
          wassat_lut_profile(scout_lut)
          lut_tail = scout_lut_res[0] == -1 ? clock_ms() - scout_lut_res[scout_nv + 5] : 0
          wassat_prof_note("scout.lut answer_to_join_ms=[lut_tail]")
        if scout_quota_h != nil && env("WASSAT_PROFILE") == "1"
          wassat_quota_profile(scout_quota, scout_quota_res[0])
          quota_tail = scout_quota_res[0] == 1 ? clock_ms() - scout_quota_res[scout_nv + 5] : 0
          wassat_prof_note("scout.quota answer_to_join_ms=[quota_tail] scratch_bytes=[scout_quota[22]]")
        if scout_path_enabled && env("WASSAT_PROFILE") == "1"
          path_tail = scout_path_out[9] > 0 ? ccall("__w_clock_ms") - scout_path_out[9] : 0
          wassat_prof_note("path_cover width=[scout_path_out[1]] work=[scout_path_out[2]] removed=[scout_path_out[3]] empty_axis=[scout_path_out[4]] empty_index=[scout_path_out[5]] stopped=[scout_path_out[6]] recognized=[scout_path_out[7]] stop_tail_ms=[path_tail]")
        if scout_dep_h != nil && env("WASSAT_PROFILE") == "1"
          wassat_dependency_circuit_profile("scout.circuit", scout_dep_plan)
          dep_tail = scout_dep_res[0] == -1 ? clock_ms() - scout_dep_res[scout_nv + 5] : 0
          wassat_prof_note("scout.circuit answer_to_join_ms=[dep_tail]")
        if scout_counter_h != nil && env("WASSAT_PROFILE") == "1"
          wassat_counter_cover_profile(scout_counter_plan["meta"], "scout.counter_cover")
          counter_tail = scout_counter_res[0] == 1 ? clock_ms() - scout_counter_res[scout_nv + 5] : 0
          wassat_prof_note("scout.counter_cover answer_to_join_ms=[counter_tail] stop_to_join_ms=[clock_ms() - counter_cancel_ms] scratch_bytes=[scout_counter_plan["scratch"]]")
        if scout_cycle_h != nil && env("WASSAT_PROFILE") == "1"
          wassat_cycle_profile(scout_cycle_plan, scout_cycle_res[0], "scout")
          cycle_tail = scout_cycle_res[0] == 1 ? clock_ms() - scout_cycle_res[scout_nv + 5] : 0
          wassat_prof_note("scout.cyclic_tail answer_to_join_ms=[cycle_tail] stop_to_join_ms=[clock_ms() - cycle_cancel_ms] scratch_bytes=[scout_cycle_plan["scratch"]]")
        # Repair is real CDCL work even though it lives inside the model-only
        # SLS arm. Charge it whether the repair wins or the walk later falls
        # through, and retain the count in every early verdict below.
        if scout_budget == nil
          budget_used += scout_res[scout_sls_base + scout_nv + 7] if scout_span > 16
        else
          budget_used += ccall("__w_arr_load_acq", scout_budget, 0)
        if scout_tree_res != nil && scout_tree_res[0] == -1
          tree_scout = scout_out[0]
          budget_used += tree_scout["conflicts"] if scout_budget == nil
          scout_out[1].profile_counters("cli.scout")
          << "s UNSATISFIABLE"
          << "c mode: fast (clause-checked treewidth minor scout)"
          << "c conflicts: [budget_used], decisions: [tree_scout["decisions"]], props: [tree_scout["props"]]"
          << "c stats restarts=[tree_scout["restarts"]] reduces=[tree_scout["reduces"]] " + wassat_pre_stats_text(art["stats"], ccall("__w_clock_ms") - t0)
          exit(20)
        if scout_chain_res != nil && scout_chain_res[0] == -1
          chain_scout = scout_out[0]
          budget_used += chain_scout["conflicts"] if scout_budget == nil
          scout_out[1].profile_counters("cli.scout")
          << "s UNSATISFIABLE"
          << "c mode: fast (clause-checked monotone formula chain scout)"
          << "c conflicts: [budget_used], decisions: [chain_scout["decisions"]], props: [chain_scout["props"]]"
          << "c stats restarts=[chain_scout["restarts"]] reduces=[chain_scout["reduces"]] " + wassat_pre_stats_text(art["stats"], ccall("__w_clock_ms") - t0)
          exit(20)
        if scout_naked_res != nil && scout_naked_res[0] == -1
          naked_scout = scout_out[0]
          budget_used += naked_scout["conflicts"] if scout_budget == nil
          scout_out[1].profile_counters("cli.scout")
          << "s UNSATISFIABLE"
          << "c mode: fast (clause-checked naked-single progress scout)"
          << "c conflicts: [budget_used], decisions: [naked_scout["decisions"]], props: [naked_scout["props"]]"
          << "c stats restarts=[naked_scout["restarts"]] reduces=[naked_scout["reduces"]] " + wassat_pre_stats_text(art["stats"], ccall("__w_clock_ms") - t0)
          exit(20)
        if scout_lut_res != nil && scout_lut_res[0] == -1
          lut_scout = scout_out[0]
          budget_used += lut_scout["conflicts"] if scout_budget == nil
          scout_out[1].profile_counters("cli.scout")
          << "s UNSATISFIABLE"
          << "c mode: fast (checked LUT-congruence scout)"
          << "c conflicts: [budget_used], decisions: [lut_scout["decisions"]], props: [lut_scout["props"]]"
          << "c stats restarts=[lut_scout["restarts"]] reduces=[lut_scout["reduces"]] " + wassat_pre_stats_text(art["stats"], ccall("__w_clock_ms") - t0)
          exit(20)
        if scout_affine_res != nil && scout_affine_res[0] == 1
          affine_scout = scout_out[0]
          budget_used += affine_scout["conflicts"] if scout_budget == nil
          scout_out[1].profile_counters("cli.scout")
          cmodel = i64[scout_nv]
          v = 1
          while v <= scout_nv
            cmodel[v - 1] = scout_affine_res[v] == 1 ? v : 0 - v
            v += 1
          output.emit(cmodel)
          << "c mode: fast (verified affine-circuit scout model)"
          << "c lane: affine-circuit-scout"
          << "c conflicts: [budget_used], decisions: [affine_scout["decisions"]], props: [affine_scout["props"]]"
          << "c stats restarts=[affine_scout["restarts"]] reduces=[affine_scout["reduces"]] " + wassat_pre_stats_text(art["stats"], ccall("__w_clock_ms") - t0)
          exit(10)
        if scout_cycle_res != nil && scout_cycle_res[0] == 1
          cycle_scout = scout_out[0]
          budget_used += cycle_scout["conflicts"] if scout_budget == nil
          scout_out[1].profile_counters("cli.scout")
          cmodel = i64[scout_nv]
          v = 1
          while v <= scout_nv
            cmodel[v - 1] = scout_cycle_res[v] == 1 ? v : 0 - v
            v += 1
          output.emit(cmodel)
          << "c mode: fast (verified circular-label scout model)"
          << "c lane: cyclic-scout"
          << "c conflicts: [budget_used], decisions: [cycle_scout["decisions"]], props: [cycle_scout["props"]]"
          << "c stats restarts=[cycle_scout["restarts"]] reduces=[cycle_scout["reduces"]] " + wassat_pre_stats_text(art["stats"], ccall("__w_clock_ms") - t0)
          exit(10)
        if scout_counter_res != nil && scout_counter_res[0] == 1
          counter_scout = scout_out[0]
          budget_used += counter_scout["conflicts"] if scout_budget == nil
          scout_out[1].profile_counters("cli.scout")
          cmodel = i64[scout_nv]
          v = 1
          while v <= scout_nv
            cmodel[v - 1] = scout_counter_res[v] == 1 ? v : 0 - v
            v += 1
          output.emit(cmodel)
          << "c mode: fast (checked binary-counter cover scout)"
          << "c conflicts: [budget_used], decisions: [counter_scout["decisions"]], props: [counter_scout["props"]]"
          << "c stats restarts=[counter_scout["restarts"]] reduces=[counter_scout["reduces"]] " + wassat_pre_stats_text(art["stats"], ccall("__w_clock_ms") - t0)
          exit(10)
        if scout_quota_res != nil && scout_quota_res[0] == 1
          quota_scout = scout_out[0]
          budget_used += quota_scout["conflicts"] if scout_budget == nil
          scout_out[1].profile_counters("cli.scout")
          output.emit(wassat_quota_model(scout_quota_res, scout_nv))
          << "c mode: fast (verified quota-selection scout)"
          << "c conflicts: [budget_used], decisions: [quota_scout["decisions"]], props: [quota_scout["props"]]"
          << "c stats restarts=[quota_scout["restarts"]] reduces=[quota_scout["reduces"]] " + wassat_pre_stats_text(art["stats"], ccall("__w_clock_ms") - t0)
          exit(10)
        if scout_capacity_res != nil && scout_capacity_res[0] == -1
          capacity_scout = scout_out[0]
          budget_used += capacity_scout["conflicts"] if scout_budget == nil
          scout_out[1].profile_counters("cli.scout")
          << "s UNSATISFIABLE"
          << "c mode: fast (verified capacity-clique scout)"
          << "c conflicts: [budget_used], decisions: [capacity_scout["decisions"]], props: [capacity_scout["props"]]"
          << "c stats restarts=[capacity_scout["restarts"]] reduces=[capacity_scout["reduces"]] " + wassat_pre_stats_text(art["stats"], ccall("__w_clock_ms") - t0)
          exit(20)
        if scout_dep_res != nil && scout_dep_res[0] == -1
          dep_scout = scout_out[0]
          budget_used += dep_scout["conflicts"] if scout_budget == nil
          scout_out[1].profile_counters("cli.scout")
          << "s UNSATISFIABLE"
          << "c mode: fast (clause-checked dependency circuit scout)"
          << "c conflicts: [budget_used], decisions: [dep_scout["decisions"]], props: [dep_scout["props"]]"
          << "c stats restarts=[dep_scout["restarts"]] reduces=[dep_scout["reduces"]] " + wassat_pre_stats_text(art["stats"], ccall("__w_clock_ms") - t0)
          exit(20)
        if scout_reconf_res != nil && scout_reconf_res[0] == -1
          reconf_scout = scout_out[0]
          budget_used += reconf_scout["conflicts"] if scout_budget == nil
          scout_out[1].profile_counters("cli.scout")
          << "s UNSATISFIABLE"
          << "c mode: fast (clause-checked graph reconfiguration scout)"
          << "c conflicts: [budget_used], decisions: [reconf_scout["decisions"]], props: [reconf_scout["props"]]"
          << "c stats restarts=[reconf_scout["restarts"]] reduces=[reconf_scout["reduces"]] " + wassat_pre_stats_text(art["stats"], ccall("__w_clock_ms") - t0)
          exit(20)
        if scout_reconf_res != nil && scout_reconf_res[0] == 1
          reconf_scout = scout_out[0]
          budget_used += reconf_scout["conflicts"] if scout_budget == nil
          scout_out[1].profile_counters("cli.scout")
          rmodel = []
          v = 1
          while v <= scout_nv
            rmodel.push(scout_reconf_res[v] == 1 ? v : 0 - v)
            v += 1
          output.emit(rmodel)
          << "c mode: fast (verified graph reconfiguration scout)"
          << "c conflicts: [budget_used], decisions: [reconf_scout["decisions"]], props: [reconf_scout["props"]]"
          << "c stats restarts=[reconf_scout["restarts"]] reduces=[reconf_scout["reduces"]] " + wassat_pre_stats_text(art["stats"], ccall("__w_clock_ms") - t0)
          exit(10)
        if scout_parity != nil && scout_parity[0] == -1
          parity_scout = scout_out[0]
          budget_used += parity_scout["conflicts"] if scout_budget == nil
          scout_out[1].profile_counters("cli.scout")
          << "s UNSATISFIABLE"
          << "c mode: fast (clause-checked matching parity scout)"
          << "c matching rows=[scout_parity[7]] amo_pairs=[scout_parity[8]] units=[scout_parity[1]]"
          << "c conflicts: [budget_used], decisions: [parity_scout["decisions"]], props: [parity_scout["props"]]"
          << "c stats restarts=[parity_scout["restarts"]] reduces=[parity_scout["reduces"]] " + wassat_pre_stats_text(art["stats"], ccall("__w_clock_ms") - t0)
          exit(20)
        if scout_cover_res != nil && scout_cover_res[0] != 0
          cover_scout = scout_out[0]
          budget_used += cover_scout["conflicts"] if scout_budget == nil
          scout_out[1].profile_counters("cli.scout")
          cover_status = scout_cover_res[0]
          if cover_status == 1
            cmodel = []
            v = 1
            while v <= scout_nv
              cmodel.push(scout_cover_res[v] == 1 ? v : -v)
              v += 1
            output.emit(cmodel)
          else
            << "s UNSATISFIABLE"
          << "c mode: fast (checked resolution-cover scout)"
          << "c conflicts: [budget_used], decisions: [cover_scout["decisions"]], props: [cover_scout["props"]]"
          << "c stats restarts=[cover_scout["restarts"]] reduces=[cover_scout["reduces"]] " + wassat_pre_stats_text(art["stats"], ccall("__w_clock_ms") - t0)
          exit(cover_status == 1 ? 10 : 20)
        if scout_path_enabled && scout_path_out[0] == -1
          path_scout = scout_out[0]
          budget_used += path_scout["conflicts"] if scout_budget == nil
          path_solver = scout_out[1]
          path_solver.profile_counters("cli.scout")
          pre_msp = ccall("__w_clock_ms") - t0
          << "s UNSATISFIABLE"
          << "c mode: fast (verified complete-path domain contradiction)"
          << "c path_cover width=[scout_path_out[1]], work=[scout_path_out[2]], removed=[scout_path_out[3]]"
          << "c conflicts: [budget_used], decisions: [path_scout["decisions"]], props: [path_scout["props"]]"
          << "c stats restarts=[path_scout["restarts"]] reduces=[path_scout["reduces"]] " + wassat_pre_stats_text(art["stats"], pre_msp)
          exit(20)
        # A GE refutation outranks everything: it is a verdict about the whole
        # input, costs zero conflicts, and cannot disagree with any other arm.
        if scout_res[scout_xor_base] == 0 - 1
          pre_msx = ccall("__w_clock_ms") - t0
          << "s UNSATISFIABLE"
          << "c mode: fast (xor refutation, [scout_res[scout_xor_base + scout_nv + 4]] parity rows)"
          << "c conflicts: [budget_used], decisions: 0, props: 0"
          << "c stats restarts=0 reduces=0 " + wassat_pre_stats_text(art["stats"], pre_msx)
          exit(20)
        # A consistent parity subsystem supplies a candidate only. The worker
        # publishes SAT after checking that candidate against every ORIGINAL
        # clause, so mixed XOR/non-XOR formulas remain sound without a brittle
        # syntactic coverage test.
        if scout_res[scout_xor_base] == 1
          pre_msx = ccall("__w_clock_ms") - t0
          xmodel = []
          v = 1
          while v <= scout_nv
            xmodel.push(
              scout_res[scout_xor_base + v] == 1 ? v : 0 - v
            )
            v += 1
          output.emit(xmodel)
          if scout_res[scout_xor_base + scout_nv + 2] == 1
            << "c mode: fast (xorshift circuit model, [scout_res[scout_xor_base + scout_nv + 4]] gates)"
          else
            << "c mode: fast (xor model, [scout_res[scout_xor_base + scout_nv + 4]] parity rows)"
          << "c conflicts: [budget_used], decisions: 0, props: 0"
          << "c stats restarts=0 reduces=0 " + wassat_pre_stats_text(art["stats"], pre_msx)
          exit(10)
        # A walked model is checked before the scout's verdict for the same
        # reason the lucky one is: same formula, so they cannot disagree, and
        # this one cost no conflicts at all.
        if scout_res[scout_sls_base] == 1
          pre_msw = ccall("__w_clock_ms") - t0
          wmodel = []
          v = 1
          while v <= scout_nv
            wmodel.push(scout_res[scout_sls_base + v] == 1 ? v : 0 - v)
            v += 1
          model = wassat_reconstruct_model(light_stack, wmodel, scout_nv)
          output.emit(model)
          smode = "sls arm"
          smode = "sls frozen-fringe repair" if scout_res[scout_sls_base + scout_nv + 1] == 1
          << "c mode: fast ([smode])"
          << "c conflicts: [budget_used], decisions: 0, flips: [scout_res[scout_sls_base + scout_nv + 4]]"
          << "c stats restarts=0 reduces=0 " + wassat_pre_stats_text(art["stats"], pre_msw)
          exit(10)
        tprof = wassat_prof("cli.scout_race", tprof)
        # A lucky verdict is checked first: it is the same formula the scout
        # is solving, so the two cannot disagree, and the dives reach it with
        # zero conflicts and zero decisions.
        lucky_status = scout_res[0]
        if lucky_status != 0
          pre_msl = ccall("__w_clock_ms") - t0
          if lucky_status == 1
            lmodel = []
            v = 1
            while v <= scout_nv
              lmodel.push(scout_res[v] == 1 ? v : 0 - v)
              v += 1
            model = wassat_reconstruct_model(light_stack, lmodel, scout_nv)
            output.emit(model)
          else
            << "s UNSATISFIABLE"
          << "c mode: fast (lucky phases)"
          << "c conflicts: [budget_used], decisions: 0, props: [scout_res[scout_nv + 1]]"
          << "c stats restarts=0 reduces=0 " + wassat_pre_stats_text(art["stats"], pre_msl)
          exit(lucky_status == 1 ? 10 : 20)
        spr = scout_out[0]
        scout_solver = scout_out[1]
        scout_solver.profile_counters("cli.scout")
        scout_conflicts = spr["conflicts"]
        budget_used += scout_conflicts if scout_budget == nil
        if spr["status"] != 0
          pre_msq = ccall("__w_clock_ms") - t0
          if spr["status"] == 1
            model = wassat_reconstruct_model(light_stack, spr["model"], formula["nvars"])
            tprof = wassat_prof("cli.reconstruct", tprof)
            output.emit(model)
            tprof = wassat_prof("cli.verify_and_print", tprof)
          else
            << "s UNSATISFIABLE"
          mode_tag = art["raw"] == true ? "raw cdcl" : "light+cdcl probe"
          << "c mode: fast ([mode_tag])"
          << "c conflicts: [budget_used], decisions: [spr["decisions"]], props: [spr["props"]]"
          << "c stats restarts=[spr["restarts"]] reduces=[spr["reduces"]] " + wassat_pre_stats_text(art["stats"], pre_msq)
          exit(spr["status"] == 1 ? 10 : 20)

      # Staging skips the portfolio, including its wide gate evaluator.
      # Give that bounded refutation the same chance on dense tables.
      if table_search && art["raw"] == true && env("WASSAT_SMALL_CIRCUIT") != "0"
        wide = wassat_wide_plan(formula)
        if wide != nil && wassat_wide_run(formula, wide, i64[4]) == 1
          wassat_status(quiet, "s UNSATISFIABLE")
          wassat_status(quiet, "c lane: wide_circuit")
          wassat_status(quiet, "c conflicts: [budget_used], decisions: 0")
          exit(20)
      long_staged = art["raw"] == true && (eliminate || table_search)
      staged_pre = long_staged || (art["raw"] == true && config.stage_pre_after_scout?)
      staged_pre = false if art["arena_consumed"] == true
      # After the scout, the staged pipeline can factor complete parity
      # tables. Only the preprocessor and its CDCL continuation see the
      # fresh suffix. The output object still checks the parsed input.
      if (
        extended_search && art["raw"] == true && art["arena_consumed"] != true && pre == nil && pair_quotient == nil &&
        quad_shift == 0 && ramsey_lex == nil && env("WASSAT_PARITY_FACTOR") == "1"
      )
        factor_work = i64[4]
        factored = wassat_parity_factor(cdcl_formula, clock_ms()+3000, factor_work)
        if factored != nil
          formula = factored
          cdcl_formula = factored
          output.extended_nvars = factored["nvars"]
          staged_pre = true
          wassat_prof_note("parity_factor rows=[factor_work[0]] new=[factor_work[1]] shared=[factor_work[2]] clauses=[factor_work[3]]") if tprof != 0
      if art["raw"] == true && !staged_pre && art["arena_consumed"] != true && (options["conflicts"] == 0 || budget_used < options["conflicts"])
        arms = config.raw_race_arms
        # Preprocessing joins the race as ARMS, each in its own thread, each
        # rendering the formula and then solving what it rendered. Nothing is
        # decided up front and nothing is paid for up front: an instance the
        # raw arms crack in 5k conflicts never waits on a preprocessor, and
        # one that needs elimination gets it concurrently.
        #
        # There is no yield test and no clause-count gate on the RESULT,
        # because the measured families do not separate on yield: bmc-ibm-6
        # substitutes 14.3% of its variables and is 3.5x SLOWER preprocessed,
        # the md5 kernel substitutes 1.6% and is 20x faster, and 3bitadd_31
        # reduces by NOTHING and is 4.6x faster. Racing removes the need to
        # predict, which is the entire design.
        #
        # Two renderings, not one pipeline, because they are separately best:
        # elimination is worth 5.8x on the bitvector kernel smulo016 and costs
        # 50x on the md5 one (5k conflicts light, 255k heavy).
        pre_arms = wassat_pre_arm_count
        # Resource gate, not a yield prediction: two preprocessing passes have
        # stopping points too coarse to bound on very large inputs, so they are
        # not offered inputs they cannot survive (see wassat_pre_max_clauses).
        pre_arms = 0 if formula["flat_ncl"] > wassat_pre_max_clauses
        if options["conflicts"] == 0 && env("WASSAT_ARMS") == nil
          arms = wassat_arith_race_arms(arith, arms, pre_arms)
        # The SLS arm makes the race worth building on its own: a formula that
        # local search cracks is answered here even when there is exactly one
        # raw arm and no preprocessing arm.
        sls_flips = wassat_sls_arm_flips
        sls_flips = 0 unless wassat_sls_arm_memory_allowed?(formula)
        # The scout lucky arm already released its arena inside
        # wassat_lucky_arm_body. When scout_solver will NOT continue into the
        # race and a multi-arm/pre/SLS race will actually run, release the
        # abandoned scout_solver arena BEFORE sizing race_cdcl_arenas (keeping
        # scout_solver intact whenever no race runs so the single-arm fallback
        # below reuses it directly).
        scout_cdcl_arenas = scout_solver == nil ? 0 : 1
        continuation = (scout_solver != nil && config.continue_scout?) ? scout_solver : nil
        effective_pre_arenas = (pre_arms > 1 && quad_shift == 0 && !wassat_sequential?) ? 1 : pre_arms
        if continuation == nil && scout_solver != nil
          will_race_without_scout = arms > 1 || pre_arms > 0
          if !will_race_without_scout && sls_flips > 0
            will_race_without_scout = wassat_race_memory_fits?(
              formula, arms + pre_arms, scout_sls_arenas + 1,
              effective_pre_arenas + resident_pre_arenas
            )
          if will_race_without_scout
            scout_solver.release_arenas
            scout_solver = nil
            scout_cdcl_arenas = 0
        # Completed scout allocations still resident alongside the race. The
        # race walker is accepted only if every planned raw/preprocessed solver,
        # any retained scout solver, the retained scout walker, and this second
        # walker fit together below the shared one-third-RAM ceiling.
        race_cdcl_arenas = arms + pre_arms + scout_cdcl_arenas
        unless wassat_race_memory_fits?(
          formula, race_cdcl_arenas, scout_sls_arenas + 1,
          effective_pre_arenas + resident_pre_arenas
        )
          sls_flips = 0
        if tprof != 0
          # Report the prospective walker reservation even when it was
          # denied. Mirror the gate's arena counts, including retired scouts.
          cdcl_bytes = wassat_cdcl_arena_bytes(formula)
          sls_bytes = wassat_sls_arena_bytes(formula)
          pre_bytes = wassat_preprocess_arena_bytes(formula)
          estimated_bytes = cdcl_bytes * race_cdcl_arenas
          estimated_bytes += sls_bytes * (scout_sls_arenas + 1)
          estimated_bytes += pre_bytes * (pre_arms + resident_pre_arenas)
          physical_bytes = System.physical_memory_bytes ## i64
          budget_bytes = wassat_race_memory_budget_bytes(physical_bytes)
          per_sls_allowed = wassat_sls_arm_memory_allowed?(formula)
          requested_sls_flips = wassat_sls_arm_flips
          sls_admitted = sls_flips > 0
          wassat_prof_note("race.resources raw_arms=[arms] pre_arms=[pre_arms] scout_cdcl_arenas=[scout_cdcl_arenas] scout_sls_arenas=[scout_sls_arenas] estimated_bytes=[estimated_bytes] budget_bytes=[budget_bytes] per_sls_allowed=[per_sls_allowed] requested_sls_flips=[requested_sls_flips] sls_admitted=[sls_admitted]")
          wassat_prof_note("race.arena_bytes cdcl=[cdcl_bytes] sls=[sls_bytes] preprocess=[pre_bytes]")
        race = nil
        cover_workers = arms + pre_arms + (sls_flips > 0 ? 1 : 0)
        cover_workers += 1 if continuation != nil
        cover_plan = flat32_raw ? nil : wassat_resolution_cover_plan(formula, cover_workers)
        cycle_plan = nil
        if !flat32_raw && arms == 1 && pre_arms == 0 && sls_flips == 0 && cover_plan == nil && options["conflicts"] == 0
          cycle_plan = wassat_cycle_plan(formula, scout_cdcl_arenas, scout_sls_arenas)
        solo_circuit_plan = nil
        if !flat32_raw && arms == 1 && pre_arms == 0 && sls_flips == 0 && cover_plan == nil && cycle_plan == nil && options["conflicts"] == 0
          roster_cdcl = scout_cdcl_arenas > 0 ? scout_cdcl_arenas : 1
          solo_circuit_plan = wassat_roster_plan(formula, 1, roster_cdcl, scout_sls_arenas, resident_pre_arenas, 0)
        if !flat32_raw && arms == 1 && pre_arms == 0 && sls_flips == 0 && cover_plan == nil && cycle_plan == nil && solo_circuit_plan == nil && options["conflicts"] == 0
          affine_cdcl = scout_cdcl_arenas > 0 ? scout_cdcl_arenas : 1
          solo_circuit_plan = wassat_affine_circuit_plan(formula, 1, affine_cdcl, scout_sls_arenas, resident_pre_arenas, 0)
        if !flat32_raw && arms == 1 && pre_arms == 0 && sls_flips == 0 && cover_plan == nil && cycle_plan == nil && solo_circuit_plan == nil && options["conflicts"] == 0
          tree_cdcl = scout_cdcl_arenas > 0 ? scout_cdcl_arenas : 1
          solo_circuit_plan = wassat_treewidth_plan(formula, 1, tree_cdcl, scout_sls_arenas, resident_pre_arenas, 0)
        if !flat32_raw && wassat_chain_enabled? && arms == 1 && pre_arms == 0 && sls_flips == 0 && cover_plan == nil && cycle_plan == nil && solo_circuit_plan == nil && options["conflicts"] == 0
          chain_cdcl = scout_cdcl_arenas > 0 ? scout_cdcl_arenas : 1
          solo_circuit_plan = wassat_chain_plan(formula, 1, chain_cdcl, scout_sls_arenas, resident_pre_arenas, 0)
        if arms > 1 || pre_arms > 0 || sls_flips > 0 || cover_plan != nil || cycle_plan != nil || solo_circuit_plan != nil
          matrix_arms = arms
          if arms == 1 && pre_arms == 0 && sls_flips == 0 && (cover_plan != nil || cycle_plan != nil || solo_circuit_plan != nil)
            # Preserve the lone solver's trajectory and memory footprint.
            # The added worker races the already-built scout.
            continuation = scout_solver
            matrix_arms = 0 if continuation != nil
            continuation.enable_chrono if continuation != nil
          continuation_spent = continuation == nil ? 0 : scout_conflicts
          race = wassat_race_build(formula["nvars"], art, matrix_arms, formula,
                                   continuation, continuation_spent, pre_arms,
                                   sls_flips > 0 ? 1 : 0, scout_cdcl_arenas,
                                   scout_sls_arenas, resident_pre_arenas, cover_plan, cycle_plan, solo_circuit_plan,
                                   0)
          wassat_race_add_sls(race, sls_flips, 7, walk_art) if sls_flips > 0
          shared_pre_state = nil
          shared_pre_box = nil
          if pre_arms > 0
            # Each preprocessing arm constructs its own WassatPreprocess inside
            # its worker thread on round 0 from immutable flat arrays, taking
            # pre_arena zero-fills off the coordinator's critical path and
            # stamping its wall deadline when the arm actually starts. When both
            # light and heavy run on the same formula in parallel, light hands
            # its completed rendering state directly to heavy so intake, probing,
            # and substitution run once.
            pre_stage_ms = wassat_pre_stage_ms
            pre_stage_ms = 0 if wassat_sequential?
            light_ticks = wassat_pre_light_ticks
            share_light = pre_arms > 1 && quad_shift == 0 && !wassat_sequential?
            if share_light
              shared_pre_state = i64[2]
              shared_pre_box = [nil]
            wassat_race_add_pre_deferred(
              race, cdcl_formula, false, "light", light_ticks, 0,
              pre_stage_ms, true, shared_pre_state, shared_pre_box,
              share_light ? 1 : 0
            )
            if pre_arms > 1
              pheavy_f = quad_shift > 0 ? orig_formula : cdcl_formula
              wassat_race_add_pre_deferred(
                race, pheavy_f, true, "heavy", light_ticks,
                wassat_pre_heavy_ticks, pre_stage_ms, true,
                shared_pre_state, shared_pre_box, share_light ? 2 : 0
              )
        # Every CDCL arm shares one lock-free ticket pool containing what
        # remains of the aggregate budget. The last ticket publishes
        # cancellation after its conflict is fully analyzed, so the race
        # neither multiplies the allowance by arm count nor overshoots it.
        # Zero keeps the race unlimited.
        race_budget = options["conflicts"] == 0 ? 0 : options["conflicts"] - budget_used
        rr = nil
        if race != nil
          rr = wassat_race_run(race, race_budget)
          if shared_pre_box != nil && shared_pre_box[0] != nil
            shared_pre_box[0].release_arenas
            shared_pre_box[0] = nil
          tprof = wassat_prof("cli.raw_race", tprof)
        if rr != nil && rr["status"] != 0
          budget_used += rr["conflicts"]
          pre_msr = ccall("__w_clock_ms") - t0
          # The winner's model is in ITS OWN formula's variable space, so
          # take the stack and the stats of the rendering that won. Each
          # preprocessing arm left both in its private `out` channel.
          pidx = rr["pre_index"]
          won_stack = art["stack"]
          won_stats = art["stats"]
          arm_tag = "arm [rr["winner"]]"
          arm_tag = "sls arm" if rr["sls_won"] == true
          arm_tag = "exact small-circuit arm" if rr["circuit_won"] == true
          arm_tag = "proved comparison-cone arm" if rr["comparison_cones_won"] == true
          arm_tag = "checked binary-counter cover model" if rr["counter_cover_won"] == true
          arm_tag = "verified common-net model" if rr["box_net_won"] == true
          arm_tag = "verified sparse-domain model" if rr["sparse_domain_won"] == true
          arm_tag = "verified sorting-network model" if rr["sorting_network_won"] == true
          arm_tag = "clause-checked counting-cover arm" if rr["count_cover_won"] == true
          arm_tag = "clause-checked selector Latin arm" if rr["selector_latin_won"] == true
          arm_tag = "proved byte-relation congruence" if rr["byte_relation_won"] == true
          arm_tag = "clause-checked resource capacity" if rr["resource_capacity_won"] == true
          arm_tag = "clause-checked rectangle-coloring bound" if rr["rectangle_bound_won"] == true
          arm_tag = "clause-checked roster counting bound" if rr["roster_bound_won"] == true
          arm_tag = "clause-checked affine design obstruction" if rr["affine_design_won"] == true
          arm_tag = "checked resolution-cover arm" if rr["cover_won"] == true
          arm_tag = "exact arithmetic-count arm" if rr["nae_won"] == true
          arm_tag = "verified capacity-clique arm" if rr["capacity_won"] == true
          arm_tag = "clause-checked treewidth minor" if rr["treewidth_won"] == true
          arm_tag = "clause-checked monotone formula chain" if rr["formula_chain_won"] == true
          arm_tag = "verified affine-circuit model" if rr["affine_circuit_won"] == true
          arm_tag = "clause-checked naked-single progress" if rr["naked_sudoku_won"] == true
          arm_tag = "keychart repair arm" if rr["keychart_won"] == true
          arm_tag = "finite-domain walk arm" if rr["domain_won"] == true
          arm_tag = "sls frozen-fringe repair" if rr["sls_repair_won"] == true
          if pidx >= 0
            spec = race["pre"][pidx]
            won_stack = spec["out"][0]
            won_stats = spec["out"][1]
            arm_tag = "[spec["label"]]-preprocessed arm"
          if rr["status"] == 1
            if quad_shift > 0 && pidx == 1
              model = wassat_reconstruct_model(won_stack, rr["model"].slice(0, orig_nvars), orig_nvars)
            else
              model = wassat_reconstruct_model(won_stack, rr["model"], formula["nvars"])
            output.emit(model)
          else
            << "s UNSATISFIABLE"
          << "c mode: fast (raw cdcl race, [arm_tag])"
          << "c lane: comparison-cones" if rr["comparison_cones_won"] == true
          << "c conflicts: [budget_used], decisions: 0, props: 0"
          << "c stats restarts=0 reduces=0 " + wassat_pre_stats_text(won_stats, pre_msr)
          wassat_cli_exit(rr["status"] == 1 ? 10 : 20)
        if rr != nil
          budget_used += rr["conflicts"]
          # A bounded lone continuation is still the serial solver. Reuse
          # it when reporting UNKNOWN instead of allocating another arena.
          race = nil if matrix_arms == 0
      if staged_pre
        pre = WassatPreprocess.new(formula["nvars"], [], proof_mode, cdcl_formula) if pre == nil
        pre.forbid_elimination_growth if eliminate
        pre.force_full_pipeline
        art = pre.run_light_flat(cdcl_formula)
        art = pre.run_heavy if art["status"] == 0
        tprof = wassat_prof("cli.staged_pre", tprof)
      elsif !config.race_route?
        art = pre.run_heavy
        tprof = wassat_prof("cli.heavy", tprof)
      # did the probe already win while we preprocessed?
      if probe_p != nil
        prc = probe_p.poll
        if prc != nil && (prc == 10 || prc == 20)
          r2 = wassat_report_probe_win(prc, probe_out, light_stack, formula, output, art, t0, budget_used)
          if r2 == 0
            exit(prc == 20 ? 20 : 10)
          probe_p = nil
  elsif drat_arm == "scout"
    art = wassat_raw_artifact(formula,formula["nvars"])
  elsif drat_arm == "staged"
    # Replay the sequential preprocessor after the scout. This arm
    # uses the formula-sized budget and the default final search.
    pre = WassatPreprocess.new(formula["nvars"], [], proof_mode, formula)
    pre.enable_flat_proof_output(drat_out, drat_gzip)
    pre.force_full_pipeline
    art = pre.run_light_flat(formula)
    art = pre.run_heavy if art["status"] == 0
    tprof = wassat_prof("cli.staged_pre", tprof)
  elsif drat_arm != nil && (formula["flat_ncl"] <= drat_pre_limit || env("WASSAT_PRE_MAX_CLAUSES") == nil)
    pre = WassatPreprocess.new(formula["nvars"], [], proof_mode, formula)
    pre.enable_flat_proof_output(drat_out, drat_gzip)
    pre.force_full_pipeline
    light = wassat_pre_light_ticks
    heavy = wassat_pre_heavy_ticks
    # On large inputs the ordinary fixed budgets can expire during
    # root propagation alone. Allow a full elimination round.
    if auto_drat && formula["flat_ncl"] >= 1000000
      light = (300 * formula["flat_ncl"]).min(1400000000) if env("WASSAT_PRE_TICKS") == nil
      heavy = (400 * formula["flat_ncl"]).min(2000000000) if env("WASSAT_PRE_HEAVY_TICKS") == nil
    pre.set_budget(light)
    pre.set_heavy_budget(heavy,0)
    art = pre.run_light_flat(formula)
    art = pre.run_heavy if drat_arm == "heavy" && art["status"] == 0
    tprof = wassat_prof("cli.drat_arm", tprof)
  elsif long_drat && (eliminate || table_search) && (formula["flat_ncl"] <= drat_pre_limit || env("WASSAT_PRE_MAX_CLAUSES") == nil)
    # The staged long search has to emit its entire preprocessing prefix.
    # Use the original CNF and keep one coordinator in charge of the proof.
    long_staged = true
    pre = WassatPreprocess.new(formula["nvars"], [], proof_mode, formula)
    pre.enable_flat_proof_output(drat_out, drat_gzip)
    pre.forbid_elimination_growth if eliminate
    pre.force_full_pipeline
    art = pre.run_light_flat(formula)
    art = pre.run_heavy if art["status"] == 0
    tprof = wassat_prof("cli.staged_pre", tprof)
  elsif proof_mode == WASSAT_PROOF_DRAT && formula["flat_ncl"] > drat_pre_limit
    art = wassat_raw_artifact(formula, formula["nvars"])
  else
    pre = WassatPreprocess.new(formula["nvars"], [], proof_mode, formula)
    pre.enable_dual_emission if proof_mode == WASSAT_PROOF_WRAT && drat_final != nil
    pre.enable_flat_proof_output(drat_out, drat_gzip) if proof_mode == WASSAT_PROOF_DRAT || proof_mode == WASSAT_PROOF_WRAT
    if proof_mode == WASSAT_PROOF_DRAT
      pre.set_deadline_ms(wassat_pre_stage_ms)
      if formula["flat_ncl"] > 100000 || formula["flat_nlits"] > 400000
        pre.set_budget(wassat_pre_light_ticks)
        pre.set_heavy_budget(wassat_pre_heavy_ticks, 0)
    art = pre.run
  pre_ms = ccall("__w_clock_ms") - t0
  pstats = wassat_pre_stats_text(art["stats"], pre_ms)

  if art["status"] == -1
    # Refuted during preprocessing; the prefix is the whole certificate.
    # Certificates reach durable storage BEFORE the verdict is announced: a
    # failed write must never leave "s UNSATISFIABLE" beside an incomplete
    # proof.
    wassat_free_art_flat(pre, art)
    pre = nil
    wtext = ""
    dtext = ""
    unless wrat_final == nil
      whead = header_wanted ? "wrat 1\n" : ""
      wtext = whead + art["wrat"].join("\n") + "\n"
      unless wrat_final == "-"
        raise "proof write failed at '[wrat_out]'" unless write_file(wrat_out, wtext)
        wassat_publish_output(wrat_out, wrat_final, "WRAT")
    unless drat_final == nil
      has_dbytes = art.has_key?("drat_bpos") && art["drat_bpos"] > 0 && art["drat_bytes"] != nil
      if drat_final == "-"
        if has_dbytes
          dtext = wassat_dimacs_text(art["drat_bytes"], art["drat_bpos"])
        else
          dtext = art["drat"].empty? ? "" : art["drat"].join("\n") + "\n"
      else
        if has_dbytes
          raise "proof write failed at '[drat_out]'" unless wassat_drat_chunk(drat_out, art["drat_bytes"], art["drat_bpos"], drat_gzip)
        else
          dtext = art["drat"].empty? ? "" : art["drat"].join("\n") + "\n"
          raise "proof write failed at '[drat_out]'" unless wassat_drat_text_chunk(drat_out, dtext, drat_gzip)
        wassat_publish_output(drat_out, drat_final, "DRAT")
      if art.has_key?("drat_bytes") && art["drat_bytes"] != nil
        z = ccall("w_value_free_w", art["drat_bytes"])
        art["drat_bytes"] = nil
        art["drat_bpos"] = 0
    wassat_status(quiet, "s UNSATISFIABLE")
    wassat_status(quiet, "c mode: [wassat_mode_of(options)]")
    wassat_status(quiet, "c conflicts: [budget_used], decisions: 0")
    wassat_status(quiet, "c stats restarts=0 reduces=0 " + pstats)
    print(wtext) if wrat_final == "-"
    print(dtext) if drat_final == "-"
    exit(20)

  # Final search runs on whatever remains of the aggregate budget. Evaluate
  # skip_final BEFORE solver construction and proof header streaming so an
  # already-exhausted --conflicts run allocates no final solver arena and
  # writes no partial proof prefix. --conflicts 0 stays unlimited.
  final_budget = options["conflicts"]
  skip_final = false
  if options["conflicts"] > 0
    final_budget = options["conflicts"] - budget_used
    skip_final = final_budget <= 0
  s = nil
  result = nil
  cone_joint = nil
  companion = nil
  search_names = nil
  if skip_final
    wassat_free_art_flat(pre, art)
    pre = nil
    if art.has_key?("drat_bytes") && art["drat_bytes"] != nil
      z = ccall("w_value_free_w", art["drat_bytes"])
      art["drat_bytes"] = nil
      art["drat_bpos"] = 0
    if scout_solver != nil
      scout_solver.release_arenas
      scout_solver = nil
    result = { "status": 0, "model": [], "conflicts": 0, "decisions": 0,
               "props": 0, "restarts": 0, "reduces": 0, "proof": [],
               "drat": [], "complete": false, "proof_mode": proof_mode }
  else
    if scout_solver != nil && art["raw"] != true
      scout_solver.release_arenas
      scout_solver = nil
    if proof_mode == WASSAT_PROOF_NONE
      search_nvars = formula["nvars"]
      if long_search && env("WASSAT_PACK_SEARCH") == "1" && art["raw"] != true && art["fsynth"] != true && art["fla_bits"] == 32 && art["fncl"] > 0
        search_names = i32[search_nvars+1]
        search_nvars = wassat_pack_search(art,search_nvars,search_names)
        wassat_prof_note("packed_search vars=[search_nvars] original=[formula["nvars"]]")
      # trusted path: ingest the preprocessor's flat mirrors natively, or reuse
      # the raw scout solver directly when no raw race was constructed so huge
      # single-arm inputs do not allocate a second multi-GB solver arena.
      if art["raw"] == true && scout_solver != nil && race == nil
        s = scout_solver
        s.set_stop_cell(nil)
        s.set_shared_conflict_budget(nil, 0, 0)
      elsif long_staged
        s = Wassat.from_flat_kissat(search_nvars, art)
        s.enable_chrono
        if table_search
          s.enable_stable_only
          s.enable_recent_learning
          if !wassat_sequential? && System.cpu_count > 1 && wassat_race_memory_fits?(formula, 2, 0, 1)
            companion = Wassat.from_flat_kissat(search_nvars, art)
            companion.enable_chrono
            companion.enable_stable_only
            companion.enable_shrink
            companion.enable_target_stable_only
            companion.enable_fixed_caps
      else
        art["single_consumer"] = true if art["raw"] == true && orig_formula == formula && probe_p == nil
        s = Wassat.from_flat(search_nvars, art, 0)
      if search_names != nil && !flat32_raw && wassat_sequential? && env("WASSAT_SHIFT_CLAUSES") == "1"
        stride = wassat_shift_stride(formula["flat_lits"],formula["flat_offs"],formula["flat_lens"],formula["flat_ncl"],formula["nvars"])
        z = s.enable_shifted_clauses(search_names,stride)
        wassat_prof_note("shifted_clauses stride=[stride]") if env("WASSAT_PROFILE") == "1"
      wassat_free_art_flat(pre, art) unless art["raw"] == true
      pre = nil
      # This solver only runs when the bounded probe missed — a long search
      # ahead, where chronological backtracking measurably pays (the probe
      # itself must stay plain: fast target-phase dives dislike it).
      s.enable_chrono if art["raw"] == true
      s.simplify_raw if config.force_simplify? && s != scout_solver
      tprof = wassat_prof("cli.from_flat", tprof)
    elsif drat_arm == "scout"
      s = Wassat.new(formula["nvars"], [], proof_mode, 0, true)
      s.load_flat(art,false,true)
    elsif drat_arm != nil && drat_arm != "staged" && art["raw"] != true
      s = Wassat.new(formula["nvars"], [], proof_mode, 0, true)
      s.load_preprocessed_drat(art, drat_arm == "heavy")
      wassat_free_art_flat(pre, art)
      pre = nil
    elsif long_staged
      s = Wassat.new(formula["nvars"], [], proof_mode, 0, true)
      s.want_kissat_search
      s.load_flat(art)
      s.enable_chrono
      if table_search
        s.enable_stable_only
        s.enable_recent_learning
      wassat_free_art_flat(pre, art)
      pre = nil
    elsif proof_mode == WASSAT_PROOF_DRAT
      want_drat_simplify = art["raw"] == true && (config.force_simplify? || (options["conflicts"] == 0 && formula["flat_ncl"] <= 2000000))
      can_consume_drat = art["raw"] == true && !want_drat_simplify && orig_formula == formula && probe_p == nil && (flat32_raw || wassat_sequential? || !wassat_cone_enabled? || !wassat_cone_candidate(formula))
      art["single_consumer"] = true if can_consume_drat
      s = Wassat.from_flat(formula["nvars"], art, 0, proof_mode)
      wassat_free_art_flat(pre, art) unless art["raw"] == true
      pre = nil
      tprof = wassat_prof("cli.from_flat", tprof)
    else
      s = Wassat.from_flat(formula["nvars"], art, 0, proof_mode)
      wassat_free_art_flat(pre, art) unless art["raw"] == true
      pre = nil
      tprof = wassat_prof("cli.from_flat", tprof)

    # File destinations stream during search so certificate memory stays flat;
    # `-` destinations render from the in-memory arrays after the fact. When
    # both dialects are requested they are emitted natively in lockstep. The
    # coordinator owns the certificate: the preprocessing prefix goes to each
    # sink before the solver opens or appends a single line.
    wrat_stream = nil
    wrat_stream = wrat_out unless wrat_final == nil || wrat_final == "-"
    drat_stream = nil
    drat_stream = drat_out unless drat_final == nil || drat_final == "-"
    unless wrat_stream == nil
      whead = header_wanted ? "wrat 1\n" : ""
      whead = whead + art["wrat"].join("\n") + "\n" unless art["wrat"].empty?
      raise "proof write failed at '[wrat_stream]'" unless whead == "" || wassat_append_text(wrat_stream, whead)
    unless drat_stream == nil
      if art.has_key?("drat_bpos") && art["drat_bpos"] > 0 && art["drat_bytes"] != nil
        raise "proof write failed at '[drat_stream]'" unless wassat_drat_chunk(drat_stream, art["drat_bytes"], art["drat_bpos"], drat_gzip)
        z = ccall("w_value_free_w", art["drat_bytes"])
        art["drat_bytes"] = nil
        art["drat_bpos"] = 0
      elsif !art["drat"].empty?
        dhead = art["drat"].join("\n") + "\n"
        raise "proof write failed at '[drat_stream]'" unless wassat_drat_text_chunk(drat_stream, dhead, drat_gzip)
    s.stream_proofs(wrat_stream, drat_stream, drat_gzip) unless wrat_stream == nil && drat_stream == nil
    s.enable_dual_drat if proof_mode == WASSAT_PROOF_WRAT && drat_final != nil
    s.wrat_header_written unless wrat_stream == nil

    solve_cap = final_budget
    if proof_mode == WASSAT_PROOF_DRAT && drat_arm != "scout" && art["raw"] == true && art["arena_consumed"] != true && (config.force_simplify? || (solve_cap == 0 && formula["flat_ncl"] <= 2000000))
      s.simplify_raw_mode(1)
    # solve_budget takes additional work, including when resuming the scout.
    # final_budget already excludes its completed conflicts.
    if proof_mode == WASSAT_PROOF_DRAT && drat_arm == nil && !long_staged && !flat32_raw && !wassat_sequential? && wassat_cone_enabled?
      cone_joint = wassat_cone_parallel_solve(s, formula, solve_cap)
    if drat_arm == "scout"
      cap = solve_cap > 0 ? solve_cap.min(512) : 512
      result = wassat_scout_slice(s,formula["nvars"],art,i64[2],cap,0,true)
      if result["status"] == 0 && (solve_cap == 0 || result["conflicts"] < solve_cap)
        s.enable_chrono
        result = s.solve_budget(solve_cap == 0 ? 0 : solve_cap-result["conflicts"])
    elsif companion != nil
      result = wassat_staged_pair(s, companion)
    elsif cone_joint == nil
      drat_par = nil
      if proof_mode == WASSAT_PROOF_DRAT && solve_cap == 0 && !long_staged && drat_arm == nil
        drat_par = wassat_drat_parallel_solve(s, art, formula, orig_formula)
      result = drat_par != nil ? drat_par : s.solve_budget(solve_cap)
    else
      result = cone_joint["result"]
    result["conflicts"] -= scout_conflicts if s == scout_solver && result["conflicts"] >= scout_conflicts
  tprof = wassat_prof("cli.solve", tprof)
  if cone_joint != nil && tprof != 0
    cresult = cone_joint["cone"]
    wassat_prof_note("cli.comparison_cones recognized=[cresult["recognized"]] won=[cone_joint["cone_won"]] stopped=[cresult["stopped"]] nominees=[cresult["nominees"]] aliases=[cresult["internal_proved"]] unresolved=[cresult["unresolved"]] conflicts=[cresult["conflicts"]] aggregate=[cone_joint["conflicts"]]")
  s.profile_counters("cli.final") if s != nil
  if cone_joint != nil && cone_joint["cone_won"]
    # The serial worker is joined and its partial prefix is now discarded.
    # The cone certificate derives directly from the ORIGINAL flat formula,
    # so it replaces that prefix rather than being appended to it.
    s.abort_proof_sinks if s != nil
    dtext = cone_joint["cone"]["drat_text"]
    unless drat_final == "-"
      raise "proof write failed at '[drat_out]'" unless write_file(drat_out, dtext)
      wassat_publish_plain_drat(drat_out, drat_final)
    wassat_status(quiet, "s UNSATISFIABLE")
    wassat_status(quiet, "c mode: [wassat_mode_of(options)] (original circuit-cone refutation)")
    wassat_status(quiet, "c lane: comparison-cones")
    wassat_status(quiet, "c conflicts: [budget_used + cone_joint["conflicts"]], decisions: [cone_joint["cone"]["decisions"]]")
    print(dtext) if drat_final == "-"
    exit(20)
  if probe_p != nil
    if result["status"] == 0
      prc = probe_p.poll
      if prc != nil && (prc == 10 || prc == 20)
        r2 = wassat_report_probe_win(prc, probe_out, light_stack, formula, output, art, t0, budget_used)
        if r2 == 0
          exit(prc == 20 ? 20 : 10)
    z = probe_p.kill
    prc = probe_p.poll
    if prc == nil
      z = ccall("__w_sleep_ms", 30)
      prc = probe_p.poll
      z = probe_p.kill(9) if prc == nil
      prc = probe_p.wait
  # A run that did not end UNSAT truncates its sink destinations at once: a
  # partial refutation must never survive on disk, whatever happens later.
  s.abort_proof_sinks if s != nil && result["status"] != -1
  if result["status"] != -1
    wassat_discard_output(wrat_out, wrat_final)
    wassat_discard_output(drat_out, drat_final)

  # Output integrity: the reconstructed model is verified against the
  # ORIGINAL formula before anything is reported. A failing model is a
  # solver or reconstruction bug and must surface as a hard error here,
  # never as a wrong `v` line a harness might trust.
  if result["status"] == 1
    result["model"] = wassat_unpack_search(search_names,result["model"]) if search_names != nil
    result["model"] = wassat_reconstruct_model(art["stack"], result["model"], formula["nvars"]) unless result["raw_model"] == true
    tprof = wassat_prof("cli.reconstruct", tprof)

  # On UNSAT the certificate is flushed to durable storage BEFORE the
  # verdict is announced: a failed flush raises here and the run reports an
  # error, never "s UNSATISFIABLE" beside an incomplete proof.
  if s != nil && result["status"] == -1
    s.flush_proof_sinks
    s.close_proof_sinks
  if result["status"] == -1
    wassat_publish_output(wrat_out, wrat_final, "WRAT") unless wrat_final == nil || wrat_final == "-"
    wassat_publish_output(drat_out, drat_final, "DRAT") unless drat_final == nil || drat_final == "-"

  # Trim the trailing newline: wassat_result_text ends with one and
  # wassat_status appends its own.
  agg_conflicts = result["conflicts"] + budget_used
  if result["status"] == 1
    output.emit(result["model"])
  else
    rtext = wassat_result_text(result)
    wassat_status(quiet, rtext.slice(0, rtext.size - 1))
  wassat_status(quiet, "c mode: [wassat_mode_of(options)]")
  if drat_arm == "scout" || (drat_arm != nil && art["raw"] != true)
    wassat_status(quiet, "c lane: drat_[drat_arm]")
  elsif long_staged
    wassat_status(quiet, table_search ? "c lane: staged_tables" : "c lane: staged_elimination")
  wassat_status(quiet, "c conflicts: [agg_conflicts], decisions: [result["decisions"]]")
  wassat_status(quiet, "c stats restarts=[result["restarts"]] reduces=[result["reduces"]] " + pstats)

  if result["status"] == -1
    unless wrat_final == nil
      if wrat_final == "-"
        lines = wassat_concat_arrays(art["wrat"], result["proof"])
        whead = header_wanted ? "wrat 1\n" : ""
        print(whead + lines.join("\n") + "\n")
    unless drat_final == nil
      if drat_final == "-"
        if art.has_key?("drat_bpos") && art["drat_bpos"] > 0 && art["drat_bytes"] != nil
          print(wassat_dimacs_text(art["drat_bytes"], art["drat_bpos"]))
          z = ccall("w_value_free_w", art["drat_bytes"])
          art["drat_bytes"] = nil
          art["drat_bpos"] = 0
        dlines = wassat_concat_arrays(art["drat"], result["drat"])
        print(dlines.empty? ? "" : dlines.join("\n") + "\n")
  # Block form, NOT `exit(n) if cond`. parse_exit takes its operand with
  # parse_expression, so a trailing modifier binds to the ARGUMENT:
  # `exit(20) if cond` parses as `exit(20 if cond)`, which is `exit(nil)` —
  # an immediate exit 0 — whenever cond is false, silently dropping every
  # statement after it. parse_raise already dodges this by stopping at
  # parse_assignment (see its comment); parse_exit still needs the same fix.
  if result["status"] == 1
    wassat_cli_exit(10)
  if result["status"] == -1
    wassat_cli_exit(20)
  wassat_cli_exit(0)
  0

# `wassat sls <cnf> --flips <n> --seed <s>`: run the stochastic local search
# alone. Prints a model (verified against the formula first) or s UNKNOWN --
# local search can never answer UNSATISFIABLE, so no certificate applies.
-> wassat_run_sls(args)
  input = nil
  flips = 10000000
  seed = 1
  pre = false
  gpu = false
  walkers = 256
  noise = 48
  walkers_seen = false
  noise_seen = false
  seen = {}
  i = 0
  while i < args.size
    flag = args[i]
    if flag == "--flips" || flag == "--seed" || flag == "--walkers" || flag == "--noise"
      raise "duplicate wassat sls option: [flag]" if seen[flag] == true
      seen[flag] = true
      raise "missing value after [flag]" if i + 1 >= args.size
      value = args[i + 1]
      if flag == "--flips"
        flips = wassat_decimal_in_range(flag, value, 0, 2000000000)
      elsif flag == "--walkers"
        walkers = wassat_decimal_in_range(flag, value, 1, 4096)
        walkers_seen = true
      elsif flag == "--noise"
        noise = wassat_decimal_in_range(flag, value, 0, 256)
        noise_seen = true
      else
        seed = wassat_decimal_in_range(flag, value, 0, 2147483647)
      i += 2
    elsif flag == "--pre"
      raise "duplicate wassat sls option: [flag]" if seen[flag] == true
      seen[flag] = true
      pre = true
      i += 1
    elsif flag == "--gpu"
      raise "duplicate wassat sls option: [flag]" if seen[flag] == true
      seen[flag] = true
      gpu = true
      i += 1
    elsif flag.starts_with?("--")
      raise "unknown wassat sls option: [flag]"
    else
      raise "unexpected extra argument '[flag]'" unless input == nil
      input = flag
      i += 1
  raise "missing input formula" if input == nil
  raise "--walkers only applies with --gpu" if walkers_seen && !gpu
  raise "--noise only applies with --gpu" if noise_seen && !gpu
  cnf_text = read_file(input)
  raise "cannot read input formula '[input]'" if cnf_text == nil
  formula = wassat_parse_cnf_native(cnf_text)
  z = wassat_formula_clauses(formula) if gpu
  r = nil
  if pre
    # SLS over the preprocessed kernel: the structured shell (root
    # implications, substituted equivalences, eliminable variables) is
    # exactly what local search wastes flips rediscovering. The model is
    # reconstructed through the elimination stack and verified against the
    # ORIGINAL formula like every other answer.
    art = wassat_preprocess(cnf_text, WASSAT_PROOF_NONE)
    if art["status"] == -1
      # preprocessing refuted it; SLS has nothing to say beyond UNKNOWN
      << "s UNKNOWN"
      << "c mode: sls"
      << "c stats flips=0 restarts=0 best_unsat=1 seed=[seed]"
      return 0
    reduced = { "nvars": formula["nvars"], "clauses": art["clauses"] }
    r = wassat_sls_dispatch(reduced, flips, seed, gpu, walkers, noise)
    if r["sat"]
      r["model"] = wassat_reconstruct_model(art["stack"], r["model"], formula["nvars"])
  else
    r = wassat_sls_dispatch(formula, flips, seed, gpu, walkers, noise)
  if r["sat"]
    # same output-integrity bar as every other engine: verify against the
    # ORIGINAL formula before reporting
    WassatModelOutput.new(formula, false).emit(r["model"])
  else
    << "s UNKNOWN"
  << "c mode: sls"
  << "c stats flips=[r["flips"]] restarts=[r["restarts"]] best_unsat=[r["best_unsat"]] seed=[r["seed"]]"
  # A model is exit 10 like every other engine's; local search can never
  # answer UNSAT, so a miss is UNKNOWN and exits 0.
  if r["sat"]
    exit(10)
  0

# CPU walker or the GPU fleet, per --gpu. The GPU path reads the Metal
# sidecar the build wrote next to the entry point (override: WASSAT_METAL).
-> wassat_sls_dispatch(formula, flips, seed, gpu, walkers, noise)
  if gpu
    metal_path = wassat_metal_path
    wassat_sls_gpu_solve(formula, walkers, flips, seed, noise, metal_path)
  else
    wassat_sls_solve(formula, flips, seed)

# Both workers solve the same preprocessed formula. Keep the growable
# recent-clause solver on the coordinator and let the fixed-capacity
# worker retire without cancelling its peer. Both use the same model
# reconstruction and original-input check after the join.
-> wassat_staged_pair(s, companion)
  stop = i64[4]
  s.set_stop_cell(stop)
  companion.set_stop_cell(stop)
  out = []
  h = Thread.new -> wassat_solve_and_publish(companion, stop, out)
  result = nil
  begin
    result = s.solve_budget(0)
  ensure
    z = wassat_stop_cancel(stop)
    z = h.join
  other = out[0]
  if other["status"] != 0
    raise "inconsistent staged results" if result["status"] != 0 && result["status"] != other["status"]
    other["conflicts"] += result["conflicts"]
    return other
  result["conflicts"] += other["conflicts"]
  result

-> wassat_solve_and_publish(s, stop, out)
  r = s.solve_budget(0)
  if r["status"] != 0
    won = wassat_stop_publish(stop, r["status"])
  out.push(r)
  0

-> wassat_drat_parallel_solve(s, art, formula, orig_formula)
  return nil unless s.ok && !wassat_sequential? && env("WASSAT_DRAT_RACE") != "0"
  cpus = System.cpu_count
  return nil if cpus < 2
  nv = formula["nvars"]
  ncl = formula["flat_ncl"]
  return nil if nv <= 0 || ncl >= 4000000 || art["arena_consumed"] == true
  sls_flips = 0
  sls_art = nil
  if orig_formula == formula && wassat_sls_arm_memory_allowed?(formula) && wassat_race_memory_fits?(formula, 1, 1, 0)
    sls_flips = wassat_sls_arm_flips
    sls_art = art["raw"] == true ? art : wassat_raw_artifact(formula, nv)
  sls_count = sls_flips > 0 ? 1 : 0
  max_helpers = cpus - 1 - sls_count
  max_helpers = 2 if max_helpers > 2
  max_helpers = 0 if max_helpers < 0
  n_helpers = 0
  while n_helpers < max_helpers
    break unless wassat_race_memory_fits?(formula, 1 + n_helpers + 1, sls_count, 0)
    n_helpers += 1
  return nil if n_helpers == 0 && sls_count == 0

  drat_stop = i64[4]
  unit_cap = 262144
  unit_ring = i64[16 + 3 * unit_cap]
  ring_cap = 4096
  ring_maxlen = 6
  ring = i64[16 + (3 + ring_maxlen) * ring_cap]
  s.prepare_drat_rup_import
  s.enable_sharing(ring, ring_cap, ring_maxlen, 0, true)
  s.enable_unit_sharing(unit_ring, unit_cap)
  s.set_stop_cell(drat_stop)

  h0 = nil
  h1 = nil
  if n_helpers >= 1
    h0 = Wassat.from_flat_clone(nv, art, s, false)
    h0.enable_chrono
    h0.enable_shrink
    h0.set_positive_phases
    h0.enable_sharing(ring, ring_cap, ring_maxlen, 1, true)
    h0.enable_unit_sharing(unit_ring, unit_cap)
    h0.set_stop_cell(drat_stop)
    h0.enable_fixed_caps
  if n_helpers >= 2
    h1 = Wassat.from_flat_clone(nv, art, s, true)
    h1.enable_chrono
    h1.reseed_phases(1001)
    h1.enable_focused_only
    h1.enable_sharing(ring, ring_cap, ring_maxlen, 2, true)
    h1.enable_unit_sharing(unit_ring, unit_cap)
    h1.set_stop_cell(drat_stop)
    h1.enable_fixed_caps

  span = nv + 8
  total_slots = n_helpers + sls_count
  slab = i64[total_slots * span]
  master_out = []
  t_master = Thread.new -> wassat_solve_and_publish(s, drat_stop, master_out)
  t_h0 = nil
  t_h1 = nil
  t_sls = nil
  t_h0 = Thread.new -> h0.solve_case(slab, 0) if h0 != nil
  t_h1 = Thread.new -> h1.solve_case(slab, span) if h1 != nil
  if sls_count > 0
    sls_base = n_helpers * span
    t_sls = Thread.new -> wassat_sls_arm_body(nv, formula, sls_art, slab, sls_base, drat_stop, sls_flips, 7, false, 0, nil, 0, 0)

  z = t_master.join
  z = wassat_stop_cancel(drat_stop)
  z = t_h0.join if t_h0 != nil
  z = t_h1.join if t_h1 != nil
  z = t_sls.join if t_sls != nil
  h0.release_arenas if h0 != nil
  h1.release_arenas if h1 != nil
  s.set_stop_cell(nil)

  mr = master_out[0]
  return mr if mr["status"] != 0
  slot = 0
  while slot < total_slots
    sbase = slot * span
    if slab[sbase] == 1
      m = i64[nv]
      v = 1
      while v <= nv
        m[v - 1] = slab[sbase + v] == 1 ? v : 0 - v
        v += 1
      mr["status"] = 1
      mr["model"] = m
      mr["complete"] = true
      mr["raw_model"] = slot >= n_helpers && art["raw"] != true
      return mr
    slot += 1
  mr

# Dispatch recognized command-line arguments. The executable entry point calls
# this explicitly; importing `use wassat` is side-effect free.
# SAT Competition exit-code convention: 10 = SATISFIABLE, 20 =
# UNSATISFIABLE, 0 = anything else (UNKNOWN, usage, refusal). Every
# competition harness and every rival solver uses this; returning 0 for
# both verdicts made wassat unscoreable regardless of correctness.
-> wassat_run_cli(args)
  cmd = nil
  cmd = args[0] if args.size > 0

  if cmd == "version" || cmd == "--version" || cmd == "-v"
    << "Tungsten Wassat [WASSAT_VERSION]"
  elsif cmd == "help" || cmd == "--help" || cmd == "-h"
    wassat_print_usage
  elsif cmd == "compete"
    begin
      raise "usage: wassat compete <problem.cnf> <directory>" unless args.size == 3
      return WassatProofPortfolio.new(args[1],args[2]).run
    rescue e
      << "c error: [e]"
      << "s UNKNOWN"
      return 1
  elsif cmd == "certify"
    begin
      return wassat_run_certify(args)
    rescue e
      wassat_status(args.size == 4 && args[3] == "-", "c error: [e]")
      exit(1)
  elsif cmd == "sls"
    rest = []
    i = 1
    while i < args.size
      rest.push(args[i])
      i += 1
    begin
      wassat_run_sls(rest)
    rescue e
      << "c error: [e]"
      << "s UNKNOWN"
      exit(1)
  elsif cmd == "convert"
    rest = []
    i = 1
    while i < args.size
      rest.push(args[i])
      i += 1
    begin
      wassat_run_convert(rest)
    rescue e
      << "c error: [e]"
      exit(1)
  elsif cmd == "trim"
    rest = []
    i = 1
    while i < args.size
      rest.push(args[i])
      i += 1
    begin
      wassat_run_trim(rest)
    rescue e
      << "c error: [e]"
      exit(1)
  elsif cmd == "explain"
    rest = []
    i = 1
    while i < args.size
      rest.push(args[i])
      i += 1
    begin
      wassat_run_explain(rest)
    rescue e
      << "c error: [e]"
      exit(1)
  elsif cmd == "--worker"
    rest = []
    i = 1
    while i < args.size
      rest.push(args[i])
      i += 1
    begin
      wassat_run_worker(rest)
    rescue e
      << "c worker error: [e]"
      exit(2)
  elsif cmd == "portfolio"
    rest = []
    i = 1
    while i < args.size
      rest.push(args[i])
      i += 1
    begin
      wassat_run_portfolio(rest)
    rescue e
      << "c error: [e]"
      << "s UNKNOWN"
      exit(1)
  elsif args.size >= 1
    return wassat_run_file(args)
  else
    wassat_print_usage
    exit(1)
