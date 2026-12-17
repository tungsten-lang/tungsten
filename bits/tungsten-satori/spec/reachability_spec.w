use ../lib/satori
use proof_source

root = "bits/tungsten-satori/"
s = Session.new(".")
s.quiet = true
s.no_cache = true
s.k.audit = true
["core", "logic", "set", "nat", "function", "list"].each -> (name) s.run_import(name)
s.run_file(root + "spec/reachability.sat")
if s.failures != 0
  raise "reachability proofs failed"

# Check that the chosen path alone determines the dependencies.
expected = {"prefer_direct" => ["axiom:shortcut"],
            "use_only_path" => ["axiom:bridge", "axiom:last", "axiom:second"],
            "trans_hint" => ["axiom:bridge", "axiom:last", "axiom:second", "axiom:transit"]}
["prelude/graph", "prelude/reachability", "spec/reachability"].each -> (source)
  proof_source_blocks(root + source + ".sat").each -> (block)
    line = block[1][0]
    if !line.starts_with?("+ ") && !line.starts_with?("@\[")
      next
    name = block[0]
    if name == "reachable.of_walk"
      next
    th = s.theorems[name]
    if th == nil || !th.hyps.empty?() || !th.concl.cl
      raise "missing or open path proof " + name
    tags = expected.has_key?(name) ? expected[name] : []
    if th.tags.size != tags.size || !tags.all?(-> (tag) th.tags.include?(tag))
      raise "unexpected dependencies for " + name + " " + th.tags.join(", ")

bad = parse_program(File.read(root + "spec/reachability_failure.sat"))
count = 0
bad.each -> (cmd)
  if cmd.kind == :import
    next
  s.elab.reset_counter
  msg = ""
  begin
    s.exec(cmd)
  rescue e
    msg = e.to_s
  if s.theorems[cmd.name] != nil || !msg.include?("auto failed")
    raise "wrong result for " + cmd.name + " " + msg
  count += 1
if count != 12
  raise "missing reachability controls"
<< "Directed paths, congruence and separating cuts passed"
