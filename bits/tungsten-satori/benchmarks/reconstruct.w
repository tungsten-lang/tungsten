# Try auto on a theorem before the session sees its proof. Check the
# author's proof afterwards so later theorems get their original context.
use ../lib/satori

+ Reconstruction
  -> new(@filter)
    @targets = 0
    @total = ~0.0
    @control_ms = ~0.0
    @misses = []
    @solved = 0
    @shortened = 0
    @controls = 0
    @ids = {}
    @collections = []

  -> suite(name, targets, controls)
    if @filter != "all" && @filter != name
      return
    before = [@solved, @targets, @controls, @total]
    yield
    if @targets - before[1] != targets || @controls - before[2] != controls
      raise "unexpected target or control count in " + name
    << "Suite " + name + " proved " + (@solved - before[0]).to_s + "/" + targets.to_s +
      ", rejected " + controls.to_s + " controls in " + (((@total - before[3]) * ~1000.0).round / ~1000.0).to_s + " ms total"

  -> attempt(s, c, control)
    if @ids.has_key?(c.name)
      raise "duplicate benchmark target: " + c.name
    @ids[c.name] = true
    if s.theorems[c.name] != nil
      raise "target already loaded: " + c.name
    s.elab.reset_counter
    s.elab.begin_decl_shapes
    r = s.elab.elab_prop(c.ty, c.binders, true)
    tactics = parse_program("+ probe : True := by auto\n")[0].tactics
    collections = GC.count
    start = ccall("__w_clock")
    proof = nil
    begin
      proof = s.prove_with_tactics(r[0], r[1], tactics)
    rescue e
      if !e.to_s.include?("auto failed")
        raise e
    ms = (ccall("__w_clock") - start) * ~1000.0
    if GC.count != collections
      @collections.push(c.name)
    @total += ms
    status = "open"
    if proof != nil
      if control || !proof.hyps.empty?() || !proof.concl.cl || !tm_eq(proof.concl, r[0]) ||
          auto_registration_error(proof.tags) != nil
        raise "unexpected proof or dependencies for " + c.name
      @solved += 1
      status = "proved"
      if c.tactics != nil
        size = flatten_block(c.tactics, []).size
        if size > 1
          @shortened += size - 1
    else
      @misses.push(ms)
      if control
        @controls += 1
        @control_ms += ms
        status = "rejected"
    if !control
      @targets += 1
    << status + "\t" + c.name + "\t" + ((ms * ~1000.0).round / ~1000.0).to_s

  -> file(path, names, control = false)
    s = Session.new(satori_root)
    s.quiet = true
    s.no_cache = true
    s.k.audit = true
    # Loading the entire default prelude would expose the targets in
    # function, list and fold. Replay only the imports preceding that file.
    imports = s.scan_import_names(File.read(s.prelude_dir + "/prelude.sat"))
    paths = imports.map -> (m) s.prelude_dir + "/" + m.gsub(".", "/") + ".sat"
    if paths.include?(path)
      prefix = arr_sub(imports, 0, paths.index(path))
      prefix.each -> (m) s.run_import(m)
    else
      s.load_prelude
    s.current_dir = path_dirname(path)
    todo = names + []
    cmds = parse_program(File.read(path))
    cmds.each -> (c)
      if c.kind == :theorem && todo.include?(c.name)
        attempt(s, c, control)
        todo.delete(c.name)
      if !control || c.kind != :theorem
        s.elab.reset_counter
        s.exec(c)
      if todo.empty?()
        break
    if s.failures != 0 || !todo.empty?()
      raise "failed to replay " + path + " or missing targets: " + todo.join(", ")

  -> summary
    if @targets == 0
      raise "unknown suite: " + @filter
    << "Reconstructed " + @solved.to_s + "/" + @targets.to_s + ", rejected " + @controls.to_s + " controls"
    << "Saved " + @shortened.to_s + " tactic tokens on reconstructed scripts"
    if !@collections.empty?()
      << "GC ran during " + @collections.join(", ")
    << "Search used " + ((@total * ~1000.0).round / ~1000.0).to_s + " ms including " +
      ((@control_ms * ~1000.0).round / ~1000.0).to_s + " ms on controls"
    if !@misses.empty?()
      ordered = @misses.sort
      at = (ordered.size * 95 + 99) / 100 - 1
      << "Unsuccessful p95 was " + ((ordered[at] * ~1000.0).round / ~1000.0).to_s + " ms"

GC.enable
GC.young_threshold = 128 * 1024 * 1024
args = argv()
if !args.empty?() && (args.size != 2 || args[0] != "--suite")
  raise "usage: reconstruct \[--suite all|original|structure|algebra|combinatorics|analysis|series|modular|fourier]"
bench = Reconstruction.new(args.empty?() ? "all" : args[1])
base = satori_root + "/bits/tungsten-satori/"
<< "result\tdeclaration\tms"
bench.suite("original", 24, 4) ->
  bench.file(base + "prelude/counted_paths.sat", ["relation.steps_empty", "relation.steps_edge",
    "relation.steps_concat", "relation.steps_split", "relation.steps_path", "relation.path_take",
    "relation.path_endpoint", "relation.steps_repeat"])
  bench.file(base + "prelude/descent.sat", ["relation.steps_exact_length", "relation.diamond_paths_equal",
    "relation.unit_rank", "relation.length_le"])
  bench.file(base + "prelude/limit_order.sat", ["tends_to.const_mul_zero", "tends_to.mul_const_zero",
    "tends_to.le", "tends_to.squeeze", "monotone_seq.le_limit", "tends_to.sum_below"])
  bench.file(base + "benchmarks/lean/grind_cutsat_le_1.sat", ["grind_cutsat_le_1_14", "grind_cutsat_le_1_17", "grind_cutsat_le_1_20"])
  bench.file(base + "benchmarks/lean/simp_nat_arith.sat", ["simp_nat_arith_1", "simp_nat_arith_4", "simp_nat_arith_7"])
  bench.file(base + "spec/auto_composition_failure.sat", ["wrong_length", "cycle", "missing", "conditional_rewrite"], true)

