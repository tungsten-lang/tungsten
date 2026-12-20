use ../lib/satori
use proof_source

root = "bits/tungsten-satori/"
s = Session.new(".")
s.quiet = true
s.no_cache = true
s.k.audit = true
["core", "logic", "set", "nat", "function"].each -> (name) s.run_import(name)
s.run_file(root + "spec/ranking.sat")
if s.failures != 0
  raise "dependent choice or termination proof failed"

# Strong induction uses the arithmetic checker. The general impossibility
# result, the explicit pair rank and reuse of an exact descent hypothesis
# must not depend on that checker.
arith = ["relation.terminates_of_rank", "relation.no_descent", "relation.descending_terminates",
         "relation.terminating_of_rank", "relation.terminating_of_lex_rank",
         "relation.radix_mono", "relation.radix_size", "relation.radix_drop",
         "relation.radix_fall", "relation.radix_weak", "relation.prefix_mono",
         "relation.le_prefix", "relation.reset_size", "relation.reset_inner",
         "relation.reset_outer", "relation.reset_drop", "relation.reset_fall",
         "relation.reset_weak", "relation.rank_of_resets", "reset_parameter",
         "reset_source", "reset_target", "reset_tail", "reset_coupled", "reset_triple",
         "reset_height", "reset_reversed", "reset_limit", "reset_multi",
         "reset_backtrack", "reset_tower",
         "relation.bound_via", "bound_joint", "bound_nested", "bound_diamond",
         "bound_mixed", "bound_global", "bound_local", "bound_jump_nested",
         "bound_jump_pair", "bound_jump_product", "bound_jump_cycle", "bound_exit",
         "bound_repeated", "bound_local_pair", "bound_source_shift", "bound_jump_alias",
         "bound_natural", "bound_reverse_shift",
         "relation.jump_budget", "relation.reserve_jump", "relation.rank_of_reserved_progress",
         "relation.rank_of_controlled_jumps", "cap_cycle", "cap_single", "cap_local", "cap_shift",
         "cap_nested", "cap_sum", "cap_equality", "cap_chain", "cap_rotate", "cap_fixed", "cap_compound",
         "rank_seven_handoffs", "rank_eight_handoffs", "rank_eight_weighted",
         "relation.bool_bound", "relation.guarded_change", "relation.guarded_exit",
         "relation.guarded_leave", "rank_guarded_leave", "rank_guarded_finish",
         "rank_guarded_both", "rank_guarded_triple",
         "rank_guarded_jump", "rank_guarded_threshold", "rank_guarded_rate", "rank_guarded_pair",
         "rank_guarded_flag", "rank_guarded_reverse", "rank_guarded_sum", "rank_guarded_three",
         "rank_guarded_stride", "rank_bool_growth", "rank_bool_witness", "rank_global_limit",
         "rank_global_room", "rank_global_exchange",
         "relation.rank_into_lex", "relation.terminating_of_lex_step",
         "relation.gap_decreases", "relation.gap_nonincreasing", "relation.terminating_of_gap",
         "relation.no_natural_rank", "by_rank", "acyclic", "finite_chain", "lex_pair",
         "lex_nested", "delayed", "needs_more", "increase",
         "rank_simple", "rank_decrement", "rank_direct", "rank_by_name", "rank_named_witness",
         "rank_forward", "rank_fuel", "rank_transfer", "rank_lex", "rank_loop", "rank_two_counters",
         "rank_three", "rank_two_ratio", "rank_mixed_bounds", "rank_from_hint", "rank_ignore",
         "rank_guarded", "rank_partial_columns", "rank_tighter",
         "rank_nested", "rank_permuted", "rank_weighted_outer", "rank_weighted_inner", "rank_bounded_reset",
         "rank_pair_witness", "rank_triple_witness", "rank_one_witness", "rank_combined_witness",
         "rank_linked", "rank_weak_trade",
         "rank_variable_transfer", "rank_variable_exchange", "rank_cross_bound", "rank_dynamic_reset",
         "rank_moving_target", "rank_stride", "rank_coupled", "rank_spend_room",
         "rank_moving_room", "rank_reset_room", "rank_fixed_batch", "rank_successor_batch",
         "rank_nested_transfer", "rank_batch_hint", "rank_via_gap",
         "rank_peak", "rank_floor", "rank_shifted_peak", "rank_shifted_floor",
         "rank_skip_scratch", "rank_tight_cross", "rank_projected_max",
         "rank_peak_reset", "rank_floor_reset", "rank_peak_suffix",
         "rank_median", "rank_mixed", "rank_dual", "rank_compact", "rank_nested_max", "rank_nested_min",
         "rank_endpoint_max", "rank_endpoint_min", "rank_median_reset", "rank_mixed_suffix",
         "rank_endpoint_swap", "rank_endpoint_floor", "rank_mixed_offsets",
         "rank_alternatives", "rank_alternatives_reset",
         "rank_delayed", "rank_indirect", "rank_indirect_dual", "rank_indirect_exact",
         "rank_indirect_reset", "rank_indirect_dual_reset", "rank_indirect_suffix", "rank_two_step",
         "rank_two_path", "rank_two_indirect", "rank_two_middle", "rank_two_combined", "rank_two_hint",
         "step_jumps", "step_mixed_jumps", "step_progress", "step_overlap", "step_split", "step_rotate",
         "step_stride", "step_sliding", "step_variable", "step_equal",
         "relation.steps_add", "relation.rank_of_bounded_paths", "relation.rank_of_steps",
         "rank_two_witness", "rank_three_step", "rank_three_witness", "rank_stride_witness",
         "rank_stride_lex", "rank_four_path", "rank_three_between", "rank_three_groups",
         "rank_three_hint_order", "rank_stride_split", "rank_variable_stride", "rank_variable_path",
         "rank_three_extra_law", "relation.rank_of_bounded_jumps", "rank_bounded_stride",
         "rank_bounded_stride_sum", "below_top", "jumps_without_rank",
         "rank_switch", "rank_switch_product", "rank_switch_reset", "rank_switch_three",
         "rank_switch_sum", "rank_switch_path", "rank_switch_stride",
         "rank_switch_extra", "rank_switch_numeric", "rank_switch_guard", "rank_switch_intermediate",
         "rank_conditional", "rank_guarded_laws", "rank_guard_before_edge", "rank_conditional_value",
         "rank_conditional_stride", "rank_nested_guard", "rank_conditional_named", "rank_conditional_post",
         "rank_guarded_min", "rank_delayed_flag", "rank_guarded_extra",
         "relation.terminating_of_indexed_phases", "rank_modes_reset", "rank_modes_bridge",
         "rank_modes_choice", "rank_modes_reverse", "rank_indexed_path", "rank_modes_backtrack",
         "relation.terminating_of_bounded_values", "rank_bounded_values", "rank_mode_max", "rank_mode_min",
         "rank_mode_fan", "rank_mode_rotate", "rank_mode_lex", "rank_mode_stride",
         "relation.terminating_of_groups", "rank_groups", "rank_mode_max_min", "rank_mixed_nested",
         "rank_mixed_dual", "rank_mixed_median", "rank_mixed_lex", "rank_mixed_three",
         "chain_witness", "chain_fork", "chain_state", "chain_peak", "chain_mode", "chain_two",
         "chain_impossible", "chain_all_false", "chain_reverse", "chain_lex", "chain_scoped",
         "chain_shifted", "chain_path_fork",
         "set.finite_le", "set.finite_lt", "relation.path_prefix", "relation.stop_list",
         "relation.bounded_of_finitely_branching", "relation.rank_of_finitely_branching",
         "relation.koenig", "relation.koenig_steps", "relation.koenig_of_long_paths",
         "branch_lex", "branch_unique", "branch_jump", "branch_universe",
         "branch_given", "branch_pointwise", "branch_lists", "branch_limit",
         "branch_combined", "branch_simulation", "branch_stream", "branch_stream_unique",
         "branch_stream_steps", "branch_stream_long",
         "fiber_bounded", "fiber_nested", "fiber_injective", "fiber_union", "fiber_hidden",
         "fiber_jump", "fiber_radius", "fiber_chain", "fiber_stream", "fiber_stream_steps", "fiber_pair",
         "reachable.finite_of_code", "reachable.finite_of_nonincrease",
         "closure_lex", "closure_indexed", "closure_terminal_lex", "closure_bounded", "closure_rank",
         "closure_rank_rows", "closure_code", "closure_sink", "closure_measure",
         "le_min_iff.nat", "max_le_iff.nat", "lt_min_iff.nat", "max_lt_iff.nat",
         "min_lt_iff.nat", "min_le_iff.nat", "lt_max_iff.nat", "le_max_iff.nat"]
