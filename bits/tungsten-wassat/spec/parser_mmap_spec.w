# spec: compiled -- native DIMACS scanner and mapped file lifetime
use spec
use ../lib/cnf

-> mmap_raw_scan(source, count_only)
  lits = i64[32]
  offs = i64[16]
  lens = i64[16]
  hdr = i64[16]
  if count_only
    z = ccall("__w_parse_dimacs", source, nil, nil, nil, hdr)
  else
    z = ccall("__w_parse_dimacs", source, lits, offs, lens, hdr)
  [hdr, lits, offs, lens]

-> mmap_check_modes(text)
  path = "/tmp/wassat-case328-mmap-fixture.cnf"
  raise "write failed" unless write_file(path, text)
  mapping = File.mmap(path)
  begin
    a = mmap_raw_scan(text, false)
    b = mmap_raw_scan(mapping, false)
    ca = mmap_raw_scan(text, true)
    cb = mmap_raw_scan(mapping, true)
    raise "fill header differs" unless a[0].to_s == b[0].to_s
    raise "count header differs" unless ca[0].to_s == cb[0].to_s
    raise "count/fill validation differs" unless a[0].to_s == ca[0].to_s
    if a[0][4] == 0
      raise "literal data differs" unless a[1].to_s == b[1].to_s
      raise "clause offsets differ" unless a[2].to_s == b[2].to_s
      raise "clause lengths differ" unless a[3].to_s == b[3].to_s
    a[0][4]
  ensure
    mapping.close
    File.unlink(path)

-> mmap_check_chunks(text, workers)
  path = "/tmp/wassat-mmap-chunks.cnf"
  raise "write failed" unless write_file(path, text)
  mapping = File.mmap(path)
  begin
    data = mapping.as_u8
    hdr = i64[16]
    plan = wassat_plain_plan(data, workers, hdr)
    return false if plan == nil
    ref = mmap_raw_scan(mapping, false)
    raise "shape differs" unless ref[0].to_s == hdr.to_s
    lits = i64[hdr[3]+1]
    offs = i64[hdr[2]+2]
    lens = i64[hdr[2]+2]
    small = i32[hdr[3]+1]
    starts = i32[hdr[2]+2]
    raise "full fill failed" unless wassat_plain_pass(data, hdr[0], plan, 64, lits, offs, lens, i32[0], i32[0])
    raise "compact fill failed" unless wassat_plain_pass(data, hdr[0], plan, 32, i64[0], i64[0], i64[0], small, starts)
    i = 0
    while i < hdr[3]
      raise "literal differs" unless ref[1][i] == lits[i] && lits[i] == small[i]
      i += 1
    i = 0
    while i < hdr[2]
      raise "offset differs" unless ref[2][i] == offs[i] && offs[i] == starts[i]
      raise "length differs" unless ref[3][i] == lens[i]
      i += 1
    # Simulate one fewer literal counted in the first worker. That worker
    # must fail before touching its neighbor's output slice.
    plan[5] -= 1
    !wassat_plain_pass(data, hdr[0], plan, 64, lits, offs, lens, i32[0], i32[0])
  ensure
    mapping.close
    File.unlink(path)

describe "Parallel plain DIMACS input" ->
  it "keeps explicit clause lengths for certificate readers on large mappings" ->
    # Cross both thresholds for compact search storage with empty clauses.
    path = "/tmp/wassat-mmap-certificate.cnf"
    text = "p cnf 200001 8400000\n200001 0\n" + "0\n" * 8399998 + "-1 2 0\n"
    raise "write failed" unless write_file(path, text)
    mapping = File.mmap(path)
    begin
      f = wassat_parse_cnf_mapped(mapping, false)
      lengths = f["flat_lens"]
      expect(lengths.size >= 8400000).to eq(true)
      expect([lengths[0], lengths[1], lengths[8399999]]).to eq([1, 0, 2])
      expect(f["flat_offs"][8399999]).to eq(1)
      expect(f["flat_lits"][1]).to eq(-1)
    ensure
      mapping.close
      File.unlink(path)

  it "matches the scanner's shape, signed literals and offsets for both layouts" ->
    text = "p cnf 123456 9\n1 -2 0\n-123456 0\n1 -2 3 0\n1 2 3 4 0\n1 2 3 4 5 0\n0\n0\n1 2 3 4 5 -6 0\n7 0\n"
    expect(mmap_check_chunks(text, 2)).to eq(true)
    expect(mmap_check_chunks(text, 3)).to eq(true)

  it "defers irregular syntax and malformed or truncated rows to the strict scanner" ->
    prefix = "p cnf 2 4\n1 2 0\n-1 -2 0\n1 0\n"
    ["0", "1", "00\n", "-0\n", "3 0\n", "1 0\n0\n", "1x 0\n", "999999999999999999 0\n",
     "c comment\n0\n", "+2 0\n", "1\n0\n", "2  0\n", "2 0\r\n"].each -> (suffix)
      expect(mmap_check_chunks(prefix + suffix, 2)).to eq(false)
    expect(mmap_check_chunks(prefix, 2)).to eq(false)
    expect(mmap_check_chunks(prefix + "0\n", 100)).to eq(false)

