use ../lib/satori

s = Session.new(".")
s.quiet = true
s.no_cache = true
s.k.audit = true
s.run_import("core")
# Choosing a coordinate must leave an explicit head rewrite available.
s.run_source("-> indexed (x : ℕ) : ℕ := x + 1")
s.run_source("+ symbolic_branch (x y n : ℕ) (test : n ≤ 3) (h : indexed x = y) : (if n ≤ 3 then indexed x else 0) = y\n  simp only \[test, h]")
["1 = 2", "2 = 2"].each_with_index -> (cond, i)
  branches = i == 0 ? "0 else indexed x" : "indexed x else 0"
  s.run_source("+ literal[i] (x y : ℕ) (h : indexed x = y) : (if [cond] then [branches]) = y\n  simp only \[h]")
s.run_source("-> projection (x : ℕ → ℚ) (i : ℕ) : ℚ := if i=1 then x 2 else x 1")
s.run_source("+ double_projection (x : ℕ → ℚ) : projection (projection x) 1 = x 1\n  simp only \[projection]")
s.run_source("+ shared_projection (x : ℕ → ℚ) : projection x 2 + projection x 2 = x 1 + x 1\n  simp only \[projection]")
s.run_source("+ binary_projection (x : ℕ → ℚ) : (projection x 2 + projection x 1) * projection x 1 = (x 1 + x 2) * x 2\n  simp only \[projection, indexed]")
# The same first test can lead to different tails, including a symbolic
# condition. Reuse only a matching prefix and always supply fresh bodies.
s.run_source("-> left (x : ℕ → ℚ) (i : ℕ) : ℚ := if i=1 then x 1 else if i=2 then x 2 else if i=3 then x 3 else 0")
s.run_source("-> right (x : ℕ → ℚ) (i : ℕ) : ℚ := if i=1 then x 2 else if i=3 then x 4 else x 5")
s.run_source("+ selectors (x y : ℕ → ℚ) : left x 3 + left y 3 + right x 3 = x 3 + y 3 + x 4\n  simp only \[left, right]")
s.run_source("+ default_tail (x : ℕ → ℚ) : right x 6 + left x 6 = x 5 + 0\n  simp only \[left, right]")
s.run_source("+ symbolic_tail (x : ℕ → ℚ) (n : ℕ) : (if 3=1 then x 2 else if 3=2 then x 3 else if n=1 then x 4 else x 5) = (if n=1 then x 4 else x 5)\n  simp only \[left, right]")
s.run_source("+ reuse_coordinate (u v : ℕ → ℚ) : left (right u) 3 + left (right v) 3 = u 4 + v 4\n  simp only \[left, right]")
s.run_source("-> dependent (j i : ℕ) : ℕ := if i=j then i else if i=2 then j else 0")
s.run_source("+ argument_guard : dependent 2 2 + dependent 5 2 = 2 + 5\n  simp only \[dependent, indexed]")
s.run_source("-> bilinear (x y : ℚ) : ℚ := x*y+y")
s.run_source("-> form (z x : ℕ → ℚ) : ℚ := x 2*z 1")
s.run_source("+ folded_argument (x z : ℕ → ℚ) (h : ∀ v, form v (fun i => (-3/7)*x i) = v 1) : form z (fun i => (-3/7)*x i) = z 1\n  simp only \[h]")
s.run_source("+ folded_local (f : (ℕ → ℚ) → ℚ) (x : ℕ → ℚ) (h : f (fun i => (-5/2)*x i) = 7) : f (fun i => (-5/2)*x i) = 7\n  simp only \[h]")
s.run_source("-> unit (j i : ℕ) : ℚ := if i=j then 1 else 0")
s.run_source("-> row (x : ℕ → ℚ) (i : ℕ) : ℚ := bilinear (x i) (x 2)")
s.run_source("+ projection_compute : row (unit 2) 2 = 2\n  simp only \[row, unit, bilinear]")
# An unlisted definition must remain opaque, even on a closed input.
s.run_source("+ projection_opaque (p : ℚ → Prop) (h : p (bilinear 1 1)) : p (row (unit 2) 2)\n  simp only \[row, unit]")
s.run_source("-> reflected (x y : ℚ) : ℚ := bilinear y x")
s.run_source("+ first_expansion (x y z : ℚ) : bilinear x y*z = x*y*z+y*z\n  ring \[bilinear]")
s.run_source("+ reused_expansion (x y : ℚ) : bilinear x y + bilinear y x = x+y+2*x*y\n  ring \[bilinear]")
s.run_source("+ one_layer (x y : ℚ) : reflected x y = bilinear y x\n  ring \[reflected]")
s.run_source("+ nested_expansion (x y : ℚ) : bilinear (bilinear x y) y = (x*y+y)*y+y\n  ring \[bilinear]")
["symbolic_branch", "literal0", "literal1", "double_projection", "shared_projection", "binary_projection",
 "selectors", "default_tail", "symbolic_tail", "reuse_coordinate", "argument_guard", "first_expansion",
 "reused_expansion", "one_layer", "nested_expansion", "folded_argument", "folded_local",
 "projection_compute", "projection_opaque"].each -> (name)
  th = s.theorems[name]
  expected = name.ends_with?("_expansion") || name == "one_layer" ? ["oracle:ring"] : []
  if th == nil || !th.hyps.empty?() || th.tags != expected
    raise "invalid index simplification: " + name
<< "Checked literal and symbolic branch simplification"
