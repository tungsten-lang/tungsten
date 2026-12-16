use ../lib/satori
use proof_source

session = Session.new(".")
session.quiet = true
session.no_cache = true
session.run_import("core")
session.run_source(File.read("bits/tungsten-satori/spec/auto_forward_arith.sat"))
if session.failures != 0
  raise "forward arithmetic failed"
["nat_weaken", "nat_combine", "nat_equality", "int_weaken", "int_combine", "int_equality", "rat_weaken", "rat_combine", "rat_equality", "real_weaken", "real_combine", "real_equality", "predicate_guard", "two_stage", "branches", "marked"].each -> (name)
  th = session.theorems[name]
  expected = ["oracle:arith"]
  if name == "marked"
    expected = ["axiom:supplied_forward", "oracle:arith"]
  if th == nil || th.hyps.size != 0 || th.tags != expected
    raise "forward arithmetic missing, open or wrong trust: " + name
["nat_missing_guard", "nat_too_strong", "nat_wrong_index", "int_missing_guard", "int_too_strong", "int_wrong_index", "rat_missing_guard", "rat_too_strong", "rat_wrong_index", "real_missing_guard", "real_too_strong", "real_wrong_index", "branch_leak", "circular", "no_global_axiom"].each -> (name)
  before = session.failures
  session.run_source(proof_declarations("bits/tungsten-satori/spec/auto_forward_arith_failure.sat", [name]))
  if session.failures != before + 1 || session.theorems[name] != nil
    raise "forward arithmetic accepted invalid goal: " + name

# Print the checked model at the original goal. The function changes only
# outside its guaranteed range. Scalar models also retain their actual value.
examples = [
  ["outside (f : ℕ → ℕ) (n : ℕ) (h : ∀ i < n, f i ≤ 7) (pos : 0 < n) : f n ≤ 8", "f = fun i => if i = 0 then 0 else 9, n = 1"],
  ["past (x : ℕ) (h : 7 ≤ x) : x ≤ 7", "x = 8"]]
examples.each -> (example)
  cmd = parse_program("+ " + example[0] + " := by auto")[0]
  session.elab.reset_counter
  msg = ""
  begin
    session.exec(cmd)
  rescue e
    msg = e.to_s
  if session.theorems[cmd.name] != nil || !msg.include?("checked counterexample: " + example[1])
    raise "missing checked model for " + cmd.name + ": " + msg
  if cmd.name == "outside" && msg.include?("\n  need ")
    raise "suggested a repair for an excluded endpoint"

src = "+ guarded (f : ℕ → ℕ) (n m : ℕ) (h : ∀ i < n, f i ≤ 7) : f m ≤ 8 := by auto"
session.elab.reset_counter
msg = ""
begin
  session.exec(parse_program(src)[0])
rescue e
  msg = e.to_s
if !msg.include?("proved m < n → f m ≤ 8\n  need m < n\n  checked counterexample:")
  raise "expected a checked missing index guard: " + msg
repair = msg.split("\n  need ")[1].split("\n")[0]
session.run_source(src.replace(" : f m", " (repair : " + repair + ") : f m"))
if session.theorems["guarded"] == nil || !session.theorems["guarded"].hyps.empty?()
  raise "printed index repair did not close the proof"
<< "Forward arithmetic passed"
