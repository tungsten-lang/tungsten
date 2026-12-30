# A certificate uses just simple reflections of the spectrum. Every
# row, including every copy of a repeated weight, gets its own index.
+ WeylCharacter < HighestNotation
  -> new(@cartan,@weights)
    @l = @cartan.size
    @d = @weights.size
    @shifted = @weights.map(-> (v) v.map(-> (x) x+1))

  -> reflect(v,i)
    u = []
    @l.times -> (j) u.push(v[j]-v[i]*@cartan[j][i])
    u

  -> permutations()
    indices = {}
    copies = []
    @weights.each_with_index -> (v,b)
      key = v.join(",")
      if indices[key] == nil
        indices[key] = []
      copies.push(indices[key].size)
      indices[key].push(b)
    result = []
    @l.times -> (i)
      perm = []
      @weights.each_with_index -> (v,b)
        target = indices[reflect(v,i).join(",")]
        if target == nil || target.size != indices[v.join(",")].size
          raise "roots: unequal multiplicities across a simple reflection"
        perm.push(target[copies[b]])
      result.push(perm)
    result

  # Move each shifted row to the closed dominant chamber. A wall
  # supplies a conjugate reflection fixing a singular row. Pair regular
  # rows at the same endpoint with opposite signs.
  -> cancel()
    @partner = Array.new(@d,0)
    @words = Array.new(@d,nil)
    pending = {}
    @width = 1
    @shifted.each_with_index -> (start,b)
      if b == 0
        next
      v = start
      word = []
      while true
        wall = nil
        step = nil
        v.each_with_index -> (x,i)
          if x == 0
            wall = i
          if x < 0
            step = i
        if wall != nil
          @partner[b] = b
          @words[b] = word+[wall]+word.reverse
          break
        if step == nil
          key = v.join(",")
          if pending[key] == nil
            pending[key] = [[],[]]
          sign = word.size%2
          other = pending[key][1-sign]
          if other.empty?()
            pending[key][sign].push([b,word])
          else
            k,path = other.pop()
            @words[b] = word+path.reverse
            @words[k] = @words[b].reverse
            @partner[b] = k
            @partner[k] = b
          break
        word.push(step)
        v = reflect(v,step)
      if @words[b] != nil && @words[b].size > @width
        @width = @words[b].size
    # Pad with pairs of identical reflections to use one odd length.
    @words[0] = []
    @words.each -> (word)
      if word == nil
        raise "roots: unmatched regular alternant"
      while word.size < @width
        word.push(0)
    true

  -> naturals(lines,h,table)
    entries = table.map(-> (row) select("k",row.map(-> (j) j.to_s)))
    lines.push("-> [h] (b k : ℕ) : ℕ := "+select("b",entries))

  # In a minuscule orbit the shifted non-leading rows already lie
  # on walls. For the tensor square keep exactly the dominant sums.
  -> pieri(lines,h)
    args = "[@l] [@d] [h]a [h]v"
    lines.push("+ [h]short : wc.short [@l] [@d] [h]v")
    lines.push("  unfold wc.short")
    lines.push("  decide")
    lines.push("+ [h]leading : wc.leading [@l] [@d] [h]v")
    lines.push("  unfold wc.leading")
    lines.push("  decide")
    lines.push("+ [h]formula : wc.Formula [args]")
    lines.push("  exact wc.single [args] [h]reflect [h]stable [h]leading")
    lines.push("+ [h]pieri : wc.Pieri [args]")
    lines.push("  exact wc.pieri [args] [h]reflect [h]stable [h]short")
    @components = {}
    keep = Array.new(@d,"0")
    @weights.each_with_index -> (v,b)
      sum = []
      @l.times -> (j) sum.push(@weights[0][j]+v[j])
      if sum.all?(-> (x) x >= 0)
        keep[b] = "1"
        @components[b] = sum
        lines.push("-- square row [b] labels "+sum.join(","))
    lines.push("-> [h]squareHead (j : ℕ) : ℕ := "+select("j",@weights[0].map(-> (x) x.to_s)))
    lines.push("-> [h]keep (b : ℕ) : ℕ := "+select("b",keep))
    lines.push("+ [h]parts : wc.parts [@l] [@d] [h]v [h]squareHead [h]keep")
    lines.push("  unfold wc.parts")
    lines.push("  decide")
    lines.push("+ [h]square : wc.Square [args] [h]keep")
    lines.push("  exact wc.square [args] [h]squareHead [h]keep [h]formula [h]pieri [h]parts")

  -> dimensions(lines,search,args)
    rows = Array.new(@d,Array.new(@l,0))
    sizes = Array.new(@d,"0")
    @components.each -> (b,w)
      size = search.dimension(w,@d*@d)
      if size == nil
        raise "roots: square constituent exceeds tensor dimension"
      rows[b] = w
      sizes[b] = size.to_s
      lines.push("-- square dimension [b] [size]")
    naturals(lines,"highest.squareLabels",rows)
    lines.push("-> highest.squareSizes (b : ℕ) : ℕ := "+select("b",sizes))
    lines.push("+ highest.squareDimensions : weyl.squareDimensions [args] [@d] highest.v highest.keep highest.squareLabels highest.squareSizes")
    lines.push("  unfold weyl.squareDimensions")
    lines.push("  decide")

  -> emit(lines,name,minuscule = false)
    h = name+"."
    naturals(lines,h+"reflect",permutations())
    lines.push("+ [h]stable : wc.stable [@l] [@d] [h]a [h]v [h]reflect")
    lines.push("  unfold wc.stable")
    lines.push("  decide")
    lines.push("+ [h]tensor : wc.Tensor [@l] [@d] [h]a [h]v")
    lines.push("  exact wc.tensor [@l] [@d] [h]a [h]v [h]reflect [h]stable")
    if minuscule
      return pieri(lines,h)
    cancel()
    lines.push("-> [h]partner (b : ℕ) : ℕ := "+select("b",@partner.map(-> (k) k.to_s)))
    naturals(lines,h+"edge",@words)
    paths = []
    @shifted.each_with_index -> (v,b)
      path = [v]
      @words[b].each -> (i) path.push(reflect(path.last,i))
      paths.push(select("k",path.map(-> (row) select("j",row.map(-> (x) x.to_s)))))
    lines.push("-> [h]path (b k j : ℕ) : ℝ := "+select("b",paths))
    n = @width/2
    lines.push("+ [h]cancel : wc.paths [@l] [@d] [n] [h]a [h]v [h]partner [h]edge [h]path")
    lines.push("  unfold wc.paths")
    lines.push("  decide")
    lines.push("+ [h]formula : wc.Formula [@l] [@d] [h]a [h]v")
    lines.push("  exact wc.character [@l] [@d] [h]a [h]v [h]reflect [h]stable [n] [h]partner [h]edge [h]path [h]cancel")