describe "Mapped native DIMACS input" ->
  it "keeps exact counts and contents for comments, empty clauses and a trailer" ->
    expect(mmap_check_modes("c hi\np cnf 3 4\n1 -2 0 0\n+3 0\n-1 2 3 0\n%\n0\n")).to eq(0)
    expect(mmap_check_modes("p cnf 0 0")).to eq(0)
    expect(mmap_check_modes("p cnf 1 2\n0\n0")).to eq(0)
  it "rejects malformed input identically in all four scanner modes" ->
    cases = [["", 1], ["1 0", 1], ["p cnf 1 1\np cnf 1 1\n1 0", 1],
             ["p cnf 1x 1\n1 0", 2], ["p xnf 1 1\n1 0", 2],
             ["p cnf 1 1\n00", 3], ["p cnf 1 1\n-0", 3],
             ["p cnf 1 1\n+0", 3], ["p cnf 1 1\n1x 0", 3],
             ["p cnf 1 1\n2 0", 4], ["p cnf 1 1\n1", 5],
             ["p cnf 1 2\n1 0", 6], ["p cnf 1 0\n0", 6],
             ["p cnf 1 1\nx 1 0", 8]]
    cases.each ->(item)
      expect(mmap_check_modes(item[0])).to eq(item[1])
  it "keeps digit-run boundaries and line numbers in both scan modes" ->
    text = "p cnf 2000000000 3\r\n\t-00000000000012345 +12345678 0 0\r\n+2000000000 0"
    expect(mmap_check_modes(text)).to eq(0)
    row = mmap_raw_scan(text, false)
    expect([row[1][0], row[1][1], row[1][2]]).to eq([-12345, 12345678, 2000000000])
    expect([row[2][0], row[2][1], row[2][2], row[3][0], row[3][1], row[3][2]]).to eq([0, 2, 2, 2, 0, 1])
    cases = [["2000000001x", 4], ["12345678x", 3], ["000000000", 3], ["+", 3]]
    cases.each -> (item)
      bad = "p cnf 2000000000 1\n1\n\n" + item[0]
      expect(mmap_check_modes(bad)).to eq(item[1])
      hdr = mmap_raw_scan(bad, true)[0]
      expect(hdr[5]).to eq(4)

  it "sizes mapped buffers from the validated syntax" ->
    path = "/tmp/wassat-case328-mmap-size.cnf"
    text = "c " + "x" * 70000 + "\np cnf 3 2\n1 -2 0\n3 0\n"
    write_file(path, text)
    f = wassat_parse_cnf_file_native(path)
    expect([f["nvars"], f["flat_ncl"], f["flat_nlits"]]).to eq([3, 2, 3])
    expect([f["flat_lits"].size, f["flat_offs"].size, f["flat_lens"].size]).to eq([4, 4, 4])
    expect(f["flat_lits"][1]).to eq(-2)
    File.unlink(path)
  it "rejects closed mappings, short headers and mismatched output buffers" ->
    path = "/tmp/wassat-case328-mmap-closed.cnf"
    write_file(path, "p cnf 1 1\n1 0\n")
    mapping = File.mmap(path)
    mapping.close
    hdr = i64[8]
    expect(-> () ccall("__w_parse_dimacs", mapping, nil, nil, nil, hdr)).to raise_error
    expect(-> () ccall("__w_parse_dimacs", "p cnf 0 0", nil, nil, nil, nil)).to raise_error
    boxed = [0, 0, 0, 0, 0, 0, 0, 0]
    expect(-> () ccall("__w_parse_dimacs", "p cnf 0 0", nil, nil, nil, boxed)).to raise_error
    narrow = i32[8]
    expect(-> () ccall("__w_parse_dimacs", "p cnf 0 0", narrow, narrow, narrow, hdr)).to raise_error
    short = i64[5]
    expect(-> () ccall("__w_parse_dimacs", "p cnf 0 0", nil, nil, nil, short)).to raise_error
    lits = i64[8]
    expect(-> () ccall("__w_parse_dimacs", "p cnf 0 0", lits, nil, nil, hdr)).to raise_error
    offs = i64[8]
    lens = i64[1]
    z = ccall("__w_parse_dimacs", "p cnf 1 1\n1 0", lits, offs, lens, hdr)
    expect(hdr[4]).to eq(7)
    File.unlink(path)

spec_summary