checked = {}
["prelude/omega_bounds", "prelude/dependent_choice", "prelude/finite_set", "prelude/ranking", "spec/ranking"].each -> (source)
  proof_source_blocks(root + source + ".sat").each -> (block)
    line = block[1][0]
    if !line.starts_with?("+ ") && !line.starts_with?("@\[")
      next
    name = block[0]
    if source == "prelude/omega_bounds" && !arith.include?(name)
      next
    if checked.has_key?(name)
      raise "duplicate ranking theorem " + name
    checked[name] = true
    th = s.theorems[name]
    if th == nil || !th.hyps.empty?() || !th.concl.cl
      raise "missing or open termination proof " + name
    tags = arith.include?(name) ? ["oracle:arith"] : []
    if name == "rank_from_hint"
      tags.push("axiom:progress")
    if name == "rank_batch_hint"
      tags.push("axiom:positive_batch")
    if name == "rank_two_hint"
      tags.push("axiom:pace")
    if th.tags.size != tags.size || !tags.all?(-> (tag) th.tags.include?(tag))
      raise "unexpected dependencies for " + name + " " + th.tags.join(", ")
    th.dependencies.each -> (tag)
      if !tag.starts_with?("foundation:") && !tags.include?(tag)
        raise "unexpected assumption in " + name + " " + tag

