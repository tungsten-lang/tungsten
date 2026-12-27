# Pull a target identity back through a local homomorphism. For example
# b' (f x) (f y) folds to f (b x y). A derivation or Jacobi identity
# can then match in the source even though it had no target subterm.
# Equality in the image only implies equality in the source when we
# can prove a cancellation, for example by applying a left inverse.
+ MapTransport
  -> new(@prover)
    @d = @prover.d
    @k = @prover.k
    @simp = Simp.new(@d,[])

  # Require a single fixed map on the arguments. This also covers
  # antihomomorphisms and unary operations commuting with the map.
  -> candidate(image,expr)
    if image.tag != :app || image.a.tag != :var || image.b.tag != :app || expr.tag != :app
      return nil
    f = image.a
    args = strip_app(expr)[1]
    if args.size > 4 || !args.all?(-> (x) x.tag == :app && tm_eq(x.a,f) && x.b.tag == :bnd)
      return nil
    source = strip_app(image.b)[1]
    if source.size != args.size || !source.all?(-> (v) v.tag == :bnd) ||
        source.map(-> (v) v.idx).sort != args.map(-> (v) v.b.idx).sort
      return nil
    f

  # Only a right inverse supplies arbitrary target arguments. A left
  # inverse is used in the opposite direction, after applying the map.
  -> inverse(th)
    quant = dest_unop_op(th.concl,OP_ALL)
    if quant == nil || quant.tag != :lam
      return
    body = quant.b
    inner = dest_unop_op(body,OP_ALL)
    if inner != nil && inner.tag == :lam && binop_opcode(inner.b) == OP_IMP
      eq = inner.b.a.b
      if binop_opcode(eq) == OP_EQ && eq.a.b.tag == :app && eq.a.b.a.tag == :var &&
          eq.b.tag == :app && tm_eq(eq.a.b.a,eq.b.a) && binop_opcode(inner.b.b) == OP_EQ &&
          eq.a.b.b.tag == :bnd && eq.a.b.b.idx == 1 && eq.b.b.tag == :bnd && eq.b.b.idx == 0 &&
          tm_eq(inner.b.b.a.b,eq.a.b.b) && tm_eq(inner.b.b.b,eq.b.b)
        @injective[eq.a.b.a.vkey] = th
      return
    ex = dest_unop_op(body,OP_EX)
    if ex != nil && ex.tag == :lam && binop_opcode(ex.b) == OP_EQ
      image = ex.b.a.b
      y = ex.b.b
      if image.tag == :app && image.a.tag == :var && image.b.tag == :bnd && image.b.idx == 0 &&
          y.tag == :bnd && y.idx == 1
        @onto[image.a.vkey] = th
    if binop_opcode(body) != OP_EQ
      return
    pair = body.a.b
    if pair.tag == :app && pair.a.tag == :var && pair.b.tag == :app && pair.b.a.tag == :var &&
        pair.b.b.tag == :bnd && body.b.tag == :bnd
      @right[pair.a.vkey] = th
      @left[pair.b.a.vkey] = [pair.a,th]

  # Use exactly the checked defining equations from the loaded function
  # prelude. A bijection exposes two separate, independently usable facts.
  -> inverse_facts()
    names = ["function.injective","function.surjective","function.left_inverse","function.bijective"]
    unfold = nil
    @facts.each -> (th)
      head = spine_head(th.concl)
      if head.op == OP_ALL
        inverse(th)
      elsif head.tag == :const && names.include?(head.name)
        if unfold == nil
          defs = names.map(-> (n) @d.definition_rule(n)).select(-> (r) r != nil)
          unfold = Simp.new(@d,defs)
          unfold.step_limit = 512
        expanded = @k.eq_mp(unfold.simp_conv(th.concl),th)
        if binop_opcode(expanded.concl) == OP_AND
          inverse(@k.conj1(expanded))
          inverse(@k.conj2(expanded))
        else
          inverse(expanded)

  # Share the same preimage across every occurrence on both sides.
  # Existential witnesses are local assumptions discharged by choose.
  -> preimage(t,f)
    if !ty_eq(f.ty.cod,type_of(t))
      return nil
    right = @right[f.vkey]
    if right != nil
      return @k.sym(@k.spec(t,right))
    onto = @onto[f.vkey]
    if onto == nil
      return nil
    @choices.each -> (c)
      if tm_eq(c[0],t) && tm_eq(c[1],f)
        return c[2]
    if @choices.size >= 12
      return nil
    exists = @k.spec(t,onto)
    v = @prover.auto_fresh(@goal,@facts,@used,f.ty.dom)
    @used.push(v)
    step = @k.sym(@k.assume(tm_instantiate(exists.concl.b.b,v,0)))
    @choices.push([t,f,step,v,exists])
    step

  -> reverse(rule)
    RewriteRule.new(@k.sym(rule.th),rule.rhs,rule.lhs,[],rule.pvars,rule.tvs,
                    rule.name,rule_head_const_name(rule.rhs),true,true)

  # Fold at most once per node of the original expression. This
  # terminates even for endomorphisms with laws in both directions.
  -> fold(t,f,rules)
    if t.tag == :app && tm_eq(t.a,f)
      return @k.refl(t)
    pair = strip_app(t)
    if pair[1].size > 4
      return nil
    th = @k.refl(pair[0])
    pair[1].each -> (arg)
      part = fold(arg,f,rules)
      if part == nil
        return nil
      th = @k.mk_comb(th,part)
    rules.each -> (rule)
      step = @simp.apply_rule(rule,th.concl.b,0)
      if step != nil && step.concl.b.tag == :app && tm_eq(step.concl.b.a,f)
        return @k.trans(th,step)
    if t.tag == :var || t.tag == :lit
      return preimage(t,f)
    nil

  -> reflect(x,y,f,rules)
    back = @left[f.vkey]
    if !ty_eq(type_of(x),f.ty.dom)
      return nil
    forward = rules.map(-> (r) reverse(r))
    sim = Simp.new(@d,forward)
    sim.step_limit = 512
    a = sim.simp_conv(mk_app(f,x))
    b = sim.simp_conv(mk_app(f,y))
    law = source(a.concl.b,b.concl.b)
    if law == nil
      return nil
    mapped = @k.trans(a,@k.trans(law,@k.sym(b)))
    if back == nil
      return @k.mp(@k.spec(y,@k.spec(x,@injective[f.vkey])),mapped)
    cancel = @d.ap_term(back[0],mapped)
    @k.trans(@k.sym(@k.spec(x,back[1])),@k.trans(cancel,@k.spec(y,back[1])))

  -> source(x,y)
    if tm_eq(x,y)
      return @k.refl(x)
    @equations.each -> (rule)
      if rule.lhs.tag == :app
        step = @simp.apply_rule(rule,x,0)
        if step != nil && tm_eq(step.concl.b,y)
          return step
        step = @simp.apply_rule(rule,y,0)
        if step != nil && tm_eq(step.concl.b,x)
          return @k.sym(step)
    if @prover.numeric_type?(type_of(x))
      [x,y].each -> (side) recurrence_ring_cost(side,type_of(x).name,[256],4,128)
      return @k.ring_eq(x,y)
    nil

  -> prove(@goal,hints)
    target = @goal.concl
    maps = {}
    @left = {}
    @injective = {}
    @right = {}
    @onto = {}
    @choices = []
    @used = []
    @facts = (@goal.hyps.map -> (h) @k.assume(h[1])) + hints
    useful = []
    directions = []
    @facts.each -> (th)
      body = th.concl
      while dest_unop_op(body,OP_ALL) != nil && body.b.tag == :lam
        body = body.b.b
      if binop_opcode(body) != OP_EQ || !@prover.auto_small_term?(body,[128])
        next
      useful.push(th)
      lhs = candidate(body.a.b,body.b)
      rhs = candidate(body.b,body.a.b)
      directions.push([lhs,rhs])
      if lhs != nil
        maps[lhs.vkey] = lhs
      if rhs != nil
        maps[rhs.vkey] = rhs
    if maps.empty?()
      return nil
    inverse_facts()
    @equations = useful.map(-> (th) make_rule(@d,th,"transport"))
    @layers = []
    maps.each -> (key,f)
      reflectable = @left[key] != nil || @injective[key] != nil
      if !reflectable && !tm_free_in?(f,target) && @right[key] == nil && @onto[key] == nil
        next
      rules = []
      @equations.each_with_index -> (rule,i)
        zero = rule.pvars.empty?() && (rule.lhs.tag != :app || rule.rhs.tag != :app)
        if rule.lhs.tag == :app && tm_eq(rule.lhs.a,f) && (zero || directions[i][0] != nil)
          rules.push(reverse(rule))
        elsif rule.rhs.tag == :app && tm_eq(rule.rhs.a,f) && (zero || directions[i][1] != nil)
          rules.push(rule)
      if reflectable
        begin
          proof = reflect(target.a.b,target.b,f,rules)
          if proof != nil
            return proof
        rescue unsupported
          0
      @layers.push([f,rules])
    @fuel = 8
    proof = pullback(target.a.b,target.b,0)
    if proof != nil
      i = @choices.size
      while i > 0
        i -= 1
        proof = @k.choose(@choices[i][3],@choices[i][4],proof)
    proof

  # A composition of maps may require several successive inverse
  # rewrites before the common source becomes visible.
  -> pullback(x,y,depth)
    if depth >= 4
      return nil
    @layers.each -> (layer)
      if @fuel <= 0
        return nil
      f = layer[0]
      rules = layer[1]
      left = fold(x,f,rules)
      if left == nil
        next
      right = fold(y,f,rules)
      if right == nil
        next
      @fuel -= 1
      u = left.concl.b.b
      v = right.concl.b.b
      if !@prover.auto_small_term?(u,[256]) || !@prover.auto_small_term?(v,[256])
        next
      law = nil
      begin
        law = source(u,v)
      rescue unsupported
        0
      if law == nil && @layers.size > 1
        law = pullback(u,v,depth+1)
      if law != nil
        return @k.trans(left,@k.trans(@d.ap_term(f,law),@k.sym(right)))
    nil
