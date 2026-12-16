use ../lib/satori

s = Session.new(".")
s.k.audit = true
s.quiet = true
s.no_cache = true
s.run_import("core")
s.run_source("+ from_base (n : ℕ) : n + 0 = n := by exact add_zero.nat n\n")
s.run_source("+ transitive (n : ℕ) : n + 0 = n := by exact from_base n\n")
th = s.theorems["transitive"]
if !th.tags.empty?() || th.dependencies != ["foundation:add_zero.nat"]
  raise "foundational audit must not change trust tags"
if s.theorems["add_comm.nat"].dependencies != ["oracle:ring"]
  raise "natural addition should use a checked identity"
s.run_file("bits/tungsten-satori/spec/tactic_aliases.sat")
s.run_file("bits/tungsten-satori/spec/indexed.sat")
s.run_import("bitvec")
s.run_source("+ byte_overflow : bv.eq (bv.of_nat 8 255 + bv.of_nat 8 1) (bv.zero 8) := by decide\n")
s.run_import("well_founded")
s.run_file("bits/tungsten-satori/spec/decreasing.sat")
if s.failures != 0
  raise "expected closed proofs"
s.run_source("tactic cycle := cycle\n+ circular (n : ℕ) : n = n := by cycle\n")
s.run_source("+ arity (p : Prop) (h : p) : p := by finish_with\n")
s.run_source("+ invalid_index (xs : NatVec 3) : vec.get xs 3 = xs 3 := by rfl\n")
s.run_source("+ mismatch (xs : NatVec 2) (i : Fin 3) : vec.get 2 xs i = xs i := by rfl\n")
s.run_source("+ bad_bound : 3 < 3 := by exact fin.lt 3 3\n")
s.run_source("+ bad_width (x : BitVec 4) (y : BitVec 8) : x + y = x + y := by rfl\n")
s.run_source("+ bad_shift : bv.eq (bv.of_nat 8 1 + bv.of_nat 8 1) (bv.shl (bv.of_nat 8 1) 2) := by decide\n")
s.run_source("-> loop : ℕ → ℕ\n  | 0 => 0\n  | n + 1 => loop (n + 1)\n")
if s.failures != 8 || s.k.has_const?("loop") || !s.tactic_stack.empty?()
  raise "accepted an invalid extension"
<< "Proof extension checks passed"
