use ../lib/term
use ../lib/printer
use ../lib/checkers
use ../lib/eval
use ../lib/kernel

# Compare the optimized normalizer with independently assembled sparse
# linear combinations, including collisions and a reused atom context.
k = KKernel.new
[ty_nat,ty_int,ty_rat,ty_real].each -> (ty)
  kind = ty.name
  ctx = RingCtx.new(kind)
  field = kind == "rat" || kind == "real"
  x = mk_var("x",ty)
  y = mk_var("y",ty)
  add = k.mk_const("+",ty_funs([ty,ty],ty))
  mul = k.mk_const("*",ty_funs([ty,ty],ty))
  sub = k.mk_const("-",ty_funs([ty,ty],ty))
  one = mk_lit(field ? Q_ONE : 1,ty)
  a = mk_apps(add,[x,one])
  b = mk_apps(add,[x,mk_lit(field ? [HASH_MOD+1,1] : HASH_MOD+1,ty)])
  if a.h != b.h || tm_eq(a,b)
    raise "expected distinct terms with a common hash"
  xy = ctx.mono_mul(ctx.atom_mono(x),ctx.atom_mono(y))
  [a,b,a].each_with_index -> (factor,i)
    product = mk_apps(mul,[factor,y])
    actual = ring_norm(product,kind,ctx)
    expected = {xy => Q_ONE, ctx.atom_mono(y) => [i == 1 ? HASH_MOD+1 : 1,1]}
    if !poly_eq?(actual,expected)
      raise "stale factor in "+kind
    actual.delete(xy)
    if !poly_eq?(ring_norm(product,kind,ctx),expected)
      raise "factor aliased result in "+kind
    expr = mk_apps(add,[mk_apps(mul,[one,product]),x])
    diff = mk_apps(sub,[expr,product])
    lhs = ring_norm(diff,kind,ctx)
    if kind == "nat"
      if !poly_eq?(lhs,{ctx.atom_mono(diff) => Q_ONE})
        raise "unjustified natural cancellation"
    elsif !poly_eq?(lhs,{ctx.atom_mono(x) => Q_ONE})
      raise "failed subtraction in "+kind
    if !poly_eq?(ring_norm(product,kind,ctx),expected)
      raise "accumulation changed reused input"
  k.ring_eq(mk_apps(mul,[a,a]),mk_apps(add,[mk_apps(mul,[a,x]),a]))
  accepted = false
  begin
    k.ring_eq(mk_apps(mul,[a,a]),mk_apps(mul,[a,b]))
    accepted = true
  rescue err
    if !err.to_s.starts_with?("ring: sides are not equal")
      raise err
  if accepted
    raise "hash collision proved a false equation"
<< "ring factors ok"
