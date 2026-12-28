use ../lib/satori

# Two preludes, audited from source: 3.8 GB without the collector.
GC.enable()
s = Session.new(".")
s.quiet = true
s.k.audit = true
s.load_prelude
base = "bits/tungsten-satori/spec/"
s.run_file(base + "auto_composition.sat")
if s.failures != 0
  raise "failed to combine local rewrites, theorem retrieval and arithmetic"
["bridge", "path_alias", "harvest", "nested_rewrite"].each -> (name)
  proof = s.theorems[name]
  if proof == nil || !proof.hyps.empty?() || auto_registration_error(proof.tags) != nil
    raise "open or untrusted composition " + name
negative = Session.new(".")
negative.quiet = true
negative.k.audit = true
negative.load_prelude
negative.run_file(base + "auto_composition_failure.sat")
if negative.failures != 4
  raise "missing, circular or unproved guard was accepted"

# Each sibling resubmits the same unavailable guard. Searching it once
# should leave fuel for the final candidate. The next call has a new fact.
s.run_source("opaque dark : Prop\nopaque dawn : Prop\nopaque day : Prop\n" +
  "axiom first : dark → day\naxiom second : dark → dawn → day\n" +
  "axiom third : dawn → day\n")
p = Prover.new(s)
day = s.k.mk_const("day", ty_bool)
dark = s.k.mk_const("dark", ty_bool)
dawn = s.k.mk_const("dawn", ty_bool)
goal = Goal.new([], [["light", dawn]], day)
first = s.theorems["first"]
rules = [first, s.theorems["second"], s.theorems["third"]]
budget = [6, 1]
proof = p.auto_hint_proof(goal, rules, rules, budget, [])
if proof == nil || proof.tags != ["axiom:third"] || budget[0] != 0
  raise "attempted a missing guard more than once or used an unrelated dependency"
proof = p.auto_hint_proof(goal.add_hyp("night", dark), [first], [], [2, 1], [])
if proof == nil || proof.tags != ["axiom:first"]
  raise "a failed search leaked into a stronger context"
<< "Composed proofs and scoped failure reuse passed"
