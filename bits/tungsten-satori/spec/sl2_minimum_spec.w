use ../lib/satori

# Reconstruct the quintic frame once. Check the premises and mode dispatch
# before the full discovery benchmark audits the resulting proofs.
ctx = RingCtx.new("rat")
g = ActionGrammar.new(6,ctx)
q = {ctx.intern_mono([1,1,5,1]) => Q_ONE, ctx.intern_mono([2,1,4,1]) => [-4,1], ctx.intern_mono([3,2]) => [3,1]}
r = {ctx.intern_mono([2,1,6,1]) => Q_ONE, ctx.intern_mono([3,1,5,1]) => [-4,1], ctx.intern_mono([4,2]) => [3,1]}
s = {ctx.intern_mono([1,1,6,1]) => Q_ONE, ctx.intern_mono([2,1,5,1]) => [-3,1], ctx.intern_mono([3,1,4,1]) => [2,1]}
form = poly_scale(poly_mul(q,r,ctx),[4,1])
poly_add_scaled!(form,poly_mul(s,s,ctx),Q_NEG_ONE)
frame = RepresentationBasis.new(g,form,1,true).discover()
if frame == nil || frame.system.kind != "A1"
  raise "missing quintic frame"

# Both the classical and exceptional embeddings must include the
# lowest-weight seed as well as all subsequent raised vectors.
+ TestLadder
  -> new(@k)

  -> action(i)
    cols = []
    @k.times -> (j) cols.push({j+1 => q_make(j+1,@k)})
    cols.push({})
    cols

-> check_embedding(fit,d,n)
  if fit.rows.size != n || fit.dual.size != d+3
    raise "wrong embedding size"
  fit.dual.each_with_index -> (read,i)
    row = {}
    read.each -> (j,q) poly_add_scaled!(row,fit.rows[j],q)
    if row.size != 1 || row[i] != Q_ONE
      raise "incorrect recovery of coordinate [i]"

check_embedding(NaturalBracket.new(6).build(TensorSquare.new(frame.system,ctx)),6,36)
check_embedding(PrincipalBracket.new(23,"F4",4).build(TestLadder.new(22)),23,52)

[:input,:classified,:bounds].each -> (mode)
  lines = []
  transport = Sl2Transport.new("test",g,TY_RAT_SINGLETON,lines,frame)
  transport.emit(36,mode == :classified,mode == :bounds)
  script = lines.join("\n")
  if !script.include?("+ testGrade.abstractBound ") || !script.include?("+ testGrade.cartanDecomposition ")
    raise "missing baseline argument"
  if script.include?("+ testGrade.diagramBound ") != (mode == :classified)
    raise "wrong classification mode"
  if script.include?("+ testGrade.rootBound ") != (mode != :bounds)
    raise "wrong minimum mode"
  if mode != :bounds
    proof = script.split("+ testGrade.rootBound ")[1]
    if proof.include?("β") || proof.include?("recognition") || !proof.include?(" : 36 ≤ n\n") ||
        !proof.include?("torus.read ") || !proof.include?("torus.lower.rat ")
      raise "unexpected premise or conclusion on the sharp bound"
<< "Quintic minimum, interval and classification checks passed"
