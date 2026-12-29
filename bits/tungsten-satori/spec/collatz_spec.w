use ../lib/satori

GC.enable()
base = "bits/tungsten-satori/spec/"
s = Session.new(".")
s.quiet = true
s.no_cache = true
s.load_prelude
s.run_file(base + "collatz_examples.sat")
if s.failures != 0
  raise "Collatz map lemmas or their examples failed"
lemmas = ["def", "even", "odd", "iter.zero", "iter.succ", "double", "descent.one_mod_four", "descent.three_mod_sixteen", "odd_predecessor", "odd_step_mod_three", "iter.succ_left", "doubling_ray", "four_pow", "seed", "climb", "shift", "affine"].map -> (name) "collatz." + name
examples = ["collatz_climb_seven", "collatz_climb_seven_value", "collatz_ray_nine", "collatz_seed_one", "collatz_descent_twentyone", "collatz_shift_two", "collatz_affine_five"]
(lemmas + examples).each -> (name)
  th = s.theorems[name]
  if th == nil || th.hyps.size != 0
    raise "Collatz lemma is missing or open: " + name
  th.tags.each -> (tag)
    if tag != "oracle:arith" && tag != "oracle:ring"
      raise "Collatz lemma has unexpected trust " + tag + ": " + name
# The invalid applications run in the same session, so the prelude loads once.
s.run_file(base + "collatz_failure.sat")
if s.failures != 3
  raise "Collatz lemmas accepted a missing hypothesis"
<< "Collatz map lemmas passed"