bad = parse_program(File.read(root + "spec/ranking_failure.sat"))
controls = {}
cycles = ["rank_switch_tie", "rank_conditional_tie", "rank_conditional_value_tie", "rank_split_tie", "rank_mixed_extrema_tie"]
unknown = ["rank_switch_guarded_tie", "rank_unknown_flag", "rank_guard_unassigned", "rank_split_unassigned", "rank_mode_unknown"]
individual = ["rank_mode_uncovered", "rank_modes_incompatible", "rank_mode_max_tie",
              "rank_mixed_tie", "rank_mixed_missing", "chain_mode_tie"]
bad.each -> (cmd)
  if cmd.kind == :import
    next
  if controls.has_key?(cmd.name)
    raise "duplicate ranking control " + cmd.name
  controls[cmd.name] = true
  s.elab.reset_counter
  msg = ""
  begin
    s.exec(cmd)
  rescue e
    msg = e.to_s
  if s.theorems[cmd.name] != nil || !msg.include?("auto failed")
    raise "wrong result for " + cmd.name + " " + msg
  if (cmd.name == "rank_three_stationary" || cmd.name == "unbounded") && !msg.include?("self-loop")
    raise "missing counterexample for " + cmd.name
  if cmd.name == "rank_variable_unbounded" && msg.include?("self-loop")
    raise "unbounded runs do not imply a loop"
  if cycles.include?(cmd.name) && !msg.include?("cycle (P, counters)")
    raise "missing two-mode counterexample"
  if cmd.name == "rank_modes_reset_tie" && !msg.include?("cycle (pc, counters)")
    raise "missing cycle in the second component"
  if individual.include?(cmd.name)
    if !msg.include?("counterexample: cycle") || msg.include?(", counters)")
      raise "missing individual counter values in " + cmd.name
  if cmd.name.starts_with?("closure_")
    if cmd.name == "closure_only_wf"
      if !msg.include?("infinitely many reachable states from A")
        raise "missing unbounded reachable set"
    elsif ["closure_infinite_star", "closure_code_star"].include?(cmd.name)
      if !msg.include?("every path from A ends")
        raise "missing finite branches"
    elsif msg.include?("no natural rank") || msg.include?("counterexample:")
      raise "invalid reachability diagnostic in " + cmd.name
  if cmd.name == "fiber_constant_codes"
    if !msg.include?("no natural rank") || !msg.include?("other codes = 0, code lists = \[0]")
      raise "missing constant code model"
  elsif cmd.name.starts_with?("fiber_") && (msg.include?("no natural rank") || msg.include?("counterexample:"))
    raise "ignored a constraint in " + cmd.name
  if cmd.name.starts_with?("branch_")
    arms = ["branch_only_wf", "branch_predecessors", "branch_arm_reverse"].include?(cmd.name)
    if msg.include?("counterexample:") || msg.include?("no natural rank") != arms
      raise "incorrect branching diagnostic in " + cmd.name
    if arms && !msg.include?("A → B(n,n), B(n,k+1) → B(n,k)")
      raise "missing disjoint finite paths in " + cmd.name
  if cmd.name == "rank_modes_scalar" && msg.include?("counterexample:")
    raise "an unbounded handoff does not give a repeatable cycle"
  if unknown.include?(cmd.name) && msg.include?("counterexample: cycle")
    raise "proposed a cycle without checking the extra guard"
  if cmd.name == "rank_nonzero_loop" && (!msg.include?("self-loop") || !msg.include?("r = 5"))
    raise "missing nonzero self-loop"
  if ["chain_guard", "chain_local_function"].include?(cmd.name) && msg.include?("counterexample:")
    raise "unverified witness in " + cmd.name
  if cmd.name == "chain_tie" && !msg.include?("n = 11")
    raise "missing witness for the self-loop"
  if cmd.name == "chain_disjoint" && (!msg.include?("n = 1") || !msg.include?("n1 = 0"))
    raise "independent existential witnesses were not distinguished"
  if cmd.name == "chain_eq_tie" && (!msg.include?("n = 19") || !msg.include?("m = 0"))
    raise "reversed equality did not constrain both witnesses"
  if cmd.name == "step_tie" && (!msg.include?("q = 17") || !msg.include?("p = 0"))
    raise "missing common self-loop for the two strides"
  if ["step_unrelated", "step_guard", "step_wrong_relation", "step_fork"].include?(cmd.name) && msg.include?("counterexample:")
    raise "incomplete check of path hypotheses in " + cmd.name
  if cmd.name == "cap_tie" && !["p = 0", "q = 17", "k = 0", "l = 0"].all?(-> (assignment) msg.include?(assignment))
    raise "missing simultaneous assignment for jumps and counters"
  if cmd.name.starts_with?("cap_") && cmd.name != "cap_tie" && msg.include?("counterexample:")
    raise "unverified self-loop for " + cmd.name
  if ["rank_alternating", "rank_peak_tie", "rank_median_missing"].include?(cmd.name) && !msg.include?("counterexample: cycle")
    raise "missing repeatable branch sequence for " + cmd.name
  if ["run_growing", "run_rate", "run_fixed_limit"].include?(cmd.name) && !msg.include?("counterexample: repeat")
    raise "missing repeatable updates for " + cmd.name
  if cmd.name == "run_growing" && (!msg.include?("999999 ×") || !msg.include?("net (1, 0)"))
    raise "wrong multiplicity or change per round"
  if ["run_eight_slack", "run_window"].include?(cmd.name) && !msg.include?("self-loop")
    raise "missing repeatable state for " + cmd.name
  if ["run_guarded", "run_extra", "run_window_other"].include?(cmd.name) && msg.include?("counterexample:")
    raise "unverified execution in " + cmd.name
  if cmd.name == "guard_boundary" && (!msg.include?("1000000 ×") || !msg.include?("net (0, 0)"))
    raise "missing exact return at the guard boundary"
  if cmd.name == "guard_overlap" && !msg.include?("counterexample: repeat")
    raise "missing run at overlapping thresholds"
  if cmd.name == "guard_alternate" && !msg.include?("counterexample: cycle (P, p, q)")
    raise "missing flag values on alternating steps"
  if cmd.name == "guard_bool_tie" && !msg.include?("self-loop")
    raise "missing Boolean self-loop"
  if cmd.name.starts_with?("guard_limit_") && msg.include?("counterexample:")
    raise "ignored a pointwise premise in " + cmd.name
  if ["guard_unbounded_tail", "guard_missing_exit"].include?(cmd.name) && msg.include?("counterexample:")
    raise "a terminating relation may still lack a natural rank"
  if cmd.name.starts_with?("reset_") && cmd.name != "reset_stationary" && msg.include?("counterexample:")
    raise "an unbounded reset can terminate without a natural rank"
  if cmd.name == "reset_stationary" && !msg.include?("self-loop")
    raise "missing stationary reset loop"
  if cmd.name.starts_with?("bound_") && msg.include?("counterexample:")
    raise "incomplete bounds do not prove an infinite execution"
  if ["reset_uncapped", "bound_free", "bound_circular", "bound_jump_missing", "bound_leak"].include?(cmd.name)
    if !msg.include?("no natural rank in this model: A → B(n), B(n+1) → B(n)")
      raise "missing unbounded finite paths for " + cmd.name
  if ["bound_extra", "bound_jump_extra", "bound_scoped"].include?(cmd.name) && msg.include?("no natural rank")
    raise "ignored a premise in " + cmd.name
if controls.size != 210
  raise "missing negative controls for ranking functions"
<< "Dependent choice, infinite paths and ranking functions passed"
