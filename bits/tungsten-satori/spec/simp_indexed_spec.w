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
["symbolic_branch", "literal0", "literal1", "double_projection", "shared_projection", "binary_projection"].each -> (name)
  th = s.theorems[name]
  if th == nil || !th.hyps.empty?() || !th.tags.empty?()
    raise "invalid index simplification: " + name
<< "Checked literal and symbolic branch simplification"
