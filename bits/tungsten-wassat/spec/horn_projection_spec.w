use spec
use ../lib/assumption_regions
use ../benchmarks/horn_prefix
use ../benchmarks/horn_rank_paths

-> horn_fixture(n,rows)
  wassat_region_flat_input({ "nvars": n, "clauses": rows })

describe "Horn projection benchmark" ->
  it "resolves private variables and shared premises without duplicating them" ->
    # 1 & 2 -> 3, 3 & 2 -> 4. There is a cycle through 4.
    f = horn_fixture(4,[[1,2,-4],[-1,-2,3],[4,-3,-2],[-4,3,-1]])
    h = horn_read(f,1)
    val = i8[5]
    keep = i8[5]
    val[1] = 1; val[2] = 1; val[4] = -1
    keep[1] = 1; keep[2] = 1; keep[4] = 1
    expect(horn_project(h,val,keep,true)[0].sort).to eq([-2,-1,4])
    keep[1] = 0
    expect(horn_project(h,val,keep,true)).to eq([])
    expect(horn_project(h,val,keep,false)[0].sort).to eq([-2,-1,4])
    val[1] = -1
    expect(horn_project(h,val,keep,false)).to eq([])
    expect(val[3]).to eq(-1)

  it "agrees with exhaustive extension of the interface on a cyclic Horn block" ->
    clauses = [[-1,4,-2],[-4,5,-1],[-5,-2,3],[-3,-2,4],[-3,-3,5]]
    h = horn_read(horn_fixture(5,[[1,2,3]] + clauses),1)
    (0...8).each -> (mask)
      val = i8[6]
      (1..3).each -> (v)
        val[v] = ((mask >> (v-1)) & 1) == 1 ? 1 : -1
      witnesses = []
      (0...4).each -> (ext)
        model = [val[1],val[2]*2,val[3]*3,(ext & 1) == 0 ? -4 : 4,(ext & 2) == 0 ? -5 : 5]
        if wassat_model_satisfies?({ "nvars": 5, "clauses": clauses },model)
          witnesses.push([model[3],model[4]])
      batch = horn_project(h,val,i8[6],false)
      expect(batch.empty?).to eq(!witnesses.empty?)
      if batch.empty?
        expect(witnesses.include?([val[4]*4,val[5]*5])).to eq(true)
      else
        expect(batch[0].sort).to eq([-2,-1,3])

  it "declines a missing suffix and non-Horn or non-ternary clauses" ->
    [[[1]],[[1],[-1,2,3]],[[1],[-1,-2,-3]],[[1],[-1,2]]].each -> (rows)
      expect(horn_read(horn_fixture(3,rows),1)).to eq(nil)

  it "shares signed pairs only inside complete AND definitions" ->
    rows = []
    (4..9).each -> (y)
      rows.push([-1,y]); rows.push([2,y]); rows.push([3,y])
      rows.push([1,-2,-3,-y])
    f = horn_share(horn_fixture(9,rows))
    expect(f["nvars"]).to eq(10)
    expect(f["flat_ncl"]).to eq(21)
    rows[3] = [1,2,-3,-4]
    expect(horn_share(horn_fixture(9,rows))["nvars"]).to eq(9)

  it "shares disjoint pairs before changing a longer gate" ->
    # The adjacent pairs occur six, seven and eight times. Selecting
    # 3 & 4 rules out the middle pair and frees 1 & 2 in the same pass.
    rows = []
    (6..11).each -> (y)
      rows.push([1,-y]); rows.push([2,-y]); rows.push([3,-y]); rows.push([4,-y])
      rows.push([-1,-2,-3,-4,y])
    rows += [[2,-12],[3,-12],[4,-12],[-2,-3,-4,12]]
    rows += [[3,-13],[4,-13],[5,-13],[-3,-4,-5,13]]
    f = horn_share(horn_fixture(13,rows))
    expect(f["nvars"]).to eq(15)
    expect(f["flat_ncl"]).to eq(30)
    expect(f["flat_lits"][f["flat_offs"][6]]).to eq(14)
    expect(f["flat_lits"][f["flat_offs"][7]]).to eq(15)

  it "counts only surviving occurrences after pairs compete for an input" ->
    rows = []
    (5..11).each -> (y)
      z = y <= 9 ? 3 : 4
      rows.push([1,-y]); rows.push([2,-y]); rows.push([z,-y]); rows.push([-1,-2,0-z,y])
    # 2 & 3 occurs six times, but five overlap the more frequent 1 & 2.
    rows += [[2,-12],[3,-12],[4,-12],[-2,-3,-4,12]]
    f = horn_share(horn_fixture(12,rows))
    expect(f["nvars"]).to eq(13)
    expect(f["flat_ncl"]).to eq(28)

  it "solves the compact formula with every rule and projects away the new inputs" ->
    rows = []
    (4..9).each -> (y)
      rows.push([1,-y]); rows.push([2,-y]); rows.push([-3,-y])
      rows.push([-1,-2,3,y])
    rows.push([9])
    r = horn_whole(horn_fixture(9,rows),100)
    expect(r["status"]).to eq(1)
    expect(r["model"].size).to eq(9)
    expect(wassat_model_satisfies?({ "nvars": 9, "clauses": rows },r["model"])).to eq(true)
    rows.push([-1,-2,3])
    expect(horn_whole(horn_fixture(9,rows),100)["status"]).to eq(-1)
    expect(horn_whole(horn_fixture(9,rows),0)).to eq(nil)

  it "returns only original variables and rejects a contradictory completion" ->
    suffix = [[-1,-2,3],[-3,-2,4]]
    open = [[1,-6],[2,-6],[-1,-2,6],[6]] + suffix
    closed = [[1,-6],[2,-6],[-4,-6],[-1,-2,4,6],[6]] + suffix
    [true,false].each -> (focus)
      result = horn_search(horn_fixture(6,open),focus,100)
      expect(result["status"]).to eq(1)
      expect(result["model"].size).to eq(6)
      expect(wassat_model_satisfies?({ "nvars": 6, "clauses": open },result["model"])).to eq(true)
      expect(horn_search(horn_fixture(6,closed),focus,100)["status"]).to eq(-1)
      expect(horn_search(horn_fixture(6,open),focus,0)).to eq(nil)

  it "keeps only implications with three shared inputs in the initial search" ->
    f = horn_fixture(6,[[1,2,3],[-6],[-1,-2,4],[-1,-2,3],[-2,-4,5]])
    h = horn_read(f,2)
    horn_attach(f,2,h)
    expect(f["flat_ncl"]).to eq(3)
    expect(f["flat_nlits"]).to eq(7)
    expect(f["flat_lits"][6]).to eq(3)
    # Compacting the clauses must leave the separate Horn index intact.
    val = i8[7]
    val[1] = 1; val[2] = 1; val[3] = -1
    expect(horn_project(h,val,i8[7],false)[0].sort).to eq([-2,-1,3])
    expect(val[5]).to eq(1)

  it "retains only root consequences after an activation query" ->
    # 4 would require both polarities of 1. Output 6 is already false.
    f = horn_fixture(6,[[1,-4],[-1,-4],[-1,1,4],[4,-6],[2,-6],[-4,-2,6],[-6],[-1,-2,3]])
    cone = horn_cone(f)
    h = horn_read(f,7)
    expect(horn_candidates(f,cone,h,4)).to eq([4,6])
    info = horn_probe(f,cone,h,4,5,100)
    expect(info["closed"]).to eq(false)
    expect(info["blocked"]).to eq([4,6])
    expect(info["model"]).to eq(nil)

  it "keeps probe evidence when the last conflict exhausts the budget" ->
    f = horn_fixture(6,[[1,-4],[-1,-4],[-1,1,4],[4,-6],[2,-6],[-4,-2,6],[-6],[-1,-2,3]])
    state = horn_prepare(f,1,2)
    expect(state["limit"]).to eq(0)
    expect(state["blocked"]).to eq([4,6])
    expect(horn_finish(f,state,true,false,true)).to eq(nil)

  it "allows a reachable gate when simulation has seen no examples" ->
    rows = [[1,-4],[2,-4],[-1,-2,4],[4,-6],[5,-6],[-4,-5,6],[-6],[-1,-2,3]]
    f = horn_fixture(6,rows)
    info = horn_probe(f,horn_cone(f),horn_read(f,7),0,10,100)
    expect(info["blocked"].include?(4)).to eq(false)
    expect(wassat_model_satisfies?({ "nvars": 6, "clauses": rows },info["model"])).to eq(true)
    expect(horn_search(f,true,100,false,true)["status"]).to eq(1)

  it "shares a failed prefix query across permuted gates with different later inputs" ->
    rows = [[1,-4],[2,-4],[-1,-2,4],
            [4,-6],[-1,-6],[5,-6],[-4,1,-5,6],
            [-1,-7],[-5,-7],[4,-7],[1,5,-4,7],
            [1,-8],[5,-8],[2,-8],[-1,-5,-2,8],
            [-4,9],[-8,9],[4,8,-9],[-9],[-1,-2,3]]
    f = horn_fixture(9,rows)
    cone = horn_cone(f)
    cut = horn_prefix_cut(f,cone)
    expect(cut).to eq(4)
    groups = horn_prefix_groups(f,cone,cut,[6,7,8])
    expect(groups).to eq([[[-1,4],[6,7]],[[1,2],[8]]])
    info = horn_prefix_probes(f,cone,cut,groups,100)
    expect(info["closed"]).to eq(false)
    expect(info["blocked"]).to eq([6,7])
    expect(info["cores"]["-4,1"].sort).to eq([-4,1])
    empty = horn_prefix_probes(f,cone,cut,groups,0)
    expect(empty["blocked"]).to eq([])
    state = horn_prepare_prefix(f,100)
    expect(state["blocked"]).to eq([6,7])
    result = horn_finish(f,state,true,false,true)
    expect(result["status"]).to eq(1)
    expect(wassat_model_satisfies?({ "nvars": 9, "clauses": rows },result["model"])).to eq(true)

  it "skips incomplete gate definitions and requires a full decision after a satisfiable prefix" ->
    rows = [[1,-4],[2,-4],[-1,-2,4],[4,-5],[-1,-5],[-4,2,5],
            [4,-6],[5,-6],[-4,-5,6],[6],[-1,-2,3]]
    f = horn_fixture(6,rows)
    cone = horn_cone(f)
    expect(horn_prefix_groups(f,cone,4,[5])).to eq([])
    state = horn_prepare_prefix(f,100)
    expect(state["blocked"]).to eq([])
    expect(horn_finish(f,state,true,false,true)["status"]).to eq(-1)
    lone = horn_fixture(3,[[1],[-1,-2,3]])
    expect(horn_prefix_cut(lone,horn_cone(lone))).to eq(0)

