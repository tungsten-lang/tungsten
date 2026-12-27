# spec: compiled -- the interpreter runs Thread.new inline, so the spinning worker it waits on never stops
use spec
use ../lib/wassat
use ../../tungsten-wrat/lib/wrat

# Pin available raw-arm counts so policy tests are independent of host RAM.
+ WassatSingleRawArmConfig < WassatConfig
  -> raw_race_arms
    1

+ WassatTwoRawArmConfig < WassatConfig
  -> raw_race_arms
    2

# Pigeonhole PHP(p,h) as DIMACS text: p pigeons, h holes, UNSAT when p > h.
# Compact and deterministic, so the compiled smoke tests stay hermetic.
-> cli_php_cnf(pigeons, holes)
  clauses = []
  i = 0
  while i < pigeons
    row = []
    j = 0
    while j < holes
      row.push(i * holes + j + 1)
      j += 1
    clauses.push(row)
    i += 1
  j = 0
  while j < holes
    a = 0
    while a < pigeons
      b = a + 1
      while b < pigeons
        clauses.push([0 - (a * holes + j + 1), 0 - (b * holes + j + 1)])
        b += 1
      a += 1
    j += 1
  lines = ["p cnf [pigeons * holes] [clauses.size]"]
  clauses.each -> (c)
    lines.push(c.join(" ") + " 0")
  lines.join("\n") + "\n"

-> cli_test_bin
  bin = env("WASSAT_TEST_BIN")
  bin == nil || bin == "" ? "bits/tungsten-wassat/bin/wassat" : bin

# Workers for the sequential-turn examples: one runs until the cell is raised,
# one answers at once.
-> cli_seq_spin(cell)
  while !wassat_stop_requested?(cell)
    z = 0
  7

-> cli_seq_answer(cell)
  wassat_stop_publish(cell, 1)

# SAT Competition exit codes: 10 = SATISFIABLE, 20 = UNSATISFIABLE, 0 =
# anything else. `system` collapses the wait status to "was it zero", which
# cannot tell 10 from 20 from a crash, so the expected code is asserted by
# the shell that ran the command -- a stricter check than the old
# `system(...) == true`, and the contract every competition harness reads.
-> cli_exits(cmd, code)
  system("(" + cmd + "); test $? -eq [code]")

