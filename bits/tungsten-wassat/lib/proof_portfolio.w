# Run the same executable for discovery and certification. The first
# result can supply a model or suggest a recipe. Only a proof-producing
# worker may publish UNSAT. Workers always start from the original CNF.
#
# The choice uses diagnostics from this invocation. Missing or changed
# diagnostics fall back to CDCL, never to trusting the discovery result.
-> wassat_proof_recipes(report)
  lanes = { "paired_cover": ["paired-cover"], "obligation_cover": ["obligation"],
            "mdd_packing": ["mdd"], "local_tables": ["local"], "gate_cases": ["cases"],
            "ordered_bdd": ["bdd"], "direct_hall": ["hall"], "triple_capacity": ["hall"],
            "tensor_bound": ["rank"], "guarded_gates": ["mux"], "split_tree": ["split"],
            "transition_capacity": ["transition"], "block_parity": ["block"],
            "sum_trace": ["sum"], "small_miter": ["circuit"], "gate_miter": ["closure"],
            "window_miter": ["window"], "product_miter": ["product"],
            "weighted_demands": ["quota","resource"], "ramsey_regular": ["regular"],
            "round_robin_breaks": ["roster"], "periodic_orders": ["order"],
            "subset_layers": ["independent"], "binary_pigeonhole": ["hall"],
            "arithmetic_coloring": ["color"],
            "sgi_mcsplit": ["hall","slot"], "lut_ordered": ["bdd"] }
  lines = report.split("\n")
  i = 0
  while i < lines.size
    line = lines[i]
    if line.starts_with?("c lane: ")
      key = line.slice(8,line.size-8)
      return lanes[key] if lanes.has_key?(key)
    i += 1
  return ["matching"] if report.include?("bipartite matching")
  return ["chain"] if report.include?("monotone formula chain")
  return ["cover"] if report.include?("clique-cover")
  return ["crossing","resource"] if report.include?("-clique /")
  return ["resource"] if report.include?("relayed count")
  return ["threshold","independent"] if report.include?("true variables required")
  return ["residue","paired"] if report.include?("parity sum") || report.include?("xor refutation")
  return ["bva"] if report.include?("bounded variable addition")
  return ["closure"] if report.include?("(raw cdcl)")
  []

+ WassatProofPortfolio
  -> new(@input, @directory)
    @exe = wassat_own_binary
    @log = @directory + "/worker.out"
    @plain = @directory + "/proof.drat"
    @packed = @plain + ".gz"

  # Keep intermediate verdicts private. The fixed shell program only
  # redirects stdout. All paths are separate argv elements, including
  # the executable name, and exec leaves no shell waiting on a solver.
  -> worker(args)
    command = ["/bin/sh", "-c", "out=\"$1\"; shift; exec \"$@\" > \"$out\"", "sh", @log, @exe]
    args.each -> (arg) command.push(arg)
    child = Process.spawn(command)
    child.wait

  -> result(code, mode, path)
    if code == 20
      raise "missing proof" if path == nil || !File.exist?(path) || File.size(path) == 0
    elsif code != 10
      return 0 if code == 0
      raise "worker failed with status [code]"
    << "c portfolio: [mode]"
    stream = File.open(@log,"r")
    begin
      chunk = stream.read(1048576)
      while chunk != nil && chunk.size > 0
        print(chunk)
        chunk = stream.read(1048576)
    ensure
      stream.close
    code

  -> run
    raise "expected an empty work directory" unless File.directory?(@directory) && File.read_dir(@directory).size == 0
    raise "expected a DIMACS file" unless file?(@input)
    # A supervisor can terminate the entire timed attempt as a group.
    Env.set("TUNGSTEN_INHERIT_PROCESS_GROUP","1")
    # In a proof-only campaign a full unlogged search can spend the
    # entire wall budget before the first proof step. Start on the
    # original formula immediately. This path can still return a model.
    if env("WASSAT_PROOF_FIRST") == "1"
      Env.set("WASSAT_DRAT_ARM","auto")
      rc = worker([@input,"--sequential","--drat",@packed])
      << "s UNKNOWN" if rc == 0
      return result(rc,rc == 10 ? "model" : "direct",@packed)
    Env.set("WASSAT_LONG_SEARCH","1")
    rc = worker([@input,"--sequential","--fast"])
    return result(rc,"model",nil) if rc == 10
    raise "discovery failed with status [rc]" unless rc == 20 || rc == 0
    report = File.read_prefix(@log,65536)
    recipes = wassat_proof_recipes(report)
    i = 0
    while i < recipes.size
      mode = recipes[i]
      packed = mode == "paired-cover" || mode == "obligation" || mode == "closure" || mode == "circuit" || mode == "color"
      path = packed ? @packed : @plain
      rc = worker(["certify",@input,"--" + mode + "-drat",path])
      return result(rc,mode + "-drat",path) if rc != 0
      i += 1
    arm = "heavy"
    if report.include?("staged_elimination")
      arm = "staged"
    elsif File.size(@input) > 268435456 && !report.include?("heavy-preprocessed")
      arm = "scout"
    Env.set("WASSAT_DRAT_ARM",arm)
    rc = worker([@input,"--sequential","--drat",@plain])
    << "s UNKNOWN" if rc == 0
    result(rc,arm,@plain)
