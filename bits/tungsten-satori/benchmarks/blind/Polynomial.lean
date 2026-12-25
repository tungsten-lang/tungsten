import Lean

/- An independent synthesis tactic for the blind benchmark. Its only input
   is the elaborated Lean goal. Evaluations supply necessary constraints, never
   a proof. A separate grind call must prove the full unsampled statement. -/
open Lean Elab Tactic

namespace BlindPoly

abbrev Row := Array Rat

structure Model where
  arity : Nat
  count : Nat
  powers : Array (Nat × Nat)

def Model.width (m : Model) := 1 + m.count * m.powers.size

def constant (m : Model) (q : Rat) : Row := (Array.replicate m.width 0).set! 0 q

def scalar (p : Row) : Option Rat := do
  for i in [1:p.size] do
    guard (p[i]! == 0)
  return p[0]!

def numeral (e : Expr) : Option Nat :=
  if e.isAppOf ``OfNat.ofNat then e.getAppArgs[1]!.rawNatLit? else e.rawNatLit?

-- Row zero is the constant column. Each function owns a consecutive block
-- of columns, one for every monomial of total degree at most four.
partial def eval (m : Model) (xs : Row) (term : Expr) : Option Row := do
  let e := term.cleanupAnnotations
  if let some k := numeral e then return constant m k
  if e.isBVar then return constant m (← xs[e.bvarIdx!]?)
  let fn := e.getAppFn
  if fn.isBVar then
    let id := fn.bvarIdx! - xs.size
    guard (fn.bvarIdx! >= xs.size && id < m.count && e.getAppNumArgs == m.arity)
    let args ← e.getAppArgs.mapM fun a => eval m xs a >>= scalar
    let x := args[0]!
    let y := args[1]?.getD 1
    let mut p := constant m 0
    for (i, j) in m.powers, k in [:m.powers.size] do
      p := p.set! (1 + id * m.powers.size + k) (x^i * y^j)
    return p
  if e.isAppOf ``Neg.neg then return (← eval m xs e.appArg!).map (-·)
  guard (e.getAppNumArgs >= 2)
  let a ← eval m xs e.appFn!.appArg!
  if e.isAppOf ``HPow.hPow then
    let n ← numeral e.appArg!
    guard (n <= 8)
    if n == 1 then return a
    return constant m ((← scalar a)^n)
  let b ← eval m xs e.appArg!
  if e.isAppOf ``HAdd.hAdd then return a.zipWith (· + ·) b
  if e.isAppOf ``HSub.hSub then return a.zipWith (· - ·) b
  if e.isAppOf ``HMul.hMul then
    if let some c := scalar a then return b.map (· * c)
    let c ← scalar b
    return a.map (· * c)
  if e.isAppOf ``HDiv.hDiv then
    let c ← scalar b
    guard (c != 0)
    return a.map (· / c)
  none

-- Nonlinear conditions may still be proved by the final check. Never
-- interpret an unsupported operand as a zero coefficient.
partial def rows (m : Model) (xs : Row) (body : Expr) : Array Row := Id.run do
  let e := body.cleanupAnnotations
  if let .forallE _ ty b _ := e then
    if xs.size >= 3 || !ty.isConstOf ``Rat then return #[]
    let mut parts := #[]
    for v in (#[0, 1, -1, 2, -2] : Row) do
      parts := parts ++ rows m (#[v] ++ xs) b
    return parts
  if e.isAppOf ``And then
    return rows m xs e.appFn!.appArg! ++ rows m xs e.appArg!
  if e.isAppOf ``Eq then
    if let some a := eval m xs e.appFn!.appArg! then
      if let some b := eval m xs e.appArg! then
        return #[a.zipWith (· - ·) b]
  return #[]

-- Exact row reduction, choosing low degrees first and free variables zero.
def fit (m : Model) (constraints : Array Row) : Option Row := do
  let mut pivots : Array (Option Row) := Array.replicate m.width none
  for r in constraints do
    let mut p := r
    let mut inserted := false
    for j in [1:m.width] do
      let q := p[j]!
      if q == 0 then continue
      if let some b := pivots[j]! then
        p := p.zipWith (fun a c => a - q*c) b
      else
        pivots := pivots.set! j (some (p.map (· / q)))
        inserted := true
        break
    guard (inserted || p[0]! == 0)
  let mut values := constant m 1
  for i in [1:m.width] do
    let j := m.width - i
    if let some p := pivots[j]! then
      values := values.set! j (-(p.zipWith (· * ·) values).foldl (· + ·) 0)
  return values

def witness (m : Model) (values : Row) (idx : Nat) : String := Id.run do
  let mut terms := #[]
  for (a,b) in m.powers, k in [:m.powers.size] do
    let q := values[1 + idx * m.powers.size + k]!
    if q == 0 then continue
    let x := if a == 0 then "" else s!" * x^{a}"
    let y := if b == 0 then "" else s!" * y^{b}"
    terms := terms.push s!"({q.num} / {q.den}){x}{y}"
  let args := if m.arity == 1 then "x" else "x y"
  let rhs := if terms.isEmpty then "0" else String.intercalate " + " terms.toList
  return s!"(fun {args} => {rhs})"

def propose (goal : Expr) : Option String := do
  let mut body := goal
  let mut arity := 0
  let mut count := 0
  for _ in [:2] do
    if !body.isAppOf ``Exists then break
    let .lam _ ty child _ := body.appArg! | none
    let mut t := ty
    let mut n := 0
    for _ in [:2] do
      let .forallE _ dom cod _ := t | break
      guard (dom.isConstOf ``Rat)
      n := n + 1
      t := cod
    guard (t.isConstOf ``Rat && n > 0 && (arity == 0 || arity == n))
    arity := n
    count := count + 1
    body := child
  guard (count > 0)
  let mut powers := #[]
  for d in [:5] do
    for j in [:(if arity == 1 then 1 else d+1)] do
      powers := powers.push (d-j, j)
  let m : Model := ⟨arity, count, powers⟩
  let constraints := rows m #[] body
  guard (!constraints.isEmpty)
  let vals ← fit m constraints
  let args := (List.range count).reverse.map (witness m vals)
  return "refine ⟨" ++ String.intercalate ", " args ++ ", ?_⟩"

elab "fit_poly" : tactic => do
  let some code := propose (← getMainTarget) | throwError "no affine polynomial fit"
  let .ok tactic := Parser.runParserCategory (← getEnv) `tactic code | throwError "invalid candidate"
  evalTactic tactic

end BlindPoly
