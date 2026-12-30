# Satori tactic engine. Untrusted: tactics refine goals and record
# justifications that rebuild the goal's theorem from its subgoals' theorems
# using kernel rules only.

+ Goal
  ro :fixes, :hyps, :concl
  # fixes: array of [name, var]; hyps: array of [name, prop]
  -> new(@fixes, @hyps, @concl)

  -> hyp(name)
    i = @hyps.size - 1
    while i >= 0
      if @hyps[i][0] == name
        return @hyps[i][1]
      i -= 1
    nil

  -> locals
    @fixes

  -> all_terms
    out = [@concl]
    @hyps.each -> (h)
      out.push(h[1])
    @fixes.each -> (f)
      out.push(f[1])
    out

  -> with_concl(c)
    Goal.new(@fixes, @hyps, c)

  -> add_hyp(name, p)
    Goal.new(@fixes, @hyps + [[name, p]], @concl)

  -> add_fix(name, v)
    Goal.new(@fixes + [[name, v]], @hyps, @concl)

  -> without_hyp(name)
    hs = []
    @hyps.each -> (h)
      if h[0] != name
        hs.push(h)
    Goal.new(@fixes, hs, @concl)

  -> show(k)
    lines = []
    @fixes.each -> (f)
      lines.push("  " + f[0] + " : " + goal_fix_type_show(f))
    @hyps.each -> (h)
      lines.push("  " + h[0] + " : " + tm_show(h[1]))
    lines.push("  ⊢ " + tm_show(@concl))
    lines.join("\n")

NL_FACTOR_LIMIT = 32
NL_NAT_FACTOR_LIMIT = 24

# A variable the declaration bound with a dimension-carrying type is shown
# with it: `A : Mat m n` rather than the erased `A : ℕ → ℕ → complex`.
SATORI_GOAL_ELAB = {}
ASSUMPTION_CONNECTIVES = ["∀", "∃", "⇒", "∧", "∨", "¬", "="]

-> goal_fix_type_show(f)
  el = SATORI_GOAL_ELAB["elab"]
  if el != nil
    sh = el.decl_shape(f[0])
    if sh != nil && ty_eq(f[1].ty, el.shape_erased(sh))
      return shape_show(sh)
  ty_show(f[1].ty)

+ GoalRef
  rw :goal, :thm, :node, :index
  -> new(@goal, @node, @index)
    @thm = nil

  -> solve(th)
    @thm = th
    if @node != nil
      @node.child_done
    th

+ JustNode
  ro :children
  -> new(@parent, @just)
    @children = []
    @done = 0

  -> set_children(cs)
    @children = cs

  -> child_done
    @done += 1
    if @done == @children.size
      thms = []
      @children.each -> (c)
        thms.push(c.thm)
      @parent.solve(@just.call(thms))

-> partial_proof_note(proved, missing, witness = nil)
  note = "  proved " + proved
  if missing != nil
    note += "\n  need " + missing
  witness == nil ? note : "  witness " + witness + "\n" + note

# These conversions depend only on the terms and the fixed session definitions.
# Nested rule applications and diagnostic probes can reuse their kernel proofs.
+ ApplicationConversions
  ro :definitions, :aliases, :rules, :applications

  -> new
    @definitions = Array.new(64)
    @aliases = Array.new(64)
    @rules = {}
    @applications = Array.new(64)

# A hypothetical function and the kernel proof of its specification
# after substitution of the actual choice term.
+ FunctionChoice
  ro :symbol, :specification

  -> new(@symbol, @specification, @term, @proof)
    nil

  -> eliminate(d, proof)
    d.prove_hyp(@proof, d.k.inst(proof, [[@symbol, @term]]))

use tactics/core
use tactics/proof_terms
use tactics/basic
use tactics/rewriting
use tactics/ring_field
use tactics/analysis
use tactics/arith
use tactics/auto_facts
use tactics/auto_models
use tactics/auto_rules
use tactics/auto_recurrence
use tactics/auto_nonlinear
use tactics/auto_witnesses
use tactics/auto_search
use tactics/congr