bench.suite("structure", 32, 4) ->
  bench.file(base + "prelude/function.sat", ["function.injective_id", "function.surjective_id",
    "function.injective_comp", "function.surjective_comp", "function.bijective_comp",
    "function.left_inverse_injective", "function.left_inverse_surjective", "function.iterate_fixed",
    "function.iterate_add", "function.iterate_apply", "function.iterate_preserves", "function.iterate_commutes"])
  bench.file(base + "prelude/list.sat", ["list.all_mem", "list.all_of_mem", "list.all_iff",
    "list.all_imp", "list.all_map", "list.all_append"])
  bench.file(base + "prelude/fold.sat", ["list.foldl_append", "list.foldr_append", "list.foldl_map",
    "list.foldr_map", "list.foldl_invariant", "list.foldr_invariant", "list.foldl_commutes", "list.foldr_commutes"])
  bench.file(base + "prelude/list_sum.sat", ["list_sum.congr", "list_sum.map", "list_sum.closed",
    "list_sum.id", "sum_list_nonneg.real", "sum_list_member_le.real"])
  bench.file(base + "spec/auto_fold_invariant_failure.sat", ["l_no_base", "l_no_step", "l_wrong_step", "l_wrong_list"], true)

bench.suite("algebra", 18, 4) ->
  bench.file(base + "prelude/algebra.sat", ["Group.mul_left_cancel", "Group.mul_right_inv",
    "Group.mul_one", "Group.inv_inv", "Ring.add_zero", "Ring.add_left_neg",
    "Ring.add_left_cancel", "Ring.mul_zero", "Ring.zero_mul", "Ring.neg_neg"])
  bench.file(base + "prelude/real_bounds.sat", ["abs_of_nonpos.real", "le_abs_self.real",
    "neg_le_abs.real", "abs_lt.real", "abs_le_of.real", "abs_lt_of.real", "abs_sub_comm.real", "abs_add.real"])
  bench.file(base + "spec/auto_abs_real_failure.sat", ["missing_lower", "missing_upper", "weak_strict", "strict_endpoint"], true)

bench.suite("combinatorics", 16, 4) ->
  bench.file(base + "prelude/factorial.sat", ["fact_pos", "fact_le_fact", "choose_zero_right",
    "choose_eq_zero_of_lt", "choose_self", "choose_one_right", "choose_two_succ", "choose_two",
    "choose_mul_fact", "choose_symm"])
  bench.file(base + "prelude/binomial.sat", ["asc_factorial.factorial", "choose.factorial",
    "choose.shift", "choose.add_symm", "choose.shift_symm", "choose.mul_factorial"])
  bench.file(base + "spec/binomial_failure.sat", ["no_weight", "missing_bound", "lost_factor", "wrong_start"], true)

bench.suite("analysis", 10, 4) ->
  bench.file(base + "prelude/finite_sum.sat", ["sum_below.congr"])
  bench.file(base + "prelude/limit_support.sat", ["sum_below.support.real", "tends_to.eventually_equal",
    "tends_to.shift", "tends_to.partial_sum_support", "sum_below.reverse.real"])
  bench.file(base + "prelude/series.sat", ["monotone_seq.converges_of_le", "partial_sum.le_of_le",
    "summable.of_partial_sum_le", "summable.of_nonneg_le"])
  bench.file(base + "spec/limit_support_failure.sat", ["lost_term", "early_agreement", "wrong_limit", "reverse_off_by_one"], true)
bench.suite("series", 16, 4) ->
  bench.file(base + "prelude/formal_series.sat", ["fps.constant", "fps.linear", "fps.comm",
    "fps.add_left", "fps.add_right", "fps.sub_left", "fps.sub_right", "fps.scale_left", "fps.scale_right",
    "fps.bilinear", "fps.prefix", "fps.order", "fps.leading", "fps.box", "fps.growth_prefix", "fps.growth_mul"])
  bench.file(base + "spec/formal_series_failure.sat", ["missing_constant", "lost_cross_term",
    "short_prefix", "order_endpoint"], true)

bench.suite("modular", 13, 4) ->
  bench.file(base + "prelude/packing_modular.sat", ["packing.discriminant", "packing.e4_T", "packing.e6_T",
    "packing.delta_T", "packing.e4_S", "packing.e6_S", "packing.delta_S", "packing.psi8_S", "packing.psi24_S",
    "packing.psi8_relation", "packing.psi24_relation", "packing.psi8_weight", "packing.psi24_weight"])
  bench.file(base + "spec/packing_modular_failure.sat", ["wrong_e6_sign", "wrong_delta_weight",
    "missing_swap", "wrong_translation"], true)

bench.suite("fourier", 14, 4) ->
  bench.file(base + "prelude/packing_fourier.sat", ["packing.theta01_limit", "packing.theta01_S",
    "packing.sqrt_fourth", "packing.theta01_fourth", "packing.theta10_fourth", "packing.theta00_fourth",
    "packing.theta10_limit", "packing.psi8_inversion", "packing.psi24_inversion", "gaussian.factors",
    "gaussian.box_limit", "gaussian.even_box", "gaussian.eight", "gaussian.leech"])
  bench.file(base + "spec/packing_fourier_failure.sat", ["no_half_shift", "swapped_weight",
    "wrong_dimension", "missing_frequency"], true)
bench.summary
