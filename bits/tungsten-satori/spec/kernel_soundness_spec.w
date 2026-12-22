# Each source below once checked and proved False (or a step toward it)
# while #axioms reported only the foundational kernel.
use ../lib/satori

-> fresh_session
  s = Session.new(".")
  s.quiet = true
  s.no_cache = true
  s

-> run_quietly(s, source)
  begin
    s.run_source(source)
  rescue e
    return e.to_s
  ""

-> must_not_prove(label, source, name)
  s = fresh_session()
  run_quietly(s, source)
  if s.theorems[name] != nil
    raise label + ": proved " + tm_show(s.theorems[name].concl)

-> must_reject(label, message, body)
  rejected = false
  begin
    body.call()
  rescue e
    rejected = e.to_s.contains?(message)
  if !rejected
    raise label + ": expected an error containing '" + message + "'"

# ---- inductive types are new names ------------------------------------------

must_not_prove("repeated constructor", "inductive t\n  | c\n  | c\n+ boom : False := by exact t_distinct_c_c rfl\n", "boom")

k = fresh_session().k
must_reject("built-in type", "type nat already declared", -> () k.inductive("nat", [], [["na", []], ["nb", []]]))
must_reject("built-in constructor", "constant cons already declared", -> () k.inductive("box", [], [["cons", []]]))
k.define("five", mk_nat(5))
must_reject("defined constant", "constant five already declared", -> () k.inductive("t1", [], [["five", []]]))
k.define("t2_rec", mk_nat(5))
must_reject("recursor name", "constant t2_rec already declared", -> () k.inductive("t2", [], [["t2_a", []]]))
if k.has_const?("na") || k.has_const?("t2_a") || k.types.has_key?("t1")
  raise "a rejected inductive type left declarations behind"
k.inductive("t3", [], [["t3_a", []], ["t3_b", []]])
must_reject("second declaration", "type t3 already declared", -> () k.inductive("t3", [], [["t3_c", []]]))

# ---- numerals at a type variable --------------------------------------------

must_not_prove("numerals at a one-element type", "inductive u\n  | star\n+ single (x y : u) : x = y\n  cases x\n  cases y\n  rfl\n+ two_points : ∃ x y : α, x ≠ y := ⟨(1 : α), (2 : α), by decide⟩\n+ boom : False\n  have h : ∃ x y : u, x ≠ y := two_points\n  obtain ⟨x, y, hxy⟩ := h\n  exact hxy (single x y)\n", "boom")
must_not_prove("one numeral written two ways", "+ g (x : α) : (2.0 : α) ≠ (2 : α) := by decide\n+ boom : False\n  have h := g (0 : ℚ)\n  exact h rfl\n", "boom")
must_not_prove("numerals inside a constructor", "+ lists : ((1 : α) :: []) ≠ (2 : α) :: [] := by decide\n", "lists")

s = fresh_session()
s.run_source("+ same : (1 : α) = 1 := by decide\n+ nats : (1 : ℕ) ≠ 2 := by decide\n+ rats : (2.0 : ℚ) = 2 := by decide\n+ reals : (0.5 : ℝ) ≠ 0 := by decide\n+ nat_lists : ((1 : ℕ) :: []) ≠ (2 : ℕ) :: [] := by decide\n")
["same", "nats", "rats", "reals", "nat_lists"].each -> (name)
  if s.theorems[name] == nil
    raise "no longer decides " + name

half = mk_lit([1, 2], ty_var("a"))
["nat", "int"].each -> (name)
  must_reject("one half at " + name, "fractional literal", -> () s.k.inst_type(s.k.refl(half), {"a": ty_con(name, [])}))

<< "kernel soundness regressions passed"
