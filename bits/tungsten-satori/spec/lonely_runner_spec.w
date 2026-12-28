use ../lib/satori

GC.enable()
base = "bits/tungsten-satori/spec/"
s = Session.new(".")
s.quiet = true
s.no_cache = true
s.load_prelude
s.run_file(base + "lonely_runner_examples.sat")
if s.failures != 0
  raise "Lonely Runner lemmas or their examples failed"
lemmas = ["count.step", "count.mono", "count.congr", "count.or_le", "count.miss", "count.split", "count.periodic", "count.window", "one_speed", "forced_divisor", "count.none", "prod.pos", "prod.factor", "sum.pos", "cancel", "residue", "bad_iff", "runner_count", "union", "trivial_bound", "shape.balance", "shape.a_slope", "shape.w_slope", "shape.beta_at_one", "shape.beta_one_nonpos", "shape.critical_equation", "shape.one_unit", "shift.arc_count", "private.count", "forced.distance"].map -> (name) "lrc." + name
examples = ["lrc_trivial_three", "lrc_forced_odd_pair", "lrc_window_ten", "lrc_arc_three"]
(lemmas + examples).each -> (name)
  th = s.theorems[name]
  if th == nil || th.hyps.size != 0
    raise "Lonely Runner lemma is missing or open: " + name
  th.tags.each -> (tag)
    if tag != "oracle:arith" && tag != "oracle:ring"
      raise "Lonely Runner lemma has unexpected trust " + tag + ": " + name
# The invalid applications run in the same session, so the prelude loads once.
s.run_file(base + "lonely_runner_failure.sat")
if s.failures != 2
  raise "Lonely Runner lemmas accepted a missing hypothesis"
<< "Lonely Runner lemmas passed"
