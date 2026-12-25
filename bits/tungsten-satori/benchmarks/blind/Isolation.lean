import Lean

/- Structural synthesis by higher-order unification. Each lemma peels one
   operation off the unknown side of an equality. solve_by_elim chooses
   the argument and instantiates the function when it reaches reflexivity. -/
namespace BlindIsolation

theorem between {a b : Rat} (h : a < b) : ∃ x : Rat, a < x ∧ x < b := by
  refine ⟨(a+b)/2, ?_⟩
  grind

theorem addL {a b c : Rat} (h : a = c - b) : a + b = c := by grind
theorem addR {a b c : Rat} (h : b = c - a) : a + b = c := by grind
theorem subL {a b c : Rat} (h : a = c + b) : a - b = c := by grind
theorem subR {a b c : Rat} (h : b = a - c) : a - b = c := by grind
theorem neg {a c : Rat} (h : a = -c) : -a = c := by grind

macro "isolate_function" : tactic =>
  `(tactic| (apply Exists.intro
             intros
             solve_by_elim (maxDepth := 6) only [Eq.refl, addL, addR, subL, subR, neg]))

end BlindIsolation
