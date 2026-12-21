# Try auto on a theorem before the session sees its proof. Check the
# author's proof afterwards so later theorems get their original context.
use ../lib/satori

+ Reconstruction
  -> new
    @targets = 0
    @total = ~0.0
    @control_ms = ~0.0
    @misses = []
    @solved = 0
    @shortened = 0
    @controls = 0

  -> attempt(s, c, control)
    if s.theorems[c.name] != nil
      raise "target already loaded: " + c.name
    s.elab.reset_counter
    s.elab.begin_decl_shapes
    r = s.elab.elab_prop(c.ty, c.binders, true)
    tactics = parse_program("+ probe : True := by auto\n")[0].tactics
    start = ccall("__w_clock")
    proof = nil
    begin
      proof = s.prove_with_tactics(r[0], r[1], tactics)
    rescue e
      if !e.to_s.include?("auto failed")
        raise e
    ms = (ccall("__w_clock") - start) * ~1000.0
    @total += ms
    status = "open"
    if proof != nil
      if control || !proof.hyps.empty?() || !tm_eq(proof.concl, r[0]) || auto_registration_error(proof.tags) != nil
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
    s.load_prelude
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
    << "Reconstructed " + @solved.to_s + "/" + @targets.to_s + ", rejected " + @controls.to_s + " controls"
    << "Saved " + @shortened.to_s + " tactic tokens on reconstructed scripts"
    << "Search used " + ((@total * ~1000.0).round / ~1000.0).to_s + " ms including " +
      ((@control_ms * ~1000.0).round / ~1000.0).to_s + " ms on controls"
    if !@misses.empty?()
      ordered = @misses.sort
      at = (ordered.size * 95 + 99) / 100 - 1
      << "Unsuccessful p95 was " + ((ordered[at] * ~1000.0).round / ~1000.0).to_s + " ms"

GC.enable
GC.young_threshold = 128 * 1024 * 1024
bench = Reconstruction.new
base = "bits/tungsten-satori/"
<< "result\tdeclaration\tms"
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
bench.summary
