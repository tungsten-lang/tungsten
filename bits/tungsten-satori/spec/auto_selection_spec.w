use ../lib/satori
use proof_source

s = Session.new(".")
s.quiet = true
s.no_cache = true
s.run_import("core")
examples = "bits/tungsten-satori/examples/premise_selection.sat"
s.run_source(proof_declarations(examples, ["lit"]))
s.run_source(proof_declarations(examples, ["sum_lit"]))
if s.failures != 1 || s.theorems["sum_lit"] != nil
  raise "proof unexpectedly succeeded before the induction lemma"
# Grow the same index through the promotion boundary. The conclusion of
# lantern has a bound argument, so it must also match a compound argument.
s.run_source(proof_declarations(examples, ["lantern"]))
x = mk_var("x", ty_nat)
pred = ty_fun(ty_nat, ty_bool)
lit = mk_app_raw(s.k.mk_const("lit", pred), x)
i = 0
while i < 65
  s.run_source("+ z" + i.to_s + " (h : False) : lit " + i.to_s + " := by contradiction\n")
  i += 1
  if i >= 63
    choices = s.selected_premises(Goal.new([["x", x]], [], lit))
    if !choices.include?(s.theorems["lantern"]) || (i >= 64 && choices.size != 1)
      raise "lost the wildcard lemma or kept incompatible literals at " + i.to_s
s.run_source(proof_declarations(examples, ["sum_lit"]))
th = s.theorems["sum_lit"]
if s.failures != 1 || th == nil || th.tags.size != 0 || th.hyps.size != 0
  raise "unregistered induction lemma did not close the instantiated goal"

s.run_source("+ missing_base (n : ℕ) (step : ∀ j : ℕ, lit j → lit (succ j)) : lit n := by auto\n")
if s.failures != 2 || s.theorems["missing_base"] != nil
  raise "selected lemma dropped its base case"

cases = "bits/tungsten-satori/spec/auto_selection_failure.sat"
s.run_source(proof_declarations(cases, ["marked", "seed", "via_seed", "via_previous", "blue", "admitted", "red"]))
if s.failures != 2
  raise "selection trust fixtures failed"
["excluded_axiom", "excluded_sorry", "unfinished", "excluded_failure"].each -> (name)
  before = s.failures
  s.run_source(proof_declarations(cases, [name]))
  if s.failures != before + 1 || s.theorems[name] != nil
    raise "auto accepted " + name
# All candidates share the conclusion symbol. Only the last uses the symbol
# in the local hypothesis, and it must survive the eight-candidate cutoff.
s.run_source("opaque beacon : α → Prop\nopaque spark : ℕ → Prop\n")
before = s.failures
i = 0
while i < 10
  s.run_source("+ distractor" + i.to_s + " (n : ℕ) (h : False) : beacon n := by contradiction\n")
  i += 1
s.run_source("+ z_bridge (n : ℕ) (h : spark n) (f : ∀ m : ℕ, spark m → beacon m) : beacon n := f n h\n")
hyp = mk_app_raw(s.k.mk_const("spark", pred), x)
target = mk_app_raw(s.k.mk_const("beacon", pred), x)
choices = s.selected_premises(Goal.new([["x", x]], [["h", hyp]], target))
if s.failures != before || choices.size != 8 || choices[0] != s.theorems["z_bridge"]
  raise "context did not rank the relevant lemma in the bounded shortlist"
# Match the shape of the guard even when the symbols alone are identical.
while i < 68
  s.run_source("+ distractor" + i.to_s + " (n : ℕ) (h : spark 0) (f : ∀ m : ℕ, spark 0 → beacon m) : beacon n := f n h\n")
  i += 1
choices = s.selected_premises(Goal.new([["x", x]], [["h", hyp]], target))
if s.failures != before || choices.size != 8 || choices[0] != s.theorems["z_bridge"]
  raise "guard matching failed to rank the relevant lemma in a large bucket"
s.run_source("+ generic (n : α) (h : False) : beacon n := by contradiction\n")
y = mk_var("y", ty_rat)
target = mk_app_raw(s.k.mk_const("beacon", ty_fun(ty_rat, ty_bool)), y)
choices = s.selected_premises(Goal.new([["y", y]], [], target))
if s.failures != before || choices.size != 1 || choices[0] != s.theorems["generic"]
  raise "the type index lost a generic lemma or selected the wrong domain"

# The last argument alone cannot distinguish these rules. Index the
# penultimate operand, retaining a wildcard for a bound first argument.
s.run_source("opaque signal : ℕ → ℕ → Prop\n")
signal = s.k.mk_const("signal", ty_funs([ty_nat, ty_nat], ty_bool))
target = mk_apps(signal, [mk_nat(41), x])
if !s.selected_premises(Goal.new([["x", x]], [], target)).empty?() || s.exact_premise(mk_apps(signal, [mk_nat(1), mk_nat(2)])) != nil
  raise "a fresh predicate was found in earlier declarations"
i = 0
while i < 66
  s.run_source("+ signal_at_" + i.to_s + " (n : ℕ) (h : False) : signal " + i.to_s + " n := by contradiction\n")
  i += 1
s.run_source("+ signal_any (m n : ℕ) (h : False) : signal m n := by contradiction\n")
choices = s.selected_premises(Goal.new([["x", x]], [], target))
if s.failures != before || choices.size != 2 || !choices.include?(s.theorems["signal_any"]) || !choices.include?(s.theorems["signal_at_41"])
  raise "binary predicate lookup dropped a match or retained incompatible first arguments"
<< "Premise selection passed"
