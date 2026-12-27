# A copy of the adjoint can live next to H in H tensor F[i]. This is
# a candidate over the input field, even when it is not split simple.
# Transport of the input action and simplicity are checked separately.
+ PlaneOrbit < SimpleOrbit
  ro :table, :partner, :rotation, :rate, :second

  -> new(adjoint)
    @m = adjoint.size
    @n = 2*@m
    @table = []
    @n.times -> (i)
      row = []
      @n.times -> (j)
        col = {}
        adjoint[i%@m][j%@m].each -> (k,q)
          if i >= @m && j >= @m
            col[k] = q_neg(q)
          elsif i >= @m || j >= @m
            col[@m+k] = q
          else
            col[k] = q
        row.push(col.empty?() ? nil : col)
      @table.push(row)

  -> discover()
    head = []
    @m.times -> (i) head.push(@table[i][0...@m])
    first = SimpleOrbit.new(head).discover()
    if first == nil
      return nil
    @seed = first.seed
    @partner = @m+@seed
    @image = first.image
    @second = {}
    @image.each -> (i,q) @second[@m+i] = q
    @m.times -> (i)
      col = head[i][@seed]
      if col != nil && col.size == 1 && col[@seed] != nil
        @rotation = @m+i
        @rate = col[@seed]
        @span = orbit({@seed => Q_ONE},false)
        @dual = orbit(@image,true)
        if @span.samples.size == @n && @dual.samples.size == @n
          return self
    nil

# ad(e)^2 now isolates a plane. A second adjoint rotates that plane,
# so an ideal with a nonzero first coordinate still contains e.
+ PlaneCertificate < SimpleCertificate
  -> seed_rank()
    "rank-two"

  -> seed()
    h = @name
    e = @points[@proof.seed]
    p = @points[@proof.partner]
    a = linear(@proof.image,axes("w",@n))
    b = linear(@proof.second,axes("w",@n))
    u = bracket(@proof.seed,bracket(@proof.seed,"w"))
    v = bracket(@proof.rotation,u)
    rate = lit(@proof.rate)
    simp = "  simp only \[[h].pairing, [h].bracket, [h].basis, "+@defs.join(", ")+"] <;> ring"
    @lines.push("+ [h].isolate (w z : [@vec]) : [h].pairing z [u] = [a]*[h].pairing z [e]+[b]*[h].pairing z [p]")
    @lines.push(simp)
    @lines.push("+ [h].rotate (w z : [@vec]) : [h].pairing z [v] = [rate]*([a]*[h].pairing z [p]-[b]*[h].pairing z [e])")
    @lines.push(simp)
    @lines.push("+ [h].norm (a b : [@field]) (nz : a ≠ 0) : a*a+b*b ≠ 0")
    @lines.push("  intro eq")
    @lines.push("  have ha : a*a = 0 := by nlinarith")
    @lines.push("  have inv := mul_inv_cancel."+@ty.name+" a nz")
    @lines.push("  have z : a = 0 := by linear_combination (1/a)*ha - a*inv")
    @lines.push("  exact nz z")

  -> isolate_seed()
    h = @name
    e = @points[@proof.seed]
    a = linear(@proof.image,axes("w",@n))
    b = linear(@proof.second,axes("w",@n))
    inner = bracket(@proof.seed,"w")
    u = bracket(@proof.seed,inner)
    v = bracket(@proof.rotation,u)
    d = "([a]*[a]+[b]*[b])"
    coeff = "([a]*(1/[d])) ("+lit(q_div(Q_NEG_ONE,@proof.rate))+"*[b]*(1/[d]))"
    @lines.push("  have v0 : I [e] := by")
    @lines.push("    by_contra miss")
    @lines.push("    have d0 : ∀ w, I w → [a] = 0 := by")
    @lines.push("      intro w hw")
    @lines.push("      by_contra nz")
    @lines.push("      apply miss")
    @lines.push("      have hit := stable [e] [inner] (stable [e] w hw)")
    @lines.push("      have turn := stable "+@points[@proof.rotation]+" [u] hit")
    @lines.push("      apply coord ([h].mix [coeff] [u] [v]) [e] (span [coeff] [u] [v] hit turn)")
    @lines.push("      intro z")
    @lines.push("      rw \[[h].mixPair, [h].rotate, [h].isolate]")
    @lines.push("      linear_combination ([h].pairing z [e])*(mul_inv_cancel."+@ty.name+" [d] ([h].norm [a] [b] nz))")
