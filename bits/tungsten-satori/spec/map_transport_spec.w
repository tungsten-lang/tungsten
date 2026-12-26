use ../lib/satori
use proof_source

s = Session.new(".")
s.quiet = true
s.suppress_stdout = true
s.no_cache = true
s.k.audit = true
s.run_import("core")
dir = "bits/tungsten-satori/benchmarks/discovery/"
["map_transport","map_failures"].each -> (file)
  blocks = proof_source_blocks(dir+file+".sat")
  if blocks.size != (file == "map_transport" ? 20 : 12)
    raise "missing transport cases"
  blocks.each -> (block)
    before = s.failures
    s.run_source(block[1].join("\n")+"\n  auto")
    th = s.theorems[block[0]]
    if file == "map_failures"
      if s.failures != before+1 || th != nil
        raise "unjustified transport "+block[0]
    elsif th == nil || s.failures != before || !th.hyps.empty?() || auto_registration_error(th.tags) != nil
      raise "missing transport "+block[0]
<< "map transport ok"