describe "Instruction count partitions" ->
  it "covers even nonmonotone threshold assignments" ->
    (0...16).each -> (mask)
      matches = 0
      (0..4).each -> (i)
        ok = true
        horn_rank_case([1,2,3,4],i).each -> (x)
          bit = (mask >> (x.abs-1)) & 1
          ok = false if (bit == 1) != (x > 0)
        matches += 1 if ok
      expect(matches > 0).to eq(true)

  it "counts surviving slots and defers a trailing instruction during a stall" ->
    pattern = { "cycles": [[1,2,3,4,9],[5,6,7,8,10]], "redirects": [9,10,11,12,13,14] }
    net = horn_rank_counter(pattern,14)
    # The second cycle's stall exposes the first pair to redirect 13.
    examples = [[[3,7],4],[[3,5,13],1],[[2,5,13],0],[[3,4,7,8],2],
                [[2,7,9],2],[[3,7,12],1],[[3,7,13],3],[[2,6],2]]
    examples.each -> (ex)
      # Use only the reverse clause to evaluate a fresh conjunction.
      truth = ex[0].dup
      net["rows"].each -> (row)
        if row[0] > 0
          ok = true
          row.each -> (x)
            if x != row[0] && truth.include?(x.abs) == (x > 0)
              ok = false
          truth.push(row[0]) if ok
      hits = []
      (0..4).each -> (i)
        ok = true
        horn_rank_case(net["levels"][4],i).each -> (x)
          ok = false if truth.include?(x.abs) != (x > 0)
        hits.push(i) if ok
      expect(hits).to eq([ex[1]])

  it "declines an ordinary circuit without an issue chain" ->
    f = horn_fixture(4,[[1,-4],[2,-4],[-1,-2,4],[-4],[-1,-2,3]])
    expect(horn_rank(f,100)).to eq(nil)

  it "enumerates surviving slot orders without an isolated second slot" ->
    (0..6).each -> (k)
      expected = []
      (0...64).each -> (mask)
        ok = true
        picked = []
        (0...6).each -> (pos)
          if ((mask >> pos) & 1) != 0
            ok = false if (pos & 1) == 1 && !picked.include?(pos-1)
            picked.push(pos)
        expected.push(picked.reverse) if ok && picked.size == k
      expect(horn_rank_positions(6,k)).to eq(expected.reverse)

  it "retains a suffix without leaking the output unit into a local query" ->
    rows = [[1,-4],[2,-4],[-1,-2,4],[1,-5],[-2,-5],[-1,2,5],
            [-4,6],[-5,6],[4,5,-6],[-6],[-1,-2,3]]
    f = horn_fixture(6,rows)
    r = horn_rank_slice(f,2,1)
    expect(r).to eq([3,6])
    expect(horn_rank_checks(f,horn_cone(f),r)).to eq([1,2])
    net = { "n": 6, "rows": [] }
    horn_rank_and(net,[1,-3])
    local = horn_rank_local(f,net,r[0],10)
    expect(local["flat_ncl"]).to eq(7)
    expect(local["flat_nlits"]).to eq(17)
    expect(local["flat_lits"][14]).to eq(-1)
    expect(local["flat_lits"][16]).to eq(3)
    rows[9] = [6]
    positive = horn_fixture(6,rows)
    expect(horn_rank_checks(positive,horn_cone(positive),r)).to eq(nil)

  it "uses the absent slot as the only path assumption for a nearly full count" ->
    net = { "slots": [1,2,3,4] }
    expect(horn_rank_dense(net,nil,[9],3)).to eq([[-2,-9],[-4,-9]])
    expect(horn_rank_dense(net,nil,[9],4)).to eq([])

  it "probes missing hits and both polarities of the selected data bit" ->
    field = { "raw": [1,2,3], "inputs": [1,2,7], "field": [8],
              "chains": { 3: [7,{ 1: 4 }], 8: [12,{ 1: 5, 2: 6, 3: 9 }] } }
    probes = []
    horn_rank_path(probes,[-13],field,0,2)
    expect(probes).to eq([[-13,-9],[-13,5,-4],[-13,-5,4],[-13,6],[-13,7,-12],[-13,-7,12]])

  it "conditions operand comparisons on the matching branch opcode" ->
    rows = [[1,-3],[2,-3],[-1,-2,3],
            [5,-8],[-7,-8],[-5,7,8],
            [7,-11],[-5,-11],[10,-11],[-7,5,-10,11],
            [-8,12],[-11,12],[8,11,-12],[-12]]
    field = { "field": [4], "chains": { 4: [5,{}], 6: [7,{}], 9: [10,{ 2: 3 }] } }
    f = horn_fixture(12,rows)
    cone = horn_cone(f)
    branches = horn_rank_branches(f,cone,field)
    probes = []
    horn_rank_operands(probes,f,cone,branches[0],[2],[[0,[-8]]])
    expect(probes).to eq([[-1,7,-5,-8],[-2,7,-5,-8],[-3,7,-5,-8]])
    horn_rank_operands(probes,f,cone,branches[0],[2],[[1,[]]])
    expect(probes.size).to eq(3)
    rows[11] = [-10,12]
    broken = horn_fixture(12,rows)
    expect(horn_rank_branches(broken,horn_cone(broken),field)).to eq([nil])

  it "checks all four assignments to the last pair exactly once" ->
    endings = horn_slot_endings([1,2,3,4])
    expect(endings).to eq([[-3],[3,-4],[3,4]])
    [[-3,-4],[-3,4],[3,-4],[3,4]].each -> (bits)
      hits = 0
      endings.each -> (condition)
        ok = true
        condition.each -> (x) ok = false unless bits.include?(x)
        hits += 1 if ok
      expect(hits).to eq(1)

  it "only shares the common initial sequence of operand probes" ->
    p = [[1,-2],[3],[4]]
    expect(horn_rank_common([p,p,p])).to eq(3)
    expect(horn_rank_common([p,[[1,-2],[5],[4]],p])).to eq(1)
    expect(horn_rank_common([p,p,[[1,-2]]])).to eq(1)
    expect(horn_rank_common([p,[],p])).to eq(0)

  it "requires the excluded slot patterns to cover the whole count" ->
    net = { "n": 2, "rows": [], "slots": [1,2] }
    one = 0-horn_rank_and(net,[-1,-2])
    two = horn_rank_and(net,[1,2])
    net["levels"] = [[],[1],[one,two]]
    partial = Wassat.new(net["n"],[],WASSAT_PROOF_DRAT)
    expect(horn_rank_cover(partial,net,1,[[1,-2]],100)).to eq(false)
    all = Wassat.new(net["n"],[],WASSAT_PROOF_DRAT)
    expect(horn_rank_cover(all,net,1,[[1,-2],[-1,2]],100)).to eq(true)

  it "requires the empty pattern as well when there is no count premise" ->
    net = { "n": 2, "rows": [[-2,1]], "slots": [1,2] }
    cubes = [[1,-2],[1,2]]
    partial = Wassat.new(2,[],WASSAT_PROOF_DRAT)
    expect(horn_rank_cover(partial,net,nil,cubes,100)).to eq(false)
    expect(horn_slot_cover(partial,{ "slots": [] },[[]])).to eq(false)
    all = Wassat.new(2,[],WASSAT_PROOF_DRAT)
    expect(horn_rank_cover(all,net,nil,cubes+[[-1,-2]],100)).to eq(true)

  it "keeps transitive shared gates, slot definitions and the implication suffix" ->
    pairs = [[1,-8],[2,-8],[-1,-2,8],[8,-9],[3,-9],[-8,-3,9]]
    unused = [[1,-10],[4,-10],[-1,-4,10]]
    needed = [[9,-5],[4,-5],[-9,-4,5]]
    later = [[10,-6],[2,-6],[-10,-2,6]]
    tail = [[3,-7],[4,-7],[-3,-4,7],[-2,-4,6]]
    f = horn_fixture(10,pairs+unused+needed+later+tail)
    before = horn_rank_prefix(f,6,7,5,1)
    expect(before["nvars"]).to eq(10)
    expected = pairs+needed+tail
    expect(before["flat_ncl"]).to eq(expected.size)
    expected.each_with_index -> (row,i)
      expect(before["flat_lens"][i]).to eq(row.size)
      row.each_with_index -> (x,j)
        expect(before["flat_lits"][before["flat_offs"][i]+j]).to eq(x)

  it "follows single and double issue across stalls and drain" ->
    cycles = [[1,2,3],[4,5,6],[7,8,9]]
    expect(horn_rank_turns(cycles,[1,0],0)).to eq([[0,[-4]],[1,[4]]])
    expect(horn_rank_turns(cycles,[2,1,0],1)).to eq([[1,[-4,-7]],[2,[-4,7]]])
    expect(horn_rank_turns(cycles,[0],0)).to eq([[0,[3,-4]],[1,[3,4]],
      [1,[-3,-4,-7]],[2,[-3,-4,7]],[2,[-3,4]]])
    expect(horn_rank_turns(cycles,[4],4)).to eq([[2,[9]],[3,[-9]]])

  it "retains the operand conditions when probing individual register matches" ->
    rows = [[1,-6],[2,-6],[-1,-2,6],[3,-7],[-4,-7],[-3,4,7],
            [-6,8],[-7,8],[-1,8],[-2,8],[-5,8],[6,7,1,2,5,-8],[-8]]
    f = horn_fixture(8,rows)
    probes = []
    horn_rank_terms(probes,f,horn_cone(f),8,[4,-5],true)
    expect(probes).to eq([[-8,3,4,-5],[-8,1,4,-5]])
    forward = []
    horn_rank_terms(forward,f,horn_cone(f),8,[],false)
    expect(forward).to eq([[-8,1],[-8,3]])
    rows[5] = [-3,-4,7]
    broken = horn_fixture(8,rows)
    partial = []
    horn_rank_terms(partial,broken,horn_cone(broken),8,[],false)
    expect(partial).to eq([[-8,1]])

  it "probes shared write controls once per comparison and keeps the timing conditions" ->
    # Two selectors feed the first product. The older one also feeds the second.
    rows = [[-1,-3,5],[1,-3,-5],[-2,3,5],[2,3,-5],
            [-2,-4,6],[2,-4,-6],[-5,4,6],[5,4,-6],
            [6,-7],[1,-7],[-6,-1,7],[5,-8],[2,-8],[-5,-2,8],
            [-7,9],[-8,9],[-1,9],[-2,9],[-3,9],[7,8,1,2,3,-9],[-9]]
    f = horn_fixture(9,rows)
    cone = horn_cone(f)
    probes = []
    horn_rank_terms(probes,f,cone,9,[-1],false,horn_rank_muxes(f,cone))
    expect(probes).to eq([[-9,6,-1],[-9,5,-1],[-9,4,-1],[-9,3,-1]])
    # A broken selector must not contribute a control or hide the other one.
    rows[7] = [5,-4,-6]
    f = horn_fixture(9,rows)
    cone = horn_cone(f)
    probes = []
    horn_rank_terms(probes,f,cone,9,[2],true,horn_rank_muxes(f,cone))
    expect(probes).to eq([[-9,5,2],[-9,6,2],[-9,3,2]])

  it "matches earlier write choices through shared triples in the same data term" ->
    rows = []
    # Branch hit, earlier choices, two data terms, selector and write.
    [[12,1,2,3],[13,4,5,6],[14,7,8,9],[15,4,5,6,7,8,9],
     [16,-13,1,3,10,-14],[-17,-15,-16],[18,1,2,11,17]].each -> (gate)
      out = gate[0]
      back = []
      gate[1...gate.size].each -> (x)
        rows.push([x,0-out])
        back.push(0-x)
      rows.push(back+[out])
    rows += [[-18,-5,19],[18,-5,-19],[-10,5,19],[10,5,-19],
             [1,-20],[19,-20],[-1,-19,20],[-20,21],[-4,21],[20,4,-21],
             [1,-22],[2,-22],[21,-22],[-1,-2,-21,22],
             [-11,23],[-12,23],[-22,23],[11,12,22,-23],[-23]]
    f = horn_fixture(23,rows)
    cone = horn_cone(f)
    mux = horn_rank_muxes(f,cone)
    branch = [{ 1: 12 }]
    writes = horn_rank_writes(f,cone,[nil,nil,branch],mux)
    expect(writes[12]).to eq([11,3,10,17,[[13,14]]])
    cycles = [[4,5,6],[7,8,9],[10,11,12]]
    probes = []
    horn_rank_write_probes(probes,f,cone,branch,[1],[[0,[7]]],mux,writes,cycles,1)
    expect(probes).to eq([[-11,7,-12],[-3,7,-12],[-10,7,-12],
                          [13,-14,7,-12],[-13,14,7,-12],[-17,7,-12]])
    parts = []
    horn_rank_write_probes(parts,f,cone,branch,[1],[[0,[7]]],mux,writes,cycles,1,true)
    expect(parts).to eq(probes[0...3]+[[4,-7,7,-12],[-4,7,7,-12],[5,-8,7,-12],
                        [-5,8,7,-12],[6,-9,7,-12],[-6,9,7,-12]]+probes[3...6])
    expect(horn_rank_write(f,cone,12,[1,3,11,17])).to eq(nil)
    expect(horn_rank_write(f,cone,12,[1,2,11,15])).to eq(nil)
    # A common triple alone does not pair choices from different terms.
    expect(horn_rank_write_pairs(f,cone,[-13,-14],[-13,1,3,10,-14],1)).to eq([])

  it "detects consecutive single survivors at the end of the issued instructions" ->
    expect(horn_rank_single_tail([])).to eq(false)
    expect(horn_rank_single_tail([2,0])).to eq(false)
    expect(horn_rank_single_tail([4,2,0])).to eq(true)
    expect(horn_rank_single_tail([10,8,6,5,4])).to eq(true)
    expect(horn_rank_single_tail([10,8,4])).to eq(false)
    expect(horn_rank_single_tail([11,10,8,6])).to eq(false)
    expect(horn_rank_single_tail([10,8,7,6])).to eq(false)

  it "selects component probes once when the last cycle completes or interrupts a run" ->
    completes = [[6,4],[8,6,4],[9,8,6,4]]
    interrupts = [[4,2,0],[8,4,2,0],[9,8,4,2,0]]
    expect(horn_rank_components("grouped",completes)).to eq(true)
    expect(horn_rank_components("grouped",interrupts)).to eq(true)
    expect(horn_rank_components("grouped",[[6,2],[8,6,2],[9,8,6,2]])).to eq(false)
    expect(horn_rank_components("components",[[6,4]])).to eq(false)
    expect(horn_rank_components("components",[[6,4,2]])).to eq(true)
    expect(horn_rank_components("writes",[[6,4,2]])).to eq(false)

  it "counts both input signs and records a failed trial of either polarity" ->
    rows = [[-1,3],[-1,-3],[2,4],[2,-4]]
    (5..12).each -> (v)
      rows.push([1,-v])
      rows.push([-2,-v])
    rows.push([3,4,12])
    signals = horn_rank_fanout(horn_fixture(12,rows))
    expect(signals).to eq([1,2])
    s = Wassat.new(12,rows,WASSAT_PROOF_DRAT)
    expect(horn_rank_sweep(s,s,signals)).to eq(true)
    expect(s.value(-1)).to eq(1)
    expect(s.value(2)).to eq(1)
    expect(s.value(3)).to eq(0)
    r = s.solve_assuming_budget([1],100)
    expect(r["status"]).to eq(-1)
    expect(r["drat"][0]).to eq("-1 0")
    expect(r["drat"][1]).to eq("2 0")
    s.release_arenas

  it "keeps the needed gate direction and the shortened rules on each reuse" ->
    rows = [[1,-3],[2,-3],[-1,-2,3],[3,-4],[2,-4],[-3,-2,4],
            [1,-5],[2,-5],[-1,-2,5],[-1,-2,6]]
    f = horn_fixture(6,rows)
    work = horn_rank_workspace(f,1)
    s = Wassat.new(6,rows,WASSAT_PROOF_NONE)
    s.add_input_clause([1])
    expect(s.propagate < 0).to eq(true)
    horn_rank_restrict(f,work,s,[[-4]])
    expect(work["flat_ncl"]).to eq(4)
    expect(work["flat_nlits"]).to eq(8)
    expect((0...8).map -> (i) work["flat_lits"][i]).to eq([-2,3,-3,-2,4,-2,6,1])
    horn_rank_restrict(f,work,s,[[4]])
    expect(work["flat_ncl"]).to eq(5)
    expect(work["flat_nlits"]).to eq(9)
    expect((0...9).map -> (i) work["flat_lits"][i]).to eq([2,-3,3,-4,2,-4,-2,6,1])
    s.release_arenas

  it "retains fixed variables of either sign only when the current group queries them" ->
    rows = [[1],[-2],[3],[-4],[-1,2,-3,5]]
    f = horn_fixture(5,rows)
    work = horn_rank_workspace(f,1,true)
    s = Wassat.new(5,rows,WASSAT_PROOF_NONE)
    expect(s.propagate < 0).to eq(true)
    horn_rank_restrict(f,work,s,[[1,2],[-3,-5]])
    expect(work["flat_ncl"]).to eq(4)
    expect(work["flat_nlits"]).to eq(4)
    expect((0...4).map -> (i) work["flat_lits"][i]).to eq([1,-2,3,5])
    horn_rank_restrict(f,work,s,[[4]])
    expect(work["flat_ncl"]).to eq(1)
    expect(work["flat_lits"][0]).to eq(-4)
    s.release_arenas

  it "detects a conflicting root after a failed trial" ->
    s = Wassat.new(2,[[-1,2],[-1,-2],[1,2],[1,-2]],WASSAT_PROOF_DRAT)
    expect(horn_rank_sweep(s,s,[1])).to eq(false)
    s.release_arenas

spec_summary
