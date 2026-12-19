# Refute a unit assertion on a circuit of ordered conjunctions and
# multiplexers. Variable 1 is the true constant. Each subsequent variable
# is either a new primary input or the output of one complete definition.
use relation_bdd
use ordered_gates

+ WassatOrderedBDD
  -> new(@nv, @work, capacity)
    table = 16
    while table < capacity+capacity/2
      table *= 2
    @nodes = i32[3*capacity]
    @unique = i32[table]
    @cache = i32[table]
    @value = i32[@nv+1]
    @value[1] = 1
    @next = 2

  # The initial bank often contains two equal-width operands. Pair
  # corresponding bits, keeping any later control pins above them.
  # This only chooses the BDD order. Every pin has a distinct level.
  -> inputs(v) (i64) bool
    return false if v < @next || v > @nv || @work[4]+v-@next > 512
    width = (v-2)/2
    while @next < v
      level = @next
      if @work[5] == 0 && (v & 1) == 0
        offset = @next-2
        level = @nv+2*(offset % width)+offset / width
      @value[@next] = wassat_rel_mk(level,0,1,@nodes,@unique,@work)
      @next += 1
      @work[4] += 1
    @work[2] == 0

  -> edge(x) (i64) i64
    x > 0 ? @value[x] : (@value[-x]^1)

  -> both(x, y) (i64 i64) i64
    wassat_rel_apply(0,x,y,@nodes,@unique,@cache,@work)

  -> solve(gate, assertion) (i32[] i64) bool
    v = 2
    while v <= @nv
      return false if (v & 4095) == 0 && clock_ms() >= @work[3]
      a = gate[3*v]; b = gate[3*v+1]; c = gate[3*v+2]
      if a != 0
        return false unless inputs(v)
        if c == 0
          @value[v] = both(edge(a),edge(b))
        else
          sel = edge(a); hi = edge(b); lo = edge(c)
          @value[v] = lo == hi ? lo : (both(both(sel^1,lo)^1,both(sel,hi)^1)^1)
        return false if @work[2] != 0
        @next += 1
        @work[5] += 1
      v += 1
    @next == @nv+1 && edge(assertion) == 0 && clock_ms() < @work[3]

-> wassat_ordered_bdd(f, deadline, work, capacity = 4000000, proof = nil)
  return false if work.size < 6 || capacity < 2 || capacity > 10000000 || clock_ms() >= deadline
  return false unless f.has_key?("flat_ncl") && f["flat_lits_bits"] != 32
  nv = f["nvars"]; nc = f["flat_ncl"]; nl = f["flat_nlits"]
  return false if nv < 3 || nv > 16000000 || nc < 5 || nc > 4*nv || nc < 3*(nv-513)
  return false if nl < nc || nl > 3*nc
  work[0] = 1; work[1] = 0; work[2] = 0; work[3] = deadline; work[4] = 0; work[5] = 0
  gate = i32[3*(nv+1)]
  units = i32[2]
  return false unless wassat_ordered_gates(f,gate,units,deadline)
  worker = WassatOrderedBDD.new(nv,work,capacity)
  return false unless worker.solve(gate,units[1])
  proof == nil || worker.derive(gate,proof)
