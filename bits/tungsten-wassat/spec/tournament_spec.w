use spec
use ../lib/tournament

-> tournament_sample(extra)
  rows = ["2 -11", "-11 -3", "-12 4", "-5 -12", "7 -13", "-13 -8", "11 12 13 14 15 16 17 18 19 20"]
  rows.push(extra) if extra != ""
  wassat_parse_cnf_native("p cnf 20 [rows.size]\n"+rows.join(" 0\n")+" 0\n")

describe "Completing partially oriented tournaments" ->
  it "counts each transitive set just once and scores arc reversals exactly" ->
    g = i64[8]
    8.times -> (u)
      8.times -> (v)
        g[u] |= 1 << v if v > u
    expect(wassat_tournament_count(g,5,255,0,0)).to eq(56)
    expect(wassat_tournament_count(g,7,255,0,0)).to eq(8)
    expect(wassat_tournament_delta(g,255,7,0,7)).to eq(-6)
    8.times -> (u)
      8.times -> (v)
        if u < v
          before = wassat_tournament_count(g,5,255,0,0)
          change = wassat_tournament_delta(g,255,5,u,v)
          g[u] ^= 1 << v
          g[v] ^= 1 << u
          expect(wassat_tournament_count(g,5,255,0,0)).to eq(before+change)

  it "recovers fixed arcs and replays the triangle implications" ->
    f = tournament_sample("")
    model = wassat_tournament_model(f,10,clock_ms()+10000,i64[2])
    expect(model[0]).to eq(-1)
    expect(wassat_model_satisfies?(f,model)).to eq(true)
    expect(wassat_tournament_model(tournament_sample("1 2 3"),10,clock_ms()+10000,i64[2])).to eq(nil)

  it "declines inconsistent cores, unsupported shapes and expired searches" ->
    f = tournament_sample("")
    expect(wassat_tournament_model(f,11,clock_ms()+10000,i64[2])).to eq(nil)
    expect(wassat_tournament_model(f,10,clock_ms()-1,i64[2])).to eq(nil)
    expect(wassat_tournament_model(tournament_sample("-2 -11"),10,clock_ms()+10000,i64[2])).to eq(nil)

spec_summary