describe "Tungsten Wassat CLI" ->
  context "the mode contract" ->
    it "refuses to run without an explicit mode" ->
      message = ""
      begin
        wassat_cli_options(["problem.cnf"])
      rescue e
        message = "[e]"
      expect(message.index("choose a mode") != nil).to eq(true)

    it "accepts --proof and selects proof mode" ->
      options = wassat_cli_options(["problem.cnf", "--proof", "out.wrat"])
      expect(options["proof"]).to eq("out.wrat")
      expect(wassat_mode_of(options)).to eq("proof")

    it "accepts --fast and selects fast mode" ->
      options = wassat_cli_options(["problem.cnf", "--fast"])
      expect(options["fast"]).to eq(true)
      expect(wassat_mode_of(options)).to eq("fast")

    it "treats --drat as proof mode" ->
      options = wassat_cli_options(["problem.cnf", "--drat", "out.drat"])
      expect(wassat_mode_of(options)).to eq("proof")

    it "rejects --fast combined with certificate output" ->
      expect(-> () wassat_cli_options(["problem.cnf", "--fast", "--proof", "p"])).to raise_error
      expect(-> () wassat_cli_options(["problem.cnf", "--fast", "--drat", "d"])).to raise_error
      expect(-> () wassat_cli_options(["problem.cnf", "--fast", "--lrat", "l"])).to raise_error

    it "treats --lrat as proof mode and as exclusive with --proof" ->
      options = wassat_cli_options(["problem.cnf", "--lrat", "out.lrat"])
      expect(wassat_mode_of(options)).to eq("proof")
      expect(-> () wassat_cli_options(["problem.cnf", "--proof", "a", "--lrat", "b"])).to raise_error

    it "accepts flags in any position around the input path" ->
      options = wassat_cli_options(["--fast", "problem.cnf"])
      expect(options["input"]).to eq("problem.cnf")
      expect(options["fast"]).to eq(true)

    it "rejects a second positional input" ->
      expect(-> () wassat_cli_options(["a.cnf", "b.cnf", "--fast"])).to raise_error

  context "option validation" ->
    it "parses explicit non-negative search controls" ->
      options = wassat_cli_options(["problem.cnf", "--fast", "--conflicts", "2500"])
      expect(options["conflicts"]).to eq(2500)

    it "allocates each stage only from the remaining aggregate conflicts" ->
      expect(wassat_stage_conflict_cap(0, 19, 1000)).to eq(1000)
      expect(wassat_stage_conflict_cap(25, 19, 1000)).to eq(6)
      expect(wassat_stage_conflict_cap(25, 25, 1000)).to eq(0)
      expect(wassat_stage_conflict_cap(25, 31, 1000)).to eq(0)
      expect(wassat_stage_conflict_cap(2500, 19, 1000)).to eq(1000)

    it "rejects controls that could silently become unlimited" ->
      expect(-> () wassat_cli_options(["problem.cnf", "--fast", "--conflicts", "oops"])).to raise_error
      expect(-> () wassat_cli_options(["problem.cnf", "--fast", "--conflicts", "-1"])).to raise_error
      expect(-> () wassat_cli_options(["problem.cnf", "--fast", "--conflicts"])).to raise_error
      expect(-> () wassat_cli_options(["problem.cnf", "--fast", "--unknown", "1"])).to raise_error
      expect(-> () wassat_cli_options(["problem.cnf", "--fast", "--lookahead", "2"])).to raise_error

    it "rejects overflowing limits instead of wrapping them" ->
      expect(-> () wassat_cli_options(["problem.cnf", "--fast", "--conflicts", "999999999999999999999"])).to raise_error

    it "requires distinct certificate destinations" ->
      expect(-> () wassat_cli_options(["problem.cnf", "--proof", "same", "--drat", "same"])).to raise_error

    it "selects branching techniques from formula shape" ->
      random_clauses = []
      i = 0
      while i < 100
        a = i % 30 + 1
        b = (i * 7) % 30 + 1
        c = (i * 13) % 30 + 1
        random_clauses.push([a, 0 - b, c])
        i += 1
      random_policy = WassatConfig.new(30, random_clauses)
      medium_random_policy = WassatConfig.new(100, random_clauses)
      tiny_policy = WassatConfig.new(3, [[1, 2], [-1, 3]])
      expect(random_policy.lookahead_candidates).to eq(16)
      expect(medium_random_policy.lookahead_candidates).to eq(0)
      expect(tiny_policy.lookahead_candidates).to eq(0)
      expect(random_policy.continue_scout?).to eq(true)
      expect(medium_random_policy.continue_scout?).to eq(false)

    it "admits rollout branching only for one long choice per variable" ->
      # Pigeonhole shape: five rows of six over 30 variables, each variable
      # in exactly one row, the rest binary exclusions.
      choice = []
      p = 0
      while p < 5
        row = []
        h = 1
        while h <= 6
          row.push(6 * p + h)
          h += 1
        choice.push(row)
        p += 1
      v = 1
      while choice.size < 120
        choice.push([0 - v, 0 - (v % 30 + 1)])
        v = v % 30 + 1
      choice_policy = WassatConfig.new(30, choice)
      expect(choice_policy.long_occurrences).to eq(30)
      expect(choice_policy.lookahead_candidates).to eq(16)
      expect(choice_policy.continue_scout?).to eq(true)
      # Covering shape: the same length histogram, but forty rows of seven
      # put every variable in nine rows on average.
      cover = []
      r = 0
      while r < 40
        cover.push([r % 30 + 1, (r * 7) % 30 + 1, (r * 11 + 3) % 30 + 1, (r * 13 + 5) % 30 + 1, (r * 17 + 7) % 30 + 1, (r * 19 + 11) % 30 + 1, (r * 23 + 13) % 30 + 1])
        r += 1
      v = 1
      while cover.size < 120
        cover.push([0 - v, 0 - (v % 30 + 1)])
        v = v % 30 + 1
      cover_policy = WassatConfig.new(30, cover)
      expect(cover_policy.long_occurrences).to eq(280)
      expect(cover_policy.lookahead_candidates).to eq(0)
      expect(cover_policy.continue_scout?).to eq(false)
      # The boundary is eight occurrences per variable, inclusive.
      counts = i64[8]
      counts[0] = 240 + 2 * 115
      counts[1] = 6
      counts[3] = 115
      edge = WassatConfig.new(30, [])
      edge.adopt_counts(155, counts)
      expect(edge.long_occurrences).to eq(240)
      expect(edge.lookahead_candidates).to eq(16)
      counts[0] = 241 + 2 * 115
      edge.adopt_counts(155, counts)
      expect(edge.lookahead_candidates).to eq(0)

    it "selects routing and staged fallback from formula shape" ->
      dense = []
      i = 0
      while i < 1065
        dense.push([i % 250 + 1, 0 - ((i * 7) % 250 + 1), (i * 13) % 250 + 1])
        i += 1
      dense_policy = WassatConfig.new(250, dense)
      expect(dense_policy.race_route?).to eq(true)
      expect(dense_policy.stage_pre_after_scout?).to eq(true)

      compact_choice = []
      i = 0
      while i < 90
        compact_choice.push([i % 42 + 1, 0 - ((i * 5) % 42 + 1)])
        i += 1
      while i < 100
        compact_choice.push([1, 2, 3, 4, 5, 6, 7])
        i += 1
      expect(WassatConfig.new(42, compact_choice).race_route?).to eq(false)
      expect(WassatConfig.new(0, []).race_route?).to eq(false)

    it "shortens large scouts only when multiple raw arms will run" ->
      counts = i64[8]
      below = WassatTwoRawArmConfig.new(1, [])
      below.adopt_counts(999999, counts)
      raced = WassatTwoRawArmConfig.new(1, [])
      raced.adopt_counts(1000000, counts)
      serial = WassatSingleRawArmConfig.new(1, [])
      serial.adopt_counts(1000000, counts)
      expect(below.probe_conflicts(true)).to eq(2000)
      expect(raced.probe_conflicts(true)).to eq(128)
      expect(serial.probe_conflicts(true)).to eq(512)
      expect(raced.probe_conflicts(false)).to eq(4000)
      expect(serial.probe_conflicts(false)).to eq(4000)

    it "bypasses discarded scout work only on dense low-variable ternary tasks" ->
      counts = i64[8]
      counts[4] = 240000
      dense = WassatConfig.new(289, [])
      dense.adopt_counts(242594, counts)
      expect(dense.short_dense_ternary_scout?).to eq(true)
      expect(dense.use_lucky).to eq(false)
      expect(dense.probe_conflicts(true)).to eq(128)
      expect(dense.probe_conflicts(false)).to eq(4000)

      wide = WassatConfig.new(513, [])
      wide.adopt_counts(242594, counts)
      expect(wide.short_dense_ternary_scout?).to eq(false)
      expect(wide.use_lucky).to eq(true)
      expect(wide.probe_conflicts(true)).to eq(2000)

    it "keeps measured-losing vivification out of the automatic policy" ->
      clauses = []
      i = 0
      while i < 1000
        clauses.push([i % 100 + 1, 0 - ((i * 7) % 100 + 1), (i * 13) % 100 + 1])
        i += 1
      expect(WassatConfig.new(100, clauses).use_vivification).to eq(false)

  context "certificate destinations" ->
    it "rejects two names for a fresh certificate in the same directory" ->
      input = "/tmp/wassat-cli-new-alias.cnf"
      dest = "/tmp/wassat-cli-new-alias.proof"
      z = write_file(input, "p cnf 1 2\n1 0\n-1 0\n")
      File.unlink(dest) if File.exist?(dest)
      cmd = cli_test_bin + " " + input + " --proof " + dest + " --drat /tmp/./wassat-cli-new-alias.proof"
      expect(cli_exits(cmd + " > /dev/null", 1)).to eq(true)
      expect(File.exist?(dest)).to eq(false)

    it "checks fresh certificate names using the destination filesystem's case rules" ->
      input = "/tmp/wassat-cli-case.cnf"
      first = "/tmp/wassat-cli-case.cert"
      second = "/tmp/wassat-cli-CASE.cert"
      text = "p cnf 1 2\n1 0\n-1 0\n"
      z = write_file(input, text)
      File.unlink(second) if File.exist?(second)
      z = write_file(first, "probe")
      aliases = File.exist?(second)
      File.unlink(first)
      cmd = cli_test_bin + " " + input + " --proof " + first + " --drat " + second
      expect(cli_exits(cmd + " > /dev/null", aliases ? 1 : 20)).to eq(true)
      if aliases
        expect(File.exist?(first)).to eq(false)
      else
        expect(wrat_verify(text, read_file(first))["verified"]).to eq(true)
        expect(wrat_verify(text, read_file(second))["verified"]).to eq(true)

    it "cleans up reserved certificates on a solver error" ->
      input = "/tmp/wassat-cli-late-error.cnf"
      proof = "/tmp/wassat-cli-late-error.drat"
      z = write_file(input, cli_php_cnf(8, 7))
      cmd = "WASSAT_PRE_MAX_CLAUSES=bad " + cli_test_bin + " " + input + " --drat " + proof
      expect(cli_exits(cmd + " > /dev/null", 1)).to eq(true)
      expect(File.exist?(proof)).to eq(false)
      pending = Dir.entries("/tmp").select -> (name) name.starts_with?("wassat-cli-late-error.drat.tmp.")
      expect(pending.empty?).to eq(true)

    it "keeps a malformed formula's diagnostics off the proof stream" ->
      input = "/tmp/wassat-cli-bad-stream.cnf"
      z = write_file(input, "p cnf 1 1\n1\n")
      ["--proof", "--lrat", "--drat"].each -> (flag)
        cmd = cli_test_bin + " " + input + " " + flag + " - > " + input + ".out 2> " + input + ".err"
        expect(cli_exits(cmd, 1)).to eq(true)
        expect(read_file(input + ".out")).to eq("")
        expect(read_file(input + ".err").index("s UNKNOWN") != nil).to eq(true)

    it "leaves stdout available as a certificate destination" ->
      expect(wassat_prepare_output("-", "/tmp/input.cnf", "WRAT")).to eq(0)

    it "sends the checked SAT model to stderr when stdout is reserved for a proof" ->
      input = "/tmp/wassat-cli-sat-stream.cnf"
      z = write_file(input, "p cnf 2 2\n1 0\n-2 0\n")
      cmd = cli_test_bin + " " + input + " --drat - > " + input + ".out 2> " + input + ".err"
      expect(cli_exits(cmd, 10)).to eq(true)
      expect(read_file(input + ".out")).to eq("")
      expect(read_file(input + ".err").index("s SATISFIABLE\nv 1 -2 0\n") != nil).to eq(true)

    it "never permits a certificate to overwrite its input" ->
      expect(-> () wassat_prepare_output("/tmp/input.cnf", "/tmp/input.cnf", "WRAT")).to raise_error

    it "checks both destinations before removing either old certificate" ->
      input = "/tmp/wassat-cli-pair-input.cnf"
      proof = "/tmp/wassat-cli-pair-output.wrat"
      z = write_file(input, "p cnf 1 1\n1 0\n")
      z = write_file(proof, "previous certificate\n")
      cmd = cli_test_bin + " " + input + " --proof " + proof + " --drat " + input
      expect(cli_exits(cmd + " > /dev/null", 1)).to eq(true)
      expect(read_file(proof)).to eq("previous certificate\n")
      expect(read_file(input)).to eq("p cnf 1 1\n1 0\n")

    it "reports a missing input before DIMACS parsing" ->
      expect(-> () wassat_run_file_checked(["/tmp/wassat-file-that-does-not-exist-9e31", "--fast"])).to raise_error

    it "atomically removes stale certificates on SAT and malformed input" ->
      bin = env("WASSAT_TEST_BIN")
      bin = "bits/tungsten-wassat/bin/wassat" if bin == nil || bin == ""
      sat_cnf = "/tmp/wassat-cli-atomic-sat.cnf"
      bad_cnf = "/tmp/wassat-cli-atomic-bad.cnf"
      proof = "/tmp/wassat-cli-atomic.wrat"
      z = write_file(sat_cnf, "p cnf 1 1\n1 0\n")
      z = write_file(proof, "stale\n")
      ok = cli_exits(bin + " " + sat_cnf + " --proof " + proof + " > /tmp/wassat-cli-atomic-sat.out 2>&1", 10)
      expect(ok).to eq(true)
      expect(read_file(proof)).to eq(nil)

      z = write_file(bad_cnf, "p cnf2 1\n1 0\n")
      z = write_file(proof, "stale again\n")
      ok = system(bin + " " + bad_cnf + " --proof " + proof + " > /tmp/wassat-cli-atomic-bad.out 2>&1")
      expect(ok).to eq(false)
      expect(read_file(proof)).to eq(nil)

    it "rejects hardlink aliases without damaging the input" ->
      bin = env("WASSAT_TEST_BIN")
      bin = "bits/tungsten-wassat/bin/wassat" if bin == nil || bin == ""
      input = "/tmp/wassat-cli-alias-input.cnf"
      alias_path = "/tmp/wassat-cli-alias-proof.wrat"
      body = "p cnf 1 1\n1 0\n"
      z = write_file(input, body)
      File.unlink(alias_path) if File.exist?(alias_path)
      expect(system("ln " + input + " " + alias_path)).to eq(true)
      ok = system(bin + " " + input + " --proof " + alias_path + " > /tmp/wassat-cli-alias.out 2>&1")
      expect(ok).to eq(false)
      expect(read_file(input)).to eq(body)
      expect(read_file(alias_path)).to eq(body)

  context "SLS option contract" ->
    it "rejects GPU-only controls on CPU and honors a zero GPU flip budget" ->
      bin = env("WASSAT_TEST_BIN")
      bin = "bits/tungsten-wassat/bin/wassat" if bin == nil || bin == ""
      input = "/tmp/wassat-cli-sls.cnf"
      z = write_file(input, "p cnf 2 1\n1 2 0\n")
      ok = system(bin + " sls " + input + " --flips 1 --walkers 8 > /tmp/wassat-cli-sls-bad.out 2>&1")
      expect(ok).to eq(false)
      # a flipless GPU run answers UNKNOWN, which is exit 0 -- local search
      # can never answer UNSAT, so 20 is unreachable here
      ok = cli_exits(bin + " sls " + input + " --gpu --flips 0 --walkers 8 --noise 48 > /tmp/wassat-cli-sls-zero.out 2>&1", 0)
      expect(ok).to eq(true)
      out = read_file("/tmp/wassat-cli-sls-zero.out")
      expect(out.index("flips=0") != nil).to eq(true)
      # ... and a model from the CPU walker is exit 10 like every other engine's
      ok = cli_exits(bin + " sls " + input + " --flips 100000 > /tmp/wassat-cli-sls-sat.out 2>&1", 10)
      expect(ok).to eq(true)
      expect(read_file("/tmp/wassat-cli-sls-sat.out").index("s SATISFIABLE") != nil).to eq(true)

  # End-to-end smoke tests over the compiled binary: the native parser,
  # streamed proofs, and exit codes only exist in a compiled program.
  context "compiled CLI smoke" ->
    it "prints version and discoverable help" ->
      bin = cli_test_bin
      expect(system(bin + " version > /tmp/wassat-cli-ver.out 2>&1")).to eq(true)
      expect(read_file("/tmp/wassat-cli-ver.out").index("Tungsten Wassat") != nil).to eq(true)
      expect(system(bin + " help > /tmp/wassat-cli-help.out 2>&1")).to eq(true)
      help = read_file("/tmp/wassat-cli-help.out")
      expect(help.index("USAGE") != nil).to eq(true)
      expect(help.index("portfolio") != nil).to eq(true)
      expect(help.index("--conflicts") != nil).to eq(true)

    it "prints a model line for a satisfiable instance" ->
      bin = cli_test_bin
      sat = "/tmp/wassat-cli-smoke-sat.cnf"
      z = write_file(sat, "p cnf 3 2\n1 -2 0\n2 3 0\n")
      expect(z).to eq(true)
      expect(cli_exits(bin + " " + sat + " --fast > /tmp/wassat-cli-smoke-sat.out 2>&1", 10)).to eq(true)
      out = read_file("/tmp/wassat-cli-smoke-sat.out")
      expect(out.index("s SATISFIABLE") != nil).to eq(true)
      expect(out.index("v ") != nil).to eq(true)

    it "keeps every large-model value line within the competition limit" ->
      bin = cli_test_bin
      sat = "/tmp/wassat-cli-large-model.cnf"
      clauses = []
      v = 1
      while v <= 100001
        clauses.push("[v] 0")
        v += 1
      text = "p cnf 100001 100001\n" + clauses.join("\n") + "\n"
      expect(write_file(sat, text)).to eq(true)
      expect(cli_exits(bin + " " + sat + " --fast > /tmp/wassat-cli-large-model.out 2>&1", 10)).to eq(true)
      lines = read_file("/tmp/wassat-cli-large-model.out").split("\n")
      # Cross the streaming-output threshold and check every literal.
      values = []
      next_literal = 1
      ordered = true
      terminators = 0
      lines.each -> (line)
        if line.starts_with?("v ")
          expect(line.size <= WASSAT_VALUE_LINE_MAX).to eq(true)
          values.push(line)
          fields = wassat_tokenize(line)
          j = 1
          while j < fields.size
            if fields[j] == "0"
              terminators += 1
              ordered = false if next_literal != 100002
            else
              ordered = false if fields[j].to_i != next_literal
              next_literal += 1
            j += 1
      expect(values.size > 1).to eq(true)
      expect(values[values.size - 1].ends_with?(" 0")).to eq(true)

      expect(ordered).to eq(true)
      expect(next_literal).to eq(100002)
      expect(terminators).to eq(1)

    it "writes a WRAT certificate that the independent checker verifies" ->
      bin = cli_test_bin
      text = cli_php_cnf(4, 3)
      cnf = "/tmp/wassat-cli-smoke-unsat.cnf"
      proof = "/tmp/wassat-cli-smoke.wrat"
      expect(write_file(cnf, text)).to eq(true)
      expect(cli_exits(bin + " " + cnf + " --proof " + proof + " > /tmp/wassat-cli-smoke-unsat.out 2>&1", 20)).to eq(true)
      out = read_file("/tmp/wassat-cli-smoke-unsat.out")
      expect(out.index("s UNSATISFIABLE") != nil).to eq(true)
      check = wrat_verify(text, read_file(proof))
      expect(check["verified"]).to eq(true)

    it "writes a DRAT certificate that the independent checker verifies" ->
      bin = cli_test_bin
      text = cli_php_cnf(4, 3)
      cnf = "/tmp/wassat-cli-smoke-drat.cnf"
      proof = "/tmp/wassat-cli-smoke.drat"
      expect(write_file(cnf, text)).to eq(true)
      expect(cli_exits(bin + " " + cnf + " --drat " + proof + " > /tmp/wassat-cli-smoke-drat.out 2>&1", 20)).to eq(true)
      out = read_file("/tmp/wassat-cli-smoke-drat.out")
      expect(out.index("s UNSATISFIABLE") != nil).to eq(true)
      check = wrat_verify(text, read_file(proof))
      expect(check["verified"]).to eq(true)

    it "streams a capacity proof only for an unrestricted DRAT solve" ->
      text = cli_php_cnf(5, 4)
      cnf = "/tmp/wassat-cli-capacity.cnf"
      proof = cnf + ".drat"
      log = cnf + ".log"
      expect(write_file(cnf, text)).to eq(true)
      cmd = cli_test_bin + " " + cnf + " --drat -"
      ["", " --conflicts 1"].each -> (limit)
        expect(cli_exits(cmd + limit + " > " + proof + " 2> " + log, 20)).to eq(true)
        expect(read_file(log).include?("capacity clique DRAT")).to eq(limit == "")
        expect(wrat_verify(text, read_file(proof))["verified"]).to eq(true)

    it "streams checkable hinted and plain proofs to stdout" ->
      bin = cli_test_bin
      text = cli_php_cnf(4, 3)
      cnf = "/tmp/wassat-cli-smoke-stdout.cnf"
      expect(write_file(cnf, text)).to eq(true)
      # verdict + comments go to stderr in quiet mode; the proof is on stdout
      ["--proof", "--drat"].each -> (flag)
        expect(cli_exits(bin + " " + cnf + " " + flag + " - > /tmp/wassat-cli-stdout.proof 2>/dev/null", 20)).to eq(true)
        proof_text = read_file("/tmp/wassat-cli-stdout.proof")
        expect(proof_text != nil && proof_text != "").to eq(true)
        check = wrat_verify(text, proof_text)
        expect(check["verified"]).to eq(true)

    it "certifies an original empty clause in every proof dialect" ->
      bin = cli_test_bin
      cnf = "/tmp/wassat-cli-input-empty.cnf"
      text = "p cnf 2 3\n1 2 0\n0\n-1 0\n"
      expect(write_file(cnf, text)).to eq(true)
      ["--proof", "--lrat", "--drat"].each -> (flag)
        proof = "/tmp/wassat-cli-input-empty.cert"
        expect(cli_exits(bin + " " + cnf + " " + flag + " " + proof + " > /tmp/wassat-cli-input-empty.out 2>&1", 20)).to eq(true)
        expect(wrat_verify(text, read_file(proof))["verified"]).to eq(true)
        out = read_file("/tmp/wassat-cli-input-empty.out")
        expect(out.index("original empty clause") != nil).to eq(true)
        expect(out.index("conflicts: 0") != nil).to eq(true)
      expect(cli_exits(bin + " " + cnf + " --drat - > /tmp/wassat-cli-input-empty.stdout 2>/tmp/wassat-cli-input-empty.stderr", 20)).to eq(true)
      expect(read_file("/tmp/wassat-cli-input-empty.stdout")).to eq("0\n")
      expect(read_file("/tmp/wassat-cli-input-empty.stderr").index("s UNSATISFIABLE") != nil).to eq(true)

    it "validates trailing input before using an earlier empty clause" ->
      bin = cli_test_bin
      cnf = "/tmp/wassat-cli-empty-invalid-tail.cnf"
      proof = "/tmp/wassat-cli-empty-invalid-tail.wrat"
      expect(write_file(cnf, "p cnf 1 2\n0\nx 0\n")).to eq(true)
      expect(write_file(proof, "stale\n")).to eq(true)
      expect(cli_exits(bin + " " + cnf + " --proof " + proof + " > /tmp/wassat-cli-empty-invalid-tail.out 2>&1", 1)).to eq(true)
      expect(read_file(proof)).to eq(nil)
      out = read_file("/tmp/wassat-cli-empty-invalid-tail.out")
      expect(out.index("s UNSATISFIABLE") == nil).to eq(true)
      expect(out.index("s UNKNOWN") != nil).to eq(true)

    it "reports malformed input as a clean error, not a crash" ->
      bin = cli_test_bin
      bad = "/tmp/wassat-cli-smoke-bad.cnf"
      expect(write_file(bad, "p cnf 1 5\nnot a clause\n")).to eq(true)
      expect(system(bin + " " + bad + " --fast > /tmp/wassat-cli-bad.out 2>&1")).to eq(false)
      out = read_file("/tmp/wassat-cli-bad.out")
      expect(out.index("c error") != nil).to eq(true)
      expect(out.index("s UNKNOWN") != nil).to eq(true)

  # Aggregate --conflicts cap: NO CDCL stage (scout probe, raw race, final
  # solve) may push the total past the requested budget. PHP(6,5) is decided
  # only after ~143 conflicts, so a small cap must return UNKNOWN with a
  # conflict count that never exceeds the cap. Disable the automatic
  # pigeonhole/coloring, exact-cover, counting and Hall certificates here: this test is
  # specifically about aggregate CDCL accounting, while their own specs cover
  # those zero-conflict verdict paths.
  context "aggregate conflict budget" ->
    it "solves within an unlimited budget but stops at a small cap" ->
      bin = cli_test_bin
      text = cli_php_cnf(6, 5)
      cnf = "/tmp/wassat-cli-budget.cnf"
      expect(write_file(cnf, text)).to eq(true)

      expect(cli_exits("WASSAT_COLORING=0 WASSAT_COVERING=0 WASSAT_THRESHOLD_COVER=0 WASSAT_DIRECT_HALL=0 " + bin + " " + cnf + " --fast --conflicts 0 > /tmp/wassat-cli-budget0.out 2>&1", 20)).to eq(true)
      expect(read_file("/tmp/wassat-cli-budget0.out").index("s UNSATISFIABLE") != nil).to eq(true)

      # a bounded run that stops UNKNOWN is exit 0, not a verdict code
      expect(cli_exits("WASSAT_COLORING=0 WASSAT_COVERING=0 WASSAT_THRESHOLD_COVER=0 WASSAT_DIRECT_HALL=0 " + bin + " " + cnf + " --fast --conflicts 1 > /tmp/wassat-cli-budget1.out 2>&1", 0)).to eq(true)
      out1 = read_file("/tmp/wassat-cli-budget1.out")
      expect(out1.index("s UNKNOWN") != nil).to eq(true)
      # aggregate conflicts reported must not exceed the cap of 1
      expect(out1.index("c conflicts: 1,") != nil || out1.index("c conflicts: 0,") != nil).to eq(true)

      expect(cli_exits("WASSAT_COLORING=0 WASSAT_COVERING=0 WASSAT_THRESHOLD_COVER=0 WASSAT_DIRECT_HALL=0 " + bin + " " + cnf + " --fast --conflicts 2 > /tmp/wassat-cli-budget2.out 2>&1", 0)).to eq(true)
      out2 = read_file("/tmp/wassat-cli-budget2.out")
      expect(out2.index("s UNKNOWN") != nil).to eq(true)
      expect(out2.index("c conflicts: 3,") == nil).to eq(true)

  # --sequential: the same pipeline with one thread running at a time. The
  # counting, colouring and Hall certificates are switched off so that PHP reaches
  # the scout stage and the race, which is where the turns are taken.
  context "sequential mode" ->
    it "parses --sequential in either position and defaults it off" ->
      expect(wassat_cli_options(["p.cnf", "--fast"])["sequential"]).to eq(false)
      expect(wassat_cli_options(["p.cnf", "--fast", "--sequential"])["sequential"]).to eq(true)
      expect(wassat_cli_options(["--sequential", "--fast", "p.cnf"])["sequential"]).to eq(true)
      expect(-> () wassat_cli_options(["p.cnf", "--fast", "--sequential", "--sequential"])).to raise_error

    it "gives a waiting worker its window, then re-arms the cell" ->
      cell = i64[4]
      h = Thread.new -> cli_seq_spin(cell)
      h = wassat_seq_turn(h, cell, 20)
      expect(h.join).to eq(7)
      expect(wassat_stop_requested?(cell)).to eq(false)
      expect(wassat_stop_status(cell)).to eq(0)

    it "keeps the cell raised when the worker answered" ->
      cell = i64[4]
      h = Thread.new -> cli_seq_answer(cell)
      h = wassat_seq_turn(h, cell, 5000)
      expect(wassat_stop_requested?(cell)).to eq(true)
      expect(wassat_stop_status(cell)).to eq(1)

    it "refutes and satisfies through the scout stage and the race" ->
      bin = cli_test_bin
      off = "WASSAT_COLORING=0 WASSAT_COVERING=0 WASSAT_THRESHOLD_COVER=0 WASSAT_DIRECT_HALL=0 WASSAT_RELAY_COUNT=0 "
      unsat = "/tmp/wassat-cli-seq-unsat.cnf"
      expect(write_file(unsat, cli_php_cnf(7, 6))).to eq(true)
      expect(cli_exits(off + bin + " " + unsat + " --fast --sequential > /tmp/wassat-cli-seq-unsat.out 2>&1", 20)).to eq(true)
      expect(read_file("/tmp/wassat-cli-seq-unsat.out").index("s UNSATISFIABLE") != nil).to eq(true)
      # the environment switch is the same mode
      expect(cli_exits(off + "WASSAT_SEQUENTIAL=1 " + bin + " " + unsat + " --fast > /tmp/wassat-cli-seq-env.out 2>&1", 20)).to eq(true)

      sat = "/tmp/wassat-cli-seq-sat.cnf"
      expect(write_file(sat, cli_php_cnf(6, 6))).to eq(true)
      expect(cli_exits(off + bin + " " + sat + " --fast --sequential > /tmp/wassat-cli-seq-sat.out 2>&1", 10)).to eq(true)
      expect(read_file("/tmp/wassat-cli-seq-sat.out").index("s SATISFIABLE") != nil).to eq(true)

    it "honours the aggregate conflict cap" ->
      bin = cli_test_bin
      off = "WASSAT_COLORING=0 WASSAT_COVERING=0 WASSAT_THRESHOLD_COVER=0 WASSAT_DIRECT_HALL=0 WASSAT_RELAY_COUNT=0 "
      cnf = "/tmp/wassat-cli-seq-budget.cnf"
      expect(write_file(cnf, cli_php_cnf(6, 5))).to eq(true)
      expect(cli_exits(off + bin + " " + cnf + " --fast --sequential --conflicts 2 > /tmp/wassat-cli-seq-budget.out 2>&1", 0)).to eq(true)
      out = read_file("/tmp/wassat-cli-seq-budget.out")
      expect(out.index("s UNKNOWN") != nil).to eq(true)
      expect(out.index("c conflicts: 3,") == nil).to eq(true)

    it "logs congruence.binaries under WASSAT_PROFILE=1 without touching freed stats" ->
      bin = cli_test_bin
      cnf = "/tmp/wassat-cli-prof-congruence.cnf"
      clauses = ["p cnf 140 600"]
      seed = 7
      ci = 0
      while ci < 600
        seed = (seed * 1103515245 + 12345) & 2147483647
        v1 = (seed % 140) + 1
        s1 = ((seed >> 11) & 1) == 0 ? v1 : 0 - v1
        seed = (seed * 1103515245 + 12345) & 2147483647
        v2 = (seed % 139) + 1
        v2 += 1 if v2 >= v1
        s2 = ((seed >> 11) & 1) == 0 ? v2 : 0 - v2
        seed = (seed * 1103515245 + 12345) & 2147483647
        v3 = (seed % 138) + 1
        v3 += 1 if v3 >= v1 || v3 >= v2
        v3 += 1 if v3 >= v1 && v3 >= v2
        v3 = 140 if v3 > 140
        s3 = ((seed >> 11) & 1) == 0 ? v3 : 0 - v3
        clauses.push("[s1] [s2] [s3] 0")
        ci += 1
      expect(write_file(cnf, clauses.join("\n") + "\n")).to eq(true)
      expect(cli_exits("WASSAT_PROFILE=1 " + bin + " " + cnf + " --fast --conflicts 3000 > /tmp/wassat-cli-prof-congruence.out 2>&1", 0)).to eq(true)
      out = read_file("/tmp/wassat-cli-prof-congruence.out")
      expect(out.index("congruence.binaries") != nil).to eq(true)

spec_summary
